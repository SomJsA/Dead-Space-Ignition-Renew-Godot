"""Import Hardware Crack particle textures from an original D3D12 draw capture."""

from argparse import ArgumentParser
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_textures import export_square_bc_chain
from fore_asset_probe import decode_file


HEADER = struct.Struct('<27I')
FETCH = struct.Struct('<6I')
CONSTANT_BYTES = 512 * 4 * 4
VIEWPORT_BYTES = 6 * 4
PARTICLE_SHADER = 0xE4188C6722825320
STRIDES = {0xA689ADD28038533F: 12, 0x248D1887BEC5DC20: 20}
BLENDS = {0x07060706: 'mix', 0x01060106: 'add'}


def read_capture(capture, allow_truncated_tail):
    raw = memoryview(capture.read_bytes())
    cursor = 0
    frames = set()
    bindings = {}
    observed = Counter()
    previous = (0, 0)
    while cursor < len(raw):
        if len(raw) - cursor < HEADER.size:
            break
        (magic, frame, submission, vs_low, vs_high, ps_low, ps_high, primitive, count, mask,
         _, vertex_bytes, endian, slot, _, index_size, index_bytes, _, first, tl, br, _,
         blend, depth, color, _, _) = HEADER.unpack_from(raw, cursor)
        vertex_shader = vs_high << 32 | vs_low
        pixel_shader = ps_high << 32 | ps_low
        stride = STRIDES.get(vertex_shader)
        if (magic != 0x31545048 or pixel_shader != PARTICLE_SHADER or stride is None
                or (frame, submission) < previous or primitive != 13 or count == 0 or count % 4
                or mask != 1 or (endian, slot, first) != (2, 95, 0)
                or index_size or index_bytes or not count // 4 * stride <= vertex_bytes <= 1024 * 1024
                or (tl, br) not in ((0, 0x01700500), (0x01700000, 0x02D00500))
                or blend not in BLENDS or depth != 0x708763 or color != 15):
            raise ValueError(f'Unsupported particle draw at byte {cursor}')
        next_record = cursor + HEADER.size + FETCH.size + VIEWPORT_BYTES + CONSTANT_BYTES + vertex_bytes
        if next_record > len(raw):
            break
        fetch = FETCH.unpack_from(raw, cursor + HEADER.size)
        constants_at = cursor + HEADER.size + FETCH.size + VIEWPORT_BYTES
        constants = np.frombuffer(raw, '<f4', CONSTANT_BYTES // 4, constants_at).reshape(512, 4)
        if (not np.isfinite(constants[8:19]).all() or constants[254, 2] != 0.25
                or not np.array_equal(constants[256], np.ones(4))):
            raise ValueError(f'Unexpected particle shader inputs at frame {frame}')
        positions = np.ndarray((count // 4, 3), '>f2', raw, constants_at + CONSTANT_BYTES, (stride, 2))
        if not np.isfinite(positions).all():
            raise ValueError(f'Non-finite particle positions at frame {frame}')
        address = fetch[1] & ~0xfff
        if bindings.setdefault(address, fetch) != fetch:
            raise ValueError(f'Texture state changed at guest address {address:08X}')
        observed[address, vertex_shader, blend] += 1
        frames.add(frame)
        previous = frame, submission
        cursor = next_record
    trailing = len(raw) - cursor
    if not frames or (trailing and not allow_truncated_tail):
        raise ValueError('Expected a valid capture with complete particle draw records')
    return sorted(frames), bindings, observed, trailing


def export(title, capture, dumps, output, allow_truncated_tail=False):
    title = title.resolve(strict=True)
    output = output.resolve()
    if output.is_relative_to(title) or output.exists():
        raise ValueError('Choose a fresh output directory outside the original title')
    frames, bindings, observed, trailing = read_capture(capture, allow_truncated_tail)
    pack_path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    metadata_path = pack_path.with_suffix('.zif')
    pack = decode_file(pack_path, 'xbox')
    metadata = decode_file(metadata_path, 'xbox')
    textures = []
    assets = {}
    for address, fetch in sorted(bindings.items()):
        candidates = list(dumps.glob(f'xenos_{address:08X}_*.bin'))
        if len(candidates) != 1:
            raise ValueError(f'Expected one native texture dump for {address:08X}')
        data = candidates[0].read_bytes()
        width, height = (fetch[2] & 8191) + 1, ((fetch[2] >> 13) & 8191) + 1
        if fetch[1] & 63 != 20 or len(data) != width * height:
            raise ValueError(f'Native BC3 base level is incomplete at {address:08X}')
        offset = pack.find(data)
        if offset < 0 or pack.find(data, offset + 1) >= 0 or offset % 4096:
            raise ValueError(f'Native texture does not uniquely match the local FORE pack at {address:08X}')
        dds, hashes = export_square_bc_chain(pack, metadata, offset, fetch)
        name = f'particle-{offset:08x}.dds'
        assets[name] = dds
        draws = [
            {'vertex_shader': f'{vertex_shader:016X}', 'stride': STRIDES[vertex_shader],
             'blend': BLENDS[blend], 'draws': count}
            for (binding, vertex_shader, blend), count in sorted(observed.items())
            if binding == address
        ]
        textures.append({
            'file': name, 'fore_offset': offset, 'size': [width, height],
            'mips': len(hashes) - 1, 'guest_texture_sha256': sha256(data).hexdigest(),
            'dds_sha256': sha256(dds).hexdigest(), 'draws': draws,
        })
    manifest = {
        'schema': 1, 'pixel_shader': f'{PARTICLE_SHADER:016X}',
        'capture_sha256': sha256(capture.read_bytes()).hexdigest(),
        'pack_sha256': sha256(pack_path.read_bytes()).hexdigest(),
        'metadata_sha256': sha256(metadata_path.read_bytes()).hexdigest(),
        'draws': sum(observed.values()), 'frames': frames, 'trailing_capture_bytes': trailing,
        'textures': textures,
    }
    output.mkdir(parents=True, exist_ok=False)
    for name, data in assets.items():
        (output / name).write_bytes(data)
    (output / 'particle-textures.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ('title', 'capture', 'dumps', 'output'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--allow-truncated-tail', action='store_true',
                        help='Use complete records from a capture interrupted during its final write')
    args = parser.parse_args()
    result = export(args.title, args.capture, args.dumps, args.output, args.allow_truncated_tail)
    print(json.dumps({key: result[key] for key in ('draws', 'trailing_capture_bytes')}
                     | {'frames': len(result['frames']), 'textures': len(result['textures'])}))
