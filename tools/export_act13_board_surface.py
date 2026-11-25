"""Export the original Act 13 board plate and the cabinet around it."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_board_reflectance import verified_reflection
from export_act13_host_geometry import (
    DRAW_FOOTER_BYTES, decode_asset_mesh, digest, glb_bytes, paired_projection, split_geometry,
    texture_state, vertex_constants_offset,
)
from export_act13_host_textures import export_square_bc_chain, locate_pack
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


# Original grid, console body, illuminated panel, trim and PCB.
SURFACES = (
    (242, 16, (0x11A0185FF74C1180, 0xAA65074C06A256E8)),
    (243, 24, (0xA12796ADB963C98C, 0x2AE7B305F01C645F)),
    (245, 20, (0x381F201BA0D29976, 0x39267421582AE522)),
    (246, 28, (0x5A0221CF9CEC23AF, 0x7A2260DD3B876C94)),
    (247, 24, (0xA12796ADB963C98C, 0x2AE7B305F01C645F)),
    (248, 28, (0x5A0221CF9CEC23AF, 0x7A2260DD3B876C94)),
    (251, 24, (0xA12796ADB963C98C, 0x1AE9F37F50FD9333)),
)
GRID_REGISTERS = (4, 5, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 255)
TRIM_REGISTERS = (4, 5, 9, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 205, 255)
PANEL_REGISTERS = (0, 4, 5, 10, 20, 22, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89,
                   184, 185, 204, 205, 206, 255)
CONSOLE_REGISTERS = (4, 5, 9, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 205, 254, 255)
PLATE_REGISTERS = (0, 4, 5, 9, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 255)
CELL_SHADERS = (0x5A0221CF9CEC23AF, 0x4B4FB2519FB3D058)
CELL_REGISTERS = (4, 5, 9, 10, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 205, 254, 255)


def decode_xenos_basis(vertices, stride, offset):
    words = np.ndarray((len(vertices) // stride,), dtype='>u4', buffer=vertices, offset=offset,
                       strides=(stride,))
    signed = ((words[:, None] >> [0, 10, 20]) & 1023).astype(np.int32)
    signed = (signed ^ 512) - 512
    lengths = np.linalg.norm(signed, axis=1)
    require((lengths > 0).all(), 'Original board contains a zero-length normal or tangent')
    vector = (signed / lengths[:, None]).astype('<f4')
    if offset == 12:
        return vector
    sign = np.where(words >> 30 & 2, -1.0, 1.0)
    return np.column_stack([vector, sign]).astype('<f4')


def point_lights(registers):
    return {
        'point_positions': [registers[key][:3].tolist() for key in (72, 73)],
        'point_scales': [registers[key][:3].tolist() for key in (88, 89)],
        'point_colors': [(registers[color][:3] * registers[light][3]).tolist()
                         for color, light in [(80, 88), (81, 89)]],
    }


def export(title, paired, parity, bundle, cell_reflection=None):
    draw_capture, raw = read_capture(paired)
    verify_parity(draw_capture, json.loads(parity.read_text(encoding='utf-8-sig')))
    geometry = json.loads((bundle / 'geometry-manifest.json').read_text(encoding='utf-8'))
    texture = json.loads((bundle / 'texture-manifest.json').read_text(encoding='utf-8'))
    require(digest(raw) == geometry['capture_sha256'] == texture['capture_sha256'],
            'Board plate and textures must come from the same native scene')
    pack = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    require(digest(pack.read_bytes()) == geometry['pack_sha256'], 'Board pack differs from the original mesh capture')
    source = decode_file(pack, 'xbox')
    metadata = decode_file(pack.with_suffix('.zif'), 'xbox')
    pack_base, *_ = locate_pack(source, (draw for band in draw_capture.strips for draw in band))
    by_band = [{row.ordinal: row for row in band} for band in draw_capture.strips]
    textures = {row['file'].split('_')[1]: row for row in texture['textures']}
    draws = []
    meshes = {}
    texture_payloads = {}
    mip_bindings = {}
    surfaces = list(SURFACES)
    if cell_reflection is not None:
        cell_cube, cell_cube_receipt = verified_reflection(*cell_reflection, 'shell')
        cells = [(draw.ordinal, 28, CELL_SHADERS) for draw in draw_capture.strips[0] if draw.shaders == CELL_SHADERS]
        require(0 < len(cells) <= 128, 'Expected a bounded set of original cell surfaces')
        surfaces.extend(cells)
    for ordinal, stride, shaders in surfaces:
        is_cell = shaders == CELL_SHADERS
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
        pcb_material = ordinal == 251 or is_cell
        slots = (0, 2, 1) if pcb_material else {16: (), 20: (0,)}.get(stride, (0, 2))
        bindings = []
        for slot in slots:
            fetch = fetches[0][slot]
            offset = (fetch[1] & ~4095) - pack_base
            resource = textures[f'{offset:08x}']
            filename = resource['file']
            require(digest((bundle / filename).read_bytes()) == resource['dds_sha256'],
                    f'Backing texture {filename} differs from the source receipt')
            if pcb_material:
                if fetch not in mip_bindings:
                    payload, mip_hashes = export_square_bc_chain(source, metadata, offset, fetch)
                    require(mip_hashes[0] == resource['base_block_sha256'],
                            f'Draw {ordinal} changed original base pixels in slot {slot}')
                    filename = f'fore_{offset:08x}_board_mips.dds'
                    texture_payloads[filename] = payload
                    mip_bindings[fetch] = {'file': filename, 'sha256': digest(payload), 'mip_sha256': mip_hashes}
                bindings.append(mip_bindings[fetch])
            else:
                bindings.append({'file': filename, 'sha256': resource['dds_sha256']})
        start = vertex_constants_offset(upper.payload)
        vertex_register_count = {16: 8, 20: 9}.get(stride, 12)
        uv = None
        if slots:
            uv = np.ndarray((len(xyz), 2), dtype='>f2', buffer=vertices,
                            offset=stride - 4, strides=(stride, 2)).astype('<f4')
            uv[:, 1] = struct.unpack_from('<f', upper.payload, start + (vertex_register_count - 1) * 16)[0] - uv[:, 1]
            require(np.isfinite(uv).all(), f'Invalid UVs in draw {ordinal}')
        keys = CELL_REGISTERS if is_cell else {
            242: GRID_REGISTERS, 243: TRIM_REGISTERS, 245: PANEL_REGISTERS,
            247: TRIM_REGISTERS, 251: PLATE_REGISTERS,
        }.get(ordinal, CONSOLE_REGISTERS)
        if pcb_material:
            lower_start = vertex_constants_offset(lower.payload)
            state_size = vertex_register_count * 16 + 32 + len(keys) * 16
            require(upper.payload[start + 64:start + state_size]
                    == lower.payload[lower_start + 64:lower_start + state_size],
                    f'Material, UV or world transform differs across strips for draw {ordinal}')
        values = np.frombuffer(upper.payload, dtype='<f4', count=4 * len(keys),
                               offset=start + vertex_register_count * 16 + 32).reshape(-1, 4)
        registers = dict(zip(keys, values))
        name = ('cell_' + digest(vertices.tobytes() + elements.tobytes() + uv.tobytes())[:24]
                if is_cell else f'backing_{ordinal}')
        mesh = {'mesh': name, 'bounds_xyz': [xyz.min(0).tolist(), xyz.max(0).tolist()]}
        if stride == 20 or pcb_material:
            mesh['normals'] = decode_xenos_basis(vertices, stride, 12)
        if pcb_material:
            mesh['tangents'] = decode_xenos_basis(vertices, stride, 16)
        if stride == 28:
            argb = np.ndarray((len(xyz), 4), dtype='u1', buffer=vertices, offset=20, strides=(stride, 1))
            mesh['colors'] = (argb[:, [1, 2, 3, 0]].astype(np.float32) / 255).astype('<f4')
        meshes.setdefault(name, (mesh, xyz, indices, uv))
        entry = {
            'mesh': name, 'clip': upper_clip, 'bounds': bounds,
            'textures': bindings, 'tint': registers[204][:3].tolist() if stride in (16, 20) else [1.0, 1.0, 1.0],
            'base_gain': float(registers[0][1]) if 0 in registers else 0.0,
            'world': np.frombuffer(upper.payload, dtype='<f4', count=16, offset=start + 64).reshape(4, 4).tolist(),
            'directional': [registers[key][:3].tolist() for key in (56, 57, 58)],
            'directional_colors': [registers[key][:3].tolist() for key in (64, 65, 66)],
        }
        if stride == 20:
            # The captured panel shaders have fog disabled and use slot 0 alpha
            # to interpolate both their lit surface and their emissive term.
            require(not np.any(registers[4][2:]) and registers[255][0] == 1.0,
                    'Original panel has a different fog or mask contract')
            entry['panel'] = {
                'ambient': registers[20][:3].tolist(),
                'lit_tint': registers[184][:3].tolist(),
                'emissive_dark': registers[206][:3].tolist(),
                'emissive_bright': [float(registers[184][3]), *registers[185][:2].tolist()],
                'light_scale': float(registers[22][0]),
                **point_lights(registers),
            }
        elif pcb_material:
            require(not np.any(registers[4][2:]), f'Draw {ordinal} has active fog')
            if is_cell:
                require(np.array_equal(registers[254][:3], [-1, 1, 0]) and registers[255][0] == 2
                        and registers[204][3] == 1 and (argb[:, 0] == 255).all()
                        and list(fetches[0][15]) == cell_cube_receipt['reflection_fetch'],
                        f'Original cell {ordinal} has a different material or reflection contract')
                entry['cell'] = True
            else:
                require(np.array_equal(registers[255][:3], [0, 1, -1]),
                        'Original PCB has a different normal-map contract')
                depth = struct.unpack_from('<I', upper.payload, len(upper.payload) - DRAW_FOOTER_BYTES + 16)[0]
                require(not (depth & 4),
                        'The original translucent PCB unexpectedly writes depth')
                entry['source_alpha'] = True
            entry['pcb'] = {
                'ambient': [0.0, 0.0, 0.0] if is_cell else registers[20][:3].tolist(),
                'eye': registers[9][:3].tolist(),
                'specular_exponent': float(registers[205 if is_cell else 204][3]),
                **point_lights(registers),
            }
            entry['normal_basis'] = np.frombuffer(upper.payload, '<f4', 12, start + 128).reshape(3, 4)[:, :3].tolist()
        draws.append(entry)
    model = glb_bytes(meshes.values())
    for filename, payload in texture_payloads.items():
        (bundle / filename).write_bytes(payload)
    (bundle / 'board-backing.glb').write_bytes(model)
    manifest = {'schema': 2, 'board_capture_sha256': digest(raw), 'model_sha256': digest(model), 'draws': draws}
    if cell_reflection is not None:
        manifest['schema'] = 3
        cell_cube_receipt['board_capture_sha256'] = manifest['board_capture_sha256']
        manifest['cell_reflection_fetch'] = cell_cube_receipt['reflection_fetch']
        (bundle / 'board-cell-reflection.rgba').write_bytes(cell_cube)
        (bundle / 'board-cell-reflection.json').write_text(json.dumps(cell_cube_receipt, indent=2) + '\n', encoding='utf-8')
    (bundle / 'board-backing.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'board_backing_draws': len(draws), 'triangles': sum(len(row[2]) // 3 for row in meshes.values())}))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for key in ('title', 'paired', 'parity', 'bundle'):
        parser.add_argument(key, type=Path)
    parser.add_argument('--cell-reflection', nargs=2, type=Path,
                        help='Also convert cell surface draws with two matching original Vulkan reflection captures')
    args = parser.parse_args()
    export(args.title, args.paired, args.parity, args.bundle, args.cell_reflection)
