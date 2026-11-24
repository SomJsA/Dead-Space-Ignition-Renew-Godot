"""Exercise the completion ordering against a locally built host-state library."""

from argparse import ArgumentParser
import ctypes
import json
from pathlib import Path
import re
import struct

STATE_SIZE = 1296
BOARD_SIZE = 2592
CELL_OFFSET = STATE_SIZE + 16


def board(session, generation, update, lit=False):
    packet = ctypes.create_string_buffer(BOARD_SIZE)
    struct.pack_into('<IIQQIIIIII', packet, 0, 2, BOARD_SIZE, 0, session, 1, 0,
                     generation, update, 0x81000000 + generation, 0x81000100 + generation)
    struct.pack_into('<II', packet, 64, 1, 1)
    struct.pack_into('<4I', packet, STATE_SIZE, 10, 8, 0, 0)
    for index, tile in ((33, 4), (71, 5)):
        struct.pack_into('<BbBB', packet, CELL_OFFSET + index * 16, tile, -1, lit, 0)
    return packet


def verify(path):
    library = ctypes.CDLL(str(path.resolve(strict=True)))
    attach = library.hleig_act13_attach
    attach.argtypes = []
    attach.restype = ctypes.c_uint64
    detach = library.hleig_act13_detach
    detach.argtypes = [ctypes.c_uint64]
    detach.restype = None
    publish = library.hleig_act13_publish_board
    complete = library.hleig_act13_complete
    read = library.hleig_act13_read_board
    read_latest = library.hleig_act13_read
    publish.argtypes = [ctypes.c_void_p]
    publish.restype = ctypes.c_int
    complete.argtypes = [ctypes.c_uint64, *[ctypes.c_uint32] * 4]
    complete.restype = ctypes.c_int
    for function in (read, read_latest):
        function.argtypes = [ctypes.c_uint64, ctypes.c_void_p]
        function.restype = ctypes.c_int

    session = attach()
    assert session and not attach()
    packet = ctypes.create_string_buffer(BOARD_SIZE)
    assert publish(board(session, 3, 1))
    assert publish(board(session, 3, 2))
    assert read(0, packet)
    _, _, initial, _, phase, reason, generation, step = struct.unpack_from('<IIQQIIII', packet)
    assert (phase, reason, generation, step) == (1, 0, 3, 2)

    assert not complete(session, 3, 0x81000003, 0x81000103, 3)
    assert publish(board(session, 3, 3, True))
    assert not complete(session, 3, 0x81000003, 0x81000103, 2)
    assert not complete(session, 3, 0x81000003, 0x81000103, 5)
    assert not complete(session, 4, 0x81000004, 0x81000104, 4)
    assert complete(session, 3, 0x81000003, 0x81000103, 4)
    assert not publish(board(session, 3, 4))
    assert read_latest(initial, packet)
    assert struct.unpack_from('<II', packet, 24) == (3, 6)

    # Let the producer finish another generation before the first final frame is read.
    assert publish(board(session, 4, 2, True))
    assert complete(session, 4, 0x81000004, 0x81000104, 2)
    assert publish(board(session, 5, 1))
    after = initial
    for phase, reason, generation, step in [(1, 6, 3, 3), (3, 6, 3, 4),
                                             (1, 6, 4, 2), (3, 6, 4, 2),
                                             (1, 0, 5, 1)]:
        assert read(after, packet)
        schema, size, revision, owner_session, *received = struct.unpack_from('<IIQQIIII', packet)
        assert owner_session == session and revision > after
        assert received == [phase, reason, generation, step]
        assert (schema, size) == ((2, BOARD_SIZE) if phase == 1 else (1, STATE_SIZE))
        if phase == 1 and reason == 6:
            assert struct.unpack_from('<B', packet, CELL_OFFSET + 33 * 16 + 2) == (1,)
            assert struct.unpack_from('<B', packet, CELL_OFFSET + 71 * 16 + 2) == (1,)
        after = revision
    assert not read(after, packet)

    assert publish(board(session, 5, 2, True))
    assert complete(session, 5, 0x81000005, 0x81000105, 3)
    detach(session)
    assert read(after, packet)
    assert struct.unpack_from('<I', packet, 24) == (4,)
    fresh = attach()
    assert fresh and fresh != session and not publish(board(session, 6, 1))
    assert read(0, packet) and struct.unpack_from('<QI', packet, 16) == (fresh, 0)
    detach(fresh)
    print('Act 13 completion frames, retirement order, and session cleanup verified')


def verify_trace(path):
    log = path.read_text(encoding='utf-8', errors='replace')
    completion = re.search(r'completion_capture generation=(\d+) epoch=(\d+) '
                           r'board=1 rays=[01] retained=1 receivers=1,1', log)
    draw = re.search(r'HLEIG_ACT13_FINAL_DRAWN scene=([0-9A-F]+) generation=(\d+) update=(\d+)', log)
    retirement = re.search(r'HLEIG_ACT13_COMPLETED scene=([0-9A-F]+) generation=(\d+) last_update=(\d+)', log)
    assert completion and draw and retirement
    assert completion.start() < draw.start() < retirement.start()
    scene, generation, final_step = draw[1], int(draw[2]), int(draw[3])
    completion_step = int(completion[2])
    assert int(completion[1]) == generation
    assert retirement.groups() == (scene, str(generation), str(completion_step))
    assert 0 <= completion_step - final_step <= 1
    for marker, expected in (('HLEIG_ACT13_BOARD ', [[33, 4, True], [71, 5, True]]),
                             ('HLEIG_ACT13_RECEIVERS_DRAWN ', [{'cell': 33, 'active': True},
                                                              {'cell': 71, 'active': True}])):
        records = [json.loads(line.split(marker, 1)[1]) for line in log[:draw.start()].splitlines() if marker in line]
        assert any(row['generation'] == generation and row['update'] == final_step
                   and row['receivers'] == expected for row in records), marker
    return {'scene': scene, 'generation': generation, 'final_board_update': final_step,
            'original_completion_update': completion_step, 'draw_before_retirement': True}


if __name__ == '__main__':
    cli = ArgumentParser(description=__doc__)
    cli.add_argument('library', type=Path)
    cli.add_argument('--trace', type=Path, help='Also verify a hosted Android completion trace')
    options = cli.parse_args()
    verify(options.library)
    if options.trace:
        print(json.dumps(verify_trace(options.trace)))
