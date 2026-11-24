"""Bind the live camera to the matching Act 13 capture bundle."""

import argparse
import json
from pathlib import Path
import struct

import numpy as np

from export_act13_host_geometry import (
    BASE_UV_SHADER, DRAW_FOOTER_BYTES, decode_asset_mesh, digest, paired_projection,
    split_geometry, texture_state, vertex_constants_offset,
)
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


FILES = (
    'geometry-manifest.json', 'texture-manifest.json', 'mirror/mirror-manifest.json',
    'receivers/receiver-optics.json', 'hud/hud-tools.json',
)
SCAN_SHADERS = (0x6445E968E1716F8C, 0xCDE8CAF5A0104336)
HALF_PIXEL = np.eye(4)
HALF_PIXEL[3, :2] = [1 / 1280, -1 / 720]


def read_json(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def board_reference(capture):
    matrices = []
    for band, draws in enumerate(capture.strips):
        scans = [draw for draw in draws if draw.shaders == SCAN_SHADERS and draw.failure == 0]
        require(len(scans) == 1, 'Expected one cabinet camera witness in each strip')
        scan = scans[0]
        _, vertices, indices = split_geometry(scan.payload, 28)
        xyz, triangles = decode_asset_mesh(vertices, indices, 28)
        clip, _ = paired_projection(scan, xyz, triangles, band * capture.lower_offset)
        world = np.frombuffer(scan.payload, dtype='<f4', count=16,
                              offset=vertex_constants_offset(scan.payload) + 64).reshape(4, 4)
        matrices.append(np.linalg.solve(world.astype(np.float64), clip))
    require(np.max(np.abs(matrices[0] - matrices[1])) < 1e-5,
            'The native strips disagree on the full-surface camera')
    return matrices[0]


def wide_draws(capture, geometry, textures):
    bindings = {(row['strip'], row['draw_ordinal']): row['texture'] for row in textures['bindings']
                if row['slot'] == 0 and row['status'] == 'verified_base'
                and row['fetch'][0] & 0xffffc == 0 and (row['fetch'][3] >> 1) & 0xfff == 0x688}
    meshes = {row['mesh'] for row in geometry['meshes'] if 'uv_le_sha256' in row}
    records = [row for row in geometry['instances'] if row['mesh'] in meshes
               and (row['strip'], row['draw_ordinal']) in bindings]
    ordinals = sorted({row['draw_ordinal'] for row in records})
    by_band = [{draw.ordinal: draw for draw in draws if draw.failure == 0} for draws in capture.strips]
    for ordinal in ordinals:
        upper, lower = (band.get(ordinal) for band in by_band)
        require(upper and lower and upper.shaders == lower.shaders and upper.shaders[0] == BASE_UV_SHADER,
                f'Original textured draw {ordinal} is missing a matching strip')
        streams = split_geometry(upper.payload, 24)
        texture = texture_state(upper.payload)
        require(streams and streams == split_geometry(lower.payload, 24)
                and texture is not None and texture == texture_state(lower.payload)
                and upper.payload[-DRAW_FOOTER_BYTES:] == lower.payload[-DRAW_FOOTER_BYTES:],
                f'Original draw {ordinal} changes its input or render state between strips')
        require(upper.scissor == (0, 0, 1280, 368) and lower.scissor == (0, 16, 1280, 352),
                f'Original draw {ordinal} does not cover the full paired scissor')
        xyz, triangles = decode_asset_mesh(*streams[1:], 24)
        up, _ = paired_projection(upper, xyz, triangles, 0)
        down, _ = paired_projection(lower, xyz, triangles, capture.lower_offset)
        require(np.max(np.abs(np.asarray(up) - down)) < 5e-5,
                f'Original draw {ordinal} differs in full-surface clip space')
    require(len(records) > len(ordinals) > 0, 'Expected textured draws with overlapping strips')
    return ordinals, len(records)


def camera_poses(trace):
    packets = set()
    with trace.open(encoding='utf-8') as log:
        for line in log:
            _, sep, payload = line.partition('HLEIG_ACT13_BOARD ')
            if sep:
                camera = json.loads(payload).get('camera')
                if camera:
                    packets.add(bytes.fromhex(camera))
    require(len(packets) > 1, 'The Act 13 camera trace must contain moving poses')
    for packet in sorted(packets):
        view, project = np.frombuffer(packet, dtype='<f4').astype(np.float64).reshape(2, 4, 4)
        yield view @ project @ HALF_PIXEL


def screen_pixels(xyz, clip_columns, deltas):
    homogeneous = np.column_stack((xyz, np.ones(len(xyz))))
    clip = homogeneous @ clip_columns @ deltas
    require((clip[..., 3] > 0).all() and np.isfinite(clip).all(), 'Geometry left the camera near plane')
    return ((clip[..., :2] / clip[..., 3, None] * [1, -1] + 1) * [640, 360]).reshape(-1, 2)


def padded_rect(pixels, original_rect):
    # Round outwards and allow one alignment block for unsampled interpolation.
    x, y, w, h = original_rect
    minimum = np.maximum(np.floor(np.minimum(pixels.min(0), [x, y]) / 8) * 8 - 8, [0, 0])
    maximum = np.minimum(np.ceil(np.maximum(pixels.max(0), [x + w, y + h]) / 8) * 8 + 8, [1280, 720])
    return [int(value) for value in (*minimum, *(maximum - minimum))]


def hud_region(root, hud, deltas):
    data = (root / 'hud/hud-tools.glb').read_bytes()
    require(digest(data) == hud['model_sha256'], 'HUD model differs from the receipt')
    json_size = struct.unpack_from('<I', data, 12)[0]
    document = json.loads(data[20:20 + json_size])
    binary = memoryview(data)[28 + json_size:]
    meshes = {mesh['name']: mesh for mesh in document['meshes']}
    pixels = []
    for draw in hud['draws']:
        accessor_id = meshes[draw['mesh']]['primitives'][0]['attributes']['POSITION']
        accessor = document['accessors'][accessor_id]
        view = document['bufferViews'][accessor['bufferView']]
        xyz = np.ndarray((accessor['count'], 3), dtype='<f4', buffer=binary,
                         offset=view.get('byteOffset', 0) + accessor.get('byteOffset', 0),
                         strides=(view.get('byteStride', 12), 4))
        pixels.append(screen_pixels(xyz, draw['clip'], deltas))
    return padded_rect(np.concatenate(pixels), hud['rect'])


def export(root, paired, parity, cabinet_path, trace):
    geometry, textures, mirror, receiver, hud = (read_json(root / file) for file in FILES)
    capture, raw = read_capture(paired)
    verify_parity(capture, read_json(parity))
    require((capture.width, capture.height, capture.source_height, capture.lower_offset) == (1280, 720, 368, 352),
            'Unexpected paired surface dimensions')
    source = digest(raw)
    require(source == geometry['capture_sha256'] == textures['capture_sha256'] == receiver['capture_sha256']
            == hud['board_capture_sha256'], 'The composed layers must belong to the verified board capture')
    reference = board_reference(capture)
    cabinet = read_json(cabinet_path)
    require(cabinet['native_frame'] == hud['native_frame']
            and cabinet['source_sha256'] == hud['native_draw_sha256'],
            'The HUD and its camera witness must come from the same native draw capture')
    scan = next(row for row in cabinet['layers'] if row['layer'] == 'scan' and row['band'] == 0)
    hud_reference = np.linalg.solve(scan['source_world'], scan['clip'])
    require(np.max(np.abs(reference - hud_reference)) < 1e-5
            and np.max(np.abs(reference - mirror['camera'])) < 1e-5,
            'The board, HUD and mirror reference cameras differ')
    ordinals, draw_count = wide_draws(capture, geometry, textures)
    cameras = [reference, *camera_poses(trace)]
    deltas = np.linalg.solve(reference, np.stack(cameras))
    hud_rect = hud_region(root, hud, deltas)
    receipt = {
        'schema': 1, 'sha256': {file: digest((root / file).read_bytes()) for file in FILES},
        'reference': reference.tolist(), 'wide_draw_ordinals': ordinals,
        'hud_rect': hud_rect,
    }
    cabinet_file = root / 'cabinet/cabinet.json'
    if cabinet_file.is_file():
        require(read_json(cabinet_file) == cabinet, 'Packaged cabinet differs from the calibration')
        pixels = [screen_pixels(np.asarray(layer['positions']), layer['clip'], deltas) for layer in cabinet['layers']]
        receipt['cabinet_rect'] = padded_rect(np.concatenate(pixels), hud['rect'])
        receipt['sha256']['cabinet/cabinet.json'] = digest(cabinet_file.read_bytes())
    (root / 'camera-reference.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')
    print(json.dumps({'native_frame': capture.frame, 'source_draws': draw_count, 'wide_draws': len(ordinals),
                      'camera_samples': len(cameras) - 1, 'hud_rect': receipt['hud_rect']}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for argument in ('bundle', 'paired', 'parity', 'hud_camera', 'camera_trace'):
        parser.add_argument(argument, type=Path)
    args = parser.parse_args()
    export(args.bundle, args.paired, args.parity, args.hud_camera, args.camera_trace)
