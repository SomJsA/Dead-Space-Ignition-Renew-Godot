"""Prepare local, retired original compositor inputs for the Godot replay."""

from argparse import ArgumentParser
from hashlib import sha256
import json
from pathlib import Path

import numpy as np
from PIL import Image

from replay_android_hwc_composition import (
    can_use_flat_composition, difference, parse, pixel_center_correction, replay,
    texture_coordinate_affine,
)


TEXTURES = ('board', 'distortion', 'glow0', 'glow1', 'glow2')
WINDOW_SCISSOR = (0x2080, 0x2081, 0x2082)  # Offset, top-left, bottom-right.


def sampler(words):
    addressing = [(words[0] >> shift) & 7 for shift in (10, 13)]
    filters = [(words[3] >> shift) & 3 for shift in (19, 21)]
    if not set(addressing) <= {2, 4} or filters != [1, 1]:
        raise ValueError('Expected the original linear clamp sampler')
    return [*addressing, filters[0]]


def save_image(output, name, pixels):
    path = output / f'{name}.png'
    Image.fromarray(pixels).save(path)
    return {'file': path.name, 'sha256': sha256(path.read_bytes()).hexdigest()}


def export(capture, output):
    if output.exists():
        raise ValueError('Choose a fresh output folder for the local image data')
    inputs = parse(capture, write_metadata=False)
    _, registers, fetch, constants, images, reference = inputs
    if registers.get('renderer') != 'guest' or reference.shape != (720, 1280, 4):
        raise ValueError('Expected the ordinary original 1280 by 720 compositor output')
    if tuple(registers[index] for index in WINDOW_SCISSOR) != (0, 0, 0x02D00500):
        raise ValueError('Expected the original full-view compositor rectangle')
    correction = pixel_center_correction(registers)
    height, width, _ = reference.shape
    affine = texture_coordinate_affine(inputs)
    flat = bool(can_use_flat_composition(inputs))
    samplers = {name: sampler(fetch[index]) for index, name in enumerate(TEXTURES)}
    scalars, sampling = replay(inputs, correction, flat=flat)
    tuning = {
        'uv_origin': (affine[2] - correction * (affine[0] + affine[1])).tolist(),
        'uv_horizontal': (affine[0] * width).tolist(),
        'uv_vertical': (affine[1] * height).tolist(),
        'glow0_weight': constants[0][:3].tolist(), 'glow1_weight': constants[1][:3].tolist(),
        'glow2_weight': constants[2][:3].tolist(), 'scene_scale': constants[3][:3].tolist(),
        'scene_bias': constants[4][:3].tolist(), 'saturation': constants[5][:2].tolist(),
        'position_and_board': constants[254][:3].tolist(), 'luma_and_brightness': constants[255].tolist(),
        'flat_composition': flat,
    }
    if not all(np.isfinite(value).all() for value in tuning.values()):
        raise ValueError('Non-finite original compositor constants')
    output.mkdir(parents=True)
    manifest = {
        'schema': 1, 'size': [width, height], 'original_capture_sha256': sha256(capture.read_bytes()).hexdigest(),
        'original_samplers': samplers,
        'textures': {name: save_image(output, name, images[index]) for index, name in enumerate(TEXTURES)},
        'uniforms': tuning, 'reference': save_image(output, 'original-output', reference),
        'scalar_reference': save_image(output, 'scalar-output', scalars),
        'scalar_vs_original': difference(scalars, reference), 'original_distortion': sampling,
    }
    (output / 'composition.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    return manifest


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('capture', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    result = export(args.capture, args.output)
    print(json.dumps(result['scalar_vs_original']))
