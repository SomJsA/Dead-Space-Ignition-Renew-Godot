"""Import Act 13's original tool panels and digit atlas from verified draw inputs."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_geometry import decode_asset_mesh, digest, glb_bytes
from export_act13_host_textures import locate_texture, tiled_bc_dds
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import require

PANEL_SHADER = 'D0B64BF6E55C9CDE'
DIGIT_SHADER = 'DA0D1321EB8A6776'
OPTIC_SHADERS = {'5BEE918AB66777E5', '8F600025B4827DE9', 'C3585DBFC394B605'}
DIGIT_BASE = (0x221d0, 0x22dd0, 0x239d0)
BLEND_MODES = {0x07060706: 'mix', 0x01060106: 'add'}


def partition(rows):
    return [row for row in rows if row['shader'] in (PANEL_SHADER, DIGIT_SHADER)]


def panel_states(rows):
    return [(row['band'], row['mesh'], row['texture'], row['blend'], row['depth'], row['material']['176'][0])
            for row in rows if row['shader'] == PANEL_SHADER]


def optic_states(rows):
    return [
        (row['band'], row['mesh'], row['shader'], row['texture'], row['blend'], row['depth'], row['normal_bits'],
         {key: value for key, value in row['material'].items() if key != '10'})
        for row in rows if row['shader'] in OPTIC_SHADERS
    ]


def fetch_texture(pack, metadata, row):
    fetch = row['fetch']
    first, gpu_base, size, sampler, levels, gpu_mips = fetch
    width = (size & 8191) + 1
    height = ((size >> 13) & 8191) + 1
    require(width == height and width in (128, 256, 512) and first == {128: 0x81000002, 256: 0x82000002, 512: 0x84000002}[width]
            and gpu_base & 0xfff == 0x54 and sampler == 0x00a80d10 and gpu_mips & 0xfff == 0xa00,
            'Expected the observed square tiled BC3 atlas, with repeat and trilinear sampling')
    max_level = width.bit_length() - 1
    require(levels == 0x003 + (max_level << 6), 'Unexpected mip level selection')
    offset = row['texture']
    base_bytes = width * height
    mip_base = offset + base_bytes
    require((gpu_mips & 0xfffff000) - (gpu_base & 0xfffff000) == base_bytes
            and locate_texture(metadata, offset, fetch) is not None, 'Atlas does not match the original pack')
    packed_level = max_level - 4
    chain = [(0, 0, 0, width // 4)]
    guest_offset = 0
    for level in range(1, packed_level):
        pitch = max(32, width >> (level + 2))
        chain.append((guest_offset, 0, 0, pitch))
        guest_offset += pitch * pitch * 16
    chain.extend((guest_offset, x, y, 32) for x, y in ((4, 0), (2, 0), (1, 0), (0, 2), (0, 1)))
    end = mip_base + guest_offset + 16384
    require(struct.pack('>I', end) in metadata, 'Atlas extent does not match the next FORE allocation')
    texture, hashes = tiled_bc_dds(pack, offset, mip_base, end, width, height, 20, chain)
    return texture, hashes


def original_geometry(row, pack):
    start = row['mesh']
    vertices = pack[start:start + row['vertex_bytes']]
    indices = bytes.fromhex(row['indices'])
    index_start = start - (24 if start == 0x41FA0 else 16)
    require(digest(vertices) == row['vertex_sha256'] and digest(indices) == row['index_sha256']
            and pack[index_start:index_start + len(indices)] == indices, 'HUD mesh differs from the original FORE allocation')
    return vertices, indices


def uv_stream(vertices):
    uv = np.ndarray((len(vertices) // 20, 2), dtype='>f2', buffer=vertices,
                    offset=16, strides=(20, 2)).astype('<f4')
    uv[:, 1] = 1.0 - uv[:, 1]
    require(np.isfinite(uv).all(), 'Invalid original HUD UVs')
    return uv


def digit_offsets(row, pack, vertices, indices):
    start = DIGIT_BASE[row['tool']]
    require(row['mesh'] == start + row['count'] * 0x60 and len(vertices) == 80 and len(indices) == 12,
            'Expected an original four-vertex counter and six ordered indices')
    offsets = []
    uv = uv_stream(vertices)
    for value in range(10):
        address = start + value * 0x60
        candidate = pack[address:address + 80]
        require(all(candidate[index:index + 16] == vertices[index:index + 16] for index in range(0, 80, 20))
                and pack[address - 16:address - 4] == indices, 'A digit changes the native mesh topology')
        shifted = uv_stream(candidate) - uv
        require(np.array_equal(shifted, np.broadcast_to(shifted[0], shifted.shape)),
                'A digit changes the UV mesh beyond an atlas offset')
        offsets.append(shifted[0].tolist())
    return offsets


def optics_lighting(row):
    constants = row['material']
    require(constants['4'][2:] == [0, 0], 'Original tool optics use an unsupported fog term')
    packed = row['normal_bits']
    signed = lambda word: (word & 511) - (word & 512)
    normal = np.array([signed(packed >> shift) for shift in (0, 10, 20)], dtype=np.float64)
    require(np.linalg.norm(normal) > 0, 'Original tool optic has a zero normal')
    normal /= np.linalg.norm(normal)
    color = np.array(constants['20'][:3], dtype=np.float64)
    for direction, tint in zip(('56', '57', '58'), ('64', '65', '66')):
        color += np.clip(np.dot(normal, constants[direction][:3]) * np.asarray(constants[tint][:3]), 0, 1)
    color += constants.get('0', [0, 0])[1]
    points = []
    for position, tint, falloff in [('72', '80', '88'), ('73', '81', '89')]:
        scale = constants[falloff]
        points.append({'position': constants[position][:3], 'scale': scale[:3],
                       'color': [component * scale[3] for component in constants[tint][:3]]})
    return {'normal': normal.tolist(), 'ambient': color.tolist(), 'points': points}


def export(title, geometry, states, output):
    title, output = title.resolve(strict=True), output.resolve()
    require(not output.exists() and not output.is_relative_to(title), 'Use a fresh folder outside the original title')
    source = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    index = source.with_suffix('.zif')
    board = json.loads(geometry.read_text(encoding='utf-8-sig'))
    receipts = json.loads(states.read_text(encoding='utf-8-sig'))
    require(board['pack_sha256'] == digest(source.read_bytes())
            and board['metadata_sha256'] == digest(index.read_bytes()), 'HUD and main board use different original data')
    require({name: sorted(pose['counts']) for name, pose in receipts.items()} == {
        'empty': [[0, 8], [1, 0], [2, 0]], 'placed-one': [[0, 7], [1, 0], [2, 0]],
        'placed-two': [[0, 6], [1, 0], [2, 0]], 'placed-three': [[0, 5], [1, 0], [2, 0]],
    }, 'The four original inventory observations are required')
    pack, metadata = decode_file(source, 'xbox'), decode_file(index, 'xbox')
    initial = receipts['empty']
    rows = partition(initial['rows'])
    require(len(rows) == 17, 'Unexpected number of original tool panel and glyph draws')
    static_panels = panel_states(rows)
    require(len(static_panels) == 14 and all(panel_states(pose['rows']) == static_panels for pose in receipts.values()),
            'Panel geometry, material or draw order changed during the original inventory route')
    optics = optic_states(initial['rows'])
    if optics:
        require(len(optics) == 11 and len({row[:2] for row in optics}) == 11
                and all(optic_states(pose['rows']) == optics for pose in receipts.values()),
                'Original tool optic bindings do not agree across inventory samples')
        rows = [row for row in initial['rows'] if row['shader'] in OPTIC_SHADERS | {PANEL_SHADER, DIGIT_SHADER}]
    meshes, records, textures, payloads = [], [], {}, {}
    bounds = [1280, 720, 0, 0]
    for row in rows:
        material = row['material']
        digit = row['shader'] == DIGIT_SHADER
        optic = row['shader'] in OPTIC_SHADERS
        if optic:
            require(row['blend'] == 0x07060706 and row['depth'] == 0x708763,
                    'Original tool optic blend or depth mode is unsupported')
        else:
            require(material['0'][1] == 1 and material['4'][2:] == [0, 0]
                    and row['blend'] == (0x07060706 if digit else 0x01060106)
                    and row['depth'] == 0x708763, 'Original HUD shader varies from the supported blend or depth modes')
        key = row['texture']
        if key not in textures:
            image, hashes = fetch_texture(pack, metadata, row)
            name = f'hud_{key:08x}.dds'
            textures[key] = {'file': name, 'sha256': digest(image), 'mips': len(hashes) - 1, 'level_sha256': hashes}
            payloads[name] = image
        vertices, indices = original_geometry(row, pack)
        positions, triangles = decode_asset_mesh(vertices, indices, 20)
        name = f'tool_{row["band"]}_{row["ordinal"]}'
        meshes.append(({'mesh': name, 'bounds_xyz': [positions.min(axis=0).tolist(), positions.max(axis=0).tolist()]},
                       positions, triangles, uv_stream(vertices)))
        record = {'mesh': name, 'texture': textures[key]['file'], 'band': row['band'],
                  'mode': BLEND_MODES[row['blend']], 'clip': row['clip'],
                  'opacity': material.get('176', [1.0])[0]}
        if optic:
            record['lighting'] = optics_lighting(row)
        if digit:
            record.update(slot=row['tool'], offsets=digit_offsets(row, pack, vertices, indices))
        records.append(record)
        x, y, width, height = row['bounds']
        y += row['band'] * 352
        bounds = [min(bounds[0], x), min(bounds[1], y), max(bounds[2], x + width), max(bounds[3], y + height)]
    require(sorted(row['slot'] for row in records if 'slot' in row) == [0, 1, 2], 'Missing one of the original counters')
    bounds = [bounds[0] - 2, bounds[1] - 2, bounds[2] + 2, bounds[3] + 2]
    model = glb_bytes(meshes)
    output.mkdir(parents=True)
    for name, data in payloads.items():
        (output / name).write_bytes(data)
    (output / 'hud-tools.glb').write_bytes(model)
    (output / 'hud-tools.json').write_text(json.dumps({
        'schema': 2 if optics else 1, 'board_capture_sha256': board['capture_sha256'], 'native_frame': initial['frame'],
        'native_draw_sha256': initial['source_sha256'], 'model_sha256': digest(model),
        'rect': [bounds[0], bounds[1], bounds[2] - bounds[0], bounds[3] - bounds[1]],
        'textures': list(textures.values()), 'draws': records,
    }, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    cli = ArgumentParser(description=__doc__)
    for argument in ('title', 'geometry', 'states', 'output'):
        cli.add_argument(argument, type=Path)
    export(**vars(cli.parse_args()))
