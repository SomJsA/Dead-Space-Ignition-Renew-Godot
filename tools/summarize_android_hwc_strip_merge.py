#!/usr/bin/env python3
"""Pair repeated Hardware Crack draws and report the intervening dependencies."""

import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path
import struct

from summarize_android_resolve_coverage import FIELDS, decode_extent, texture_extents


PROJECTION_FIELDS = (
    "vte", "mode", "window", "x_scale", "x_offset", "y_scale", "y_offset",
    "z_scale", "z_offset", "clip", "vertex",
)
INPUT_FIELDS = ("vfetch", "index_cpu", "vs_const", "ps_const", "tfetch")
DRAW_FIELDS = (
    "vs", "ps", "prim", "idx", "cm", "ds", "stencil_front", "stencil_back",
    "screen_tl", "screen_br", "rt0", "rt1", "pm4_draw",
)
BOARD_TARGETS = {"00688300", "00088000"}


def float32(word):
    return struct.unpack("<f", struct.pack("<I", word))[0]


def sign15(word):
    return ((word & 0x7FFF) ^ 0x4000) - 0x4000


def projection(raw):
    values = dict(zip(PROJECTION_FIELDS, (int(word, 16) for word in raw.split(",")), strict=True))
    scale = [float32(values[f"{axis}_scale"]) if values["vte"] & (1 << (2 * i)) else 1.0
             for i, axis in enumerate("xyz")]
    offset = [float32(values[f"{axis}_offset"]) if values["vte"] & (2 << (2 * i)) else 0.0
              for i, axis in enumerate("xyz")]
    if values["mode"] & (1 << 16):
        offset[0] += sign15(values["window"])
        offset[1] += sign15(values["window"] >> 16)
    state = tuple(values[key] for key in ("vte", "mode", "clip", "vertex"))
    return scale, offset, state


def touches_board(entry):
    return any(entry.get(key, "").partition(",")[0] in BOARD_TARGETS
               for key in ("src", "dst", "host", "rt0", "rt1"))


def extent_intersects(left, right):
    return left[0] < right[1] and right[0] < left[1]


def board_texture_changed(draw, writes):
    extents = [(start, end) for _, _, start, end in texture_extents(draw["texture_ranges"])]
    return any(extent_intersects(extent, write) for extent in extents for write in writes)


def summarize_gap(events):
    attachments = BOARD_TARGETS | {
        entry[key].partition(",")[0]
        for entry in events if entry["kind"] == "transfer" and touches_board(entry)
        for key in ("src", "dst")
    }
    work = []
    for entry in events:
        kind = entry["kind"]
        if kind == "draw":
            if any(entry.get(f"rt{i}", "").partition(",")[0] in attachments for i in range(5)):
                fields = ("vs", "ps", "prim", "idx", "cm", "ds", "rp", "rt0", "rt1",
                          "rt2", "rt3", "rt4", "win_tl", "win_br")
                work.append({"kind": "draw", **{key: entry[key] for key in fields}})
        elif kind in {"resolve", "resolve_write", "transfer"}:
            work.append({key: value for key, value in entry.items() if key != "frame"})
    return work


def summarize_frame(events, expected_draws):
    counts = Counter()
    upper = defaultdict(list)
    lower = defaultdict(list)
    ranges = {}
    strip_runs = []
    for index, entry in enumerate(events):
        kind = entry["kind"]
        counts[kind] += 1
        if kind == "resolve_write" and entry["copied"] == "true":
            ranges[index] = decode_extent(entry["extent"])
        if kind != "draw" or "projection" not in entry:
            continue
        window = entry["win_tl"], entry["win_br"]
        if window == ("00000000", "01700500"):
            side, packets = "upper", upper
        elif window == ("01700000", "02D00500"):
            side, packets = "lower", lower
        else:
            continue
        packets[entry["pm4_addr"]].append(index)
        if not strip_runs or strip_runs[-1]["side"] != side:
            strip_runs.append({"side": side, "begin": index, "end": index, "draws": 0})
        strip_runs[-1]["end"] = index
        strip_runs[-1]["draws"] += 1

    pairs = Counter()
    projection_offsets = Counter()
    for packet in upper.keys() & lower.keys():
        if len(upper[packet]) != 1 or len(lower[packet]) != 1:
            pairs["ambiguous_packets"] += 1
            continue
        first, second = upper[packet][0], lower[packet][0]
        if first >= second:
            pairs["unexpected_order"] += 1
            continue
        pairs["paired_draws"] += 1
        a, b = events[first], events[second]
        properties_equal = all(a.get(key) == b.get(key) for key in DRAW_FIELDS)
        inputs_equal = (a.get("input_complete") == b.get("input_complete") == "1" and
                        all(a[key] == b[key] for key in INPUT_FIELDS))
        pairs["matching_draw_properties"] += properties_equal
        pairs["matching_cpu_visible_inputs"] += inputs_equal
        first_scale, first_off, first_state = projection(a["projection"])
        second_scale, second_off, second_state = projection(b["projection"])
        offset_delta = tuple(x - y for x, y in zip(first_off, second_off))
        projection_offsets[offset_delta] += 1
        same_projection = first_scale == second_scale and first_state == second_state
        pairs["matching_full_projection"] += same_projection and offset_delta == (0, 352, 0)
        color_writes = [span for i, span in ranges.items() if first < i < second]
        texture_coverage_known = all(
            "texture_ranges" in entry and entry.get("texture_ranges_complete") != "0"
            for entry in (a, b)
        )
        texture_changed = texture_coverage_known and any(
            board_texture_changed(entry, color_writes) for entry in (a, b)
        )
        pairs["pairs_without_complete_texture_ranges"] += not texture_coverage_known
        pairs["pairs_with_texture_write_overlap"] += texture_changed
        pairs["pairs_with_board_transfer"] += any(
            event["kind"] == "transfer" and touches_board(event)
            for event in events[first + 1:second]
        )
        pairs["pairs_with_board_clear"] += any(
            event["kind"] == "resolve" and event.get("mode") == "clear" and touches_board(event)
            for event in events[first + 1:second]
        )
        pairs["matching_inputs_and_projection_without_texture_write_overlap"] += (
            properties_equal and inputs_equal and same_projection and offset_delta == (0, 352, 0)
            and texture_coverage_known and not texture_changed
        )

    strip_gaps = []
    for before, after in zip(strip_runs, strip_runs[1:]):
        gap = events[before["end"] + 1:after["begin"]]
        strip_gaps.append({
            "from": before["side"],
            "to": after["side"],
            "work": summarize_gap(gap),
        })
    return {
        "complete": counts["draw"] == expected_draws and not counts["truncated"],
        "expected_draws": expected_draws,
        "event_counts": dict(counts),
        "upper_draws": sum(map(len, upper.values())),
        "lower_draws": sum(map(len, lower.values())),
        "pairs": dict(pairs),
        "projection_offset_deltas": [{"xyz": key, "draws": count}
                                     for key, count in projection_offsets.most_common()],
        "strip_runs": strip_runs,
        "between_strips": strip_gaps,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("draw_trace", type=Path)
    parser.add_argument("phase_trace", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    expected = {}
    frames = defaultdict(list)
    with args.phase_trace.open(encoding="utf-8", errors="replace") as source:
        for line in source:
            if "HLEIG-PHASE: event=frame " in line:
                entry = dict(FIELDS.findall(line.strip()))
                expected[entry["frame"]] = int(entry["draw_raster_entries"])
    with args.draw_trace.open(encoding="utf-8", errors="replace") as source:
        for line in source:
            _, marker, payload = line.partition(" HLEIG-DRAWID: ")
            if marker:
                entry = dict(FIELDS.findall(payload.strip()))
                if "frame" in entry:
                    frames[entry["frame"]].append(entry)
    result = {frame: summarize_frame(rows, expected.get(frame)) for frame, rows in frames.items()}
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    if not any(frame["complete"] and frame["pairs"].get("paired_draws") for frame in result.values()):
        raise SystemExit("no independently complete frame with paired strip draws")
    for frame, data in result.items():
        if data["complete"]:
            print(f"frame {frame}, {data['pairs'].get('paired_draws', 0)} paired draws")


if __name__ == "__main__":
    main()
