#!/usr/bin/env python3
"""Query a decoded Xbox 360 image with Capstone and .pdata boundaries.

This helper is read-only. It expects the flat decoded image produced by
tools/xex_probe, not default.xex itself.
"""

from __future__ import annotations

import argparse
import bisect
import collections
import struct
from dataclasses import dataclass
from pathlib import Path

from capstone import CS_ARCH_PPC, CS_MODE_32, CS_MODE_BIG_ENDIAN, Cs


@dataclass(frozen=True)
class Section:
    name: str
    virtual_address: int
    virtual_size: int
    raw_offset: int
    raw_size: int


@dataclass(frozen=True)
class Function:
    begin: int
    end: int
    unwind: int


class Image:
    def __init__(self, path: Path, load_base: int) -> None:
        self.bytes = path.read_bytes()
        self.load_base = load_base
        self.sections = self._parse_sections()
        self.text = next(
            (section for section in self.sections if section.name == ".text"),
            None,
        )
        self.pdata = next(
            (section for section in self.sections if section.name == ".pdata"),
            None,
        )
        if self.text is None:
            raise ValueError("decoded image has no .text section")
        self.functions = self._parse_functions()
        self.function_starts = [function.begin for function in self.functions]
        self.disassembler = Cs(
            CS_ARCH_PPC,
            CS_MODE_32 | CS_MODE_BIG_ENDIAN,
        )
        self.disassembler.detail = True

    def _parse_sections(self) -> list[Section]:
        pe_offset = struct.unpack_from("<I", self.bytes, 0x3C)[0]
        if self.bytes[pe_offset : pe_offset + 4] != b"PE\0\0":
            raise ValueError("decoded image has no PE signature")
        section_count = struct.unpack_from("<H", self.bytes, pe_offset + 6)[0]
        optional_size = struct.unpack_from("<H", self.bytes, pe_offset + 20)[0]
        table = pe_offset + 24 + optional_size
        sections: list[Section] = []
        for index in range(section_count):
            offset = table + index * 40
            name = (
                self.bytes[offset : offset + 8]
                .split(b"\0", 1)[0]
                .decode("ascii", errors="replace")
            )
            virtual_size, virtual_address, raw_size, raw_offset = (
                struct.unpack_from("<IIII", self.bytes, offset + 8)
            )
            sections.append(
                Section(
                    name=name,
                    virtual_address=virtual_address,
                    virtual_size=virtual_size,
                    raw_offset=raw_offset,
                    raw_size=raw_size,
                )
            )
        return sections

    def _parse_functions(self) -> list[Function]:
        if self.pdata is None or self.pdata.raw_size < 8:
            raise ValueError("decoded image has no usable .pdata section")
        entries: list[tuple[int, int]] = []
        for offset in range(
            self.pdata.raw_offset,
            self.pdata.raw_offset + self.pdata.raw_size,
            8,
        ):
            begin, unwind = struct.unpack_from(">II", self.bytes, offset)
            if begin != 0:
                entries.append((begin, unwind))
        entries.sort()
        functions: list[Function] = []
        for index, (begin, unwind) in enumerate(entries):
            end = (
                entries[index + 1][0]
                if index + 1 < len(entries)
                else begin + 0x1000
            )
            functions.append(Function(begin=begin, end=end, unwind=unwind))
        return functions

    def file_offset(self, address: int) -> int:
        relative_address = address - self.load_base
        for section in self.sections:
            relative = relative_address - section.virtual_address
            if 0 <= relative < section.virtual_size:
                # xex_probe writes a decoded virtual image, so section data is
                # laid out by RVA rather than by the PE file raw pointer.
                return relative_address
        raise ValueError(f"address 0x{address:08X} is outside all sections")

    def bytes_at(self, address: int, size: int) -> bytes:
        offset = self.file_offset(address)
        return self.bytes[offset : offset + size]

    def function_at(self, address: int) -> Function:
        index = bisect.bisect_right(self.function_starts, address) - 1
        if index < 0:
            raise ValueError(f"no .pdata function contains 0x{address:08X}")
        function = self.functions[index]
        if address >= function.end:
            raise ValueError(f"no .pdata function contains 0x{address:08X}")
        return function

    def function_name(self, address: int) -> str:
        try:
            begin = self.function_at(address).begin
        except ValueError:
            return "?"
        return f"sub_{begin:08X}"

    def disassemble(self, address: int, size: int):
        return self.disassembler.disasm(self.bytes_at(address, size), address)

    def disassemble_function(self, address: int):
        function = self.function_at(address)
        return function, self.disassemble(
            function.begin,
            function.end - function.begin,
        )

    def direct_callers(self, target: int) -> list[tuple[int, str]]:
        if self.text is None:
            return []
        callers: list[tuple[int, str]] = []
        for instruction in self.disassemble(
            self.load_base + self.text.virtual_address,
            self.text.raw_size,
        ):
            if instruction.mnemonic not in ("b", "ba", "bl", "bla"):
                continue
            if not instruction.operands:
                continue
            operand = instruction.operands[0]
            if operand.type != 2 or operand.imm != target:
                continue
            callers.append(
                (
                    instruction.address,
                    self.function_name(instruction.address),
                )
            )
        return callers

    def pointer_references(self, target: int) -> list[int]:
        encoded = struct.pack(">I", target & 0xFFFFFFFF)
        references: list[int] = []
        for section in self.sections:
            section_bytes = self.bytes_at(
                self.load_base + section.virtual_address,
                section.virtual_size,
            )
            start = 0
            while True:
                found = section_bytes.find(encoded, start)
                if found < 0:
                    break
                references.append(
                    self.load_base + section.virtual_address + found
                )
                start = found + 4
        return references


def print_function(image: Image, address: int) -> None:
    function, instructions = image.disassemble_function(address)
    print(
        f"{image.function_name(address)} begin=0x{function.begin:08X} "
        f"end=0x{function.end:08X} unwind=0x{function.unwind:08X}"
    )
    for instruction in instructions:
        print(
            f"{instruction.address:08X}: "
            f"{instruction.mnemonic:<8} {instruction.op_str}"
        )


def print_summary(image: Image, address: int) -> None:
    function, instructions = image.disassemble_function(address)
    calls: list[tuple[int, int]] = []
    reads: collections.Counter[tuple[str, int, str]] = collections.Counter()
    writes: collections.Counter[tuple[str, int, str]] = collections.Counter()
    constants: collections.Counter[tuple[str, int]] = collections.Counter()

    for instruction in instructions:
        if instruction.mnemonic in ("bl", "bla") and instruction.operands:
            operand = instruction.operands[0]
            if operand.type == 2:
                calls.append((instruction.address, operand.imm))

        mnemonic = instruction.mnemonic
        if mnemonic.startswith(("l", "cmp", "cnt", "andi", "and", "or", "xor")):
            direction = "read"
        elif mnemonic.startswith(("st",)):
            direction = "write"
        else:
            direction = ""
        if direction:
            for operand in instruction.operands:
                if operand.type != 3:
                    continue
                entry = (operand.mem.base, operand.mem.disp, mnemonic)
                if direction == "read":
                    reads[entry] += 1
                else:
                    writes[entry] += 1

        if mnemonic in ("li", "lis") and len(instruction.operands) >= 2:
            constants[(mnemonic, instruction.operands[1].imm)] += 1

    print(
        f"{image.function_name(address)} begin=0x{function.begin:08X} "
        f"end=0x{function.end:08X}"
    )
    print("calls:")
    for source, target in calls:
        print(f"  0x{source:08X} -> {image.function_name(target)}")
    print("reads:")
    for (base, displacement, mnemonic), count in sorted(reads.items()):
        print(
            f"  {mnemonic:<6} {displacement:+#x}({base}) x{count}"
        )
    print("writes:")
    for (base, displacement, mnemonic), count in sorted(writes.items()):
        print(
            f"  {mnemonic:<6} {displacement:+#x}({base}) x{count}"
        )
    print("constants:")
    for (mnemonic, value), count in sorted(constants.items()):
        print(f"  {mnemonic:<6} 0x{value & 0xFFFFFFFF:08X} x{count}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("image", type=Path)
    parser.add_argument(
        "--base",
        type=lambda text: int(text, 0),
        default=0x82000000,
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    function_parser = subparsers.add_parser("function")
    function_parser.add_argument("address", type=lambda text: int(text, 0))

    range_parser = subparsers.add_parser("range")
    range_parser.add_argument("begin", type=lambda text: int(text, 0))
    range_parser.add_argument("end", type=lambda text: int(text, 0))

    summary_parser = subparsers.add_parser("summary")
    summary_parser.add_argument("address", type=lambda text: int(text, 0))

    callers_parser = subparsers.add_parser("callers")
    callers_parser.add_argument("address", type=lambda text: int(text, 0))

    refs_parser = subparsers.add_parser("refs")
    refs_parser.add_argument("address", type=lambda text: int(text, 0))

    args = parser.parse_args()
    image = Image(args.image, args.base)

    if args.command == "function":
        print_function(image, args.address)
    elif args.command == "range":
        for instruction in image.disassemble(
            args.begin,
            args.end - args.begin,
        ):
            print(
                f"{instruction.address:08X}: "
                f"{instruction.mnemonic:<8} {instruction.op_str}"
            )
    elif args.command == "summary":
        print_summary(image, args.address)
    elif args.command == "callers":
        for address, caller in image.direct_callers(args.address):
            print(f"0x{address:08X} {caller}")
    elif args.command == "refs":
        for address in image.pointer_references(args.address):
            print(f"0x{address:08X}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
