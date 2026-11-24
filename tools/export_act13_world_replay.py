"""Export Act 13 camera constants and original ray endpoints for the Godot verifier."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import runpy
import struct

import numpy as np

from export_act13_host_geometry import BASE_UV_SHADER, vertex_constants_offset


WORLD_SHADERS = {BASE_UV_SHADER, 0x5A0221CF9CEC23AF}
VIEWPORT = (1280, 720)
PAIRED_RECORD = re.compile(
    r'^\s*\d+\.\d+\s+(\d+)\s+\d+\s+I\s+HLEIG-HWC-RAYS:\s+'
    r'v=1 generation=(\d+) epoch=(\d+) scene=([0-9A-F]{8}) owner=([0-9A-F]{8}) '
    r'green=(\d+) red=(\d+) words=([a-f0-9]+)$')


def recover_camera(draws):
    estimates = []
    for draw in draws:
        if draw.shaders[0] not in WORLD_SHADERS:
            continue
        offset = vertex_constants_offset(draw.payload)
        if offset is None or offset + 128 > len(draw.payload):
            continue
        # The two audited vertex programs export world = local * c4..c7
        # and clip = local * c0..c3. Recover the shared world-to-clip matrix.
        clip, world = np.frombuffer(draw.payload, dtype='<f4', count=32,
                                   offset=offset).astype(np.float64).reshape(2, 4, 4)
        if (not np.isfinite(world).all() or not np.isfinite(clip).all()
                or not np.allclose(world[:, 3], [0, 0, 0, 1], rtol=0, atol=1e-6)
                or np.linalg.cond(world) > 1e4):
            continue
        estimates.append(np.linalg.solve(world, clip))
    if len(estimates) < 50:
        raise ValueError('Insufficient independent world transforms')
    camera = np.median(estimates, axis=0)
    residual = float(np.max(np.abs(estimates - camera)))
    if residual > 0.00003:
        raise ValueError(f'World transforms do not share a camera: residual {residual}')
    return camera, {'draws': len(estimates), 'maximum_matrix_residual': residual}


def read_paired(lines):
    frames = []
    previous = None
    for line in lines:
        if ' I HLEIG-HWC-RAYS:' not in line:
            continue
        record = PAIRED_RECORD.fullmatch(line)
        if record is None:
            raise ValueError('Malformed or truncated paired ray record')
        pid, generation, epoch = map(int, record.groups()[:3])
        scene, owner = record.groups()[3:5]
        counts = [int(record.group(i)) for i in (6, 7)]
        payload = bytes.fromhex(record.group(8))
        if (not generation or not epoch or not int(scene, 16) or not int(owner, 16)
                or any(not 1 <= count <= 24 for count in counts) or len(payload) != 24 * sum(counts)):
            raise ValueError('Unexpected scene identity or paired ray length')
        if previous is not None and (pid != previous['pid'] or generation < previous['generation']
                or (generation == previous['generation'] and (epoch <= previous['epoch']
                    or scene != previous['scene'] or owner != previous['owner']))):
            raise ValueError('Paired records are not one ordered source process')
        legs = [list(pair) for pair in struct.iter_unpack('>6f', payload)]
        previous = {'pid': pid, 'generation': generation, 'epoch': epoch, 'scene': scene,
                    'owner': owner, 'world': [legs[:counts[0]], legs[counts[0]:]]}
        frames.append(previous)
    if not frames:
        raise ValueError('No complete pairs in source log')
    return frames


def read_sparse(directory, verifier):
    proof = verifier['summarize'](directory)
    pid = proof['pid']
    log = directory / 'visual-authority-live.logcat.txt'
    lines = log.read_text(encoding='utf-8-sig').splitlines()
    captured = verifier['read_geometry'](lines, pid)
    frames = {}
    for line in lines:
        match = verifier['LOG'].fullmatch(line)
        if not match or match[4] != 'beam':
            continue
        fields = dict(verifier['FIELDS'].findall(match[5]))
        emitter, epoch, generation = (int(fields[k]) for k in ('emitter', 'epoch', 'generation'))
        frame = frames.setdefault(epoch, {'pid': pid, 'generation': generation, 'epoch': epoch,
                                          'owner': fields['owner'], 'world': [[], []]})
        if frame['owner'] != fields['owner'] or frame['generation'] != generation:
            raise ValueError('Different owners or generations within one update')
        frame['world'][emitter] = [step['probe_before'] + step['probe_after']
                                   for step in captured[emitter, epoch]['step']]
    selected = {str(min(frames)): 'initial', **{
        str(row['guest_update_epoch']): f"mirror_{row['angle']}"
        for row in proof['same_input_green_rotation']}}
    for index, emitter in enumerate(proof['original_emitters'].values()):
        selected[str(emitter['solved_path_epoch'])] = f'receiver_{index}'
    return [frames[epoch] for epoch in sorted(frames)], selected, log


def project(camera, frame):
    projected = []
    for beam in frame['world']:
        if not beam:
            projected.append([])
            continue
        points = np.asarray(beam, dtype=np.float64).reshape(-1, 3)
        clip = np.column_stack((points, np.ones(len(points)))) @ camera
        if not np.isfinite(clip).all() or np.any(clip[:, 3] < 0.01):
            raise ValueError(f"Invalid coordinates or camera depth at epoch {frame['epoch']}")
        ndc = clip[:, :3] / clip[:, 3, None]
        if (ndc[:, 2] < 0).any() or (ndc[:, 2] > 1).any():
            raise ValueError(f"Unexpected clip extent at epoch {frame['epoch']}")
        xy = (ndc[:, :2] * [1, -1] + 1) * (np.array(VIEWPORT) / 2)
        projected.append(xy.reshape(-1, 4).tolist())
    frame['projected'] = projected
    return frame


def export(evidence, output, route_evidence, paired_log, milestones, camera_output=None, archive_root=None):
    root = archive_root or Path(__file__).resolve().parents[1] / 'out/performance-reset-20261121'
    loader = runpy.run_path(str(root / 'android-board-segment2-tile-inputs-v2/verify-tile-coverage.py'))
    report = loader['load'](evidence / 'prefix-capture-report.json')
    estimates = []
    cameras = []
    for capture in report['captures']:
        camera, stats = recover_camera(loader['load_draws'](evidence, capture))
        estimates.append(camera)
        cameras.append({'frame': capture['frame'], 'pid': capture['pid'], **stats})
    shift = float(np.max(np.abs(estimates - estimates[0])))
    if len(estimates) < 2 or shift > 0.00001:
        raise ValueError('Camera did not match across the archived draws')
    if paired_log:
        source = paired_log
        frames = read_paired(source.read_text(encoding='utf-8-sig').splitlines())
        selected = {str(frames[0]['epoch']): 'initial', str(frames[-1]['epoch']): 'last'}
        if milestones:
            route = json.loads(milestones.read_text(encoding='utf-8-sig'))
            if route['pid'] != frames[0]['pid'] or route['paired_updates'] != len(frames):
                raise ValueError('Milestone report describes another verified capture')
            selected = route['selected']
    else:
        verifier = runpy.run_path(str(root / 'android-act13-gameplay-replay/verify-act13-beams.py'))
        frames, selected, source = read_sparse(route_evidence, verifier)
    receipt = {'viewport': VIEWPORT, 'camera': estimates[0].tolist(), 'camera_captures': cameras,
               'maximum_camera_shift': shift, 'source_sha256': sha256(source.read_bytes()).hexdigest(),
               'source': 'paired_binary32' if paired_log else 'sparse_log_3_decimal',
               'selected': selected, 'frames': [project(estimates[0], frame) for frame in frames]}
    output.write_text(json.dumps(receipt, separators=(',', ':')) + '\n', encoding='utf-8')
    if camera_output:
        projection = {key: receipt[key] for key in ('viewport', 'camera', 'camera_captures', 'maximum_camera_shift')}
        projection['source'] = 'retired_draw_constants'
        camera_output.write_text(json.dumps(projection, separators=(',', ':')) + '\n', encoding='utf-8')
    print(f"Camera from {len(cameras)} captures, {len(frames)} original updates, "
          f"{sum(all(frame['world']) for frame in frames)} full dual-ray updates")


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('camera_evidence', type=Path)
    parser.add_argument('output', type=Path)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument('--route-evidence', type=Path)
    source.add_argument('--paired-log', type=Path)
    parser.add_argument('--milestones', type=Path, help='Optional input-window receipt from paired route verification')
    parser.add_argument('--camera-output', type=Path, help='Optional camera-only calibration for the live host')
    parser.add_argument('--archive-root', type=Path, help='Local evidence archive containing the capture readers')
    args = parser.parse_args()
    if args.milestones and not args.paired_log:
        parser.error('--milestones requires --paired-log')
    export(args.camera_evidence, args.output, args.route_evidence, args.paired_log, args.milestones,
           args.camera_output, args.archive_root)
