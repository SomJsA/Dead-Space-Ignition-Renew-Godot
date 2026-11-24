"""Measure the narrow live-beam emission from the original half-resolution glow input."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path

import numpy as np
from PIL import Image


VIEWPORT = (1280, 720)
MEASURED_SEGMENTS = {'green': (3, 4, 5), 'red': (2, 3)}


def measure(directory, path, color, channel):
    textures = [directory / f'{color}-{state}/glow0.png' for state in ('unlit', 'lit')]
    images = [np.asarray(Image.open(path).convert('RGB'), dtype=np.int16) for path in textures]
    if any(image.shape != (360, 640, 3) for image in images):
        raise ValueError('The original fine glow must have a 640×360 RGB footprint')
    before, after = images
    delta = (after - before)[:, :, channel]
    y, x = np.mgrid[:360, :640]
    samples = np.stack((x * 2 + 1, y * 2 + 1), axis=-1)
    stages = np.asarray(path['points'], dtype=np.float64).reshape(-1, 2, 2)
    colors = []
    widths = []
    segments = []
    for index in MEASURED_SEGMENTS[color]:
        start, end = stages[index]
        length = np.linalg.norm(end - start)
        if not np.isfinite(length) or length <= 0:
            raise ValueError('Expected a finite segment in the native ray trajectory')
        tangent = (end - start) / length
        normal = np.array([-tangent[1], tangent[0]])
        relative = samples - start
        along = relative @ tangent
        across = relative @ normal
        # Sample straight spans, away from the emitter, mirrors and receiver.
        bright = (abs(across) < 8) & (along > length / 4) & (along < 3 * length / 4) & (delta >= 60)
        pixels = after[bright]
        if len(pixels) < 15:
            raise ValueError('Insufficient independent original emission samples')
        colors.append(pixels)
        width = len(pixels) * 4 / (length / 2)
        widths.append(width)
        segments.append({'segment': index, 'samples': len(pixels), 'width_source_pixels': width})
    return {'rgb': np.median(np.concatenate(colors), axis=0).astype(int).tolist(),
            'width': float(np.median(widths)), 'original_logic_update': path['rendered_step'],
            'glow_source_sha256': [sha256(texture.read_bytes()).hexdigest() for texture in textures],
            'segments': segments}


def export(compositions, paths):
    rays = json.loads(paths.read_text(encoding='utf-8-sig'))
    return {'schema': 1, 'viewport': VIEWPORT,
            'beams': [measure(compositions, rays['green'], 'green', 1),
                      measure(compositions, rays['red'], 'red', 0)]}


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    for arg in ('compositions', 'paths', 'output'):
        parser.add_argument(arg, type=Path)
    args = parser.parse_args()
    result = export(args.compositions, args.paths)
    args.output.write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
    print([(entry['rgb'], round(entry['width'], 3)) for entry in result['beams']])
