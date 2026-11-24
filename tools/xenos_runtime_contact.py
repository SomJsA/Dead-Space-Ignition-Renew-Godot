"""Decode captured Xenos texture pages into a small contact sheet.

The runtime capture hook stores the guest base allocation exactly as it is
seen by the Xenos texture loader.  This inspection tool decodes the common
BC1/BC2/BC3 pages with the same address function used by the transcode probes.
It never edits the game tree or replaces a runtime resource.
"""
from __future__ import annotations

import argparse
import re
import struct
from pathlib import Path

from PIL import Image, ImageDraw


NAME_RE = re.compile(r"xenos_([0-9A-Fa-f]+)_(\d+)x(\d+)_fmt([0-9A-Fa-f]+)_(\d+)\.bin$")


def row(y: int, width_blocks: int, log2_bpp: int) -> int:
    macro = ((y // 32) * (width_blocks // 32)) << (log2_bpp + 7)
    micro = ((y & 6) << 2) << log2_bpp
    return (macro + ((micro & ~0xF) << 1) + (micro & 0xF) +
            ((y & 8) << (3 + log2_bpp)) + ((y & 1) << 4))


def column(x: int, y: int, log2_bpp: int, base: int) -> int:
    macro = (x // 32) << (log2_bpp + 7)
    micro = (x & 7) << log2_bpp
    offset = base + macro + ((micro & ~0xF) << 1) + (micro & 0xF)
    return (((offset & ~0x1FF) << 3) + ((offset & 0x1C0) << 2) +
            (offset & 0x3F) + ((y & 16) << 7) +
            (((((y & 8) >> 2) + (x >> 3)) & 3) << 6))


def swap32(data: bytes) -> bytes:
    return b"".join(data[i:i + 4][::-1] for i in range(0, len(data), 4))


def rgb565(value: int) -> tuple[int, int, int]:
    return ((value >> 11 & 31) * 255 // 31,
            (value >> 5 & 63) * 255 // 63,
            (value & 31) * 255 // 31)


def decode_bc1(block: bytes) -> list[tuple[int, int, int, int]]:
    c0v, c1v = struct.unpack_from("<HH", block)
    c0, c1 = rgb565(c0v), rgb565(c1v)
    if c0v > c1v:
        colors = [c0, c1,
                  tuple((2 * c0[i] + c1[i]) // 3 for i in range(3)),
                  tuple((c0[i] + 2 * c1[i]) // 3 for i in range(3))]
    else:
        colors = [c0, c1, tuple((c0[i] + c1[i]) // 2 for i in range(3)), (0, 0, 0)]
    bits = struct.unpack_from("<I", block, 4)[0]
    return [(*colors[(bits >> (2 * i)) & 3],
             0 if c0v <= c1v and ((bits >> (2 * i)) & 3) == 3 else 255)
            for i in range(16)]


def decode_bc2(block: bytes) -> list[tuple[int, int, int, int]]:
    colors = decode_bc1(block[8:])
    return [(r, g, b, ((block[i // 2] >> (4 * (i & 1))) & 0xF) * 17)
            for i, (r, g, b, _) in enumerate(colors)]


def decode_bc3(block: bytes) -> list[tuple[int, int, int, int]]:
    alpha0, alpha1 = block[0], block[1]
    bits = int.from_bytes(block[2:8], "little")
    if alpha0 > alpha1:
        alphas = [alpha0, alpha1] + [((7 - i) * alpha0 + i * alpha1) // 7 for i in range(1, 7)]
    else:
        alphas = [alpha0, alpha1] + [((5 - i) * alpha0 + i * alpha1) // 5 for i in range(1, 5)] + [0, 255]
    colors = decode_bc1(block[8:])
    return [(r, g, b, alphas[(bits >> (3 * i)) & 7])
            for i, (r, g, b, _) in enumerate(colors)]


def decode_page(raw: bytes, width: int, height: int, fmt: int) -> Image.Image:
    if fmt not in (0x12, 0x13, 0x14):
        raise ValueError(f"format 0x{fmt:02x} is not BC1/BC2/BC3")
    block_bytes = 8 if fmt == 0x12 else 16
    decoder = {0x12: decode_bc1, 0x13: decode_bc2, 0x14: decode_bc3}[fmt]
    bw, bh = width // 4, height // 4
    out = bytearray(width * height * 4)
    for by in range(bh):
        base = row(by, bw, 4)
        for bx in range(bw):
            source = (column(bx, by, 4, base) >> 4) * block_bytes
            block = raw[source:source + block_bytes]
            if len(block) != block_bytes:
                raise ValueError(f"short block at {source:#x}: {len(block)}")
            pixels = decoder(swap32(block))
            for py in range(4):
                for px in range(4):
                    at = ((by * 4 + py) * width + bx * 4 + px) * 4
                    out[at:at + 4] = bytes(pixels[py * 4 + px])
    return Image.frombytes("RGBA", (width, height), bytes(out))


def decode_preview(raw: bytes, width: int, height: int, fmt: int) -> Image.Image:
    """Decode one average-color pixel per BC block for quick atlas triage."""
    if fmt not in (0x12, 0x13, 0x14):
        raise ValueError(f"format 0x{fmt:02x} is not BC1/BC2/BC3")
    block_bytes = 8 if fmt == 0x12 else 16
    decoder = {0x12: decode_bc1, 0x13: decode_bc2, 0x14: decode_bc3}[fmt]
    bw, bh = width // 4, height // 4
    pixels = []
    for by in range(bh):
        base = row(by, bw, 4)
        for bx in range(bw):
            source = (column(bx, by, 4, base) >> 4) * block_bytes
            block = raw[source:source + block_bytes]
            if len(block) != block_bytes:
                raise ValueError(f"short block at {source:#x}: {len(block)}")
            decoded = decoder(swap32(block))
            pixels.append(tuple(sum(p[i] for p in decoded) // 16 for i in range(4)))
    return Image.frombytes("RGBA", (bw, bh), bytes(v for p in pixels for v in p))


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--input", type=Path, required=True)
    ap.add_argument("--output", type=Path, required=True)
    ap.add_argument("--scale", type=int, default=256)
    args = ap.parse_args()
    pages = []
    for path in sorted(args.input.glob("xenos_*x*_fmt*.bin")):
        match = NAME_RE.match(path.name)
        if not match:
            continue
        addr, width, height, fmt_text, size_text = match.groups()
        fmt = int(fmt_text, 16)
        if fmt not in (0x12, 0x13, 0x14):
            continue
        try:
            image = decode_preview(path.read_bytes(), int(width), int(height), fmt)
        except (ValueError, struct.error) as exc:
            print(f"skip {path.name}: {exc}")
            continue
        image.thumbnail((args.scale, args.scale), Image.Resampling.LANCZOS)
        tile = Image.new("RGB", (args.scale, args.scale + 24), "#101820")
        tile.paste(image.convert("RGB"), ((args.scale - image.width) // 2, 0))
        draw = ImageDraw.Draw(tile)
        draw.text((4, args.scale + 4), f"{addr} {width}x{height} f{fmt:02X}", fill="white")
        pages.append(tile)
    cols = 4
    rows = (len(pages) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * args.scale, rows * (args.scale + 24)), "#202830")
    for i, tile in enumerate(pages):
        sheet.paste(tile, ((i % cols) * args.scale, (i // cols) * (args.scale + 24)))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(args.output, quality=88, optimize=True)
    print(f"decoded={len(pages)} output={args.output} bytes={args.output.stat().st_size}")


if __name__ == "__main__":
    main()
