"""Prepare a small material atlas from a locally installed Hardware Crack pack."""

from __future__ import annotations

import argparse
from hashlib import sha256
import json
from pathlib import Path

from PIL import Image

from hardwarecrack_texture_match_probe import PROBE, _decode_xbox


PAGE_SIZE = 128
PAGES = (
    ('surface_grain', 0x89A000, 512, '5c07da021720fd719108c62df06a47a7de1a472624828f62811640e90fc522f5'),
    ('circuit_panel', 0xBC2000, 1024, 'cd551b45ff5ab13d1c77840b123f1e339d8f0f94244e3bc81ad47498b6e2686b'),
)


def prepare(title_root: Path, output: Path) -> dict:
    title_root = title_root.resolve(strict=True)
    output = output.resolve()
    if output.is_relative_to(title_root) or output.exists():
        raise ValueError('Choose a fresh output directory outside the installed game')
    pack = title_root / 'Resource/HardwareCrack/HardwareCrackSet.zig'
    payload = PROBE.decode_file(pack, 'xbox')
    atlas = Image.new('RGBA', (PAGE_SIZE * len(PAGES), PAGE_SIZE))
    regions = {}
    for index, (name, offset, dimension, expected_digest) in enumerate(PAGES):
        page = memoryview(payload)[offset:offset + dimension * dimension]
        if sha256(page).hexdigest() != expected_digest:
            raise ValueError(f'The imported texture encoding differs for {name}')
        material = Image.frombytes('RGBA', (dimension, dimension), _decode_xbox(payload, offset, dimension))
        material = material.resize((PAGE_SIZE, PAGE_SIZE), Image.Resampling.LANCZOS)
        left = index * PAGE_SIZE
        atlas.paste(material, (left, 0))
        regions[name] = {'pixels': [left, 0, PAGE_SIZE, PAGE_SIZE], 'page_offset': hex(offset),
                         'page_size': dimension, 'page_sha256': expected_digest}
    output.mkdir()
    image = output / 'hardware-crack-materials.png'
    atlas.save(image, optimize=True)
    receipt = {'source_pack_sha256': sha256(pack.read_bytes()).hexdigest(),
               'atlas': image.name, 'atlas_sha256': sha256(image.read_bytes()).hexdigest(),
               'dimensions': list(atlas.size), 'regions': regions}
    (output / 'material-manifest.json').write_text(json.dumps(receipt, indent=2) + '\n', encoding='utf-8')
    return receipt


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('title_root', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    print(json.dumps(prepare(args.title_root, args.output), indent=2))
