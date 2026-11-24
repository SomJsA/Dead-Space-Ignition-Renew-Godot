#!/usr/bin/env python3
"""Find consecutive board draws with matching recorded inputs and Vulkan texture generations."""

import argparse
from collections import Counter, defaultdict
from difflib import SequenceMatcher
import json
from pathlib import Path

from summarize_android_hwc_strip_merge import (
    BOARD_TARGETS,
    DRAW_FIELDS,
    INPUT_FIELDS,
    extent_intersects,
    touches_board,
)
from summarize_android_resolve_coverage import FIELDS, decode_extent, texture_extents


STRIPS = {
    ("00000000", "01700500"): "upper",
    ("01700000", "02D00500"): "lower",
}
ORDER_FIELDS = ("vs", "ps", "prim", "idx", "pm4_draw")
COMPARISON_FIELDS = (*DRAW_FIELDS, *INPUT_FIELDS, "projection", "texture_ranges")


def read_records(path, tag):
    marker = f" {tag}: "
    with path.open(encoding="utf-8", errors="replace") as source:
        for line in source:
            _, found, payload = line.partition(marker)
            if found:
                yield dict(FIELDS.findall(payload.strip()))


def is_board_draw(entry):
    if entry.get("kind") != "draw" or entry.get("rp") != "0000008D":
        return False
    targets = {entry[f"rt{index}"].partition(",")[0] for index in (0, 1)}
    return targets == BOARD_TARGETS


def read_frames(draw_trace, phase_trace):
    expected = {}
    for record in read_records(phase_trace, "HLEIG-PHASE"):
        if record.get("event") == "frame":
            expected[int(record["frame"])] = int(record["draw_raster_entries"])

    events = defaultdict(list)
    for record in read_records(draw_trace, "HLEIG-DRAWID"):
        if "frame" in record:
            events[int(record["frame"])].append(record)

    ordered = []
    report = {}
    for frame, rows in sorted(events.items()):
        counts = Counter(row["kind"] for row in rows)
        strips = {side: [] for side in STRIPS.values()}
        texture_rows = 0
        board_rows = 0
        last_board_event = None
        for offset, row in enumerate(rows):
            kind = row["kind"]
            if is_board_draw(row):
                board_rows += 1
                texture = rows[offset - 1] if offset else {}
                if (texture.get("kind") == "texture_generation"
                        and "pm4_addr" in row and texture.get("pm4_addr") == row["pm4_addr"]
                        and all(field in texture for field in ("complete", "generations", "fixed_state"))):
                    texture_rows += 1
                    side = STRIPS.get((row["win_tl"], row["win_br"]))
                    if side:
                        strips[side].append((offset, row, texture, last_board_event))
                last_board_event = kind
            elif ((kind == "transfer" and touches_board(row))
                    or (kind == "resolve_write" and row.get("cleared") == "true")):
                last_board_event = kind
        complete = (
            counts["draw"] == expected.get(frame) and not counts["truncated"]
            and board_rows > 0 and board_rows == texture_rows == counts["texture_generation"]
            and all(strips.values())
        )
        report[frame] = {
            "complete": complete, "draws": counts["draw"], "expected_draws": expected.get(frame),
            "texture_records": texture_rows, "board_draws": board_rows,
            "strip_draws": {side: len(draws) for side, draws in strips.items()},
            "truncated": counts["truncated"],
        }
        if complete:
            ordered.append((frame, rows, strips))
    return ordered, report


def matching_draws(left, right):
    def signature(draw):
        return tuple(draw[1].get(field) for field in ORDER_FIELDS)

    matcher = SequenceMatcher(None, list(map(signature, left)), list(map(signature, right)),
                              autojunk=False)
    for a, b, count in matcher.get_matching_blocks():
        for step in range(count):
            yield left[a + step], right[b + step]


def resolve_writes(rows):
    return [(index, decode_extent(row["extent"])) for index, row in enumerate(rows)
            if row["kind"] == "resolve_write" and row["copied"] == "true"]


def same_recorded_state(before, after):
    return (before.get("input_complete") == after.get("input_complete") == "1"
            and before.get("texture_ranges_complete") == after.get("texture_ranges_complete") == "1"
            and all(field in before and before[field] == after.get(field)
                    for field in COMPARISON_FIELDS))


def board_depth_layer_state(draw):
    # This captured tuple uses GREATER_OR_EQUAL depth writes and replaces stencil
    # with zero on depth pass. The report still requires a separate blend audit.
    return (draw["cm"] == "0000000F" and draw["ds"] == "00708767"
            and draw["stencil_front"] == draw["stencil_back"] == "00FFFF00")


def compare_strip(older, newer, older_rows, newer_rows, opaque_pairs=None):
    old_writes = resolve_writes(older_rows)
    new_writes = resolve_writes(newer_rows)
    counts = Counter()
    runs = []
    previous = None
    depth_runs = []
    previous_depth = None
    depth_links = {}
    for old, new in matching_draws(older, newer):
        old_offset, old_draw, old_texture, old_predecessor = old
        new_offset, new_draw, new_texture, new_predecessor = new
        counts["ordered_matches"] += 1
        if not same_recorded_state(old_draw, new_draw):
            continue
        counts["matching_inputs_and_ranges"] += 1
        if not old_texture.get("fixed_state") or (
                old_texture["fixed_state"] != new_texture.get("fixed_state")):
            continue
        counts["matching_fixed_state"] += 1
        if old_texture.get("complete") != "1" or new_texture.get("complete") != "1":
            counts["unknown_texture_generations"] += 1
            continue
        if old_texture["generations"] != new_texture["generations"]:
            counts["different_texture_generation"] += 1
            continue
        counts["same_texture_generation"] += 1
        counts["same_generation_indices"] += int(new_draw["idx"])
        extents = [(start, end) for _, _, start, end in texture_extents(new_draw["texture_ranges"])]
        intervening_writes = [span for index, span in old_writes if index > old_offset]
        intervening_writes.extend(span for index, span in new_writes if index < new_offset)
        if any(extent_intersects(extent, output)
               for extent in extents for output in intervening_writes):
            counts["same_generation_overlapping_resolve_range"] += 1
            continue
        counts["same_generation_without_overlapping_resolve_range"] += 1
        counts["indices_without_overlapping_resolve_range"] += int(new_draw["idx"])

        # Every probed board draw has one immediately preceding texture record.
        adjacent = previous == (old_offset - 2, new_offset - 2)
        if not adjacent:
            runs.append({
                "old_start_packet": old_draw["pm4_addr"], "new_start_packet": new_draw["pm4_addr"],
                "old_predecessor": old_predecessor, "new_predecessor": new_predecessor,
                "draws": 0, "indices": 0,
            })
        runs[-1]["draws"] += 1
        runs[-1]["indices"] += int(new_draw["idx"])
        previous = old_offset, new_offset
        shader_pair = f'{new_draw["vs"]}/{new_draw["ps"]}'
        if board_depth_layer_state(new_draw) and (opaque_pairs is None or shader_pair in opaque_pairs):
            if previous_depth != (old_offset - 2, new_offset - 2):
                depth_runs.append({
                    "new_start_packet": new_draw["pm4_addr"],
                    "new_predecessor": new_predecessor, "draws": 0, "indices": 0,
                })
            depth_runs[-1]["draws"] += 1
            depth_runs[-1]["indices"] += int(new_draw["idx"])
            previous_depth = old_offset, new_offset
            depth_links[new_offset] = old_offset
            counts["depth_layer_state_draws"] += 1
            counts["depth_layer_state_indices"] += int(new_draw["idx"])

    return {
        "draw_counts": [len(older), len(newer)], **counts,
        "contiguous_runs": len(runs),
        "largest_runs_by_indices": sorted(runs, key=lambda run: run["indices"], reverse=True)[:5],
        "depth_layer_state_runs": len(depth_runs),
        "largest_depth_layer_state_runs": sorted(depth_runs, key=lambda run: run["indices"],
                                                 reverse=True)[:5],
    }, depth_links


def read_opaque_pairs(path):
    with path.open(encoding="utf-8") as source:
        cache = json.load(source)
    return {
        pair for pair, variants in cache["pipelines"].items() if variants and all(
            row["depth_write"] and row["depth_compare"] == 6 and row["stencil_test"]
            and row["front_stencil_ops"] == row["back_stencil_ops"] == [0, 2, 0, 7]
            and not row["blend_enabled"] and row["rgba_write_mask"] == 15
            for row in variants
        )
    }


def summarize_chain(rows, tracks, strip=None):
    ordinals = {offset: ordinal for ordinal, (offset, *_rest) in enumerate(strip, 1)} if strip else {}
    runs = []
    boundaries = []
    previous = None
    for offset, track in sorted(tracks.items()):
        draw = rows[offset]
        if previous is None or any(new != old + 2 for old, new in zip(previous, track)):
            runs.append({"start_packet": draw["pm4_addr"], "draws": 0, "indices": 0})
            if ordinals:
                boundaries.append({"first_draw": ordinals[offset], "draw_signatures": []})
        runs[-1]["draws"] += 1
        runs[-1]["indices"] += int(draw["idx"])
        if ordinals:
            boundaries[-1]["last_draw"] = ordinals[offset]
            boundaries[-1]["draw_signatures"].append([draw[field] for field in ORDER_FIELDS])
        previous = track
    result = {
        "draws": sum(run["draws"] for run in runs),
        "indices": sum(run["indices"] for run in runs),
        "contiguous_runs": len(runs),
        "largest_runs_by_indices": sorted(runs, key=lambda run: run["indices"], reverse=True)[:5],
    }
    if ordinals:
        result["run_boundaries"] = [
            {**run, **bounds} for run, bounds in zip(runs, boundaries)
        ]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("draw_trace", type=Path)
    parser.add_argument("phase_trace", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--pipeline-state", type=Path)
    parser.add_argument("--include-run-boundaries", action="store_true",
                        help="include each stable run's strip draw ordinals and ordered signatures")
    args = parser.parse_args()

    frames, report = read_frames(args.draw_trace, args.phase_trace)
    opaque_pairs = read_opaque_pairs(args.pipeline_state) if args.pipeline_state else None
    pairs = {}
    chain_start = None
    chains = {}
    chain_tracks = {}
    for (older, old_rows, old_strips), (newer, new_rows, new_strips) in zip(frames, frames[1:]):
        if newer != older + 1:
            chain_start = None
            chain_tracks.clear()
            continue
        if chain_start is None:
            chain_start = older
        pair = {}
        for side in STRIPS.values():
            pair[side], links = compare_strip(old_strips[side], new_strips[side],
                                             old_rows, new_rows, opaque_pairs)
            earlier_tracks = chain_tracks.get(side)
            chain_tracks[side] = {
                new: (old, new) if earlier_tracks is None else (*earlier_tracks[old], new)
                for new, old in links.items() if earlier_tracks is None or old in earlier_tracks
            }
        pairs[f"{older}:{newer}"] = pair
        # Keep the longest contiguous chain ending in this frame.
        if newer - chain_start >= 2:
            chains[f"{chain_start}:{newer}"] = {
                side: summarize_chain(new_rows, tracks,
                                      new_strips[side] if args.include_run_boundaries else None)
                for side, tracks in chain_tracks.items()
            }
    result = {"frames": report, "pairs": pairs, "opaque_pipeline_pairs": (
        sorted(opaque_pairs) if opaque_pairs is not None else None
    ), "opaque_candidate_chains": chains}
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    for pair, sides in pairs.items():
        for side, stats in sides.items():
            print(pair, side, stats.get("same_texture_generation", 0),
                  stats.get("same_generation_without_overlapping_resolve_range", 0),
                  stats.get("indices_without_overlapping_resolve_range", 0),
                  stats["contiguous_runs"])
    if not pairs:
        raise SystemExit("no consecutive independently complete board frames")


if __name__ == "__main__":
    main()
