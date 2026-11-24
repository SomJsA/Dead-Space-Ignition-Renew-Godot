"""Import the two original Act 13 receiver optics and their complete BC1 mip chains."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_geometry import (
    decode_asset_mesh, digest, glb_bytes, paired_clip_matrix, split_geometry, texture_state,
    vertex_constants_offset,
)
from export_act13_host_textures import dds_bytes, locate_pack, locate_texture
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import load_capture, require
from xenos_block_export import _column, _row

SHADERS = (0x643C797969A0918E, 0xFE1E14FF2D84C42B)
# Original 256 x 128 BC1 fetch with its packed tail beginning at level 3.
# Each entry is (byte offset from mip base, X and Y offsets in blocks, pitch in blocks).
MIPS = ((0, 0, 0, 64), (0, 0, 0, 32), (8192, 0, 0, 32),
        (16384, 0, 4, 32), (16384, 0, 2, 32), (16384, 0, 1, 32),
        (16384, 4, 0, 32), (16384, 2, 0, 32), (16384, 1, 0, 32))


def original_dds(pack, metadata, pack_base, fetch):
    first, base_word, size, sampler, level_range, mip_word = fetch
    require(first == 0x82000002 and base_word & 0xfff == 0x52 and size == 0x000fe0ff
            and sampler == 0x00a80d10 and level_range == 0x203 and mip_word & 0xfff == 0xa00,
            'Receiver texture no longer matches the verified tiled, repeat, trilinear sampler')
    base = (base_word & 0xfffff000) - pack_base
    mips = (mip_word & 0xfffff000) - pack_base
    record = locate_texture(metadata, base, fetch)
    require(record is not None and mips == base + 16384 and 0 <= base < mips + 24576 <= len(pack),
            'Receiver mip chain cannot be located in the original FORE pack')
    require(struct.pack('>I', mips + 24576) in metadata,
            'Receiver mip allocation does not end at the next FORE allocation')
    levels = []
    used = set()
    for level, (offset, x, y, pitch) in enumerate(MIPS):
        width, height = max(256 >> level, 1), max(128 >> level, 1)
        start = (mips if level else base) + offset
        data = bytearray()
        for j in range(y, y + (height + 3) // 4):
            row = _row(j, pitch, 3)
            for i in range(x, x + (width + 3) // 4):
                address = start + _column(i, j, 3, row)
                require(address not in used and base <= address <= mips + 24576 - 8,
                        'Tiled receiver block aliases or exceeds the source allocation')
                used.add(address)
                block = pack[address:address + 8]
                for k in range(0, 8, 2):
                    data.extend(block[k:k + 2][::-1])
        levels.append(bytes(data))
    header = bytearray(dds_bytes(b'DXT1', 256, 128, levels[0])[:128])
    struct.pack_into('<I', header, 8, 0xa1007)  # DDSD_MIPMAPCOUNT and existing layout flags.
    struct.pack_into('<I', header, 28, len(levels))
    struct.pack_into('<I', header, 108, 0x401008)  # DDSCAPS_TEXTURE | COMPLEX | MIPMAP.
    return bytes(header) + b''.join(levels), base, mips, [digest(level) for level in levels]


def unlit_uv(draw, vertices):
    offset = vertex_constants_offset(draw.payload)
    require(offset is not None, 'Receiver shader constants are absent')
    vertex = struct.unpack_from('<12f', draw.payload, offset + 128)
    pixel = struct.unpack_from('<24f', draw.payload, offset + 208)
    require(vertex == (1, 0, 0, 1, 0, 1, 1, 1, 1, 0, 0, 0)
            and pixel[1] == 1 and pixel[6:8] == (0, 0) and pixel[19] == 1,
            'Receiver shader no longer reduces to a white-modulated base texture')
    count = len(vertices) // 24
    color = np.ndarray((count, 4), dtype='u1', buffer=vertices, offset=16, strides=(24, 1))
    require(np.all(color == 255), 'Receiver vertex color does not match the source shader reduction')
    uv = np.ndarray((count, 2), dtype='>f2', buffer=vertices, offset=20, strides=(24, 2)).astype('<f4')
    uv[:, 1] = -uv[:, 1]
    require(np.isfinite(uv).all(), 'Invalid receiver texture coordinates')
    return uv


def poses(report, color, mesh, indices, fetch):
    slots = []
    frames = []
    for state in ('unlit', 'lit'):
        witness = report[f'{color}-{state}']
        matches = [row for row in witness['entries']
                   if row['shaders'] == [f'{key:016X}' for key in SHADERS]
                   and row['frame'] == witness['witness_frame']]
        require(len(matches) == 1, f'A unique original {color} {state} receiver draw is required')
        row = matches[0]
        source_fetch = [int(word, 16) for word in row['textures']['0']]
        # Resource addresses vary by process. Layout and sampler bits do not.
        for word in (1, 5):
            source_fetch[word] &= 0xfff
        layout = [fetch[0], fetch[1] & 0xfff, *fetch[2:5], fetch[5] & 0xfff]
        require(row['vertex_asset_sha256'] == digest(mesh) and row['index_asset_sha256'] == digest(indices)
                and row['blend'] == '00010001' and source_fetch == layout,
                'Receiver state and reference mesh or sampler differ')
        slots.append(struct.unpack_from('<f', bytes.fromhex(row['remaining']), 6 * 4)[0])
        frames.append(witness['witness_frame'])
    require(slots[0] == 1.0 and abs(slots[1] + 0.96) < 0.000001,
            'Original receiver activation no longer changes the verified c9.z offset')
    return slots[0] - slots[1], frames


def export(title, capture_path, geometry_path, states, output):
    title, output = title.resolve(strict=True), output.resolve()
    require(not output.exists() and not output.is_relative_to(title),
            'Use a fresh output directory outside the original game')
    geometry = json.loads(geometry_path.read_text(encoding='utf-8-sig'))
    data = capture_path.read_bytes()
    capture_digest = digest(data)
    capture = load_capture(data)
    require(geometry['capture_sha256'] == capture_digest and geometry['frame'] == capture.frame
            and geometry['pid'] == capture.pid, 'Receiver and board must use the same camera frame')
    original = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    companion = original.with_suffix('.zif')
    require(geometry['pack_sha256'] == digest(original.read_bytes())
            and geometry['metadata_sha256'] == digest(companion.read_bytes()), 'Receiver and board use different original data')
    pack = decode_file(original, 'xbox')
    metadata = decode_file(companion, 'xbox')
    pack_base, _, _ = locate_pack(pack, (row for strip in capture.strips for row in strip))
    report = json.loads(states.read_text(encoding='utf-8-sig'))
    meshes, records, textures = [], [], {}
    for band, (color, index, tile) in enumerate((('green', 33, 4), ('red', 71, 5))):
        draws = [row for row in capture.strips[band]
                 if row.shaders == SHADERS and row.projected and row.projected[2] and row.projected[3]]
        require(len(draws) == 1, f'Expected one visible {color} optic in the paired source draw')
        draw = draws[0]
        layout = split_geometry(draw.payload, 24)
        require(layout is not None, 'Original receiver geometry is absent')
        address, vertices, index_bytes = layout
        require(pack[address - pack_base:address - pack_base + len(vertices)] == vertices,
                'Receiver vertices do not match the original pack at the captured address')
        points, indices = decode_asset_mesh(vertices, index_bytes, 24)
        matrix = paired_clip_matrix(draw, points, indices, 352 if band else 0)
        require(matrix is not None, 'Receiver optic does not project to its original draw bounds')
        fetch = texture_state(draw.payload)[0][0]
        active_v_shift, witness_frames = poses(report, color, vertices, index_bytes, fetch)
        texture, texture_offset, mip_offset, level_hashes = original_dds(pack, metadata, pack_base, fetch)
        name = f'receiver_{color}'
        texture_file = name + '.dds'
        textures[texture_file] = texture
        records.append({
            'mesh': name, 'cell': index, 'type': tile, 'band': band, 'ordinal': draw.ordinal,
            'clip_columns': matrix[0], 'active_v_shift': active_v_shift, 'witness_frames': witness_frames,
            'texture': texture_file, 'texture_sha256': digest(texture), 'level_sha256': level_hashes,
            'texture_pack_offset': texture_offset, 'mip_pack_offset': mip_offset,
        })
        meshes.append(({'mesh': name, 'bounds_xyz': [points.min(axis=0).tolist(), points.max(axis=0).tolist()]},
                       points, indices, unlit_uv(draw, vertices)))
    model = glb_bytes(meshes)
    output.mkdir(parents=True)
    for name, data in textures.items():
        (output / name).write_bytes(data)
    (output / 'receiver-optics.glb').write_bytes(model)
    (output / 'receiver-optics.json').write_text(json.dumps({
        'capture_sha256': capture_digest, 'frame': capture.frame,
        'model_sha256': digest(model), 'receivers': records,
    }, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    cli = ArgumentParser(description=__doc__)
    for name in ('title', 'capture_path', 'geometry_path', 'states', 'output'):
        cli.add_argument(name, type=Path)
    export(**vars(cli.parse_args()))
