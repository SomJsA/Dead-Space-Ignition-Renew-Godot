#!/usr/bin/env python3
"""Summarize HLEIG-PHASE frame records without loading raw log lines twice."""

from __future__ import annotations

import argparse
import collections
import hashlib
import json
import math
import re
import statistics
from pathlib import Path


FRAME_RE = re.compile(
    r"^\d\d-\d\d (?P<time>\d\d:\d\d:\d\d\.\d+).*?"
    r"HLEIG-PHASE: event=frame (?P<body>.*)$"
)
GPU_TIMESTAMP_TAG = "HLEIG-GPU-TIME: "
TOKEN_RE = re.compile(r"(?P<key>[a-z][a-z0-9_]*)=(?P<value>\S+)")

METRICS = (
    "pm4_us",
    "draw_entry_us",
    "rt_update_us",
    "transfer_us",
    "resolve_us",
    "submit_us",
    "present_api_us",
    "present_total_us",
)

COUNTERS = (
    "draw_entries",
    "draw_raster_entries",
    "draw_copy_entries",
    "draw_not_raster_entries",
    "draw_no_raster_out_entries",
    "draw_zero_pitch_entries",
    "draw_no_geometry_entries",
    "draw_fail_entries",
    "rt_updates",
    "transfer_calls",
    "ablated_transfers",
    "resolve_calls",
    "present_calls",
)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def parse_time_ms(value: str) -> float:
    hour, minute, seconds = value.split(":")
    return (int(hour) * 3600 + int(minute) * 60 + float(seconds)) * 1000.0


def percentile(values: list[float], fraction: float) -> float | int | None:
    if not values:
        return None
    ordered = sorted(values)
    index = max(0, min(len(ordered) - 1, math.ceil(len(ordered) * fraction) - 1))
    value = ordered[index]
    return int(value) if float(value).is_integer() else round(value, 3)


def parse_mode_counts(value: str) -> list[int]:
    return [int(part) for part in value.split("/")]


def surface_present_times(source: Path) -> set[int]:
    timestamps = set()
    for line in source.read_text(encoding="utf-8-sig").splitlines():
        fields = line.split()
        if len(fields) == 3:
            timestamp = int(fields[1])
            if 0 < timestamp < (1 << 63) - 1:
                timestamps.add(timestamp)
    return timestamps


def summarize_surface_window(dumps: list[Path]) -> dict[str, object]:
    first = surface_present_times(dumps[0])
    if not first:
        raise ValueError(f"missing initial SurfaceFlinger timestamps in {dumps[0]}")
    current = max(first)
    intervals: list[float] = []
    for dump in dumps[1:]:
        times = surface_present_times(dump)
        if current not in times:
            raise ValueError(f"SurfaceFlinger history has a gap at {dump}")
        for timestamp in sorted(times):
            if timestamp > current:
                intervals.append((timestamp - current) / 1e6)
                current = timestamp
    if not intervals:
        raise ValueError(f"no new SurfaceFlinger frames after {dumps[0]}")
    slow_count = math.ceil(len(intervals) / 100)
    slowest = sorted(intervals, reverse=True)[:slow_count]
    return {
        "intervals": len(intervals),
        "effective_fps": round(1000 * len(intervals) / sum(intervals), 3),
        "frame_interval_ms": {
            "p50": percentile(intervals, 0.50),
            "p95": percentile(intervals, 0.95),
            "p99": percentile(intervals, 0.99),
            "max": percentile(intervals, 1.0),
        },
        "one_percent_low_fps": round(1000 * slow_count / sum(slowest), 3),
        "one_percent_low_sample_count": slow_count,
    }


def summarize_gpu_frames(
    samples: dict[int, list[tuple[int, int, int, bool, int]]],
    timestamp_bits: int,
    period_ns: float,
) -> list[dict[str, int | float]]:
    if not 0 < timestamp_bits <= 64 or not period_ns > 0:
        return []
    mask = (1 << timestamp_bits) - 1
    previous_close: int | None = None
    frames = []
    for frame, submissions in sorted(samples.items()):
        ordered = sorted(submissions)
        first_submission, anchor, _, _, _ = ordered[0]
        last_submission, _, _, closes_frame, _ = ordered[-1]
        first_expected = previous_close + 1 if previous_close is not None else None
        if closes_frame:
            previous_close = last_submission
        if not closes_frame or first_submission != first_expected:
            continue
        if any(submission != first_submission + index or result != 0
               for index, (submission, _, _, _, result) in enumerate(ordered)):
            continue
        intervals = sorted(
            (((start - anchor) & mask), (end - start) & mask)
            for _, start, end, _, _ in ordered
        )
        covered_ticks = 0
        last_end = 0
        for start, duration in intervals:
            end = start + duration
            if end > last_end:
                covered_ticks += end - max(last_end, start)
                last_end = end
        frames.append({
            "frame": frame,
            "submissions": len(ordered),
            "gpu_interval_union_ms": round(covered_ticks * period_ns / 1e6, 3),
            "gpu_first_to_last_ms": round(last_end * period_ns / 1e6, 3),
        })
    return frames


def summarize(source: Path) -> dict[str, object]:
    times: list[float] = []
    frames: list[int] = []
    metrics: dict[str, list[float]] = {name: [] for name in METRICS}
    counters: dict[str, list[int]] = {name: [] for name in COUNTERS}
    transfer_modes: list[list[int]] = []
    properties: dict[str, str] = {}
    gpu_samples: dict[int, list[tuple[int, int, int, bool, int]]] = {}
    gpu_phases: dict[int, dict[str, str]] = {}
    timestamp_bits = 0
    timestamp_period_ns = 0.0

    with source.open("r", encoding="utf-8", errors="replace") as log:
        for line in log:
            if GPU_TIMESTAMP_TAG in line:
                _, _, body = line.partition(GPU_TIMESTAMP_TAG)
                fields = dict(TOKEN_RE.findall(body))
                if body.startswith("init ") and fields.get("result") == "0":
                    timestamp_bits = int(fields["bits"])
                    timestamp_period_ns = float(fields["period_ns"])
                elif body.startswith("phases "):
                    gpu_phases[int(fields["submission"])] = fields
                elif body.startswith("submission="):
                    gpu_samples.setdefault(int(fields["frame"]), []).append((
                        int(fields["submission"]),
                        int(fields["start_tick"]),
                        int(fields["end_tick"]),
                        fields["closes"] == "1",
                        int(fields["result"]),
                    ))
                continue
            match = FRAME_RE.match(line.rstrip("\r\n"))
            if not match:
                continue
            fields = {
                token.group("key"): token.group("value")
                for token in TOKEN_RE.finditer(match.group("body"))
            }
            times.append(parse_time_ms(match.group("time")))
            frames.append(int(fields["frame"]))
            for key in ("requested_present_mode", "effective_present_mode",
                        "draw_ablation", "transfer_ablation_mode"):
                if key in fields:
                    properties[key] = fields[key]
            for key in METRICS:
                if key in fields:
                    metrics[key].append(float(fields[key]))
            for key in COUNTERS:
                if key in fields:
                    counters[key].append(int(fields[key]))
            if "transfer_modes" in fields:
                transfer_modes.append(parse_mode_counts(fields["transfer_modes"]))

    if not frames:
        raise SystemExit(f"no HLEIG-PHASE frame records found in {source}")

    duration_s = (times[-1] - times[0]) / 1000.0
    frame_delta = frames[-1] - frames[0]
    intervals = [times[index] - times[index - 1] for index in range(1, len(times))]

    def metric_summary(values: list[float]) -> dict[str, object]:
        return {
            "p50": percentile(values, 0.50),
            "p95": percentile(values, 0.95),
            "max": int(max(values)) if values else None,
        }

    def counter_summary(values: list[int]) -> dict[str, object]:
        return {
            "p50": int(statistics.median(values)) if values else None,
            "max": max(values) if values else None,
        }

    transfer_mode_summary = []
    for mode in range(10):
        values = [sample[mode] for sample in transfer_modes if len(sample) > mode]
        transfer_mode_summary.append({"mode": mode, **counter_summary(values)})

    summary = {
        "schema_version": 1,
        "source": source.as_posix(),
        "source_bytes": source.stat().st_size,
        "source_sha256": sha256(source).upper(),
        "properties": properties,
        "sample": {
            "records": len(frames),
            "first_frame": frames[0],
            "last_frame": frames[-1],
            "frame_delta": frame_delta,
            "duration_s": round(duration_s, 3),
            "effective_fps": round(frame_delta / duration_s, 3) if duration_s else None,
            "frame_interval_ms": {
                "p50": percentile(intervals, 0.50),
                "p95": percentile(intervals, 0.95),
                "p99": percentile(intervals, 0.99),
                "max": percentile(intervals, 1.0),
            },
        },
        "metrics": {name: metric_summary(values) for name, values in metrics.items()},
        "counters": {name: counter_summary(values) for name, values in counters.items()},
        "transfer_modes": transfer_mode_summary,
    }
    if gpu_samples:
        summary["gpu_timestamps"] = {
            "clock_period_ns": timestamp_period_ns,
            "timestamp_bits": timestamp_bits,
            "submission_records": sum(map(len, gpu_samples.values())),
            "complete_frames": summarize_gpu_frames(
                gpu_samples, timestamp_bits, timestamp_period_ns
            ),
        }
        if gpu_phases:
            summary["gpu_timestamps"]["submission_phases"] = [
                {
                    "submission": submission,
                    "frame": int(fields["frame"]),
                    "closes": fields["closes"] == "1",
                    "boundaries": int(fields["boundaries"]),
                    "valid": fields["valid"] == "1",
                    **{name: float(fields[name]) for name in (
                        "guest_draws_us", "resolve_us", "output_us", "ownership_us",
                        "board_color_us", "board_depth_us", "board_composite_us",
                        "board_pair_ownership_us", "split_color_resolve_us",
                        "depth_atlas_resolve_us", "auxiliary_msaa_us", "final_composition_us",
                    ) if name in fields},
                }
                for submission, fields in sorted(gpu_phases.items())
            ]
    return summary


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--surface-dir", type=Path)
    args = parser.parse_args()
    summary = summarize(args.source)
    if args.surface_dir:
        windows = {}
        for start in sorted(args.surface_dir.glob("*-start.surface.txt")):
            name = start.name.removesuffix("-start.surface.txt")
            end = start.with_name(f"{name}-end.surface.txt")
            between = sorted(args.surface_dir.glob(f"{name}-[0-9][0-9][0-9][0-9].surface.txt"))
            windows[name] = summarize_surface_window([start, *between, end])
        if not windows:
            parser.error(f"no frame windows in {args.surface_dir}")
        summary["surface_windows"] = windows
    args.output.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
