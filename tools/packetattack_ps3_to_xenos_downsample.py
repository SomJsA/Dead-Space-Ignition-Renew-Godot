"""Build a safe 1024² PacketAttack Xbox page from the 2048² PS3 atlas.

This keeps the Xbox guest dimensions unchanged, so it is suitable for the
reversible runtime override hook. It is an A/B quality candidate, not the
final host-side 2x resource promotion.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
from pathlib import Path


def _load(name: str):
    path = Path(__file__).with_name(name + ".py")
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def convert(source: Path, offset: int, output: Path) -> dict:
    probe = _load("texture_block_transcode_probe")
    payload = source.read_bytes()
    rgba = probe.decode_ps3_dxt5(payload, offset, 2048, 2048)
    from PIL import Image

    image = Image.frombytes("RGBA", (2048, 2048), rgba)
    image = image.resize((1024, 1024), Image.Resampling.LANCZOS)
    encoded = probe.encode_xbox_bc2_tiled(image.tobytes(), 1024, 1024)
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(encoded)
    return {
        "source": str(source),
        "source_offset": f"0x{offset:08x}",
        "source_page_bytes": 4194304,
        "output": str(output),
        "output_bytes": len(encoded),
        "output_sha256": hashlib.sha256(encoded).hexdigest(),
        "format_in": "PS3 linear DXT5 2048x2048",
        "format_out": "Xbox Xenos tiled BC2 1024x1024",
        "source_written": False,
        "game_asset_promoted": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--offset", type=lambda value: int(value, 0), default=0x440000)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(convert(args.source, args.offset, args.output), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
