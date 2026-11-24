"""Convert one PS3 PacketAttack DXT5 page to an Xbox Xenos BC2 page.

The probe is deliberately source-preserving.  It reads a raw PS3 GPU stream,
decodes one linear DXT5 page, encodes the pixels as Xenos tiled BC2, and writes
only the requested candidate output.  It does not patch a game tree or alter
the PS3/Xbox source files.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
from pathlib import Path


def _load_probe():
    path = Path(__file__).with_name("texture_block_transcode_probe.py")
    spec = importlib.util.spec_from_file_location("texture_block_transcode_probe", path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def convert(source: Path, offset: int, width: int, height: int, output: Path) -> dict:
    probe = _load_probe()
    payload = source.read_bytes()
    if offset < 0 or offset + ((width + 3) // 4) * ((height + 3) // 4) * 16 > len(payload):
        raise ValueError("PS3 source page exceeds the GPU stream")
    rgba = probe.decode_ps3_dxt5(payload, offset, width, height)
    encoded = probe.encode_xbox_bc2_tiled(rgba, width, height)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(encoded)
    return {
        "source": str(source),
        "source_sha256": hashlib.sha256(payload[offset:offset + len(encoded)]).hexdigest(),
        "source_offset": f"0x{offset:08x}",
        "width": width,
        "height": height,
        "format_in": "PS3 linear DXT5/BC3-compatible",
        "format_out": "Xbox Xenos tiled BC2/DXT2_3 k8in32",
        "output": str(output),
        "output_bytes": len(encoded),
        "output_sha256": hashlib.sha256(encoded).hexdigest(),
        "source_written": False,
        "game_asset_promoted": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--offset", type=lambda value: int(value, 0), required=True)
    parser.add_argument("--width", type=int, required=True)
    parser.add_argument("--height", type=int, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(convert(args.source, args.offset, args.width, args.height, args.output),
                     ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
