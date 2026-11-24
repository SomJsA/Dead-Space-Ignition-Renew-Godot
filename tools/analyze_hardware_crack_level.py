#!/usr/bin/env python3
"""Read and compare Hardware Crack v7 level resources without modifying them."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import struct
from collections import Counter
from pathlib import Path


PART_BYTES = 52
ACTIVE_PARTS_OFFSET = 44
FACTORY_NAMES = {
    0: "Laser",
    1: "Laser",
    2: "TwoSidedMirror",
    3: "HardwareComponent",
    4: "Receiver",
    5: "Receiver",
    6: "Receiver",
    7: "Projector",
    8: "Laser",
    9: "Capacitor",
    10: "AutoReflector",
    11: "HardwareDoubleComponent",
    12: "Laser",
    13: "Receiver",
    14: "Receiver",
    15: "Receiver",
    16: "TwoSidedMirror",
    17: "Projector",
    18: "TwoSidedMirror",
    19: "Projector",
}


def _part(payload: bytes, offset: int, index: int) -> dict:
    part_type, angle, field8 = struct.unpack_from(">IfI", payload, offset)
    x, y = payload[offset + 12 : offset + 14]
    return {
        "index": index,
        "offset": offset,
        "type": part_type,
        "class": FACTORY_NAMES.get(part_type, "unknown"),
        "angle_radians": angle,
        "angle_degrees": math.degrees(angle) % 360.0,
        "field8": field8,
        "x": x,
        "y": y,
        "tail_hex": payload[offset + 14 : offset + PART_BYTES].hex(),
        "raw_hex": payload[offset : offset + PART_BYTES].hex(),
    }


def read_level(path: Path) -> dict:
    payload = path.read_bytes()
    if len(payload) < ACTIVE_PARTS_OFFSET:
        raise ValueError(f"{path}: truncated header")
    version, width, height, count = struct.unpack_from(">HBBI", payload)
    active_end = ACTIVE_PARTS_OFFSET + count * PART_BYTES
    if version != 7:
        raise ValueError(f"{path}: expected v7, got v{version}")
    if not (1 <= width <= 32 and 1 <= height <= 32 and count <= 512):
        raise ValueError(f"{path}: invalid grid or count")
    if active_end > len(payload):
        raise ValueError(f"{path}: truncated active part array")

    active = [
        _part(payload, ACTIVE_PARTS_OFFSET + index * PART_BYTES, index)
        for index in range(count)
    ]
    trailing = [
        _part(payload, offset, index)
        for index, offset in enumerate(
            range(active_end, len(payload) - PART_BYTES + 1, PART_BYTES)
        )
    ]
    classes = Counter(part["class"] for part in active)
    receivers = [
        {
            "type": part["type"],
            "x": part["x"],
            "y": part["y"],
            "angle_degrees": round(part["angle_degrees"], 6),
            "field8": part["field8"],
        }
        for part in active
        if part["type"] in (4, 5, 6, 13, 14, 15)
    ]
    lasers = [
        {
            "type": part["type"],
            "x": part["x"],
            "y": part["y"],
            "angle_degrees": round(part["angle_degrees"], 6),
            "field8": part["field8"],
        }
        for part in active
        if part["type"] in (0, 1, 8, 12)
    ]
    return {
        "path": str(path.resolve()),
        "sha256": hashlib.sha256(payload).hexdigest(),
        "bytes": len(payload),
        "version": version,
        "grid": [width, height],
        "active_part_count": count,
        "active_parts_end": active_end,
        "trailing_bytes": len(payload) - active_end,
        "trailing_part_records": len(trailing),
        "trailing_remainder_bytes": len(payload)
        - active_end
        - len(trailing) * PART_BYTES,
        "header_words_8_40": [
            f"0x{value:08x}" for value in struct.unpack_from(">9I", payload, 8)
        ],
        "class_counts": dict(sorted(classes.items())),
        "lasers": lasers,
        "receivers": receivers,
        "active_parts": active,
        "trailing_parts": trailing,
    }


def semantic_key(part: dict) -> tuple:
    return (
        part["type"],
        round(part["angle_degrees"], 5) % 360.0,
        part["field8"],
        part["x"],
        part["y"],
    )


def compare(level: dict, hint: dict) -> dict:
    normal_counter = Counter(semantic_key(part) for part in level["active_parts"])
    hint_counter = Counter(semantic_key(part) for part in hint["active_parts"])
    common = normal_counter & hint_counter
    return {
        "grid_equal": level["grid"] == hint["grid"],
        "normal_grid": level["grid"],
        "hint_grid": hint["grid"],
        "semantic_common_part_count": sum(common.values()),
        "normal_only_count": sum((normal_counter - hint_counter).values()),
        "hint_only_count": sum((hint_counter - normal_counter).values()),
        "normal_only": [
            {
                "type": key[0],
                "class": FACTORY_NAMES.get(key[0], "unknown"),
                "angle_degrees": key[1],
                "field8": key[2],
                "x": key[3],
                "y": key[4],
                "count": count,
            }
            for key, count in sorted((normal_counter - hint_counter).items())
        ],
        "hint_only": [
            {
                "type": key[0],
                "class": FACTORY_NAMES.get(key[0], "unknown"),
                "angle_degrees": key[1],
                "field8": key[2],
                "x": key[3],
                "y": key[4],
                "count": count,
            }
            for key, count in sorted((hint_counter - normal_counter).items())
        ],
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("level", type=Path)
    parser.add_argument("hint", nargs="?", type=Path)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    level = read_level(args.level)
    hint = read_level(args.hint) if args.hint else None
    difference = compare(level, hint) if hint else None

    if args.json:
        print(
            json.dumps(
                {"level": level, "hint": hint, "difference": difference},
                indent=2,
                sort_keys=True,
            )
        )
        return 0

    for label, item in (("level", level), ("hint", hint)):
        if item is None:
            continue
        print(
            f"{label}: {item['grid'][0]}x{item['grid'][1]} "
            f"parts={item['active_part_count']} trailing={item['trailing_bytes']}"
        )
        print(
            "  lasers="
            + ", ".join(
                f"({p['x']},{p['y']}) type{p['type']} {p['angle_degrees']:g}deg"
                for p in item["lasers"]
            )
        )
        print(
            "  receivers="
            + ", ".join(
                f"({p['x']},{p['y']}) type{p['type']} {p['angle_degrees']:g}deg"
                for p in item["receivers"]
            )
        )
    if difference:
        print(
            "difference: "
            f"common={difference['semantic_common_part_count']} "
            f"normal_only={difference['normal_only_count']} "
            f"hint_only={difference['hint_only_count']}"
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
