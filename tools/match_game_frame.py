#!/usr/bin/env python3
"""Match one image region against a known game-frame reference."""

from __future__ import annotations

import argparse
import json
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np
from PIL import Image


@dataclass(frozen=True)
class MatchResult:
    correlation: float
    mean_abs_difference: float
    roi_left: int
    roi_top: int
    roi_width: int
    roi_height: int


def parse_roi(value: str) -> tuple[int, int, int, int]:
    parts = value.split(",")
    if len(parts) != 4:
        raise argparse.ArgumentTypeError("expected X,Y,WIDTH,HEIGHT")
    try:
        values = tuple(int(part) for part in parts)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("ROI values must be integers") from exc
    left, top, width, height = values
    if min(values) < 0 or width == 0 or height == 0:
        raise argparse.ArgumentTypeError("ROI must be non-negative with positive size")
    return left, top, width, height


def load_luminance(path: Path, size: tuple[int, int]) -> np.ndarray:
    with Image.open(path) as source:
        image = source.convert("RGB")
        if image.size != size:
            image = image.resize(size, Image.Resampling.BILINEAR)
        return np.asarray(image.convert("L"), dtype=np.float32)


def match_frames(
    image_path: Path,
    reference_path: Path,
    roi: tuple[int, int, int, int],
) -> MatchResult:
    with Image.open(image_path) as source:
        size = source.size
    image = load_luminance(image_path, size)
    reference = load_luminance(reference_path, size)
    left, top, width, height = roi
    right = left + width
    bottom = top + height
    if right > size[0] or bottom > size[1]:
        raise ValueError(f"ROI {roi} exceeds image size {size}")

    image_region = image[top:bottom, left:right]
    reference_region = reference[top:bottom, left:right]
    image_values = image_region.ravel()
    reference_values = reference_region.ravel()
    if image_values.std() == 0 or reference_values.std() == 0:
        correlation = 0.0
    else:
        correlation = float(np.corrcoef(image_values, reference_values)[0, 1])
    return MatchResult(
        correlation=correlation,
        mean_abs_difference=float(
            np.abs(image_region - reference_region).mean()
        ),
        roi_left=left,
        roi_top=top,
        roi_width=width,
        roi_height=height,
    )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument(
        "--roi",
        type=parse_roi,
        default=(240, 120, 480, 220),
        help="X,Y,WIDTH,HEIGHT in reference pixels",
    )
    parser.add_argument("--min-correlation", type=float, default=0.90)
    parser.add_argument("--json-out", type=Path)
    args = parser.parse_args()
    if not -1.0 <= args.min_correlation <= 1.0:
        parser.error("--min-correlation must be between -1 and 1")

    try:
        result = match_frames(args.image, args.reference, args.roi)
    except Exception as exc:
        report = {
            "ok": False,
            "image": str(args.image),
            "reference": str(args.reference),
            "error": f"{type(exc).__name__}: {exc}",
        }
        text = json.dumps(report, separators=(",", ":"))
        print(text)
        if args.json_out:
            args.json_out.parent.mkdir(parents=True, exist_ok=True)
            args.json_out.write_text(text + "\n", encoding="utf-8")
        return 1

    report = {
        "ok": result.correlation >= args.min_correlation,
        "image": str(args.image),
        "reference": str(args.reference),
        "min_correlation": args.min_correlation,
        "match": asdict(result),
    }
    text = json.dumps(report, separators=(",", ":"))
    print(text)
    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(text + "\n", encoding="utf-8")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
