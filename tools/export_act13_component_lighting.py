"""Recover the original Act 13 component normals and direct lighting inputs."""

from argparse import ArgumentParser
import json
from pathlib import Path

import numpy as np

from export_act13_board_surface import decode_xenos_basis, point_lights
from export_act13_host_geometry import (
    decode_asset_mesh, decode_base_uv, digest, glb_bytes, split_geometry, texture_state, vertex_constants_offset,
)
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


SHADERS = (0x0098C512876ECECD, 0x9C0E10E9D9B88F8B)
PIXEL_REGISTERS = (4, 5, 9, 10, 22, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 205, 255)


def decode_component_mesh(draw, vertices, elements, name):
    xyz, indices = decode_asset_mesh(vertices, elements, 24)
    uv = decode_base_uv(draw, vertices)
    color = np.ndarray((len(xyz), 4), dtype='u1', buffer=vertices, offset=16, strides=(24, 1))
    require(uv is not None and (color[:, 0] == 255).all(), 'Expected an opaque component mesh')
    return ({
        'mesh': name, 'bounds_xyz': [xyz.min(0).tolist(), xyz.max(0).tolist()],
        'normals': decode_xenos_basis(vertices, 24, 12),
        'colors': (color[:, [1, 2, 3, 0]].astype(np.float32) / 255).astype('<f4'),
    }, xyz, indices, uv)


def decode_component_lighting(constants):
    regs = dict(zip(PIXEL_REGISTERS, np.frombuffer(constants, dtype='<f4').reshape(-1, 4)))
    require(not np.any(regs[4][2:]), 'Expected original components with fog disabled')
    return {
        'eye': regs[9][:3].tolist(), 'diffuse_gain': float(regs[22][0]),
        'directional': [regs[k][:3].tolist() for k in (56, 57, 58)],
        'directional_colors': [regs[k][:3].tolist() for k in (64, 65, 66)],
        'reflection_tint': regs[205][:3].tolist(), 'specular_exponent': float(regs[205][3]),
        **point_lights(regs),
    }


def export(paired, parity, bundle):
    capture, raw = read_capture(paired)
    verify_parity(capture, json.loads(parity.read_text(encoding='utf8')))
    geometry = json.loads((bundle / 'geometry-manifest.json').read_text(encoding='utf8'))
    require(digest(raw) == geometry['capture_sha256'], 'The material inputs describe a different board')
    by_band = [{draw.ordinal: draw for draw in draws} for draws in capture.strips]
    mesh_hashes = {record['mesh']: record for record in geometry['meshes']}
    meshes = {}
    instances = {}
    common_pixel_constants = None
    environment = None
    for record in geometry['instances']:
        ordinal = record['draw_ordinal']
        upper, lower = (draws[ordinal] for draws in by_band)
        if upper.shaders != SHADERS:
            continue
        require(upper.failure == lower.failure == 0 and lower.shaders == SHADERS,
                f'Draw {ordinal} is missing a paired component')
        geometry_bytes = split_geometry(upper.payload, 24)
        require(geometry_bytes and geometry_bytes == split_geometry(lower.payload, 24),
                f'Draw {ordinal} changes vertex input between strips')
        _, vertices, elements = geometry_bytes
        mesh_name = record['mesh']
        mesh_receipt = mesh_hashes[mesh_name]
        require(digest(vertices) == mesh_receipt['vertex_sha256']
                and digest(elements) == mesh_receipt['index_sha256'],
                f'Draw {ordinal} differs from the locally imported mesh')
        start = vertex_constants_offset(upper.payload)
        lower_start = vertex_constants_offset(lower.payload)
        world_length = (12 - 4) * 16
        require(upper.payload[start + 64:start + 64 + world_length]
                == lower.payload[lower_start + 64:lower_start + 64 + world_length],
                'The component model or normal basis differs between strips')
        state, _ = texture_state(upper.payload)
        lower_state, _ = texture_state(lower.payload)
        require(state == lower_state and set(state) == {0, 15},
                'Component sampler bindings differ between strips')
        tex = state[15]
        if environment is None:
            environment = tex
        require(environment == tex, 'The component draws use more than one reflection bind')
        const_start = start + 12 * 16 + 32
        pixel_length = len(PIXEL_REGISTERS) * 16
        constants = upper.payload[const_start:const_start + pixel_length]
        lower_pixel = lower_start + 12 * 16 + 32
        require(constants == lower.payload[lower_pixel:lower_pixel + pixel_length],
                'Component lighting differs between strips')
        if common_pixel_constants is None:
            common_pixel_constants = constants
        require(constants == common_pixel_constants, 'Component lighting differs per instance')
        if mesh_name not in meshes:
            meshes[mesh_name] = decode_component_mesh(upper, vertices, elements, mesh_name)
        matrix = np.frombuffer(upper.payload, dtype='<f4', count=28, offset=start + 64).reshape(7, 4)
        instances[ordinal] = {'mesh': mesh_name, 'world': matrix[:4].tolist(), 'normal_basis': matrix[4:, :3].tolist()}
    require(instances, 'No original opaque component draws')
    model = glb_bytes(list(meshes.values()))
    receipt = {
        'schema': 1, 'board_capture_sha256': geometry['capture_sha256'], 'model_sha256': digest(model),
        'source_frame': capture.frame, 'reflection_fetch': list(environment), 'instances': instances,
        'lighting': decode_component_lighting(common_pixel_constants),
    }
    (bundle / 'component-lighting.glb').write_bytes(model)
    (bundle / 'component-lighting.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf8')
    print(json.dumps({'component_draws': len(instances), 'unique_meshes': len(meshes),
                      'frame': capture.frame, 'reflection_slot': 15}))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for key in ('paired', 'parity', 'bundle'):
        parser.add_argument(key, type=Path)
    options = parser.parse_args()
    export(options.paired, options.parity, options.bundle)
