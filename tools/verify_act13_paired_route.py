"""Check original Act 13 paired ray telemetry against the physical input and save receipts."""

from argparse import ArgumentParser
import json
from math import dist
from pathlib import Path
import re

from export_act13_world_replay import read_paired


FIELDS = re.compile(r'\b([a-z][a-z0-9_]*)=(\S+)')
PAIRED_FINAL_ENDS = [[-2.013, -0.889, 2.390], [-11.322, -24.858, 2.390]]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_json(path):
    return json.loads(path.read_text(encoding='utf-8-sig'))


def verify(directory, package):
    route = directory / 'route'
    signed = read_json(package)
    installed = read_json(route / 'installed-apk.json')
    summary = read_json(route / 'act13-gameplay-summary.json')
    restore = read_json(directory / 'restoration.json')
    require(signed['apk_sha256'].lower() == installed['apk_sha256'].lower()
            == summary['installed_apk_sha256'].lower(), 'No matching installed diagnostic APK receipt')
    require(all(restore[field] for field in ('six_save_hashes_equal', 'properties_restored', 'stopped_and_asleep')),
            'Original APK, device state and save restoration must finish')
    records = [json.loads(line) for line in (route / 'gameplay-input-hwc.jsonl')
               .read_text(encoding='utf-8-sig').splitlines()]
    before = {row['index']: row for row in records if row['phase'] == 'input'}
    after = {row['index']: row for row in records if row['phase'] == 'confirmed'}
    frames = read_paired((directory / 'visual-authority-live.logcat.txt')
                         .read_text(encoding='utf-8-sig').splitlines())
    require(list(before) == list(after) == list(range(1, 38)), 'Original input route did not reach all 37 confirmations')
    require(all(frame['pid'] == summary['pid'] == before[1]['game_pid'] for frame in frames),
            'Ray and input test belong to different processes')
    epochs = {}
    for index, label, angle in ((11, 'mirror_45', 45), (12, 'mirror_135', 135), (37, 'both_receivers', 135)):
        start = dict(FIELDS.findall(before[index]['before']))
        end = dict(FIELDS.findall(after[index]['after']))
        require(before[index]['action']['Angle'] == angle, 'Unexpected mirror input')
        first, last = int(start['guest_update_epoch']), int(end['guest_update_epoch'])
        matching = [frame for frame in frames if frame['generation'] == int(end['generation'])
                    and first < frame['epoch'] <= last]
        require(matching, f'Missing paired world update after step {index}')
        frame = matching[-1]
        rays = frame['world']
        if index in (11, 12):
            require(len(rays[0]) >= 2, 'No reflected green segment')
            start_y, end_y = rays[0][1][1], rays[0][1][4]
            require(end_y > start_y if index == 11 else end_y < start_y, 'Original green reflection points the wrong way')
        else:
            require([len(ray) for ray in rays] == [6, 4], 'Both solved paths were not captured in the same update')
            require(all(dist(leg[3:], succeeding[:3]) <= 1e-5
                        for ray in rays for leg, succeeding in zip(ray, ray[1:])), 'A solved path is disconnected')
            require(all(dist(ray[-1][3:], target) < 0.02 for ray, target in zip(rays, PAIRED_FINAL_ENDS)),
                    'The paired original endpoints are not at the independently recorded receivers')
        epochs[label] = frame['epoch']
    return {'pid': summary['pid'], 'paired_updates': len(frames), 'confirmed_inputs': len(after),
            'selected': {str(frames[0]['epoch']): 'initial', **{str(epoch): label for label, epoch in epochs.items()}},
            'completion_verified': summary['gameplay_verified'],
            'save_verified': summary['save_verified'], 'restoration_verified': True}


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('directory', type=Path)
    parser.add_argument('signed_package', type=Path)
    parser.add_argument('report', type=Path)
    args = parser.parse_args()
    receipt = verify(args.directory, args.signed_package)
    args.report.write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')
    print(json.dumps(receipt, indent=2))
