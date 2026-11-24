#!/usr/bin/env python3
"""Summarize HLEIG-DRAWID logcat records without loading event bodies twice."""

from __future__ import annotations

import argparse
import collections
import hashlib
import json
import re
from pathlib import Path


EVENT_RE = re.compile(
    r"^\d\d-\d\d (?P<time>\d\d:\d\d:\d\d\.\d+).*?"
    r"HLEIG-DRAWID: kind=(?P<kind>draw|transfer|resolve|truncated) (?P<body>.*)$"
)
TOKEN_RE = re.compile(r"(?P<key>[a-z][a-z0-9_]*)=(?P<value>\S+)")
TIME_RE = re.compile(r"^\d\d-\d\d (?P<time>\d\d:\d\d:\d\d\.\d+)")
FRAME_SUFFIX_RE = re.compile(r" frame=\d+$")
PHASE_FRAME_RE = re.compile(r"HLEIG-PHASE: event=frame frame=\d+ .*")
PM4_WRITER_RE = re.compile(
    r"HLEIG-HWC-PM4: kind=(writer|scene|submit|ib_writer|ring_publish|ring_ib|ring_stack"
    r"|record|recording_anchor) (.*)$"
)
BOARD_SCISSORS = {
    ("00000000", "01700500"): "upper",
    ("01700000", "02D00500"): "lower",
}
DRAW_PAIR_KEYS = (
    "vs", "ps", "prim", "idx", "cm", "ds", "stencil_front", "stencil_back",
)
LEASE_KEY_FIELDS = ("vs", "ps", "prim", "idx", "cm", "ds", "rp",
                    "rt0", "rt1", "rt2", "rt3", "rt4")
LEASE_ABI_V1_CAPACITY = 16
PM4_KEY_FIELDS = ("pm4_addr", "pm4_header", "pm4_draw")
DEPENDENCY_KEYS = (
    "vfetch", "index_addr", "index_dma", "index_cpu", "vs_const", "ps_const",
    "tfetch", "viewport",
)


def parse_fields(body: str) -> dict[str, str]:
    return {match.group("key"): match.group("value") for match in TOKEN_RE.finditer(body)}


def parse_int(value: str | None) -> int | None:
    if value is None:
        return None
    try:
        return int(value, 10)
    except ValueError:
        return None


def normalize_draw(fields: dict[str, str], raw: str) -> dict[str, object]:
    return {
        "vertex_shader": fields.get("vs"),
        "pixel_shader": None if fields.get("ps") == "NULL" else fields.get("ps"),
        "primitive": parse_int(fields.get("prim")),
        "index_count": parse_int(fields.get("idx")),
        "color_mask": fields.get("cm"),
        "depth_stencil": fields.get("ds"),
        "depth_test": parse_int(fields.get("zen")),
        "depth_write": parse_int(fields.get("zw")),
        "stencil": parse_int(fields.get("st")),
        "render_pass_key": fields.get("rp"),
        "pitch_pixels": parse_int(fields.get("pitch_px")),
        "pitch_tiles_at_32bpp": parse_int(fields.get("pitch_tiles32")),
        "path": fields.get("path"),
        "attachments": [fields.get(f"rt{index}", "none") for index in range(5)],
        "screen_scissor": [fields.get("screen_tl"), fields.get("screen_br")],
        "window_scissor": [fields.get("win_tl"), fields.get("win_br")],
        "stencil_reference_and_masks": [fields.get("stencil_front"), fields.get("stencil_back")],
        "_identity": raw,
    }


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def summarize(source: Path) -> dict[str, object]:
    counts: collections.Counter[str] = collections.Counter()
    draw_counts: collections.Counter[str] = collections.Counter()
    draw_values: dict[str, dict[str, str]] = {}
    transfer_identities: set[str] = set()
    resolve_identities: set[str] = set()
    transfer_modes: collections.Counter[int] = collections.Counter()
    resolve_modes: collections.Counter[str] = collections.Counter()
    frame_counts: dict[int, collections.Counter[str]] = {}
    first_time: str | None = None
    last_time: str | None = None

    with source.open("r", encoding="utf-8", errors="replace") as log:
        for line in log:
            time_match = TIME_RE.match(line)
            if time_match:
                if first_time is None:
                    first_time = time_match.group("time")
                last_time = time_match.group("time")

            match = EVENT_RE.match(line.rstrip("\r\n"))
            if not match:
                continue
            kind = match.group("kind")
            body = match.group("body")
            fields = parse_fields(body)
            frame = parse_int(fields.get("frame"))
            if frame is not None:
                frame_counts.setdefault(frame, collections.Counter())[kind] += 1
            if kind == "truncated":
                continue
            body = FRAME_SUFFIX_RE.sub("", body)
            counts[kind] += 1
            if kind == "draw":
                draw_counts[body] += 1
                draw_values.setdefault(body, fields)
            elif kind == "transfer":
                transfer_identities.add(body)
                mode = parse_int(fields.get("mode"))
                if mode is not None:
                    transfer_modes[mode] += 1
            else:
                resolve_identities.add(body)
                resolve_modes[fields.get("mode", "unknown")] += 1

    if not counts["draw"]:
        raise SystemExit(f"no HLEIG-DRAWID draw records found in {source}")

    top_draws = []
    for identity, count in draw_counts.most_common(32):
        event = normalize_draw(draw_values[identity], identity)
        event.pop("_identity")
        event["occurrences"] = count
        top_draws.append(event)

    vertex_shaders = collections.Counter(
        value.get("vs", "unknown") for value in draw_values.values()
    )
    pixel_shaders = collections.Counter(
        value.get("ps", "unknown") for value in draw_values.values()
    )
    return {
        "schema_version": 1,
        "source": source.as_posix(),
        "source_bytes": source.stat().st_size,
        "source_sha256": sha256(source).upper(),
        "wall_clock": {
            "first_timestamp": first_time,
            "last_timestamp": last_time,
            "note": "Wall time is captured by logcat; use the external probe window for duration.",
        },
        "frames": [
            {
                "index": frame,
                "draw": events["draw"],
                "transfer": events["transfer"],
                "resolve": events["resolve"],
                "truncated": bool(events["truncated"]),
            }
            for frame, events in sorted(frame_counts.items())
        ],
        "counts": {
            "draw": counts["draw"],
            "transfer": counts["transfer"],
            "resolve": counts["resolve"],
            "unique_draw_identities": len(draw_counts),
            "unique_transfer_identities": len(transfer_identities),
            "unique_resolve_identities": len(resolve_identities),
        },
        "unique_vertex_shaders": [
            {"hash": name, "distinct_draw_identities": count}
            for name, count in sorted(vertex_shaders.items())
        ],
        "unique_pixel_shaders": [
            {"hash": name, "distinct_draw_identities": count}
            for name, count in sorted(pixel_shaders.items())
        ],
        "transfer_modes": [
            {"mode": mode, "records": count} for mode, count in sorted(transfer_modes.items())
        ],
        "resolve_modes": [
            {"mode": mode, "records": count} for mode, count in sorted(resolve_modes.items())
        ],
        "top_draw_identities": top_draws,
        "constraints": {
            "probe_is_decision_free": True,
            "logcat_overhead_changes_performance": True,
            "not_a_performance_baseline": True,
        },
    }


def load_raster_counts(phase_log: Path) -> dict[int, int]:
    raster_counts: dict[int, int] = {}
    with phase_log.open("r", encoding="utf-8", errors="replace") as log:
        for line in log:
            match = PHASE_FRAME_RE.search(line)
            if match:
                fields = parse_fields(match.group())
                raster_counts[int(fields["frame"])] = int(fields["draw_raster_entries"])
    return raster_counts


def board_strip(fields: dict[str, str]) -> str | None:
    if (fields.get("rp") == "0000008D" and fields.get("rt0", "").startswith("00688300,")
            and fields.get("rt1", "").startswith("00088000,")):
        return BOARD_SCISSORS.get((fields.get("win_tl"), fields.get("win_br")))
    return None


def compare_board_dependencies(source: Path, phase_log: Path) -> dict[str, object]:
    raster_counts = load_raster_counts(phase_log)

    frames: dict[int, list[tuple[str, dict[str, str]]]] = collections.defaultdict(list)
    with source.open("r", encoding="utf-8", errors="replace") as log:
        for line in log:
            match = EVENT_RE.match(line.rstrip("\r\n"))
            if match:
                fields = parse_fields(match.group("body"))
                frame = parse_int(fields.get("frame"))
                if frame is not None and frame in raster_counts:
                    frames[frame].append((match.group("kind"), fields))

    results = []
    for frame, events in sorted(frames.items()):
        draws: dict[str, list[tuple[int, dict[str, str]]]] = {"upper": [], "lower": []}
        resolves = []
        counts = collections.Counter(kind for kind, _ in events)
        for ordinal, (kind, fields) in enumerate(events):
            if kind == "draw":
                scissor = board_strip(fields)
                if scissor:
                    draws[scissor].append((ordinal, fields))
            elif kind == "resolve" and fields.get("mode") == "copy":
                start, size = (int(word, 16) for word in fields["extent"].split("/"))
                resolves.append((ordinal, start, size))

        upper, lower = draws["upper"], draws["lower"]
        complete = counts["draw"] == raster_counts[frame] and not counts["truncated"]
        result = {
            "index": frame,
            "complete": complete,
            "raster_draws": counts["draw"],
            "phase_raster_draws": raster_counts[frame],
            "upper_draws": len(upper),
            "lower_draws": len(lower),
        }
        results.append(result)
        if not complete or not upper or len(upper) != len(lower):
            continue

        lease_keys = collections.Counter(
            tuple(draw[key] for key in LEASE_KEY_FIELDS) for _, draw in (*upper, *lower)
        )
        result["distinct_lease_keys"] = len(lease_keys)
        result["draws_covered_by_most_frequent_16_exact_keys"] = sum(
            count for _, count in lease_keys.most_common(LEASE_ABI_V1_CAPACITY)
        )
        aligned = all(
            all(first[key] == second[key] for key in DRAW_PAIR_KEYS)
            for (_, first), (_, second) in zip(upper, lower)
        )
        result["aligned_identity"] = aligned
        if not aligned:
            continue
        has_dependencies = all(
            all(key in draw for key in (*DEPENDENCY_KEYS, "input_complete", "tex_pages"))
            for _, draw in (*upper, *lower)
        )
        result["has_dependency_records"] = has_dependencies
        if not has_dependencies:
            continue

        different = collections.Counter()
        complete_inputs = 0
        ordered_resolve_pairs = 0
        page_overlap_pairs = 0
        first_page_overlap = None
        for pair_index, ((upper_order, first), (lower_order, second)) in enumerate(
            zip(upper, lower)
        ):
            if first.get("input_complete") == second.get("input_complete") == "1":
                complete_inputs += 1
            different.update(key for key in DEPENDENCY_KEYS if first[key] != second[key])
            if lower_order <= upper_order:
                continue
            between = [
                (start, size) for order, start, size in resolves
                if upper_order < order < lower_order and size > 0
            ]
            ordered_resolve_pairs += bool(between)
            pages = {
                int(page, 16) << 12
                for binding in second.get("tex_pages", "-").split(",")
                if ":" in binding
                for page in binding.split(":", 1)[1].split("/")
                if int(page, 16) != 0
            }
            overlap = next(
                ((page, start, size) for start, size in between for page in sorted(pages)
                 if page < start + size and page + 4096 > start),
                None,
            )
            if overlap:
                page_overlap_pairs += 1
                if first_page_overlap is None:
                    page, start, size = overlap
                    first_page_overlap = {
                        "pair_index": pair_index,
                        "texture_page_address": f"{page:08X}",
                        "resolve_start": f"{start:08X}",
                        "resolve_size": f"{size:08X}",
                    }
        result.update(
            pairs_with_complete_cpu_inputs=complete_inputs,
            differing_fields={key: different[key] for key in DEPENDENCY_KEYS},
            pairs_with_intervening_copy_resolve=ordered_resolve_pairs,
            pairs_with_intervening_resolve_overlapping_lower_texture_page=page_overlap_pairs,
            first_texture_page_overlap=first_page_overlap,
        )
    return {"phase_log": phase_log.as_posix(), "frames": results}


def compare_packet_sources(source: Path, phase_log: Path) -> dict[str, object]:
    raster_counts = load_raster_counts(phase_log)
    writers: dict[tuple[str, ...], tuple[str, str, str]] = {}
    writes_by_words: dict[tuple[str, str], dict[int, tuple[int, tuple[str, str, str]]]] = (
        collections.defaultdict(dict)
    )
    writer_events: collections.Counter[tuple[str, str, str]] = collections.Counter()
    scene_events: collections.Counter[str] = collections.Counter()
    submissions: dict[tuple[str, str], tuple[str, str, str]] = {}
    submission_events = 0
    rewritten_submissions = 0
    recording_anchors: dict[str, tuple[str, str, str]] = {}
    recorded_buffers: dict[str, tuple[str, ...]] = {}
    submitted_recordings: dict[tuple[str, str], tuple[str, ...]] = {}
    recording_events = 0
    recording_events_with_ticket = 0
    recording_events_with_anchor = 0
    recording_producer_sites: collections.Counter[tuple[str, str]] = collections.Counter()
    indirect_writers: dict[tuple[str, str], tuple[str, str, str]] = {}
    indirect_events = 0
    ring_publications = 0
    ring_dispatches: dict[tuple[str, str, str], str] = {}
    published_recordings: dict[tuple[str, str, str], tuple[str, ...]] = {}
    ring_dispatch_events = 0
    ring_application_sites: collections.Counter[tuple[str, str]] = collections.Counter()
    ring_matches: dict[int, collections.Counter[tuple[str, ...]]] = collections.defaultdict(
        collections.Counter
    )
    recording_matches: dict[int, collections.Counter[tuple[str, ...]]] = (
        collections.defaultdict(collections.Counter)
    )
    other_draws_with_recording_anchor: collections.Counter[int] = collections.Counter()
    draw_shadow_counts: dict[int, collections.Counter[str]] = collections.defaultdict(
        collections.Counter
    )
    board_root_buffers: dict[int, collections.Counter[tuple[str, str, str]]] = (
        collections.defaultdict(collections.Counter)
    )
    root_matches: dict[int, collections.Counter[tuple[str, ...]]] = collections.defaultdict(
        collections.Counter
    )
    indirect_matches: dict[int, collections.Counter[tuple[str, ...]]] = (
        collections.defaultdict(collections.Counter)
    )
    frame_draws: dict[int, list[tuple[int, dict[str, str], tuple[str, str, str] | None]]] = (
        collections.defaultdict(list)
    )
    truncated: set[int] = set()
    with source.open("r", encoding="utf-8", errors="replace") as log:
        for ordinal, line in enumerate(log):
            writer = PM4_WRITER_RE.search(line.rstrip("\r\n"))
            if writer:
                fields = parse_fields(writer.group(2))
                kind = writer.group(1)
                if kind == "scene":
                    scene_events[fields["scope"]] += 1
                elif kind == "recording_anchor":
                    recording_anchors[fields["recording"]] = (
                        fields["generation"], fields["scene_epoch"], fields["board_owner"]
                    )
                elif kind == "record":
                    recording_events += 1
                    producer = fields.get("producer", "unknown")
                    caller = fields["caller"]
                    recording_producer_sites[producer, caller] += 1
                    address = fields["target"]
                    recorded_buffers.pop(address, None)
                    if fields["ticket"] != "0" and fields["generation"] != "0":
                        recording_events_with_ticket += 1
                        identity = (fields["generation"], fields["scene_epoch"], fields["board_owner"])
                        anchor = fields["recording"]
                        if anchor != "0" and recording_anchors.get(anchor) == identity:
                            recording_events_with_anchor += 1
                        else:
                            anchor = "0"
                        recorded_buffers[address] = (
                            fields["words"], *identity, fields["ticket"], producer, caller, anchor
                        )
                elif kind == "submit":
                    submission_events += 1
                    rewritten_submissions += (
                        (fields["source"], fields["source_words"])
                        != (fields["target"], fields["words"])
                    )
                    target = (fields["target"], fields["words"])
                    submissions[target] = (
                        fields["source"], fields["source_words"], fields["callback"]
                    )
                    submitted_recordings.pop(target, None)
                    recording = recorded_buffers.get(fields["target"])
                    if (recording and recording[0] == fields["words"]
                            and target == (fields["source"], fields["source_words"])):
                        submitted_recordings[target] = recording[1:]
                elif kind == "ib_writer":
                    indirect_events += 1
                    indirect_writers[(fields["pm4_addr"], fields["target"])] = (
                        fields["writer"], fields["caller"], fields["scope"]
                    )
                elif kind == "ring_publish":
                    ring_publications += 1
                elif kind == "ring_ib":
                    ring_dispatch_events += 1
                    target = (fields["target"], fields["words"])
                    ring_key = (fields["pm4_addr"], *target)
                    ring_dispatches[ring_key] = fields["publication"]
                    published_recordings.pop(ring_key, None)
                    recording = submitted_recordings.get(target)
                    if recording:
                        published_recordings[ring_key] = recording
                elif kind == "ring_stack":
                    if fields["module"] == "libmain.so":
                        ring_application_sites[(fields["offset"], fields["symbol"])] += 1
                else:
                    site = (fields["writer"], fields["caller"], fields["scope"])
                    writer_events[site] += 1
                    writers[tuple(fields[key] for key in PM4_KEY_FIELDS)] = site
                    words = (fields["pm4_header"], fields["pm4_draw"])
                    writes_by_words[words].setdefault(int(fields["pm4_addr"], 16), (ordinal, site))
                continue

            event = EVENT_RE.match(line.rstrip("\r\n"))
            if not event or event.group("kind") not in ("draw", "truncated"):
                continue
            fields = parse_fields(event.group("body"))
            frame = parse_int(fields.get("frame"))
            if frame is None:
                continue
            if event.group("kind") == "truncated":
                truncated.add(frame)
            else:
                key = tuple(fields.get(field, "") for field in PM4_KEY_FIELDS)
                frame_draws[frame].append((ordinal, fields, writers.get(key)))
                board = bool(board_strip(fields))
                shadow = parse_int(fields.get("hwc_shadow"))
                if shadow is not None:
                    counts = draw_shadow_counts[frame]
                    attributed = bool(shadow & 1)
                    candidate = bool(shadow & 2)
                    counts["observed_draws"] += 1
                    counts["attributed_board_draws"] += board and attributed
                    counts["attributed_other_draws"] += not board and attributed
                    counts["candidate_board_draws"] += board and candidate
                    counts["candidate_other_draws"] += not board and candidate
                    counts["candidate_without_attribution"] += candidate and not attributed
                if "pm4_root" not in fields:
                    continue
                root = (fields["pm4_root"], fields["pm4_root_words"])
                parent = fields["pm4_parent"]
                buffer = fields["pm4_buffer"]
                ring_key = (parent, *root)
                publication = ring_dispatches.get(ring_key) if buffer == root[0] else None
                recording = published_recordings.get(ring_key) if publication else None
                if not board:
                    if recording and recording[-1] != "0":
                        other_draws_with_recording_anchor[frame] += 1
                    continue
                board_root_buffers[frame][(buffer, *root)] += 1
                if publication:
                    ring_matches[frame][(parent, *root, publication)] += 1
                if recording:
                    recording_matches[frame][(*root, *recording)] += 1
                submit = submissions.get(root)
                if submit:
                    root_matches[frame][(*root, *submit)] += 1
                indirect_writer = indirect_writers.get((parent, buffer))
                if indirect_writer:
                    indirect_matches[frame][indirect_writer] += 1

    frames = []
    for index, draws in sorted(frame_draws.items()):
        complete = len(draws) == raster_counts.get(index) and index not in truncated
        groups: dict[str, list[dict[str, str]]] = {"upper": [], "lower": []}
        board_sources = collections.Counter()
        buffers = collections.Counter()
        raster_by_root: dict[tuple[str, str], collections.Counter[str]] = (
            collections.defaultdict(collections.Counter)
        )
        board_by_root: collections.Counter[tuple[str, str]] = collections.Counter()
        upper_packets: dict[str, dict[int, tuple[int, tuple[str, str]]]] = (
            collections.defaultdict(dict)
        )
        for ordinal, fields, writer in draws:
            scissor = board_strip(fields)
            if "pm4_root" in fields:
                root = (fields["pm4_root"], fields["pm4_root_words"])
                raster_by_root[root][fields["rp"]] += 1
                if scissor:
                    board_by_root[root] += 1
            if not scissor or not all(field in fields for field in PM4_KEY_FIELDS):
                continue
            groups[scissor].append(fields)
            buffers[fields["pm4_buffer"]] += 1
            if scissor == "upper":
                upper_packets[fields["pm4_buffer"]].setdefault(
                    int(fields["pm4_addr"], 16),
                    (ordinal, (fields["pm4_header"], fields["pm4_draw"])),
                )
            if writer:
                board_sources[writer] += 1

        upper, lower = groups["upper"], groups["lower"]
        aligned = complete and bool(upper) and len(upper) == len(lower) and all(
            all(first[key] == second[key] for key in DRAW_PAIR_KEYS)
            for first, second in zip(upper, lower)
        )
        address_matches = sum(
            first["pm4_addr"] == second["pm4_addr"] for first, second in zip(upper, lower)
        ) if aligned else None
        relocation_candidates = {}
        for buffer, packets in upper_packets.items():
            if len(packets) < 8:
                continue
            offset_votes: collections.Counter[int] = collections.Counter()
            sites_by_offset: dict[int, collections.Counter[tuple[str, str, str]]] = (
                collections.defaultdict(collections.Counter)
            )
            for address, (draw_order, words) in packets.items():
                for write_address, (write_order, site) in writes_by_words.get(words, {}).items():
                    if write_order < draw_order and write_address != address:
                        offset = address - write_address
                        offset_votes[offset] += 1
                        sites_by_offset[offset][site] += 1
            relocation_candidates[buffer] = {
                "upper_distinct_packet_addresses": len(packets),
                "top_preceding_write_offsets": [
                    {
                        "offset": f"{offset:+#x}",
                        "matching_packets": count,
                        "writer_sites": {
                            "/".join(site): occurrences
                            for site, occurrences in sites_by_offset[offset].items()
                        },
                    }
                    for offset, count in offset_votes.most_common(3)
                ],
            }
        frames.append({
            "index": index,
            "complete": complete,
            "raster_draws": len(draws),
            "phase_raster_draws": raster_counts.get(index),
            "draws_with_preceding_writer_match": sum(writer is not None for _, _, writer in draws),
            "upper_draws": len(upper),
            "lower_draws": len(lower),
            "aligned_identity": aligned,
            "aligned_pairs_with_same_pm4_address": address_matches,
            "board_draws_with_preceding_writer_match": sum(board_sources.values()),
            "board_buffers": dict(buffers.most_common(16)),
            "board_writer_sites": {"/".join(site): count for site, count in board_sources.items()},
            "board_relocation_candidates": relocation_candidates,
            "board_draws_with_submission_root": sum(root_matches[index].values()),
            "board_submission_roots": [
                {
                    "target": target,
                    "target_words": int(length),
                    "source": source_address,
                    "source_words": int(source_length),
                    "callback": callback,
                    "draws": count,
                }
                for (target, length, source_address, source_length, callback), count
                in root_matches[index].most_common(16)
            ],
            "board_draws_with_indirect_writer_match": sum(indirect_matches[index].values()),
            "board_indirect_writer_sites": {
                "/".join(site): count for site, count in indirect_matches[index].items()
            },
            "board_root_buffers": [
                {"buffer": buffer, "root": root, "root_words": int(words), "draws": count}
                for (buffer, root, words), count in board_root_buffers[index].most_common(16)
            ],
            "board_root_raster_coverage": [
                {
                    "root": root,
                    "root_words": int(words),
                    "board_draws": count,
                    "all_raster_draws": sum(raster_by_root[(root, words)].values()),
                    "raster_pass_keys": dict(raster_by_root[(root, words)]),
                }
                for (root, words), count in board_by_root.most_common(16)
            ],
            "board_draws_with_preceding_ring_dispatch": sum(ring_matches[index].values()),
            "board_ring_dispatches": [
                {
                    "parent_packet": parent,
                    "target": target,
                    "words": int(words),
                    "publication": int(publication),
                    "draws": count,
                }
                for (parent, target, words, publication), count
                in ring_matches[index].most_common(16)
            ],
            "board_draws_with_recorded_generation": sum(recording_matches[index].values()),
            "board_draws_with_recording_anchor": sum(
                count for key, count in recording_matches[index].items() if key[-1] != "0"
            ),
            "other_direct_draws_with_recording_anchor": other_draws_with_recording_anchor[index],
            "draw_shadow": dict(draw_shadow_counts.get(index, {})),
            "board_recorded_generations": [
                {
                    "target": target,
                    "words": int(words),
                    "generation": int(generation),
                    "scene_epoch": int(scene_epoch),
                    "board_owner": owner,
                    "ticket": int(ticket),
                    "producer": producer,
                    "caller": caller,
                    "recording": int(anchor),
                    "draws": count,
                }
                for (target, words, generation, scene_epoch, owner, ticket, producer, caller, anchor), count
                in recording_matches[index].most_common(16)
            ],
        })
    return {
        "phase_log": phase_log.as_posix(),
        "scene_probe_events": dict(scene_events),
        "writer_records": sum(writer_events.values()),
        "writer_sites": {"/".join(site): count for site, count in writer_events.most_common(32)},
        "submission_records": submission_events,
        "rewritten_submission_records": rewritten_submissions,
        "recording_records": recording_events,
        "recording_records_with_ticket": recording_events_with_ticket,
        "recording_records_with_anchor": recording_events_with_anchor,
        "recording_anchors": len(recording_anchors),
        "recording_producer_sites": {
            "/".join(site): count for site, count in recording_producer_sites.most_common(16)
        },
        "indirect_writer_records": indirect_events,
        "ring_publication_records": ring_publications,
        "ring_dispatch_records": ring_dispatch_events,
        "ring_application_sites": [
            {"offset": offset, "symbol": symbol, "samples": count}
            for (offset, symbol), count in ring_application_sites.most_common(16)
        ],
        "frames": frames,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--board-dependencies", type=Path, metavar="PHASE_LOG")
    parser.add_argument("--packet-sources", type=Path, metavar="PHASE_LOG")
    args = parser.parse_args()
    result = summarize(args.source)
    if args.board_dependencies:
        result["board_dependencies"] = compare_board_dependencies(
            args.source, args.board_dependencies
        )
    if args.packet_sources:
        result["packet_sources"] = compare_packet_sources(args.source, args.packet_sources)
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
