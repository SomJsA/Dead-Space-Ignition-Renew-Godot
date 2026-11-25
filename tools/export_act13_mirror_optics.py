"""Export the local original optical layers drawn above the Act 13 mirror."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from decode_act13_hud_draws import read_draws
from export_act13_board_surface import decode_xenos_basis, point_lights
from export_act13_host_geometry import (
    decode_asset_mesh, digest, glb_bytes, split_geometry, texture_state, vertex_constants_offset,
)
from export_act13_host_mirror import load_json
from export_act13_host_textures import FORMATS, locate_pack, locate_texture, tiled_bc_dds
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import require


CARRIER = (0x9A67C55A42E9936D, 0x9ED398F937FEFEC8)
SCAN = (0x643C797969A0918E, 0x00787036EA8BA7A6)
ATLAS = (0x090437658DDE7F91, 0xD0B64BF6E55C9CDE)
RING = (0xDCCEB8B01F337CF1, 0x2A1D9233CFC38F32)
LAYOUT = {CARRIER: (20, 8, 'carrier'), SCAN: (24, 11, 'scan'),
          ATLAS: (20, 9, 'atlas'), RING: (20, 8, 'ring')}
PARTS = {0x3098F0: CARRIER, 0x306A80: SCAN, 0x309A80: ATLAS, 0x309C20: ATLAS,
         0x309CF0: ATLAS, 0x309D90: ATLAS, 0x309DE0: ATLAS, 0x370B60: RING}
PIXEL_LIGHTS = (4, 5, 10, 20, 22, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 255)
BLEND_MODES = {0x07060706: 'mix', 0x01060106: 'add', 0x00010001: 'opaque'}
PIXEL_REGISTERS = {'carrier': PIXEL_LIGHTS, 'ring': (0, 4, 5, 10, 204, 255)}


def authored_texture(source, metadata, offset, fetch):
    first, guest_base, size, sampler, levels, guest_mips = fetch
    width, height = (size & 8191) + 1, (size >> 13 & 8191) + 1
    fmt = guest_base & 63
    pitch = (first >> 22 & 511) * 32
    require((width, height, fmt) in ((64, 64, 18), (512, 256, 20))
            and guest_base & 0xfff == fmt | 0x40 and sampler == 0x00A80D10
            and guest_mips & 0xfff == 0xA00 and first == (0x80000002 | (pitch // 32) << 22),
            'Unexpected mirror optical texture layout or sampler')
    width_log, height_log = width.bit_length() - 1, height.bit_length() - 1
    box = ((pitch // 4 + 31) // 32) * 32
    block = FORMATS[fmt][1]
    base_bytes = box * max(32, height // 4) * block
    mip_base = offset + base_bytes
    require(levels == 3 + (width_log << 6) and offset >= 0
            and (guest_mips & ~0xfff) - (guest_base & ~0xfff) == base_bytes
            and locate_texture(metadata, offset, fetch) is not None,
            'Mirror optical texture does not match the FORE allocation')
    packed_level = height_log - 4
    chain = [(0, 0, 0, box)]
    tail = 0
    for level in range(1, packed_level):
        mip_pitch, mip_height = max(32, width >> (level + 2)), max(32, height >> (level + 2))
        chain.append((tail, 0, 0, mip_pitch))
        tail += mip_pitch * mip_height * block
    offsets = [(4, 0), (2, 0), (1, 0), (0, 2), (0, 1)] if width == height else [
        (0, 4), (0, 2), (0, 1), (4, 0), (2, 0), (1, 0)]
    chain.extend((tail, x, y, 32) for x, y in offsets)
    end = mip_base + tail + 32 * 32 * block
    require(len(chain) == width_log + 1 and struct.pack('>I', end) in metadata,
            'Mirror optical mip allocation does not match the next FORE texture')
    return tiled_bc_dds(source, offset, mip_base, end, width, height, fmt, chain)


def decode_pose(capture, frame, pack, parts=PARTS):
    ledger = list(read_draws(capture, frame))
    base, _, _ = locate_pack(pack, (row[-1] for row in ledger))
    result = {}
    for band, blend, color, submission, draw in ledger:
        if draw.shaders not in LAYOUT:
            continue
        stride, vertex_count, role = LAYOUT[draw.shaders]
        streams = split_geometry(draw.payload, stride)
        if streams is None or parts.get(streams[0] - base) != draw.shaders:
            continue
        address, vertices, elements = streams
        offset = address - base
        require(vertices == pack[offset:offset + len(vertices)] and pack.find(elements, max(0, offset - 768), offset) >= 0,
                f'Optical mesh {offset:#x} differs from original FORE geometry')
        begin = vertex_constants_offset(draw.payload)
        vregs = np.frombuffer(draw.payload, '<f4', 4 * vertex_count, begin).reshape(-1, 4)
        pkeys = PIXEL_REGISTERS.get(role, (0, 4, 5, 10, 176, 255))
        preg = dict(zip(pkeys, np.frombuffer(draw.payload, '<f4', 4 * len(pkeys),
                                           begin + 16 * vertex_count + 32).reshape(-1, 4)))
        tf, _ = texture_state(draw.payload)
        depth = struct.unpack_from('<I', draw.payload, len(draw.payload) - 36)[0]
        candidate = {'offset': offset, 'band': band, 'ordinal': draw.ordinal, 'submission': submission,
                     'role': role, 'stride': stride, 'vertices': vertices, 'elements': elements,
                     'vregs': vregs, 'preg': preg, 'fetch': tf, 'blend': blend, 'color': color, 'depth': depth}
        result.setdefault(offset, []).append(candidate)
    return base, result


def mesh_record(draw, base, textures, pack, metadata, prefix='mirror-optic'):
    vr, pr = draw['vregs'], draw['preg']
    role, stride = draw['role'], draw['stride']
    require(draw['blend'] in BLEND_MODES and draw['depth'] == (0x708767 if role == 'ring' else 0x708763)
            and not np.any(pr[4][2:]),
            f"Unsupported state for mirror optical pass {draw['offset']:#x}: {draw['blend']:#x}")
    xyz, indices = decode_asset_mesh(draw['vertices'], draw['elements'], stride)
    world = (np.column_stack((xyz, np.ones(len(xyz), dtype='<f4'))) @ vr[4:8])[:, :3]
    name = f"{prefix.replace('-', '_')}_{draw['offset']:08x}"
    mesh = {'mesh': name, 'bounds_xyz': [world.min(0).tolist(), world.max(0).tolist()]}
    record = {'mesh': name, 'role': role, 'blend': BLEND_MODES[draw['blend']], 'original_blend': draw['blend']}
    uv = None
    if role in ('carrier', 'scan', 'ring'):
        rgba = np.ndarray((len(xyz), 4), dtype='u1', buffer=draw['vertices'], offset=16, strides=(stride, 1))
        mesh['colors'] = (rgba[:, [1, 2, 3, 0]].astype(np.float32) / 255).astype('<f4')
    if role == 'carrier':
        require(not draw['fetch'], 'The mirror optic carrier unexpectedly uses a texture')
        mesh['normals'] = decode_xenos_basis(draw['vertices'], stride, 12)
        record['lighting'] = {'directional': [pr[k][:3].tolist() for k in (56, 57, 58)],
                              'directional_colors': [pr[k][:3].tolist() for k in (64, 65, 66)],
                              'base_color': (pr[204][:3] * pr[22][0]).tolist(),
                              'ambient': pr[20][:3].tolist(), 'opacity': float(pr[204][3]),
                              **point_lights(pr)}
    elif role == 'ring':
        require(not draw['fetch'] and record['blend'] == 'opaque', 'Unexpected original ring state')
        record['tint'] = (pr[204][:3] * pr[0][1]).tolist()
    else:
        require(set(draw['fetch']) == {0} and pr[0][1] == 1, 'Unexpected mirror optic modulation')
        fetch = draw['fetch'][0]
        offset = (fetch[1] & ~0xfff) - base
        if offset not in textures:
            data, hashes = authored_texture(pack, metadata, offset, fetch)
            file = f'{prefix}-{offset:08x}.dds'
            textures[offset] = data, {'file': file, 'sha256': digest(data), 'mips': len(hashes) - 1}
        record['texture'] = textures[offset][1]['file']
        record['opacity'] = float(pr[176][0])
        uv = np.ndarray((len(xyz), 2), dtype='>f2', buffer=draw['vertices'],
                        offset=stride - 4, strides=(stride, 2)).astype('<f4')
        if role == 'scan':
            record['phase'] = float(vr[9][2])
            uv = np.column_stack((uv @ vr[8][:2] + vr[8][2], vr[-1][0] - uv @ vr[9][:2]))
        else:
            uv[:, 1] = vr[-1][0] - uv[:, 1]
    return (mesh, world, indices, uv), record


def export(title, mirror, capture_dir):
    stock = load_json(mirror / 'mirror-manifest.json')
    require(digest((mirror / 'mirror.glb').read_bytes()) == stock['mesh_sha256'], 'The original mirror base differs')
    pack_path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    pack, metadata = decode_file(pack_path, 'xbox'), decode_file(pack_path.with_suffix('.zif'), 'xbox')
    poses = load_json(capture_dir / 'route/native-compositions.json')
    require([pose['pose'] for pose in poses] == ['empty', 'unselected-45', 'placed-one']
            and len({p['pid'] for p in poses}) == 1
            and all(p['before']['cursor'] == p['after']['cursor'] == '6,4' for p in poses[1:]),
            'Expected two original mirror angles with the cursor moved away')
    receipts, raw_poses = [], []
    for pose in poses:
        file = capture_dir / f"hwc-hud-optics-{pose['pid']}-{pose['request']}-{pose['frame']}.bin"
        base, draws = decode_pose(file, pose['frame'], pack)
        raw_poses.append(draws)
        receipts.append({'frame': pose['frame'], 'ledger_sha256': digest(file.read_bytes())})
    require(not raw_poses[0] and raw_poses[1].keys() == raw_poses[2].keys(),
            'Mirror optical draws did not appear consistently with instance presence')
    require(raw_poses[1].keys() == PARTS.keys(), 'Missing part of the original ring or its optical layers')
    rows = []
    for key, matching in raw_poses[1].items():
        first = matching[0]
        for row in matching + raw_poses[2][key]:
            require(all(first[field] == row[field] for field in ('vertices', 'elements', 'fetch', 'blend', 'depth')),
                    'Optic geometry, texture or blending changed between original angles')
        rows.append(first)
    records, library, textures = [], [], {}
    for draw in sorted(rows, key=lambda row: (row['band'], row['ordinal'])):
        mesh, record = mesh_record(draw, base, textures, pack, metadata)
        library.append(mesh)
        records.append(record)
    model = glb_bytes(library)
    for data, texture in textures.values():
        (mirror / texture['file']).write_bytes(data)
    (mirror / 'mirror-optics.glb').write_bytes(model)
    manifest = {'schema': 1, 'base_model_sha256': stock['mesh_sha256'], 'model_sha256': digest(model),
                'sources': receipts, 'draws': records, 'textures': [r for _, r in textures.values()]}
    (mirror / 'mirror-optics.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf8')
    return {'draws': [d['role'] for d in records], 'source_frames': [r['frame'] for r in receipts]}


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ('title', 'mirror', 'capture_dir'):
        parser.add_argument(name, type=Path)
    opts = parser.parse_args()
    print(json.dumps(export(opts.title, opts.mirror, opts.capture_dir)))
