"""Extract the Act 13 cabinet from one same-frame native draw ledger."""

from argparse import ArgumentParser
import json
from pathlib import Path
import struct

import numpy as np

from decode_act13_hud_draws import read_draws
from export_act13_host_geometry import (
    decode_asset_mesh, digest, paired_projection, split_geometry, texture_state, vertex_constants_offset,
)
from export_act13_host_textures import locate_pack, locate_texture, tiled_bc_dds
from fore_asset_probe import decode_file
from verify_act13_paired_draw_inputs import require

LAYERS = {
    (0xDCCEB8B01F337CF1, 0x2A1D9233CFC38F32): ('rail', 0x30, 20, 8, [0, 4, 5, 10, 204, 255]),
    (0x9A67C55A42E9936D, 0x0F3FED08CBF5273E): ('shade', 0x43180, 20, 8,
        [4, 5, 10, 20, 56, 57, 58, 64, 65, 66, 72, 73, 80, 81, 88, 89, 204, 255]),
    (0x6445E968E1716F8C, 0xCDE8CAF5A0104336): ('scan', 0x42B60, 28, 13,
        [0, 4, 5, 10, 204, 205, 206, 255]),
}

# Guest layout from GetGuestTextureLayout for the two captured fetch words.
MASK_MIPS = [(0, 0, 0, 128), (0, 0, 0, 64)]
MASK_MIPS += [(32768 + 16384 * i, 0, 0, 32) for i in range(8)]
STRIPE_MIPS = [(0, 0, 0, 32), (0, 0, 0, 32)]
STRIPE_MIPS += [(8192, x, y, 32) for x, y in [(4, 0), (2, 0), (1, 0), (0, 2), (0, 1)]]
SCAN_TEXTURES = {
    0: ('cabinet-mask.dds', 0x142E000, 0x10000, 0x28000, (512, 64), 20, MASK_MIPS),
    1: ('cabinet-stripes.dds', 0x1466000, 0x2000, 0x4000, (64, 64), 18, STRIPE_MIPS),
}


def registers(draw, start, count):
    return np.frombuffer(draw.payload, dtype='<f4', count=count * 4, offset=start).reshape(-1, 4)


def scan_textures(draw, pack, metadata, pack_base):
    payloads = {}
    fetches, _ = texture_state(draw.payload)
    require(fetches.keys() == SCAN_TEXTURES.keys(), 'Expected the original cabinet mask and stripe bindings')
    for slot, fetch in fetches.items():
        leaf, base, gap, extent, (width, height), fmt, layout = SCAN_TEXTURES[slot]
        fetch_size = ((fetch[2] & 8191) + 1, ((fetch[2] >> 13) & 8191) + 1)
        require((fetch[1] & 0xfffff000) - pack_base == base
                and (fetch[5] & 0xfffff000) - pack_base == base + gap
                and fetch_size == (width, height) and fetch[1] & 63 == fmt
                and locate_texture(metadata, base, fetch) is not None,
                'Unexpected original cabinet texture allocation')
        end = base + gap + extent
        require(struct.pack('>I', end) in metadata, 'Cabinet mip extent differs from the next original allocation')
        payload, levels = tiled_bc_dds(pack, base, base + gap, end, width, height, fmt, layout)
        payloads[leaf] = (payload, len(levels) - 1)
    return payloads


def decode_layer(draw, band, blend, pack, pack_base):
    layer, offset, stride, vs_count, ps_order = LAYERS[draw.shaders]
    data = split_geometry(draw.payload, stride)
    if data is None or data[0] - pack_base != offset:
        return None
    _, vertices, index_bytes = data
    require(memoryview(pack)[offset:offset + len(vertices)] == vertices,
            'Cabinet vertices do not match their original FORE allocation')
    xyz, indices = decode_asset_mesh(vertices, index_bytes, stride)
    projected = paired_projection(draw, xyz, indices, band * 352)
    if projected is None or not all(projected[1][2:]):
        return None
    first = vertex_constants_offset(draw.payload)
    vertex_constants = registers(draw, first, vs_count)
    pixel_constants = dict(zip(ps_order, registers(draw, first + vs_count * 16 + 32, len(ps_order))))
    depth = struct.unpack_from('<I', draw.payload, len(draw.payload) - 36)[0]
    expected = {'rail': (0x10001, 0x708767), 'shade': (0x07060706, 0x708763), 'scan': (0x01060106, 0x708763)}
    require((blend, depth) == expected[layer] and not np.any(pixel_constants[4][2:]),
            'Original cabinet blend, depth, or fog state differs from the captured contract')
    colors = np.ndarray((len(xyz), 4), dtype='u1', buffer=vertices, offset=16, strides=(stride, 1))
    row = {'layer': layer, 'band': band, 'clip': projected[0], 'bounds': projected[1],
           'positions': xyz.tolist(), 'indices': indices.tolist(), 'colors': colors.tolist(),
           'source_world': vertex_constants[4:8].tolist()}
    if layer == 'scan':
        coords = np.ndarray((len(xyz), 4), dtype='>f2', buffer=vertices, offset=20, strides=(stride, 2))
        require(np.isfinite(coords).all(), 'Invalid original cabinet UVs')
        row.update(uv=coords.astype('<f4').tolist(),
                   uv_transform=vertex_constants[8:12].tolist(), raw_clip=vertex_constants[:4].tolist(),
                   stripe_gain=float(pixel_constants[204][3]), mask_gain=float(pixel_constants[205][3]),
                   opacity=float(pixel_constants[206][3]), brightness=float(pixel_constants[0][1]))
    else:
        rgba = pixel_constants[204]
        require(layer == 'rail' or not np.any(rgba[:3]), 'Original cabinet shade was expected to be black')
        row['tint'] = rgba.tolist()
        if layer == 'rail':
            row['brightness'] = float(pixel_constants[0][1])
    return row


def export(title, ledger, frame, output):
    require(not output.exists() and not output.resolve().is_relative_to(title.resolve()),
            'Use a fresh directory outside the original title')
    path = title / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    pack, metadata = (decode_file(file, 'xbox') for file in (path, path.with_suffix('.zif')))
    captured = list(read_draws(ledger, frame))
    base, _, _ = locate_pack(pack, (draw for _, _, _, _, draw in captured))
    layers, assets = [], {}
    for band, blend, _, _, draw in captured:
        if draw.shaders not in LAYERS:
            continue
        row = decode_layer(draw, band, blend, pack, base)
        if row is not None:
            layers.append(row)
            if row['layer'] == 'scan' and not assets:
                assets = scan_textures(draw, pack, metadata, base)
    require([(row['layer'], row['band']) for row in layers] ==
            [(part, band) for band in range(2) for part in ('rail', 'shade', 'scan')],
            'Original cabinet draws must be present and ordered in both strips')
    output.mkdir(parents=True)
    textures = {}
    for leaf, (payload, mips) in assets.items():
        (output / leaf).write_bytes(payload)
        textures[leaf] = {'sha256': digest(payload), 'mips': mips}
    manifest = {'schema': 1, 'native_frame': frame, 'source_sha256': digest(ledger.read_bytes()),
                'layers': layers, 'textures': textures}
    (output / 'cabinet.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('title', type=Path)
    parser.add_argument('ledger', type=Path)
    parser.add_argument('frame', type=int)
    parser.add_argument('output', type=Path)
    export(**vars(parser.parse_args()))
