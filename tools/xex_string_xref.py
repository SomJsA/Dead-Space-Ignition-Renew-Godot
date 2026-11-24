#!/usr/bin/env python3
"""Find XEX strings and xrefs in ReXGlue recompiled C++ output.

This is a read-only reverse-engineering helper. It does not load a game image
into the emulator and it does not write game data.
"""

from __future__ import annotations

import argparse
import json
import re
import struct
from dataclasses import dataclass
from pathlib import Path


DEFINE_RE = re.compile(r"^DEFINE_REX_FUNC\((\w+)\)")
LIS_RE = re.compile(r"^\s*//\s*lis\s+(r\d+),\s*(-?\d+)")
ADDI_RE = re.compile(r"^\s*//\s*addi\s+(r\d+),\s*(r\d+),\s*(-?\d+)")
ORI_RE = re.compile(r"^\s*//\s*ori\s+(r\d+),\s*(r\d+),\s*(\d+)")


@dataclass
class Hit:
    function: str
    source_line: int
    instruction_line: int
    instruction: str


def u32(value: int) -> int:
    return value & 0xFFFFFFFF


def find_strings(blob: bytes, pattern: re.Pattern[str]) -> list[dict[str, object]]:
    found: list[dict[str, object]] = []
    for match in re.finditer(rb"[\x20-\x7e]{4,}", blob):
        text = match.group().decode("ascii", errors="strict")
        if pattern.search(text):
            found.append({"file_offset": match.start(), "text": text})
    return found


def find_data_pointers(blob: bytes, addresses: set[int]) -> dict[int, list[int]]:
    by_address: dict[int, list[int]] = {address: [] for address in addresses}
    for offset in range(0, len(blob) - 3, 4):
        value = struct.unpack_from(">I", blob, offset)[0]
        if value in by_address:
            by_address[value].append(offset)
    return by_address


def parse_xrefs(
    sources: list[Path], targets: set[int]
) -> dict[int, list[dict[str, object]]]:
    by_target: dict[int, list[Hit]] = {target: [] for target in targets}

    for source in sources:
        current_function = "<global>"
        current_start = 0
        registers: dict[str, int] = {}
        with source.open("r", encoding="utf-8", errors="replace") as handle:
            for line_number, line in enumerate(handle, 1):
                define = DEFINE_RE.match(line)
                if define:
                    current_function = define.group(1)
                    current_start = line_number
                    registers.clear()
                    continue

                lis = LIS_RE.match(line)
                if lis:
                    # The comment holds the raw PPC immediate. The generated
                    # assignment already stores the sign-extended 32-bit value.
                    registers[lis.group(1)] = u32(int(lis.group(2)) << 16)
                    continue

                addi = ADDI_RE.match(line)
                if addi:
                    destination, source_reg, immediate = addi.groups()
                    if source_reg in registers:
                        registers[destination] = u32(
                            registers[source_reg] + int(immediate)
                        )
                        if registers[destination] in targets:
                            by_target[registers[destination]].append(
                                Hit(
                                    function=current_function,
                                    source_line=current_start,
                                    instruction_line=line_number,
                                    instruction=line.strip(),
                                )
                            )
                    else:
                        registers.pop(destination, None)
                    continue

                ori = ORI_RE.match(line)
                if ori:
                    destination, source_reg, immediate = ori.groups()
                    if source_reg in registers:
                        registers[destination] = registers[source_reg] | int(
                            immediate
                        )
                        if registers[destination] in targets:
                            by_target[registers[destination]].append(
                                Hit(
                                    function=current_function,
                                    source_line=current_start,
                                    instruction_line=line_number,
                                    instruction=line.strip(),
                                )
                            )
                    else:
                        registers.pop(destination, None)
                    continue

    output: dict[int, list[dict[str, object]]] = {}
    for target, hits in by_target.items():
        deduplicated: dict[tuple[str, int, str], Hit] = {}
        for hit in hits:
            key = (hit.function, hit.instruction_line, hit.instruction)
            deduplicated[key] = hit
        output[target] = [
            {
                "function": hit.function,
                "function_line": hit.source_line,
                "instruction_line": hit.instruction_line,
                "instruction": hit.instruction,
            }
            for hit in sorted(
                deduplicated.values(),
                key=lambda item: (item.function, item.instruction_line),
            )
        ]
    return output


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("image", type=Path, help="decoded virtual image")
    parser.add_argument("generated", type=Path, help="generated/default directory")
    parser.add_argument("pattern", help="Python regex matched against ASCII strings")
    parser.add_argument("--image-base", type=lambda text: int(text, 0), default=0x82000000)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()

    blob = args.image.read_bytes()
    strings = find_strings(blob, re.compile(args.pattern))
    for item in strings:
        item["address"] = args.image_base + int(item["file_offset"])

    targets = {int(item["address"]) for item in strings}
    pointer_offsets = find_data_pointers(blob, targets)
    sources = sorted(args.generated.glob("*_recomp.*.cpp"))
    xrefs = parse_xrefs(sources, targets)

    for item in strings:
        address = int(item["address"])
        item["data_pointer_offsets"] = [
            {
                "file_offset": offset,
                "address": args.image_base + offset,
            }
            for offset in pointer_offsets.get(address, [])
        ]
        item["code_xrefs"] = xrefs.get(address, [])

    result = {
        "image": str(args.image),
        "image_base": args.image_base,
        "generated": str(args.generated),
        "pattern": args.pattern,
        "string_count": len(strings),
        "strings": strings,
    }
    rendered = json.dumps(result, indent=2, sort_keys=True) + "\n"
    if args.output:
        args.output.write_text(rendered, encoding="utf-8")
    else:
        print(rendered, end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
