"""Extract the original Act 13 beam-end flares and their captured transforms."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from decode_act13_hud_draws import read_draws
from export_act13_host_geometry import (
    decode_asset_mesh, digest, glb_bytes, split_geometry, texture_state, vertex_constants_offset,
)
from export_act13_host_mirror import load_json
from export_act13_host_textures import locate_pack
from export_act13_hud_tools import fetch_texture
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import require


FLARE_SHADERS = (0xB88ED1E660FD32EC, 0xB213E64EA6AFCFB7)
FLARE_TEXTURES = {0x167A000: 'red', 0x169A000: 'green'}


def read_pose(path, frame, pack):
    ledger = list(read_draws(path, frame))
    base, _, _ = locate_pack(pack, (row[-1] for row in ledger))
    matches = {}
    for band, blend, _, _, draw in ledger:
        if draw.shaders != FLARE_SHADERS:
            continue
        geometry = split_geometry(draw.payload, 24)
        require(geometry is not None, 'Missing the original flare geometry')
        address, vb, ib = geometry
        offset = address - base
        require(0 <= offset < len(pack) and vb == pack[offset:offset + len(vb)]
                and pack.find(ib, max(0, offset - 128), offset) >= 0,
                'The flare differs from the local original model')
        require(blend == 0x01060106 and struct.unpack_from('<I', draw.payload, len(draw.payload) - 36)[0] == 0x708763,
                'The flare needs an unsupported depth or blend mode')
        tf, _ = texture_state(draw.payload)
        require(set(tf) == {0}, 'The flare needs more than the captured texture')
        location = (tf[0][1] & ~0xfff) - base
        require(location in FLARE_TEXTURES, 'Unknown original flare binding')
        start = vertex_constants_offset(draw.payload)
        matrices = np.frombuffer(draw.payload, '<f4', 36, start).reshape(9, 4)
        ps = np.frombuffer(draw.payload, '<f4', 20, start + 9 * 16 + 32).reshape(5, 4)
        tint = np.ndarray((len(vb) // 24, 4), dtype='u1', buffer=vb, offset=16, strides=(24, 1))
        require(len(ib) == 36 and bool(np.all(tint == 255)) and matrices[8, 0] == 1
                and ps[0, 1] == 1 and ps[1, 2] == ps[1, 3] == 0,
                'The flare shade or topology differs from the captured path')
        signature = (vb, ib, tf[0])
        color = FLARE_TEXTURES[location]
        row = matches.setdefault(color, {'signature': signature, 'world': matrices[4:8].tolist(), 'bands': set()})
        require(row['signature'] == signature and row['world'] == matrices[4:8].tolist() and band not in row['bands'],
                'The original flare varies between paired strips')
        row['bands'].add(band)
    require(set(matches) == set(FLARE_TEXTURES.values()) and all(row['bands'] == {0, 1} for row in matches.values()),
            'Expected one original flare per beam in both strips')
    return matches


def export(title, bundle, capture_dir):
    board = load_json(bundle / 'geometry-manifest.json')
    pack_path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    index_path = pack_path.with_suffix('.zif')
    require(board['pack_sha256'] == digest(pack_path.read_bytes())
            and board['metadata_sha256'] == digest(index_path.read_bytes()), 'The flare and board use different original data')
    pack, index = decode_file(pack_path, 'xbox'), decode_file(index_path, 'xbox')
    poses = load_json(capture_dir / 'route/native-compositions.json')
    require(len(poses) >= 2 and len({pose['pid'] for pose in poses}) == 1
            and poses[0]['pose'] == 'empty', 'Capture the empty board and a later beam pose in the same runtime')
    first = None
    snapshots = []
    for pose in poses:
        frame = pose['frame']
        path = capture_dir / f"hwc-hud-optics-{pose['pid']}-{pose['request']}-{frame}.bin"
        entries = read_pose(path, frame, pack)
        if first is None:
            first = entries
        require(all(first[key]['signature'] == item['signature'] for key, item in entries.items()),
                'The original flare asset changed during the input route')
        snapshots.append({'frame': frame, 'pose': pose['pose'], 'ledger_sha256': digest(path.read_bytes()),
                          'transforms': {key: entries[key]['world'] for key in FLARE_TEXTURES.values()}})
    meshes, textures = [], []
    for offset, color in FLARE_TEXTURES.items():
        vb, ib, fetch = first[color]['signature']
        xyz, indices = decode_asset_mesh(vb, ib, 24)
        uv = np.ndarray((len(xyz), 2), dtype='>f2', buffer=vb, offset=20, strides=(24, 2)).astype('<f4')
        uv[:, 1] = 1.0 - uv[:, 1]
        image, hashes = fetch_texture(pack, index, {'fetch': fetch, 'texture': offset})
        name = f'beam-flare-{color}.dds'
        (bundle / name).write_bytes(image)
        textures.append({'file': name, 'sha256': digest(image), 'mips': len(hashes) - 1, 'color': color})
        meshes.append(({'mesh': color, 'bounds_xyz': [xyz.min(0).tolist(), xyz.max(0).tolist()]}, xyz, indices, uv))
    model = glb_bytes(meshes)
    (bundle / 'beam-flares.glb').write_bytes(model)
    manifest = {'schema': 1, 'board_capture_sha256': board['capture_sha256'], 'model_sha256': digest(model),
                'textures': textures, 'snapshots': snapshots}
    (bundle / 'beam-flares.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf8')
    return [s['frame'] for s in snapshots]


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ('title', 'bundle', 'capture_dir'):
        parser.add_argument(name, type=Path)
    opts = parser.parse_args()
    print(json.dumps({'frames': export(opts.title, opts.bundle, opts.capture_dir)}))
