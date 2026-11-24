"""Assemble a local Act 13 mirror library from verified original draw inputs."""

import argparse
import json
from pathlib import Path

import numpy as np

from analyze_hardware_crack_level import read_level
from export_act13_host_geometry import (
    OUTPUT_SIZE, VERTEX_STRIDES, decode_asset_mesh, decode_base_uv, digest, glb_bytes,
    paired_clip_matrix, split_geometry, texture_state, vertex_constants_offset,
)
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import read_capture, require, verify_parity


def load_json(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def read_pose(evidence, pose):
    frame, pid = int(pose['frame']), int(pose['pid'])
    capture, data = read_capture(evidence / f'hwc-paired-inputs-{pid}-{frame}.hpd')
    verify_parity(capture, load_json(evidence / f'wide-parity-{frame}.json'))
    require(digest(data) == pose['capture_sha256'], 'Pose capture does not match its receipt')
    return capture


def world_and_clip(draw, xyz, indices, camera_inverse, offset):
    clip = paired_clip_matrix(draw, xyz, indices, offset)
    require(clip is not None, 'Draw projection does not match the recorded original bounds')
    position = vertex_constants_offset(draw.payload)
    guest_clip = np.frombuffer(draw.payload, dtype='<f4', count=16, offset=position).reshape(4, 4)
    return guest_clip @ camera_inverse, np.asarray(clip[0])


def fit_grid(empty, level, pivot, reference, camera_inverse):
    blockers = {tuple((part['x'], part['y'])) for part in level['active_parts'] if part['type'] == 3}
    # The approximate pitch selects repeated block draws before the independent fit.
    candidate_pitch = np.array([5.5459, -5.5459])
    samples = {}
    for draw in empty.strips[0]:
        stride = VERTEX_STRIDES.get(draw.shaders[0])
        source = split_geometry(draw.payload, stride) if stride else None
        if not source or draw.projected is None:
            continue
        xyz, indices = decode_asset_mesh(source[1], source[2], stride)
        if paired_clip_matrix(draw, xyz, indices, 0) is None:
            continue
        world, _ = world_and_clip(draw, xyz, indices, camera_inverse, 0)
        displacement = world[3, :2] - pivot[:2]
        offset = np.rint(displacement / candidate_pitch).astype(int)
        cell = tuple(offset + reference)
        if cell in blockers and np.max(abs(displacement - offset * candidate_pitch)) < 0.0002:
            samples.setdefault(cell, []).append(displacement)
    require(len(samples) >= 24 and len({x for x, _ in samples}) >= 8
            and len({y for _, y in samples}) == 8, 'Insufficient independently located board blocks')
    delta = np.asarray(list(samples)) - reference
    observed = np.asarray([np.median(points, axis=0) for points in samples.values()])
    pitch = (delta * observed).sum(axis=0) / (delta ** 2).sum(axis=0)
    error = np.max(abs(observed - delta * pitch))
    require(error < 0.00003, 'Original blocks do not fit the actor grid')
    return pitch, len(samples), float(error)


def texture_binding(textures, draws, ordinal):
    rows = [row for row in textures['bindings'] if row['strip'] == 0
            and row['draw_ordinal'] == ordinal and row['slot'] == 0]
    require(len(rows) == 1 and rows[0]['status'] == 'verified_base', 'Original base texture is unavailable')
    fetch = tuple(rows[0]['fetch'])
    require(all(texture_state(draw.payload)[0][0] == fetch for draw in draws),
            'Texture fetch changes between poses or strips')
    require(fetch[0] & 0xffffc == 0 and (fetch[3] >> 1) & 0xfff == 0x688,
            'Original actor sampler differs from the supported base sampler')
    record = next(row for row in textures['textures'] if row['file'] == rows[0]['texture'])
    require(Path(record['file']).name == record['file'], 'Expected a local texture filename')
    return record


def export(title, evidence, camera_path, texture_root, output):
    title, output = title.resolve(strict=True), output.resolve()
    require(not output.exists() and not output.is_relative_to(title),
            'Use a fresh output directory outside the original game')
    pose_receipts = load_json(evidence / 'mirror-capture-verification.json')['poses'][:3]
    require([p['pose'] for p in pose_receipts] == ['empty', 'placed-45', 'rotated-135']
            and [p['original_angle'] for p in pose_receipts] == [0, 45, 135]
            and len({(p['pid'], p['cell']) for p in pose_receipts}) == 1, 'Unexpected original pose sequence')
    empty, placed, rotated = [read_pose(evidence, pose) for pose in pose_receipts]
    proof = load_json(evidence / 'mirror-motion-verification.json')
    require(proof['reference_pid'] == placed.pid and proof['reference_frames'] == [placed.frame, rotated.frame]
            and proof['pose_capture_sha256'] == [p['capture_sha256'] for p in pose_receipts[1:]]
            and digest(camera_path.read_bytes()) == proof['reference_camera_sha256']
            and proof['world_axis'] == [0, 0, 1], 'Mirror motion proof is from a different capture')
    reference = np.asarray(proof['cell'])
    require(','.join(map(str, reference)) == pose_receipts[0]['cell'], 'Mirror pivot belongs to a different cell')
    pivot = np.asarray([*proof['world_pivot_xy'], 0.0])
    inverse = np.linalg.inv(load_json(camera_path)['camera'])
    level = read_level(title / 'HardwareCrack/Hack_1_3.crack')
    require(level['grid'] == [10, 8], 'Expected the original Act 13 board')
    pitch, anchors, grid_error = fit_grid(empty, level, pivot, reference, inverse)

    pack = decode_file(title / 'Resource/HardwareCrack/HardwareCrackSet.zig', 'xbox')
    textures = load_json(texture_root / 'texture-manifest.json')
    require(textures['capture_sha256'] == pose_receipts[1]['capture_sha256']
            and textures['pid'] == placed.pid and textures['frame'] == placed.frame,
            'Texture data belongs to a different capture')
    by_band = [{entry['fore_vertex_offset']: entry for entry in proof['draw_bindings'] if entry['strip'] == band}
               for band in (0, 1)]
    require(len(by_band[0]) == 5 and by_band[0].keys() == by_band[1].keys(), 'Expected five paired mirror parts')
    empty_vertices = {digest(source[1]) for draw in empty.strips[0]
                      if (source := split_geometry(draw.payload, 4))}
    library, parts, files = [], [], {}
    full_camera = None
    max_error = 0.0
    for key, first in by_band[0].items():
        entries = [first, by_band[1][key]]
        captured = [(frame, band, frame.strips[band][entry[f'source_{angle}_ordinal'] - 2])
                    for frame, angle in ((placed, 45), (rotated, 135))
                    for band, entry in enumerate(entries)]
        source = split_geometry(captured[0][2].payload, VERTEX_STRIDES[captured[0][2].shaders[0]])
        _, vertices, indices = source
        require(digest(vertices) == first['vertex_sha256'] and digest(indices) == first['index_sha256']
                and first['vertex_sha256'] not in empty_vertices
                and pack[key:key + len(vertices)] == vertices, 'Mirror vertices are not unique to the installed pose')
        index_offset = first['fore_index_offset']
        require(pack[index_offset:index_offset + len(indices)] == indices, 'Mirror index stream differs')
        stride = VERTEX_STRIDES[captured[0][2].shaders[0]]
        xyz, index_list = decode_asset_mesh(vertices, indices, stride)
        uv = decode_base_uv(captured[0][2], vertices)
        require(uv is not None, 'Mirror UVs are unavailable')
        points = np.column_stack((xyz[np.unique(index_list)], np.ones(len(np.unique(index_list)))))
        record = texture_binding(textures, [entry[2] for entry in captured], captured[0][2].ordinal)
        dds = (texture_root / record['file']).read_bytes()
        require(digest(dds) == record['dds_sha256'], 'Mirror DDS differs from the verified import')
        files[record['file']] = dds
        for frame, band, draw in captured:
            other = split_geometry(draw.payload, stride)
            require(other is not None and other[1:] == source[1:]
                    and np.array_equal(decode_base_uv(draw, vertices), uv), 'Mesh or UVs differ between poses')
            world, actual = world_and_clip(draw, xyz, index_list, inverse, frame.lower_offset if band else 0)
            if frame == placed and band == 0:
                reference_world = world
                if full_camera is None:
                    full_camera = np.linalg.solve(world, actual)
            predicted_world = reference_world.copy()
            if frame == rotated:
                yaw = np.array([[0, 1, 0], [-1, 0, 0], [0, 0, 1]])
                predicted_world[:3, :3] = reference_world[:3, :3] @ yaw
                predicted_world[3, :3] = (reference_world[3, :3] - pivot) @ yaw + pivot
            expected = points @ actual
            predicted = points @ predicted_world @ full_camera
            error = (predicted[:, :2] / predicted[:, 3:] - expected[:, :2] / expected[:, 3:]) * np.asarray(OUTPUT_SIZE) / 2
            max_error = max(max_error, float(np.linalg.norm(error, axis=1).max()))
        name = f'fore_{key:08x}'
        bounds = [xyz.min(axis=0).tolist(), xyz.max(axis=0).tolist()]
        library.append(({'mesh': name, 'bounds_xyz': bounds}, xyz, index_list, uv))
        parts.append({'mesh': name, 'texture': record['file'], 'world_at_reference': reference_world.tolist()})
    require(max_error < 0.001, 'Shared mirror projection differs from the original bands')
    model = glb_bytes(library)
    manifest = {'schema': 1, 'reference_cell': reference.tolist(), 'reference_radians': float(np.pi / 4),
                'pivot': pivot.tolist(), 'pitch': pitch.tolist(), 'camera': full_camera.tolist(), 'parts': parts,
                'mesh_sha256': digest(model), 'textures': {name: digest(data) for name, data in files.items()},
                'calibration': {'block_anchors': anchors, 'grid_error_world': grid_error,
                                'pose_error_pixels': max_error, 'frames': [p['frame'] for p in pose_receipts]}}
    output.mkdir(parents=True)
    (output / 'mirror.glb').write_bytes(model)
    for name, data in files.items():
        (output / name).write_bytes(data)
    (output / 'mirror-manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ('title', 'evidence', 'camera', 'textures', 'output'):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    print(json.dumps(export(args.title, args.evidence, args.camera, args.textures, args.output)['calibration']))
