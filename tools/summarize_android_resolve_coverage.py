#!/usr/bin/env python3
"""Report possible texture readers of guest resolve writes in an ordered Vulkan trace."""

import argparse
from collections import defaultdict
import json
from pathlib import Path
import re

FIELDS = re.compile(r"(\w+)=([^ ]+)")
RESOLVE_RECIPE_FIELDS = (
    "dst", "copy_control", "dest_info", "src_origin", "src_format", "src_msaa",
    "sample_select", "rect_8", "dest_xy_8", "dest_wh_32", "scale",
)
RESOLVE_OWNER_FIELDS = ("owners", "native_2x", "first_owner", "first_span")


def decode_extent(value):
    address, length = value.split("/")
    start = int(address, 16)
    return start, start + int(length, 16)


def texture_extents(value):
    if value == "none":
        return
    for binding in value.split(","):
        index, base, mips = binding.split(":")
        for kind, span in (("base", base), ("mips", mips)):
            address, length = span.split("+")
            if int(length, 16):
                yield int(index), kind, *decode_extent(f"{address}/{length}")


def summarize(lines):
    intervals = []
    pending = {}
    last_frame = None
    frames = defaultdict(lambda: {"draws": 0, "texture_diagnostics": 0, "truncated": False})
    writes = []
    reads = []
    for line in lines:
        _, marker, payload = line.partition(" HLEIG-DRAWID: ")
        if not marker:
            continue
        entry = dict(FIELDS.findall(payload.strip()))
        kind = entry.get("kind")
        if kind not in {"resolve", "resolve_owners", "resolve_write", "draw", "truncated"}:
            continue
        frame = int(entry["frame"])
        if frame != last_frame:
            if last_frame is not None and (frame != last_frame + 1 or frames[last_frame]["truncated"]):
                intervals.clear()
            pending.clear()
            last_frame = frame
        row = frames[frame]
        if kind == "truncated":
            row["truncated"] = True
        elif kind == "resolve" and entry.get("mode") == "copy":
            pending[frame] = entry
        elif kind == "resolve_owners":
            request = pending.get(frame)
            if request is None or any(request[field] != entry[field]
                                      for field in ("tiles", "row", "rows", "pitch")):
                raise ValueError(f"unpaired resolve ownership in frame {frame}")
            request.update({field: entry[field] for field in RESOLVE_OWNER_FIELDS if field in entry})
        elif kind == "resolve_write":
            request = pending.pop(frame, None)
            if request is None or request["extent"] != entry["extent"]:
                raise ValueError(f"unpaired resolve write in frame {frame}")
            start, end = decode_extent(entry["extent"])
            if entry["copied"] != "true" or end <= start:
                continue
            write_id = len(writes)
            write = {
                "id": write_id,
                "frame": frame,
                "start": start,
                "end": end,
                "shader": int(request["shader"]),
                "base_tiles": int(request["tiles"]),
                "row_tiles": int(request["row"]),
                "rows": int(request["rows"]),
                "pitch": int(request["pitch"]),
                "cleared": entry["cleared"] == "true",
            }
            if "copy_control" in request:
                write["recipe"] = {field: request[field] for field in RESOLVE_RECIPE_FIELDS}
            if "owners" in request:
                write["source_ownership"] = {
                    field: request[field] for field in RESOLVE_OWNER_FIELDS if field in request
                }
            writes.append(write)
            retained = []
            for old_start, old_end, old_id in intervals:
                if old_end <= start or old_start >= end:
                    retained.append((old_start, old_end, old_id))
                else:
                    if old_start < start:
                        retained.append((old_start, start, old_id))
                    if end < old_end:
                        retained.append((end, old_end, old_id))
            intervals = [*retained, (start, end, write_id)]
        elif kind == "draw":
            row["draws"] += 1
            if "texture_ranges" not in entry:
                continue
            row["texture_diagnostics"] += 1
            for slot, part, start, end in texture_extents(entry["texture_ranges"]):
                for writer_start, writer_end, write_id in intervals:
                    left, right = max(start, writer_start), min(end, writer_end)
                    if left < right:
                        reads.append({
                            "write_id": write_id,
                            "frame": frame,
                            "draw": row["draws"],
                            "packet": entry.get("pm4_addr"),
                            "viewport_scissor": [
                                entry.get("screen_tl"), entry.get("screen_br"),
                                entry.get("win_tl"), entry.get("win_br"),
                            ],
                            "pass": entry["rp"],
                            "targets": [entry.get(f"rt{target}") for target in range(5)],
                            "shadow": int(entry.get("hwc_shadow", 0)),
                            "texture_slot": slot,
                            "texture_part": part,
                            "overlap": [left, right],
                        })
    return {"frames": dict(frames), "writes": writes, "possible_reads": reads}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    with args.trace.open(encoding="utf-8", errors="replace") as log:
        report = summarize(log)
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f'{len(report["writes"])} resolve writes, {len(report["possible_reads"])} possible readers')


if __name__ == "__main__":
    main()

