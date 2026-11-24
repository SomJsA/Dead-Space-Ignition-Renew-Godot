"""Recover the five moving Act 13 mirror materials from paired original poses."""

from argparse import ArgumentParser
import json
from pathlib import Path

import numpy as np

from export_act13_board_reflectance import verified_reflection
from export_act13_board_surface import decode_xenos_basis, point_lights
from export_act13_host_geometry import (
    decode_asset_mesh, decode_base_uv, digest, glb_bytes, split_geometry, texture_state, vertex_constants_offset,
)
from export_act13_host_mirror import load_json, read_pose
from export_act13_host_textures import locate_pack, locate_texture, tiled_bc_dds
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import require


VERTEX_SHADER = 0x0098C512876ECECD
ENVIRONMENTS = {0x0FF4E3B3796BC143: 'component', 0xD72A66C5311E9A36: 'shell'}
PIXEL_LIGHTS = (56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 205, 206, 207, 255)
# Cube-array levels: six 32 KiB faces at level 0 and six 8 KiB tiles per mip group.
# Levels 4 to 8 use the original packed tail offsets in BC1 blocks.
CUBE_LAYOUT = ((0, 0, 0, 64), (0, 0, 0, 32), (0xC000, 0, 0, 32), (0x18000, 0, 0, 32),
               (0x24000, 4, 0, 32), (0x24000, 2, 0, 32), (0x24000, 1, 0, 32),
               (0x24000, 0, 2, 32), (0x24000, 0, 1, 32))
YAW_90 = np.asarray(((0, 1, 0), (-1, 0, 0), (0, 0, 1)))


def read_material(draw):
    require(draw.failure == 0 and draw.shaders[0] == VERTEX_SHADER and draw.shaders[1] in ENVIRONMENTS,
            f'Unknown original mirror material on draw {draw.ordinal}')
    fetch, _ = texture_state(draw.payload)
    require(set(fetch) == {0, 1, 15}, 'Unexpected original mirror texture bindings')
    start = vertex_constants_offset(draw.payload)
    matrices = np.frombuffer(draw.payload, dtype='<f4', count=28, offset=start + 64).reshape(7, 4)
    keys = (4, 5, 9, 10) + ((22,) if draw.shaders[1] == 0x0FF4E3B3796BC143 else ()) + PIXEL_LIGHTS
    pixel_bytes = draw.payload[start + 12 * 16 + 32:start + 12 * 16 + 32 + len(keys) * 16]
    regs = dict(zip(keys, np.frombuffer(pixel_bytes, dtype='<f4').reshape(-1, 4)))
    require(not np.any(regs[4][2:]) and regs[206][3] == 1 and regs[255][1] == 1,
            'Expected an opaque mirror with fog disabled')
    return matrices[:4, :3], matrices[4:, :3], fetch, bytes(pixel_bytes), regs


def export_authored_cube(pack, metadata, pack_base, fetch):
    first, second, dimensions, sampler, mips, last = fetch
    require((first, second & 0xfff, dimensions, sampler, mips, last & 0xfff)
            == (0x82024802, 0x052, 0x141FE0FF, 0xA80D10, 0x203, 0xE00),
            'The mirror environment must use the captured 256x256 tiled BC1 cube')
    base, mip_base = ((address & ~0xfff) - pack_base for address in (second, last))
    end = mip_base + 0x30000
    record = locate_texture(metadata, base, fetch)
    require(record and base >= 0 and mip_base == base + 0x30000 and end <= len(pack),
            'Mirror cube allocation does not match the local FORE record')
    files, faces = {}, []
    for face in range(6):
        name = f'mirror-detail-{face}.dds'
        files[name], hashes = tiled_bc_dds(pack, base + face * 0x8000, mip_base + face * 0x2000,
                                          end, 256, 256, 18, CUBE_LAYOUT)
        faces.append({'file': name, 'sha256': digest(files[name]), 'original_mip_sha256': hashes})
    return files, {'faces': faces, 'original_fetch': list(fetch), 'pack_offset': base,
                   'mip_pack_offset': mip_base, 'fore_record': record[0]}


def export(title, evidence, mirror, empty_composition, placed_composition):
    baseline = load_json(mirror / 'mirror-manifest.json')
    require(baseline.get('schema') == 1 and digest((mirror / 'mirror.glb').read_bytes()) == baseline['mesh_sha256'],
            'Export the verified original mirror model before its material')
    parts = {row['mesh']: row for row in baseline['parts']}
    poses = load_json(evidence / 'mirror-capture-verification.json')['poses'][1:3]
    motion = load_json(evidence / 'mirror-motion-verification.json')
    require([p['original_angle'] for p in poses] == [45, 135]
            and [p['frame'] for p in poses] == motion['reference_frames'] == baseline['calibration']['frames'][1:3]
            and all(p['pid'] == motion['reference_pid'] for p in poses)
            and [p['capture_sha256'] for p in poses] == motion['pose_capture_sha256'],
            'The baseline, paired inputs and motion proof describe different mirror poses')
    placed, rotated = [read_pose(evidence, pose) for pose in poses]
    pack_path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    pack = decode_file(pack_path, 'xbox')
    metadata = decode_file(pack_path.with_suffix('.zif'), 'xbox')
    pack_base, _, _ = locate_pack(pack, (draw for strip in placed.strips for draw in strip))
    library, rows, profiles, reflections, files = [], {}, {}, {}, {}
    profile_constants = {}
    detail_fetch = None
    for row in (r for r in motion['draw_bindings'] if r['strip'] == 0):
        name = f"fore_{row['fore_vertex_offset']:08x}"
        lower, = (r for r in motion['draw_bindings']
                  if r['strip'] == 1 and r['fore_vertex_offset'] == row['fore_vertex_offset'])
        draws = [[cap.strips[band][bounds[f'source_{angle}_ordinal'] - 2]
                  for band, bounds in enumerate((row, lower))]
                 for cap, angle in ((placed, 45), (rotated, 135))]
        all_draws = draws[0] + draws[1]
        first = all_draws[0]
        original = split_geometry(first.payload, 24)
        require(original is not None and name in parts and name not in rows, f'Missing mirror mesh {name}')
        _, vertices, elements = original
        start = row['fore_vertex_offset']
        index = row['fore_index_offset']
        require(vertices == pack[start:start + len(vertices)] and elements == pack[index:index + len(elements)]
                and digest(vertices) == row['vertex_sha256'] and digest(elements) == row['index_sha256']
                and all(split_geometry(draw.payload, 24) == original and draw.shaders == first.shaders
                        for draw in all_draws), f'Mirror {name} changes original geometry or shader')
        (world, normal, fetch, constants, regs), *other = [read_material(draw) for draw in all_draws]
        require(all(d[2] == fetch and d[3] == constants for d in other)
                and np.array_equal(normal, other[0][1]) and np.array_equal(other[1][1], other[2][1])
                and np.allclose(normal @ YAW_90, other[1][1], atol=1e-5)
                and np.allclose(world, np.asarray(parts[name]['world_at_reference'])[:, :3], atol=1e-4),
                f'Mirror {name} does not preserve its authored material and normal basis')
        if detail_fetch is None:
            detail_fetch = fetch[1]
        require(fetch[1] == detail_fetch, 'The five mirror parts use a different authored cube')
        environment = ENVIRONMENTS[first.shaders[1]]
        if environment not in profiles:
            source, proof = verified_reflection(empty_composition, placed_composition, environment)
            require(tuple(proof['reflection_fetch']) == fetch[15], f'The {environment} cube differs from the mirror bind')
            filename = f'mirror-environment-{environment}.rgba'
            files[filename] = source
            reflections[environment] = {**proof, 'file': filename}
            profile_constants[environment] = constants
            profiles[environment] = {
                'eye': regs[9][:3].tolist(), 'diffuse_gain': float(regs.get(22, (1,))[0]),
                'directional': [regs[k][:3].tolist() for k in (56, 57, 58)],
                'directional_colors': [regs[k][:3].tolist() for k in (64, 65, 66)],
                'reflection_tint': regs[207][:3].tolist(), 'specular_exponent': float(regs[207][3]),
                'base_tint': float(regs[204][3] * (1 - regs[205][3])),
                'detail_gain': float(regs[205][3]), **point_lights(regs),
            }
        require(tuple(reflections[environment]['reflection_fetch']) == fetch[15]
                and profile_constants[environment] == constants,
                'Reflection bind or lighting constants changed within a material family')
        xyz, indices = decode_asset_mesh(vertices, elements, 24)
        uv = decode_base_uv(first, vertices)
        color = np.ndarray((len(xyz), 4), dtype='u1', buffer=vertices, offset=16, strides=(24, 1))
        require(uv is not None and (color[:, 0] == 255).all(), f'Expected opaque textured vertices for {name}')
        library.append(({'mesh': name, 'bounds_xyz': [xyz.min(0).tolist(), xyz.max(0).tolist()],
                         'normals': decode_xenos_basis(vertices, 24, 12),
                         'colors': (color[:, [1, 2, 3, 0]].astype(np.float32) / 255).astype('<f4')}, xyz, indices, uv))
        rows[name] = {'profile': environment, 'normal_correction': (normal @ np.linalg.inv(world[:3])).tolist()}
    require(len(rows) == len(parts) == 5 and len(profiles) == 2, 'Mirror material must cover the whole original model')
    detail_files, detail = export_authored_cube(pack, metadata, pack_base, detail_fetch)
    files.update(detail_files)
    files['mirror-material.glb'] = glb_bytes(library)
    receipt = {'schema': 1, 'base_model_sha256': baseline['mesh_sha256'],
               'model_sha256': digest(files['mirror-material.glb']), 'source_frames': motion['reference_frames'],
               'source_capture_sha256': motion['pose_capture_sha256'], 'profiles': profiles, 'parts': rows,
               'authored_cube': detail, 'scene_cubes': reflections}
    for filename, data in files.items():
        (mirror / filename).write_bytes(data)
    (mirror / 'mirror-material.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf8')
    return {'parts': len(rows), 'profiles': len(profiles), 'faces': len(detail['faces']), 'mips_per_face': len(CUBE_LAYOUT)}


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ('title', 'evidence', 'mirror', 'empty_composition', 'placed_composition'):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    print(json.dumps(export(args.title, args.evidence, args.mirror, args.empty_composition, args.placed_composition)))
