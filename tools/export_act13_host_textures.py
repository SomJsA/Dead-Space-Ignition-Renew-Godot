"""Resolve retired draw bindings to local FORE textures and preserve their base BC blocks."""

from argparse import ArgumentParser
from collections import Counter, defaultdict
from pathlib import Path
import json
import runpy
import struct

import numpy as np

from export_act13_host_geometry import VERTEX_STRIDES, digest, retired_draws, split_geometry, texture_state
from fore_asset_probe import decode_file
from xenos_block_export import _column, _row


FORMATS = {18: (b'DXT1', 8), 20: (b'DXT5', 16)}
FORE_TEXTURE = struct.Struct('>7I')
DDS_HEADER = struct.Struct('<4s31I')


def locate_pack(source, draws):
    anchors = defaultdict(set)
    occurrences = Counter()
    for draw in draws:
        stride = VERTEX_STRIDES.get(draw.shaders[0])
        geometry = split_geometry(draw.payload, stride) if stride else None
        if geometry is None:
            continue
        address, vertices, _ = geometry
        offset = source.find(vertices)
        if offset < 0 or source.find(vertices, offset + 1) >= 0:
            continue
        base = address - offset
        if base <= 0 or base % 4096:
            continue
        anchors[base].add(offset)
        occurrences[base] += 1
    ranked = sorted(anchors.items(), key=lambda entry: len(entry[1]), reverse=True)
    if (not ranked or len(ranked[0][1]) < 3
            or (len(ranked) > 1 and len(ranked[0][1]) == len(ranked[1][1]))):
        raise ValueError('No unique page-aligned pack base proven by vertex streams')
    base, offsets = ranked[0]
    return base, len(offsets), occurrences[base]


def locate_texture(metadata, offset, fetch):
    if offset < 0:
        return None
    word = struct.pack('>I', offset)
    cursor = metadata.find(word, 24)
    records = []
    while cursor >= 0:
        record = cursor - 24
        static0, static1, static2, kind, _, size, _ = FORE_TEXTURE.unpack_from(metadata, record)
        # Match the original data layout independently of sampler overrides.
        if (kind == 0xD10 and (static0 ^ fetch[0]) & 0xFFC00003 == 0
                and (static1 ^ fetch[1]) & 0xFF == 0
                and (static2 ^ fetch[2]) & 0x03FFFFFF == 0):
            records.append((record, size))
        cursor = metadata.find(word, cursor + 1)
    return records[0] if len(records) == 1 else None


def base_level(source, offset, length, width, height, pitch, block_size):
    pitch_blocks = ((pitch + 127) // 128) * 32
    log_block_size = block_size.bit_length() - 1
    block_rows = [_row(y, pitch_blocks, log_block_size) for y in range((height + 3) // 4)]
    addresses = np.fromiter(
        (_column(x, y, log_block_size, row) for y, row in enumerate(block_rows)
         for x in range((width + 3) // 4)),
        dtype=np.intp)
    if addresses.max() + block_size > length or len(set(addresses)) != len(addresses):
        raise ValueError('Tiled base level extends beyond the FORE texture or aliases a block')
    disk = np.frombuffer(source, dtype=np.uint8, offset=offset, count=length)
    tiled = disk[addresses[:, None] + np.arange(block_size)]
    # Xenos k8in16. The BC endpoint and index bits are otherwise preserved.
    return tiled.reshape(-1, 2)[:, ::-1].tobytes()


def dds_bytes(fourcc, width, height, blocks):
    return DDS_HEADER.pack(
        b'DDS ', 124, 0x81007, height, width, len(blocks), 0, 0,
        *([0] * 11), 32, 4, int.from_bytes(fourcc, 'little'), 0, 0, 0, 0, 0,
        0x1000, 0, 0, 0, 0) + blocks


def tiled_bc_dds(source, base, mip_base, end, width, height, fmt, layout):
    """Keep guest BC blocks and mip levels in their original texel order."""
    fourcc, block_size = FORMATS[fmt]
    log_block_size = block_size.bit_length() - 1
    levels = []
    used = set()
    for level, (offset, x, y, pitch) in enumerate(layout):
        level_width, level_height = max(width >> level, 1), max(height >> level, 1)
        start = (mip_base if level else base) + offset
        data = bytearray()
        for j in range(y, y + (level_height + 3) // 4):
            row = _row(j, pitch, log_block_size)
            for i in range(x, x + (level_width + 3) // 4):
                address = start + _column(i, j, log_block_size, row)
                if address in used or not base <= address <= min(end, len(source)) - block_size:
                    raise ValueError('Tiled mip block aliases or exceeds its original allocation')
                used.add(address)
                block = source[address:address + block_size]
                for k in range(0, block_size, 2):
                    data.extend(block[k:k + 2][::-1])
        levels.append(bytes(data))
    header = bytearray(dds_bytes(fourcc, width, height, levels[0])[:DDS_HEADER.size])
    if len(levels) > 1:
        struct.pack_into('<I', header, 8, 0xa1007)
        struct.pack_into('<I', header, 28, len(levels))
        struct.pack_into('<I', header, 108, 0x401008)
    return bytes(header) + b''.join(levels), [digest(bits) for bits in levels]


def export_square_bc_chain(source, metadata, base, fetch):
    """Convert a local tiled square BC texture with an original packed mip tail."""
    first, second, size, sampler, levels, sixth = fetch
    width, height = (size & 8191) + 1, ((size >> 13) & 8191) + 1
    fmt = second & 63
    min_level, max_level = (levels >> 2) & 15, (levels >> 6) & 15
    if (width != height or width < 32 or width & (width - 1) or fmt not in FORMATS
            or ((first >> 22) & 511) * 32 != width or first >> 31 != 1
            or first & 0xffff != 2 or second & 4095 != fmt | 64
            or sampler != 0xA80D10 or sixth & 4095 != 0xA00
            or min_level != 0 or max_level != width.bit_length() - 1
            or locate_texture(metadata, base, fetch) is None):
        raise ValueError(f'Unsupported packed BC texture contract at {base:#x}')
    block_size = FORMATS[fmt][1]
    base_pitch = max(32, width // 4)
    base_bytes = base_pitch**2 * block_size
    mip_base = base + base_bytes
    if (sixth & ~4095) - (second & ~4095) != base_bytes:
        raise ValueError(f'Original mip page differs from the FORE allocation at {base:#x}')
    layout, tail_offset = [(0, 0, 0, base_pitch)], 0
    for level in range(1, max_level - 4):
        pitch = max(32, width >> (level + 2))
        layout.append((tail_offset, 0, 0, pitch))
        tail_offset += pitch**2 * block_size
    layout.extend((tail_offset, x, y, 32) for x, y in ((4, 0), (2, 0), (1, 0), (0, 2), (0, 1)))
    end = mip_base + tail_offset + 32**2 * block_size
    if (len(layout) != max_level + 1 or end > len(source)
            or (end != len(source) and struct.pack('>I', end) not in metadata)):
        raise ValueError(f'Packed mip tail does not end at a FORE allocation boundary at {base:#x}')
    return tiled_bc_dds(source, base, mip_base, end, width, height, fmt, layout)


def export(title_root, evidence, output, loader, capture_index, *, paired_parity=None):
    title_root = title_root.resolve(strict=True)
    output = output.resolve()
    if output.is_relative_to(title_root) or output.exists():
        raise ValueError('Use a fresh output directory outside the original game')
    pack = title_root / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    metadata_pack = pack.with_suffix('.zif')
    metadata = decode_file(metadata_pack, 'xbox')
    if not metadata.startswith(b'FORE'):
        raise ValueError('Expected an original Xbox FORE manifest')
    source = decode_file(pack, 'xbox')
    receipt, draws = retired_draws(evidence, loader, capture_index, paired_parity)
    base, anchors, anchor_draws = locate_pack(source, (draw for _, _, draw in draws))
    textures = {}
    exported = {}
    bindings = []
    coverage = Counter()
    for strip, _, draw in draws:
        state = texture_state(draw.payload)
        if state is None:
            coverage['missing_texture_state_draws'] += 1
            continue
        for slot, fetch in state[0].items():
            first, second, size, _, _, sixth = fetch
            address = (second >> 12) << 12
            offset = address - base
            fmt = second & 63
            width, height = (size & 8191) + 1, ((size >> 13) & 8191) + 1
            pitch = ((first >> 22) & 511) * 32
            row = {'draw_ordinal': draw.ordinal, 'strip': strip, 'slot': slot, 'fetch': fetch}
            bindings.append(row)
            if not 0 <= offset < len(source):
                status = 'outside_pack'
            elif (fmt not in FORMATS or (sixth >> 9) & 3 != 1 or second & (1 << 10)
                  or (second >> 6) & 3 != 1 or first >> 31 != 1 or first & 3 != 2
                  or min(width, height) <= 16 or pitch < width):
                status = 'unsupported_base_layout'
            else:
                key = offset, fmt, width, height, pitch
                if key not in textures:
                    location = locate_texture(metadata, offset, fetch)
                    textures[key] = None
                    if location is not None:
                        record, length = location
                        if not 0 < length <= len(source) - offset:
                            raise ValueError(f'Invalid texture length in FORE record {record:#x}')
                        fourcc, block_size = FORMATS[fmt]
                        blocks = base_level(source, offset, length, width, height, pitch, block_size)
                        name = f'fore_{offset:08x}_{fmt}_{width}x{height}.dds'
                        payload = dds_bytes(fourcc, width, height, blocks)
                        exported[name] = payload
                        textures[key] = {
                            'file': name, 'address': address, 'pack_offset': offset,
                            'fore_record_offset': record, 'fore_record_texture_bytes': length,
                            'width': width, 'height': height, 'pitch': pitch, 'format': fourcc.decode(),
                            'base_block_bytes': len(blocks), 'base_block_sha256': digest(blocks),
                            'dds_sha256': digest(payload),
                        }
                texture = textures[key]
                if texture is None:
                    status = 'no_matching_fore_record'
                else:
                    row['texture'] = texture['file']
                    status = 'verified_base'
            row['status'] = status
            coverage[status] += 1
    if not exported:
        raise ValueError('No matching base texture could be verified')
    output.mkdir(parents=True)
    for name, data in exported.items():
        (output / name).write_bytes(data)
    receipt.update({
        'scope': 'Local original texture base levels and retired draw bindings',
        'pack_sha256': digest(pack.read_bytes()), 'metadata_sha256': digest(metadata_pack.read_bytes()),
        'pack_guest_base': base, 'unique_vertex_anchors': anchors, 'anchor_draws': anchor_draws,
        'coverage': coverage, 'textures': [row for row in textures.values() if row is not None],
        'bindings': bindings,
    })
    (output / 'texture-manifest.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')
    return receipt


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('title_root', type=Path)
    parser.add_argument('evidence', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--capture-index', type=int, choices=(0, 1), default=0)
    parser.add_argument('--paired-parity', type=Path,
                        help='Use an HPD1 evidence file and its same-frame original pixel report')
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    verifier = root / 'out/performance-reset-20261121/android-board-segment2-tile-inputs-v2/verify-tile-coverage.py'
    loader = None if args.paired_parity else runpy.run_path(str(verifier))
    result = export(args.title_root, args.evidence, args.output, loader, args.capture_index,
                    paired_parity=args.paired_parity)
    print(json.dumps({k: v for k, v in result.items() if k not in ('textures', 'bindings')}, indent=2))
