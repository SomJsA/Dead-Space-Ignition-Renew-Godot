"""Verify cabinet constants from a Null Xenos Android route against a native draw."""

from argparse import ArgumentParser
import json
from pathlib import Path
import re
import struct

import numpy as np

from verify_act13_paired_draw_inputs import require

RECORD = re.compile(
    r'^\d\d-\d\d \d\d:\d\d:\d\d\.\d+\s+(\d+)\s+(\d+) I HLEIG-HWC-CAMERA: '
    r'null counter=(\d+) draw=(\d+) br=([0-9A-F]{8})'
    r'(?: vb=[0-9A-F]{8} size=\d+)? constants=([0-9a-f]{384})$', re.M)


def verify(manifest, log):
    cabinet = next(row for row in manifest['layers'] if row['layer'] == 'scan' and row['band'] == 0)
    world = np.asarray(cabinet['source_world'])
    source_clip = np.asarray(cabinet['raw_clip'])
    geometry_count = len(cabinet['indices'])
    transform = np.asarray(cabinet['uv_transform'])
    require('original_starting ui=none gpu=null installed_title=1' in log
            and 'REX_VULKAN: Present' not in log,
            'Expected the hosted route to use Null Xenos')
    matches = RECORD.findall(log)
    require(len(matches) >= 60, 'Too few independent cabinet draws in the Null route')
    require(len({(pid, worker) for pid, worker, *_ in matches}) == 1,
            'Cabinet records differ in process or command worker')
    counters = [int(counter) for _, _, counter, *_ in matches]
    require(all(b > a for a, b in zip(counters, counters[1:])), 'Cabinet counters are out of order')
    frames = []
    for _, _, _, draw, scissor, registers in matches:
        require(int(draw) == geometry_count and scissor == '01700500',
                'Null draw differs from the original cabinet geometry or upper strip')
        values = np.asarray(struct.unpack('>48f', bytes.fromhex(registers))).reshape(12, 4)
        require(np.isfinite(values).all() and np.array_equal(values[4:8], world)
                and np.array_equal(values[8:12, :2], transform[:, :2]),
                'Null draw has different model transforms or UV coefficients')
        frames.append(values)
    states = np.asarray(frames)
    exact = np.all(states[:, :4] == source_clip, axis=(1, 2))
    independent = np.unique(states[:, :4], axis=0).shape[0]
    phase_counts = [len(np.unique(states[:, index, 2])) for index in (8, 11)]
    require(exact.any() and independent > 2 and min(phase_counts) > 2,
            'Live samples must reproduce the reference pose and exhibit real camera and scan motion')
    report = {
        'native_reference_frame': manifest['native_frame'],
        'sample_count': len(matches),
        'first_counter': counters[0],
        'last_counter': counters[-1],
        'expected_index_count': geometry_count,
        'distinct_camera_matrices': independent,
        'exact_native_camera_samples': int(exact.sum()),
        'distinct_mask_phases': phase_counts[0],
        'distinct_scan_phases': phase_counts[1],
    }
    changes = np.max(np.abs(states[:, :4] - source_clip), axis=(1, 2))
    indices = sorted({0, 1, int(np.argmax(changes)), len(states) // 2, len(states) - 1})
    selected = [{'counter': counters[index], 'registers': states[index].tolist()} for index in indices]
    return report, selected


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('manifest', type=Path)
    parser.add_argument('logcat', type=Path)
    parser.add_argument('report', type=Path)
    parser.add_argument('--replay', type=Path)
    args = parser.parse_args()
    report, samples = verify(json.loads(args.manifest.read_text(encoding='utf-8')),
                             args.logcat.read_text(encoding='utf-8', errors='replace'))
    args.report.write_text(json.dumps(report, indent=2) + '\n', encoding='utf-8')
    if args.replay:
        args.replay.write_text(json.dumps(samples, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(report))


if __name__ == '__main__':
    main()
