"""Decode a verified Act 13 slot-15 cubemap from two original Vulkan poses."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path
import re
import struct

import numpy as np

from xenos_block_export import _column, _row


SIZE = 64
FACE_BYTES = SIZE * SIZE * 4
CUBE_BYTES = 6 * FACE_BYTES
CAPTURE_MAX = 16 << 20
HEADER = re.compile(r'HWC-COMPOSITION 1 ([1-4]) ([1-9][0-9]*)')
NAME = re.compile(r'hwc-composition-([1-9][0-9]*)-([1-4])\.bin')
FETCH = (0x80824802, 0x086, 0x1407E03F, 0x01280C14, 3, 0x600)


def load_capture(path, material='pcb'):
    match = NAME.fullmatch(path.name)
    if not match or not 4 < path.stat().st_size <= CAPTURE_MAX + 16388:
        raise ValueError('Expected a bounded original HWC composition capture')
    data = path.read_bytes()
    header_size = struct.unpack_from('<I', data)[0]
    if not 0 < header_size <= 16384:
        raise ValueError('Invalid HWC composition header length')
    contents = memoryview(data)
    header = bytes(contents[4:4 + header_size]).decode('ascii').splitlines()
    identity = HEADER.fullmatch(header[0]) if header else None
    if not identity or identity[1] != match[2] or 'renderer guest' not in header:
        raise ValueError('The diagnostic must capture the independently rendered original game')
    matches = [line.split() for line in header if line.startswith(f'cube {material} ')]
    if len(matches) != 1 or len(matches[0]) != 11:
        raise ValueError(f'Expected one {material} reflection source in the original composition')
    _, _, start, size, submission, *words = matches[0]
    start, size, submission = map(int, (start, size, submission))
    fetch = tuple(int(word, 16) for word in words)
    layout_fetch = (fetch[0], fetch[1] & 0xfff, *fetch[2:])
    body = contents[4 + header_size:]
    if layout_fetch != FETCH or not (start >= 0 and size == CUBE_BYTES
                                     and start + size <= len(body) and submission > 0):
        raise ValueError(f'Unexpected {material} texture layout or copy range')
    raw = bytes(body[start:start + size])
    if not any(raw):
        raise ValueError('The recorded Vulkan texture is empty')
    return int(match[1]), int(identity[2]), int(identity[1]), submission, raw, sha256(data).hexdigest(), fetch


def verified_reflection(first, second, material):
    a, b = (load_capture(path, material) for path in (first, second))
    if not (a[0] == b[0] and a[1] < b[1] and a[2] < b[2] and a[3] < b[3]
            and a[4] == b[4] and a[6] == b[6]):
        raise ValueError(f'The verified poses must agree on the original {material} reflection')
    layout = [_column(x, y, 2, _row(y, SIZE, 2)) // 4 for y in range(SIZE) for x in range(SIZE)]
    if sorted(layout) != list(range(SIZE * SIZE)):
        raise ValueError('Invalid tiled cube face layout')
    # Xenos uses 8in32 endianness followed by the captured z,y,x,w swizzle.
    bgra = np.frombuffer(a[4], dtype=np.uint8).reshape(6, SIZE * SIZE, 4)[:, layout, ::-1]
    rgba = np.ascontiguousarray(bgra[:, :, [2, 1, 0, 3]]).tobytes()
    receipt = {
        'schema': 1, 'size': SIZE, 'sha256': sha256(rgba).hexdigest(),
        'reflection_fetch': list(a[6]), 'source_pid': a[0],
        'source_frames': [a[1], b[1]], 'source_submissions': [a[3], b[3]],
        'source_sha256': [a[5], b[5]], 'source_texture_sha256': sha256(a[4]).hexdigest(),
    }
    return rgba, receipt


def export(first, second, bundle, material='pcb'):
    rgba, receipt = verified_reflection(first, second, material)
    board = json.loads((bundle / 'board-backing.json').read_text(encoding='utf8'))
    if board.get('schema') not in (2, 3) or not any(draw.get('pcb') for draw in board.get('draws', [])):
        raise ValueError('Export the captured PCB material before its reflection texture')
    receipt['board_capture_sha256'] = board['board_capture_sha256']
    name = 'board-pcb-reflection'
    if material == 'component':
        profile = json.loads((bundle / 'component-lighting.json').read_text(encoding='utf8'))
        fetch = profile.get('reflection_fetch', [])
        if profile.get('board_capture_sha256') != board['board_capture_sha256'] or fetch != receipt['reflection_fetch']:
            raise ValueError('Export the captured component material before its reflection texture')
        name = 'component-reflection'
    (bundle / f'{name}.rgba').write_bytes(rgba)
    (bundle / f'{name}.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf8')
    print(json.dumps(receipt))


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for name in ('first', 'second', 'bundle'):
        parser.add_argument(name, type=Path)
    parser.add_argument('--material', choices=('pcb', 'component'), default='pcb')
    options = parser.parse_args()
    export(options.first, options.second, options.bundle, options.material)
