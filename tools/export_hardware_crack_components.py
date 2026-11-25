"""Convert original opaque component draws into shared assets and per-frame draw lists.

The adapter recognizes an original shader pair and its input contract. Board
coordinates, draw ordinals, model choices and material presets do not select assets.
"""

from argparse import ArgumentParser
import json
from pathlib import Path

import numpy as np

from export_act13_component_lighting import (
    PIXEL_REGISTERS, SHADERS, decode_component_lighting, decode_component_mesh,
)
from export_act13_host_geometry import (
    digest, glb_bytes, paired_projection, split_geometry, texture_state, vertex_constants_offset,
)
from export_act13_host_textures import FORMATS, base_level, dds_bytes, locate_pack, locate_texture
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


def convert_base_texture(source, metadata, pack_base, fetch, assets, files):
    first, second, size, channels, _, sixth = fetch
    address = (second & ~4095) - pack_base
    fmt = second & 63
    width, height = (size & 8191) + 1, ((size >> 13) & 8191) + 1
    pitch = ((first >> 22) & 511) * 32
    name = f'component_{address:08x}_{fmt}_{width}x{height}.dds'
    require(
        0 <= address < len(source) and fmt in FORMATS and first & 0xfffff == 2
        and first >> 31 == 1 and (second >> 6) & 3 == 1 and (second >> 10) & 1 == 0
        and (sixth >> 9) & 3 == 1 and (channels >> 1) & 0xfff == 0x688 and pitch >= width,
        f'Unsupported component sampler or texture layout at {address:#x}',
    )
    if name not in assets:
        location = locate_texture(metadata, address, fetch)
        require(location is not None, f'Missing local texture record at {address:#x}')
        _, length = location
        require(0 < length <= len(source) - address, 'Invalid component texture allocation')
        fourcc, block_size = FORMATS[fmt]
        blocks = base_level(source, address, length, width, height, pitch, block_size)
        files[name] = dds_bytes(fourcc, width, height, blocks)
        assets[name] = {'pack_offset': address, 'sha256': digest(files[name])}
    return name


def read_component_state(draw):
    geometry = split_geometry(draw.payload, 24)
    fetches = texture_state(draw.payload)
    start = vertex_constants_offset(draw.payload)
    require(geometry is not None and fetches is not None and set(fetches[0]) == {0, 15}
            and start is not None, f'Incomplete component input at draw {draw.ordinal}')
    material_start = start + 12 * 16 + 32
    end = material_start + len(PIXEL_REGISTERS) * 16
    require(end <= len(draw.payload), f'Truncated material at draw {draw.ordinal}')
    world = np.frombuffer(draw.payload, '<f4', 28, start + 64).reshape(7, 4)
    material = bytes(draw.payload[material_start:end])
    require(np.isfinite(world).all() and np.isfinite(np.frombuffer(material, '<f4')).all(),
            f'Invalid component transforms or material at draw {draw.ordinal}')
    return geometry, fetches[0], world.tolist(), material


def resolved_scissor(upper, lower, lower_offset):
    left, top, width, height = upper.scissor
    lx, ly, lw, lh = lower.scissor
    require((lx, lw) == (left, width) and ly + lower_offset == top + height,
            f'Component draw {upper.ordinal} has disjoint strip scissors')
    return [left, top, left + width, top + height + lh]


def fetch_layout(fetch):
    # Keep the mip layout and sampler state. The guest can relocate both pages.
    first, second, size, channels, mip, sixth = fetch
    return [first, second & 4095, size, channels, mip, sixth & 4095]


def export(pack, inputs, output, *, catalogue_only=False):
    pack = pack.resolve(strict=True)
    output = output.resolve()
    require(not output.exists() and not output.is_relative_to(pack.parent),
            'Use a fresh output directory outside the original resource pack')
    source = decode_file(pack, 'xbox')
    metadata = decode_file(pack.with_suffix('.zif'), 'xbox')
    require(metadata.startswith(b'FORE'), 'Expected an original Xbox FORE manifest')
    meshes, textures, files, materials, catalogue = {}, {}, {}, {}, {}
    frames = []
    for paired, parity in inputs:
        capture, raw = read_capture(paired)
        verify_parity(capture, json.loads(parity.read_text(encoding='utf-8-sig')))
        pack_base, _, _ = locate_pack(source, (draw for band in capture.strips for draw in band))
        draws = []
        for upper, lower in zip(*capture.strips, strict=True):
            if upper.shaders != SHADERS:
                continue
            require(not upper.failure and not lower.failure, f'Component draw {upper.ordinal} is incomplete')
            state = read_component_state(upper)
            require(state == read_component_state(lower), f'Component draw {upper.ordinal} changes between strips')
            (address, vertices, elements), fetches, transforms, constants = state
            offset = address - pack_base
            require(0 <= offset <= len(source) - len(vertices)
                    and source[offset:offset + len(vertices)] == vertices and source.find(elements) >= 0,
                    f'Component draw {upper.ordinal} differs from its local FORE mesh')
            local_vertices = memoryview(source)[offset:offset + len(vertices)]
            record, xyz, indices, uv = decode_component_mesh(upper, local_vertices, elements, '')
            mesh = 'component_' + digest(vertices.tobytes() + elements.tobytes() + uv.tobytes())[:32]
            record['mesh'] = mesh
            meshes.setdefault(mesh, ((record, xyz, indices, uv), offset))
            first = paired_projection(upper, xyz, indices, 0)
            second = paired_projection(lower, xyz, indices, capture.lower_offset)
            require(first is not None and second is not None
                    and np.allclose(first[0], second[0], rtol=0, atol=5e-5),
                    f'Invalid component clip transform at draw {upper.ordinal}')
            for draw, projection in ((upper, first), (lower, second)):
                require(draw.projected is None or draw.projected == projection[1],
                        f'Component draw {draw.ordinal} differs from its original guard rectangle')
            if not any(projection[1][2] and projection[1][3] for projection in (first, second)):
                continue
            material = digest(constants)
            if material not in materials:
                materials[material] = decode_component_lighting(constants)
            texture = convert_base_texture(source, metadata, pack_base, fetches[0], textures, files)
            identity = [offset - textures[texture]['pack_offset'], len(vertices), len(elements) // 2,
                        *fetch_layout(fetches[0])]
            asset = {'mesh': mesh, 'texture': texture}
            key = ','.join(map(str, identity))
            require(catalogue.setdefault(key, asset) == asset,
                    f'Component draw {upper.ordinal} aliases another original asset')
            draws.append({
                'ordinal': upper.ordinal, 'mesh': mesh, 'texture': texture, 'lighting': material,
                'clip': first[0], 'world': transforms[:4], 'normal_basis': [row[:3] for row in transforms[4:]],
                'scissor': resolved_scissor(upper, lower, capture.lower_offset),
                'reflection_fetch': fetches[15],
            })
        require(draws, f'No supported opaque components at frame {capture.frame}')
        frames.append({
            'pid': capture.pid, 'frame': capture.frame, 'capture_sha256': digest(raw),
            'submissions': [capture.upper, capture.lower], 'draws': draws,
        })
    model = glb_bytes([entry for entry, _ in meshes.values()])
    manifest = {
        'schema': 1, 'pack_sha256': digest(pack.read_bytes()),
        'shader_pair': [f'{value:016X}' for value in SHADERS],
        'model_sha256': digest(model), 'textures': textures,
        'live_catalogue': catalogue,
        'meshes': {name: {'pack_offset': offset} for name, (_, offset) in meshes.items()},
        'materials': materials, 'frames': frames,
    }
    output.mkdir(parents=True)
    for name, payload in files.items():
        (output / name).write_bytes(payload)
    (output / 'component-draws.glb').write_bytes(model)
    stored = {**manifest, 'frames': [], 'materials': {}} if catalogue_only else manifest
    (output / 'component-draws.json').write_text(json.dumps(stored, indent=2, allow_nan=False) + '\n', encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('pack', type=Path, help='The local HardwareCrackSet.zig resource pack')
    parser.add_argument('output', type=Path)
    parser.add_argument('--capture', nargs=2, type=Path, action='append', required=True,
                        metavar=('PAIRED_DRAWS', 'PIXEL_PARITY'))
    parser.add_argument('--catalogue-only', action='store_true',
                        help='Omit recorded placements and lighting from the live client assets')
    args = parser.parse_args()
    result = export(args.pack, args.capture, args.output, catalogue_only=args.catalogue_only)
    print(json.dumps({
        'meshes': len(result['meshes']), 'textures': len(result['textures']),
        'draws': [len(frame['draws']) for frame in result['frames']],
    }))
