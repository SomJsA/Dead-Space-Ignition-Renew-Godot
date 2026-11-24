"""Verify that two original draw strips belong to one retired Act 13 frame."""

import argparse
from collections import Counter
from dataclasses import dataclass
import hashlib
import json
import math
from pathlib import Path
import struct


HEADER = struct.Struct('<4s18I')
ROW = struct.Struct('<4I8i2Q6f')
MAX_DRAWS = 512
MAX_STRIP_BYTES = 32 * 1024 * 1024
MAX_INPUT_BYTES = 128 * 1024


@dataclass(frozen=True)
class Draw:
    ordinal: int
    projected: tuple[int, int, int, int] | None
    scissor: tuple[int, int, int, int]
    shaders: tuple[int, int]
    viewport: tuple[float, float, float, float, float, float]
    failure: int
    payload: memoryview


@dataclass(frozen=True)
class Capture:
    pid: int
    frame: int
    upper: int
    lower: int
    witness: int
    completed: int
    source_height: int
    lower_offset: int
    width: int
    height: int
    strips: tuple[tuple[Draw, ...], tuple[Draw, ...]]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def integer(lo, hi):
    return lo | hi << 32


def load_capture(data):
    require(len(data) >= HEADER.size, 'Truncated paired draw header')
    magic, version, pid, width, source_height, height, guard, upper_count, lower_count, *ids = HEADER.unpack_from(data)
    require(magic == b'HPD1' and version == 1, 'Unsupported paired draw header')
    require((width, source_height, height, guard) == (1280, 368, 720, 16), 'Unexpected board extent')
    require(0 < upper_count == lower_count <= MAX_DRAWS, 'Unbalanced draw counts')
    frame, upper, lower, witness, completed = (integer(*ids[index:index + 2]) for index in range(0, len(ids), 2))
    require(pid > 0 and frame > 0 and 0 < upper < lower <= witness <= completed,
            'The two strips and their ordinary resolve did not retire')

    cursor = HEADER.size
    payloads = memoryview(data)
    strips = []
    for strip_index, draw_count in enumerate((upper_count, lower_count)):
        draws = []
        strip_bytes = 0
        for draw_index in range(draw_count):
            require(len(data) - cursor >= ROW.size, 'Truncated draw header')
            ordinal, byte_count, failure, bounds_known, *values = ROW.unpack_from(data, cursor)
            projected = tuple(values[:4]) if bounds_known else None
            scissor = tuple(values[4:8])
            shaders = tuple(values[8:10])
            viewport = tuple(values[10:])
            x, y, w, h = scissor
            require(ordinal == draw_index + 2 and bounds_known in (0, 1), 'Invalid draw sequence or flags')
            require(failure in (0, 1, 2, 3) and bool(byte_count) == (failure == 0),
                    'Draw input outcome contradicts its payload length')
            require(byte_count <= MAX_INPUT_BYTES, 'Draw payload exceeds its size limit')
            require(x >= 0 and y >= (guard if strip_index else 0) and w > 0 and h > 0
                    and x + w <= width and y + h <= source_height, 'Scissor is outside its original strip')
            require(all(math.isfinite(value) for value in viewport) and viewport[2] > 0 and viewport[3] != 0,
                    'Malformed original viewport')
            start = cursor + ROW.size
            cursor = start + byte_count
            strip_bytes += byte_count
            require(cursor <= len(data) and strip_bytes <= MAX_STRIP_BYTES, 'Truncated or oversized draw payload')
            if strip_index:
                require(shaders == strips[0][draw_index].shaders, 'Original shader order differs across strips')
            draws.append(Draw(ordinal, projected, scissor, shaders, viewport, failure, payloads[start:cursor]))
        strips.append(tuple(draws))
    require(cursor == len(data), 'Unexpected bytes after the last draw')
    return Capture(pid, frame, upper, lower, witness, completed, source_height, source_height - guard,
                   width, height, tuple(strips))


def verify_parity(capture, parity):
    require(parity['status'] == 'matched' and parity['mode'] == 1,
            'An independent paired original replay is required')
    require((parity['pid'], parity['frame'], parity['submissions'], parity['ordinary_resolve_submission'])
            == (capture.pid, capture.frame, [capture.upper, capture.lower], capture.witness),
            'Draw and pixel references belong to different retired frames')
    require(parity['shadow_draws_per_strip'] == [len(draws) + 1 for draws in capture.strips],
            'Draw count differs after including the seed draw')
    for key, rows in (('upper', [0, capture.source_height]), ('lower', [capture.source_height, capture.height])):
        region = parity[key]
        require(region['wide_rows'] == rows and region['pixels'] == capture.width * (rows[1] - rows[0])
                and region['pixel_mismatches'] == 0 and region['sample_mismatches_by_channel']
                == {'rgba8': 0, 'depth_sample_float_bits': 0, 'stencil': 0},
                f'Original {key} color, depth and stencil did not match')
    require(parity['original_lower_ordinary_rgba8_mismatches'] == 0
            and parity['original_lower_ordinary_rgba8_texels'] == capture.width * (capture.height - capture.source_height),
            'Ordinary lower pixels did not match')


def compare_mesh_inputs(capture):
    from export_act13_host_geometry import VERTEX_STRIDES, split_geometry, texture_state

    counts = dict.fromkeys((
        'successful_pairs', 'equal_complete_inputs', 'equal_texture_fetch_descriptors',
        'decoded_mesh_pairs', 'equal_vertex_and_index_streams', 'unknown_vertex_layout_pairs',
    ), 0)
    for upper, lower in zip(*capture.strips):
        if upper.failure or lower.failure:
            continue
        counts['successful_pairs'] += 1
        upper_bytes, lower_bytes = bytes(upper.payload), bytes(lower.payload)
        counts['equal_complete_inputs'] += upper_bytes == lower_bytes
        upper_textures, lower_textures = map(texture_state, (upper_bytes, lower_bytes))
        if upper_textures is not None and lower_textures is not None and upper_textures[0] == lower_textures[0]:
            counts['equal_texture_fetch_descriptors'] += 1
        stride = VERTEX_STRIDES.get(upper.shaders[0])
        if stride is None:
            counts['unknown_vertex_layout_pairs'] += 1
            continue
        upper_mesh, lower_mesh = (split_geometry(payload, stride) for payload in (upper_bytes, lower_bytes))
        if upper_mesh is not None and lower_mesh is not None:
            counts['decoded_mesh_pairs'] += 1
            counts['equal_vertex_and_index_streams'] += upper_mesh[1:] == lower_mesh[1:]
    return counts


def read_capture(path):
    limit = HEADER.size + 2 * (MAX_DRAWS * ROW.size + MAX_STRIP_BYTES)
    with path.open('rb') as source:
        data = source.read(limit + 1)
    require(len(data) <= limit, 'Paired capture exceeds its size limit')
    capture = load_capture(data)
    require(path.name == f'hwc-paired-inputs-{capture.pid}-{capture.frame}.hpd',
            'Capture filename disagrees with its frame identity')
    return capture, data


def summarize(path, parity, analyze_mesh_inputs=False):
    capture, data = read_capture(path)
    if parity:
        verify_parity(capture, json.loads(parity.read_text(encoding='utf-8-sig')))
    report = {
        'pid': capture.pid, 'frame': capture.frame, 'submissions': [capture.upper, capture.lower],
        'ordinary_resolve_submission': capture.witness, 'completed_submission': capture.completed,
        'capture_sha256': hashlib.sha256(data).hexdigest(), 'byte_count': len(data),
        'pixel_reference_matched': parity is not None,
        'strips': [
            {'draws': len(draws), 'payload_bytes': sum(len(draw.payload) for draw in draws),
             'input_outcomes': dict(sorted(Counter(draw.failure for draw in draws).items())),
             'visible_rows': [start, end], 'source_to_output_y': offset}
            for draws, (start, end, offset) in zip(capture.strips, (
                (0, capture.source_height, 0),
                (capture.source_height, capture.height, capture.lower_offset),
            ))
        ],
    }
    if analyze_mesh_inputs:
        report['paired_inputs'] = compare_mesh_inputs(capture)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('capture', type=Path)
    parser.add_argument('--parity', type=Path, help='Same-frame report from the independent pixel verifier')
    parser.add_argument('--analyze-mesh-inputs', action='store_true',
                        help='Compare mesh streams and texture bindings using the original geometry reader')
    args = parser.parse_args()
    try:
        print(json.dumps(summarize(args.capture, args.parity, args.analyze_mesh_inputs), indent=2))
    except (KeyError, OSError, ValueError) as error:
        parser.error(str(error))


if __name__ == '__main__':
    main()
