#!/usr/bin/env python3
"""Fail closed when a captured game frame is blank or visibly damaged."""

from __future__ import annotations

import argparse
import json
import sys
from dataclasses import asdict, dataclass
from pathlib import Path

import numpy as np
from PIL import Image


MODES = ("generic", "launcher", "hardware-crack-board")
CONTENT_LEFT = 0.32
CONTENT_RIGHT = 0.74
CONTENT_TOP = 0.20
CONTENT_BOTTOM = 0.78


@dataclass(frozen=True)
class FrameStats:
    width: int
    height: int
    mean_luminance: float
    luminance_sd: float
    dark_fraction: float
    bright_fraction: float
    global_color_bins: int
    content_nonblack_fraction: float
    board_mean_luminance: float
    board_luminance_sd: float
    board_edge_mean: float
    board_color_bins: int


@dataclass(frozen=True)
class Check:
    name: str
    passed: bool
    actual: float | int
    expected: str


def parse_size(value: str) -> tuple[int, int]:
    try:
        width, height = (int(part) for part in value.lower().split("x", 1))
    except (TypeError, ValueError) as exc:
        raise argparse.ArgumentTypeError("expected WIDTHxHEIGHT") from exc
    if width <= 0 or height <= 0:
        raise argparse.ArgumentTypeError("image dimensions must be positive")
    return width, height


def measure_frame(path: Path) -> FrameStats:
    with Image.open(path) as source:
        image = source.convert("RGB")
    rgb = np.asarray(image, dtype=np.float32)
    height, width = rgb.shape[:2]
    luminance = rgb @ np.array((0.2126, 0.7152, 0.0722), dtype=np.float32)

    # Exclude the upper-left diagnostic panel and the edge-mounted controls.
    top = int(height * CONTENT_TOP)
    bottom = int(height * CONTENT_BOTTOM)
    left = int(width * CONTENT_LEFT)
    right = int(width * CONTENT_RIGHT)
    board_luminance = luminance[top:bottom, left:right]
    board_rgb = rgb[top:bottom, left:right]
    if not board_luminance.size:
        raise ValueError("board crop is empty")

    dx = np.abs(np.diff(board_luminance, axis=1)).mean()
    dy = np.abs(np.diff(board_luminance, axis=0)).mean()
    quantized_global = np.unique((rgb.astype(np.uint8) >> 3).reshape(-1, 3), axis=0)
    quantized_board = np.unique(
        (board_rgb.astype(np.uint8) >> 3).reshape(-1, 3), axis=0
    )
    return FrameStats(
        width=width,
        height=height,
        mean_luminance=float(luminance.mean()),
        luminance_sd=float(luminance.std()),
        dark_fraction=float((luminance < 8).mean()),
        bright_fraction=float((luminance > 247).mean()),
        global_color_bins=int(quantized_global.shape[0]),
        content_nonblack_fraction=float(
            (board_rgb.max(axis=2) > 8).mean()
        ),
        board_mean_luminance=float(board_luminance.mean()),
        board_luminance_sd=float(board_luminance.std()),
        board_edge_mean=float((dx + dy) / 2.0),
        board_color_bins=int(quantized_board.shape[0]),
    )


def compare_frames(path: Path, previous_path: Path) -> dict[str, float]:
    with Image.open(path) as source:
        current = np.asarray(source.convert("RGB"), dtype=np.float32)
    with Image.open(previous_path) as source:
        previous = np.asarray(source.convert("RGB"), dtype=np.float32)
    if current.shape != previous.shape:
        raise ValueError(
            f"frame dimensions differ: current={current.shape[1]}x{current.shape[0]} "
            f"previous={previous.shape[1]}x{previous.shape[0]}"
        )

    height, width = current.shape[:2]
    top = int(height * CONTENT_TOP)
    bottom = int(height * CONTENT_BOTTOM)
    left = int(width * CONTENT_LEFT)
    right = int(width * CONTENT_RIGHT)
    delta = np.abs(current[top:bottom, left:right] - previous[top:bottom, left:right])
    if not delta.size:
        raise ValueError("content crop is empty")

    block_size = 24
    block_rows = delta.shape[0] // block_size
    block_columns = delta.shape[1] // block_size
    if not block_rows or not block_columns:
        raise ValueError("content crop is too small for temporal comparison")
    cropped = delta[: block_rows * block_size, : block_columns * block_size]
    block_delta = cropped.reshape(
        block_rows, block_size, block_columns, block_size, 3
    ).mean(axis=(1, 3, 4))
    return {
        "mean_abs_delta": float(delta.mean()),
        "p95_abs_delta": float(np.percentile(delta, 95)),
        "max_block_delta": float(block_delta.max()),
        "changed_block_fraction": float((block_delta > 24.0).mean()),
    }


def evaluate(
    mode: str,
    stats: FrameStats,
    expected_size: tuple[int, int] | None,
) -> list[Check]:
    checks = [
        Check(
            "non_blank",
            stats.mean_luminance >= 5.0 and stats.luminance_sd >= 5.0,
            min(stats.mean_luminance, stats.luminance_sd),
            "mean luminance >= 5 and SD >= 5",
        ),
        Check(
            "non_uniform",
            stats.global_color_bins >= 32,
            stats.global_color_bins,
            ">= 32 three-bit RGB bins",
        ),
        Check(
            "not_overexposed",
            stats.bright_fraction <= 0.80,
            stats.bright_fraction,
            "<= 0.80 pixels above luminance 247",
        ),
        Check(
            "content_present",
            stats.content_nonblack_fraction >= 0.01,
            stats.content_nonblack_fraction,
            ">= 0.01 content-region pixels above channel value 8",
        ),
        Check(
            "content_contrast",
            stats.board_luminance_sd >= 8.0,
            stats.board_luminance_sd,
            "content-region luminance SD >= 8",
        ),
        Check(
            "content_structure",
            stats.board_edge_mean >= 1.0,
            stats.board_edge_mean,
            "content-region adjacent luminance delta >= 1",
        ),
    ]
    if mode == "launcher":
        checks.append(
            Check(
                "launcher_visible",
                stats.dark_fraction <= 0.95 and stats.global_color_bins >= 100,
                min(1.0 - stats.dark_fraction, float(stats.global_color_bins)),
                "dark fraction <= 0.95 and >= 100 bins",
            )
        )
    if mode == "hardware-crack-board":
        checks.extend(
            (
                Check(
                    "board_luminance",
                    20.0 <= stats.board_mean_luminance <= 150.0,
                    stats.board_mean_luminance,
                    "20 <= mean <= 150",
                ),
                Check(
                    "board_contrast",
                    stats.board_luminance_sd >= 25.0,
                    stats.board_luminance_sd,
                    ">= 25",
                ),
                Check(
                    "board_detail",
                    stats.board_edge_mean >= 8.0,
                    stats.board_edge_mean,
                    ">= 8.0 mean adjacent luminance delta",
                ),
                Check(
                    "board_color_diversity",
                    stats.board_color_bins >= 4000,
                    stats.board_color_bins,
                    ">= 4000 three-bit RGB bins",
                ),
                Check(
                    "board_not_washed_out",
                    stats.bright_fraction <= 0.05,
                    stats.bright_fraction,
                    "<= 0.05 pixels above luminance 247",
                ),
            )
        )

    if expected_size is not None:
        checks.insert(
            0,
            Check(
                "expected_size",
                (stats.width, stats.height) == expected_size,
                stats.width * 100000 + stats.height,
                f"{expected_size[0]}x{expected_size[1]}",
            ),
        )
    return checks


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("image", type=Path)
    parser.add_argument("--mode", choices=MODES, default="generic")
    parser.add_argument("--expected-size", type=parse_size)
    parser.add_argument(
        "--previous",
        type=Path,
        help="previous frame from the same stable state for a content-region temporal check",
    )
    parser.add_argument(
        "--max-frame-change-fraction",
        type=float,
        default=0.20,
        help="maximum fraction of 24x24 content blocks whose mean delta exceeds 24",
    )
    parser.add_argument("--json-out", type=Path)
    args = parser.parse_args()
    if not 0.0 <= args.max_frame_change_fraction <= 1.0:
        parser.error("--max-frame-change-fraction must be between 0 and 1")

    try:
        stats = measure_frame(args.image)
        checks = evaluate(args.mode, stats, args.expected_size)
        temporal = None
        if args.previous:
            temporal = compare_frames(args.image, args.previous)
            checks.append(
                Check(
                    "temporal_stability",
                    temporal["changed_block_fraction"]
                    <= args.max_frame_change_fraction,
                    temporal["changed_block_fraction"],
                    f"<= {args.max_frame_change_fraction:.3f} changed content blocks",
                )
            )
    except Exception as exc:  # Keep device scripts fail-closed on decode errors.
        report = {
            "ok": False,
            "mode": args.mode,
            "image": str(args.image),
            "error": f"{type(exc).__name__}: {exc}",
            "checks": [],
        }
        text = json.dumps(report, separators=(",", ":"))
        print(text)
        if args.json_out:
            args.json_out.parent.mkdir(parents=True, exist_ok=True)
            args.json_out.write_text(text + "\n", encoding="utf-8")
        return 1

    failures = [check for check in checks if not check.passed]
    report = {
        "ok": not failures,
        "mode": args.mode,
        "image": str(args.image),
        "stats": asdict(stats),
        "temporal": temporal,
        "checks": [asdict(check) for check in checks],
    }
    text = json.dumps(report, separators=(",", ":"))
    print(text)
    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(text + "\n", encoding="utf-8")
    if failures:
        print(
            "frame gate failed: "
            + ", ".join(
                f"{check.name}={check.actual!r} ({check.expected})"
                for check in failures
            ),
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
