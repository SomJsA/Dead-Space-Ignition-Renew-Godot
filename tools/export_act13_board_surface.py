"""Export the original Act 13 board plate and the cabinet around it."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_geometry import (
    decode_asset_mesh, digest, glb_bytes, paired_projection, split_geometry,
    texture_state, vertex_constants_offset,
)
from export_act13_host_textures import locate_pack
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


# Original grid, console shell, lip and PCB. Keep the native draw order.
SURFACES = (
    (242, 16, (0x11A0185FF74C1180, 0xAA65074C06A256E8)),
    (246, 28, (0x5A0221CF9CEC23AF, 0x7A2260DD3B876C94)),
    (248, 28, (0x5A0221CF9CEC23AF, 0x7A2260DD3B876C94)),
    (251, 24, (0xA12796ADB963C98C, 0x1AE9F37F50FD9333)),
)
GRID_REGISTERS = (4, 5, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 255)
CONSOLE_REGISTERS = (4, 5, 9, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 205, 254, 255)
PLATE_REGISTERS = (0, 4, 5, 9, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 255)


def export(title, paired, parity, bundle):
    draw_capture, raw = read_capture(paired)
    verify_parity(draw_capture, json.loads(parity.read_text(encoding='utf-8-sig')))
    geometry = json.loads((bundle / 'geometry-manifest.json').read_text(encoding='utf-8'))
    texture = json.loads((bundle / 'texture-manifest.json').read_text(encoding='utf-8'))
    require(digest(raw) == geometry['capture_sha256'] == texture['capture_sha256'],
            'Board plate and textures must come from the same native scene')
    pack = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    require(digest(pack.read_bytes()) == geometry['pack_sha256'], 'Board pack differs from the original mesh capture')
    source = decode_file(pack, 'xbox')
    pack_base, *_ = locate_pack(source, (draw for band in draw_capture.strips for draw in band))
    by_band = [{row.ordinal: row for row in band} for band in draw_capture.strips]
    textures = {row['file'].split('_')[1]: row for row in texture['textures']}
    draws = []
    meshes = []
    for ordinal, stride, shaders in SURFACES:
        upper, lower = (band[ordinal] for band in by_band)
        require(upper.shaders == lower.shaders == shaders and upper.failure == lower.failure == 0,
                f'Original backing draw {ordinal} differs')
        streams = split_geometry(upper.payload, stride)
        require(streams and streams == split_geometry(lower.payload, stride),
                f'Original backing draw {ordinal} has different paired geometry')
        address, vertices, elements = streams
        offset = address - pack_base
        require(source[offset:offset + len(vertices)] == vertices and source.find(elements) >= 0,
                f'Original backing draw {ordinal} does not match the local pack')
        xyz, indices = decode_asset_mesh(vertices, elements, stride)
        upper_clip, bounds = paired_projection(upper, xyz, indices, 0)
        lower_clip, _ = paired_projection(lower, xyz, indices, draw_capture.lower_offset)
        require(np.max(np.abs(np.asarray(upper_clip) - lower_clip)) < 5e-5,
                f'Original backing draw {ordinal} differs in full-surface clip space')
        fetches = texture_state(upper.payload)
        require(fetches and fetches == texture_state(lower.payload), 'Paired backing uses different textures')
        textured = stride != 16
        bindings = []
        for slot in ((0, 2) if textured else ()):
            fetch = fetches[0][slot]
            resource = textures[f'{((fetch[1] >> 12) << 12) - pack_base:08x}']
            filename = resource['file']
            require(digest((bundle / filename).read_bytes()) == resource['dds_sha256'],
                    f'Backing texture {filename} differs from the source receipt')
            bindings.append({'file': filename, 'sha256': resource['dds_sha256']})
        start = vertex_constants_offset(upper.payload)
        uv = None
        if textured:
            uv = np.ndarray((len(xyz), 2), dtype='>f2', buffer=vertices,
                            offset=stride - 4, strides=(stride, 2)).astype('<f4')
            uv[:, 1] = struct.unpack_from('<f', upper.payload, start + 11 * 16)[0] - uv[:, 1]
            require(np.isfinite(uv).all(), f'Invalid UVs in draw {ordinal}')
        keys = {242: GRID_REGISTERS, 251: PLATE_REGISTERS}.get(ordinal, CONSOLE_REGISTERS)
        vertex_register_count = 12 if textured else 8
        values = np.frombuffer(upper.payload, dtype='<f4', count=4 * len(keys),
                               offset=start + vertex_register_count * 16 + 32).reshape(-1, 4)
        registers = dict(zip(keys, values))
        name = f'backing_{ordinal}'
        mesh = {'mesh': name, 'bounds_xyz': [xyz.min(0).tolist(), xyz.max(0).tolist()]}
        if stride == 28:
            argb = np.ndarray((len(xyz), 4), dtype='u1', buffer=vertices, offset=20, strides=(stride, 1))
            mesh['colors'] = (argb[:, [1, 2, 3, 0]].astype(np.float32) / 255).astype('<f4')
        meshes.append((mesh, xyz, indices, uv))
        draws.append({'mesh': name, 'clip': upper_clip, 'bounds': bounds,
                      'textures': bindings, 'tint': [1.0, 1.0, 1.0] if textured else registers[204][:3].tolist(),
                      'base_gain': float(registers[0][1]) if 0 in registers else 0.0,
                      'world': np.frombuffer(upper.payload, dtype='<f4', count=16,
                                             offset=start + 64).reshape(4, 4).tolist(),
                      'directional': [registers[key][:3].tolist() for key in (56, 57, 58)],
                      'directional_colors': [registers[key][:3].tolist() for key in (64, 65, 66)]})
    model = glb_bytes(meshes)
    (bundle / 'board-backing.glb').write_bytes(model)
    (bundle / 'board-backing.json').write_text(json.dumps({
        'schema': 1, 'board_capture_sha256': digest(raw), 'model_sha256': digest(model), 'draws': draws,
    }, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'board_backing_draws': len(draws), 'triangles': sum(len(row[2]) // 3 for row in meshes)}))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for key in ('title', 'paired', 'parity', 'bundle'):
        parser.add_argument(key, type=Path)
    args = parser.parse_args()
    export(args.title, args.paired, args.parity, args.bundle)
