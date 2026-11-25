"""Verify same-update Act 13 camera packets and their Android consumer trace."""

from argparse import ArgumentParser
import ctypes
from datetime import datetime
import json
from pathlib import Path
import re
import struct

import numpy as np

from verify_act13_completion_stream import BOARD_SIZE, STATE_SIZE, board, verify_trace

SCENE_SIZE = BOARD_SIZE + 128


def verify_library(path):
    library = ctypes.CDLL(str(path.resolve(strict=True)))
    attach = library.hleig_act13_attach
    attach.argtypes = []
    attach.restype = ctypes.c_uint64
    detach = library.hleig_act13_detach
    detach.argtypes = [ctypes.c_uint64]
    detach.restype = None
    publish = library.hleig_act13_publish_scene
    publish.argtypes = [ctypes.c_void_p]
    complete = library.hleig_act13_complete
    complete.argtypes = [ctypes.c_uint64, *([ctypes.c_uint32] * 4)]
    match_camera = library.hleig_act13_match_camera
    match_camera.argtypes = [ctypes.c_uint64, *([ctypes.c_uint32] * 3), ctypes.c_void_p, ctypes.c_void_p]
    read_update = library.hleig_act13_read_update
    read_update.argtypes = [ctypes.c_uint64, ctypes.c_uint32, ctypes.c_uint32, ctypes.c_void_p]
    note_board_loaded = library.hleig_act13_note_board_loaded
    note_board_loaded.argtypes = [ctypes.c_uint64]
    note_board_loaded.restype = None
    prepare_requested = library.hleig_act13_board_preparation_requested
    prepare_requested.argtypes = [ctypes.c_uint64]
    read = [getattr(library, 'hleig_act13_read' + suffix) for suffix in ('', '_board', '_scene')]
    for function in read:
        function.argtypes = [ctypes.c_uint64, ctypes.c_void_p]

    def camera_board(session, generation, step, pose):
        packet = ctypes.create_string_buffer(SCENE_SIZE)
        ctypes.memmove(packet, board(session, generation, step, lit=True), BOARD_SIZE)
        struct.pack_into('<II', packet, 0, 3, SCENE_SIZE)
        view = np.eye(4, dtype='<f4')
        view[3, 0] = pose
        projection = np.eye(4, dtype='<f4')
        projection[3, 2] = -51.0
        struct.pack_into('<32f', packet, BOARD_SIZE, *view.ravel(), *projection.ravel())
        return packet

    session = attach()
    try:
        assert not prepare_requested(session)
        note_board_loaded(session + 1)
        assert not prepare_requested(session)
        note_board_loaded(session)
        assert prepare_requested(session) and not prepare_requested(session + 1)
        packet = camera_board(session, 3, 6, 1.25)
        invalid = camera_board(session, 3, 6, float('nan'))
        assert not publish(invalid) and publish(packet) and not publish(packet)
        for schema, size, reader in zip((1, 2, 3), (STATE_SIZE, BOARD_SIZE, SCENE_SIZE), read):
            destination = ctypes.create_string_buffer(size)
            assert reader(0, destination)
            assert struct.unpack_from('<II', destination) == (schema, size)
            assert struct.unpack_from('<II', destination, 32) == (3, 6)
            if schema == 3:
                assert destination.raw[BOARD_SIZE:] == packet.raw[BOARD_SIZE:]
        _, _, initial = struct.unpack_from('<IIQ', destination)

        last = camera_board(session, 3, 7, -0.5)
        following = camera_board(session, 4, 1, 7.25)
        assert publish(last)
        old_camera = ctypes.byref(packet, BOARD_SIZE)
        assert match_camera(session, 3, 6, 7, old_camera, destination)
        assert struct.unpack_from('<II', destination, 32) == (3, 6)
        assert destination.raw[BOARD_SIZE:] == packet.raw[BOARD_SIZE:]
        assert not match_camera(session, 3, 7, 7, old_camera, destination)
        assert not match_camera(session + 1, 3, 6, 7, old_camera, destination)
        assert complete(session, 3, 0x81000003, 0x81000103, 8) and publish(following)
        assert not match_camera(session, 3, 6, 7, old_camera, destination)
        assert not match_camera(session, 4, 1, 7, old_camera, destination)
        assert read[2](initial, destination)
        assert destination.raw[BOARD_SIZE:] == last.raw[BOARD_SIZE:]
        _, _, final_revision = struct.unpack_from('<IIQ', destination)
        assert struct.unpack_from('<IIII', destination, 24) == (1, 6, 3, 7)
        assert read[2](final_revision, destination)
        assert struct.unpack_from('<II', destination) == (1, STATE_SIZE)
        assert struct.unpack_from('<IIII', destination, 24) == (3, 6, 3, 8)
        _, _, retired = struct.unpack_from('<IIQ', destination)
        assert read[2](retired, destination)
        assert destination.raw[BOARD_SIZE:] == following.raw[BOARD_SIZE:]

        assert publish(camera_board(session, 4, 2, 7.25))
        assert read_update(session, 4, 1, destination)
        assert struct.unpack_from('<II', destination, 32) == (4, 1)
        assert read_update(session, 4, 2, destination)
        assert struct.unpack_from('<II', destination, 32) == (4, 2)
        assert not read_update(session, 4, 3, destination)
        assert not read_update(session, 3, 7, destination)
        assert not read_update(session + 1, 4, 2, destination)
    finally:
        detach(session)
    assert not prepare_requested(session)
    print('Camera bytes, exact update lookup, legacy readers and final-frame retirement verified')


def verify_camera_trace(path):
    timeline = verify_trace(path)
    marker = 'HLEIG_ACT13_BOARD '
    records = [json.loads(line.split(marker, 1)[1]) for line in
               path.read_text(encoding='utf-8', errors='replace').splitlines() if marker in line]
    assert len(records) >= 10 and {row['generation'] for row in records} == {timeline['generation']}
    assert all(a['update'] < b['update'] for a, b in zip(records, records[1:]))
    for row in records:
        data = bytes.fromhex(row['camera'])
        camera = np.frombuffer(data, dtype='<f4').reshape(2, 4, 4)
        assert np.isfinite(camera).all()
        assert camera[0, 3, 3] == 1.0 and all(camera[1, index, index] > 0 for index in (0, 1))
    poses = len({row['camera'] for row in records})
    assert poses > 2 and any(row['update'] == timeline['final_board_update'] and row['camera']
                             for row in records)
    return {**timeline, 'camera_packets_logged': len(records), 'distinct_camera_poses': poses}


def verify_source_trace(path):
    """Confirm the matrices read on the guest update thread against Null draws."""
    sources, draws = [], []
    for line in path.read_text(encoding='utf-8', errors='replace').splitlines():
        source = re.search(r'HLEIG-HWC-CAMERA: source epoch=(\d+).* globals=([a-f0-9]{832,})$', line)
        draw = re.search(r'HLEIG-HWC-CAMERA: null counter=\d+ draw=72 br=01700500'
                         r'(?: vb=[0-9A-F]{8} size=\d+)? constants=([a-f0-9]{384})$', line)
        if source or draw:
            delta = datetime.strptime(line[:18], '%m-%d %H:%M:%S.%f') - datetime(1900, 1, 1)
            sample_time = delta.total_seconds()
        if source:
            # Only the adjacent matrices are needed. Older diagnostic builds
            # logged more of the graphics globals than logcat could retain.
            view, project = np.frombuffer(bytes.fromhex(source[2][0x240:0x340]), dtype='>f4').reshape(2, 4, 4)
            sources.append((sample_time, view.astype(np.float64) @ project.astype(np.float64)))
        if draw:
            constants = np.frombuffer(bytes.fromhex(draw[1]), dtype='>f4').astype(np.float64).reshape(12, 4)
            draws.append((sample_time, np.linalg.solve(constants[4:8], constants[:4])))
    assert len(sources) >= 60 and len(draws) >= 60
    timestamps = np.asarray([time for time, _ in draws])
    matrices = np.stack([matrix for _, matrix in draws])
    errors = []
    for time, camera in sources:
        if not timestamps[0] + 0.03 <= time <= timestamps[-1] - 0.03:
            continue
        candidates = matrices[np.abs(timestamps - time) < 0.2]
        assert len(candidates) > 0 and np.isfinite(camera).all()
        errors.append(float(np.max(np.abs(candidates - camera), axis=(1, 2)).min()))
    assert len(errors) >= 60 and max(errors) <= 3e-5
    return {'source_updates': len(sources), 'overlapping_source_updates': len(errors),
            'max_camera_error': max(errors), 'null_draws': len(draws)}


if __name__ == '__main__':
    cli = ArgumentParser(description=__doc__)
    cli.add_argument('library', type=Path)
    cli.add_argument('--trace', type=Path)
    cli.add_argument('--source-trace', type=Path)
    args = cli.parse_args()
    verify_library(args.library)
    if args.trace:
        print(json.dumps(verify_camera_trace(args.trace)))
    if args.source_trace:
        print(json.dumps(verify_source_trace(args.source_trace)))
