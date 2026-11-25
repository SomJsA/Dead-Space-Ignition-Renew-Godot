"""Export the original paired carrier and scanning layers of the Act 13 receivers."""

import argparse
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_geometry import (
    DRAW_FOOTER_BYTES, decode_asset_mesh, digest, glb_bytes, paired_projection, split_geometry,
    texture_state, vertex_constants_offset,
)
from export_act13_host_mirror import load_json
from export_act13_host_textures import locate_pack
from export_act13_mirror_optics import CARRIER, SCAN, LAYOUT, PIXEL_REGISTERS, decode_pose, mesh_record
from export_act13_receiver_optics import original_dds
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


# FORE identities for the two receiver assets in the Act 13 scene.
GLYPH = (0xE81990C92A4A44AB, 0xD0B64BF6E55C9CDE)
PARTS = {
    0x977B0: (33, CARRIER), 0x30C690: (33, SCAN),
    0x89E20: (71, CARRIER), 0x30BAC0: (71, SCAN),
    0x98C90: (33, GLYPH), 0x98DE0: (33, GLYPH),
    0x8B360: (71, GLYPH), 0x8B5A0: (71, GLYPH),
}
BLEND = {CARRIER: 0x07060706, SCAN: 0x01060106}
ROLE_LAYOUTS = {**LAYOUT, GLYPH: (20, 11, 'glyph')}


def layout(fetches, base):
    return {slot: (words[0], words[1] - base, *words[2:5], words[5] - base)
            for slot, words in fetches.items()}


def evidence(directory, pack):
    parts = {key: pair for key, (_, pair) in PARTS.items() if pair in BLEND}
    poses = load_json(directory / 'route/native-compositions.json')
    require(len(poses) >= 3 and len({pose['pid'] for pose in poses}) == 1,
            'Expected same-process evidence with at least three original receiver poses')
    observations = []
    rows = []
    for pose in poses:
        filename = f"hwc-hud-optics-{pose['pid']}-{pose['request']}-{pose['frame']}.bin"
        path = directory / filename
        base, captured = decode_pose(path, pose['frame'], pack, parts)
        require(captured.keys() == parts.keys(), 'An original receiver pass is missing')
        snapshot = {}
        for offset, draws in captured.items():
            require(len(draws) == 1, 'Expected one intersecting strip for each receiver draw')
            draw = draws[0]
            cell, pair = PARTS[offset]
            require(draw['blend'] == BLEND[pair], 'Unexpected original receiver blend')
            if pair == SCAN:
                snapshot[str(cell)] = float(draw['vregs'][9, 2])
        observations.append({'frame': pose['frame'], 'pose': pose['pose'],
                             'scan_phase': snapshot, 'sha256': digest(path.read_bytes())})
        rows.append((base, {offset: items[0] for offset, items in captured.items()}))
    return observations, rows


def glyph_record(draw, base, textures, pack, metadata):
    vr, pr, vertices = draw['vregs'], draw['preg'], draw['vertices']
    require(set(draw['fetch']) == {0} and draw['depth'] == 0x708763 and pr[0][1] == 1
            and not np.any(pr[4][2:]) and pr[176][0] == 0.5, 'Unknown original glyph material')
    fetch = draw['fetch'][0]
    texture_offset = (fetch[1] & ~4095) - base
    if texture_offset not in textures:
        texture, _, _, mips = original_dds(pack, metadata, base, fetch, 20)
        leaf = f'receiver-glyph-{texture_offset:08x}.dds'
        textures[texture_offset] = texture, {'file': leaf, 'sha256': digest(texture), 'mips': len(mips) - 1}
    xyz, indices = decode_asset_mesh(vertices, draw['elements'], draw['stride'])
    world = (np.column_stack((xyz, np.ones(len(xyz), dtype='<f4'))) @ vr[4:8])[:, :3]
    uv = np.ndarray((len(xyz), 2), dtype='>f2', buffer=vertices, offset=16, strides=(20, 2)).astype('<f4')
    uv = np.column_stack((uv @ vr[8][:2] + vr[8][2], vr[-1][0] - (uv @ vr[9][:2] + vr[9][2])))
    name = f"receiver_glyph_{draw['offset']:08x}"
    mesh = {'mesh': name, 'bounds_xyz': [world.min(0).tolist(), world.max(0).tolist()]}
    record = {'mesh': name, 'role': 'glyph', 'texture': textures[texture_offset][1]['file'],
              'opacity': float(pr[176][0])}
    return (mesh, world, indices, uv), record


def export(title, capture_path, parity, bundle, witness):
    capture, raw = read_capture(capture_path)
    verify_parity(capture, load_json(parity))
    board = load_json(bundle / 'geometry-manifest.json')
    require((board['capture_sha256'], board['frame'], board['pid']) == (digest(raw), capture.frame, capture.pid),
            'Receiver projection must use the same reference frame as the board')
    pack_path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    metadata_path = pack_path.with_suffix('.zif')
    require(board['pack_sha256'] == digest(pack_path.read_bytes())
            and board['metadata_sha256'] == digest(metadata_path.read_bytes()),
            'Projection uses different local original assets than the board')
    pack, metadata = decode_file(pack_path, 'xbox'), decode_file(metadata_path, 'xbox')
    base, _, _ = locate_pack(pack, (draw for band in capture.strips for draw in band))
    observations, witnesses = evidence(witness, pack)
    textures, meshes, records = {}, [], {}
    for upper, lower in zip(*capture.strips, strict=True):
        if upper.failure or upper.shaders not in (*BLEND, GLYPH):
            continue
        stride, num_regs, role = ROLE_LAYOUTS[upper.shaders]
        geometry = split_geometry(upper.payload, stride)
        if not geometry or (offset := geometry[0] - base) not in PARTS:
            continue
        cell, pair = PARTS[offset]
        _, vertices, elements = geometry
        require(pair == upper.shaders and offset not in records and not lower.failure
                and geometry == split_geometry(lower.payload, stride)
                and vertices == pack[offset:offset + len(vertices)] and pack.find(elements) >= 0,
                'Receiver projector differs from its original FORE resource or paired strip')
        start, second = (vertex_constants_offset(row.payload) for row in (upper, lower))
        pkeys = PIXEL_REGISTERS.get(role, (0, 4, 5, 10, 176, 255))
        constants_size = num_regs * 16 + 32 + len(pkeys) * 16
        require(upper.payload[start + 64:start + constants_size]
                == lower.payload[second + 64:second + constants_size],
                'Receiver transform, scan phase or material differ across strips')
        vr = np.frombuffer(upper.payload, '<f4', 4 * num_regs, start).reshape(-1, 4)
        pr = dict(zip(pkeys, np.frombuffer(upper.payload, '<f4', 4 * len(pkeys),
                                           start + num_regs * 16 + 32).reshape(-1, 4)))
        fetch = texture_state(upper.payload)[0]
        depth = struct.unpack_from('<I', upper.payload, len(upper.payload) - DRAW_FOOTER_BYTES + 16)[0]
        require(fetch == texture_state(lower.payload)[0], 'Receiver texture differs across strips')
        if pair in BLEND:
            for proof_base, proof in witnesses:
                row = proof[offset]
                require(row['vertices'] == vertices and row['elements'] == elements and row['depth'] == depth
                        and layout(row['fetch'], proof_base) == layout(fetch, base),
                        'Receiver witness uses a different mesh, texture or depth state')
        xyz, indices = decode_asset_mesh(vertices, elements, stride)
        clips = [paired_projection(row, xyz, indices, band * capture.lower_offset)
                 for band, row in enumerate((upper, lower))]
        require(all(clips) and np.allclose(clips[0][0], clips[1][0], atol=5e-5, rtol=0),
                'The original receiver bands differ in full-surface clip space')
        for row, (_, bounds) in zip((upper, lower), clips, strict=True):
            require(row.projected in (None, bounds), 'Original receiver bounds differ from the projection')
        inputs = {'offset': offset, 'vertices': vertices, 'elements': elements, 'vregs': vr, 'preg': pr,
                  'fetch': fetch, 'role': role, 'stride': stride, 'depth': depth}
        if pair == GLYPH:
            mesh, record = glyph_record(inputs, base, textures, pack, metadata)
        else:
            inputs['blend'] = BLEND[pair]
            mesh, record = mesh_record(inputs, base, textures, pack, metadata, prefix='receiver-projector')
        record.update(cell=cell, clip=np.linalg.solve(vr[4:8], clips[0][0]).tolist())
        meshes.append(mesh)
        records[offset] = record
    require(records.keys() == PARTS.keys(), 'Missing original carrier or scan geometry')
    output = bundle / 'receivers'
    output.mkdir(exist_ok=True)
    for data, record in textures.values():
        (output / record['file']).write_bytes(data)
    model = glb_bytes(meshes)
    (output / 'receiver-projectors.glb').write_bytes(model)
    manifest = {'schema': 2, 'board_capture_sha256': board['capture_sha256'],
                'model_sha256': digest(model), 'draws': list(records.values()),
                'textures': [record for _, record in textures.values()], 'witnesses': observations}
    (output / 'receiver-projectors.json').write_text(json.dumps(manifest, indent=2, allow_nan=False) + '\n',
                                                      encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('title', 'capture', 'parity', 'bundle', 'witness'):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    result = export(args.title, args.capture, args.parity, args.bundle, args.witness)
    print(json.dumps({'draws': len(result['draws']), 'native_frames': [row['frame'] for row in result['witnesses']]}))
