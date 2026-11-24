"""Byte-stable, output-only STZ round trips for unchanged TEXT payloads.

The tool accepts one selected Xbox 360 STZ resource, validates its outer index,
zlib stream sizes, and chunk framing, then reconstructs the TEXT chunk from a
canonical byte model. It only emits a result when the rebuilt resource is byte
identical to the input. Text replacement and generalized layout changes remain
out of scope.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import struct
import tempfile
from typing import BinaryIO
import zlib

try:
    from .xbox360_stz_inventory import (
        CHUNK_MAGIC,
        STZ_HEADER_SIZE,
        VARIANT_RE,
        InventoryError,
        decompress_stream,
        ensure_output_outside_game,
        iter_chunks,
        read_exact,
        read_stz_index,
        sha256_bytes,
        sha256_file,
        single_chunk,
    )
except ImportError:
    from xbox360_stz_inventory import (
        CHUNK_MAGIC,
        STZ_HEADER_SIZE,
        VARIANT_RE,
        InventoryError,
        decompress_stream,
        ensure_output_outside_game,
        iter_chunks,
        read_exact,
        read_stz_index,
        sha256_bytes,
        sha256_file,
        single_chunk,
    )


TEXT_CHUNK_ALIGNMENT = 64
TEXT_TABLE_ALIGNMENT = 16
ZLIB_LEVEL = 9
VALIDATION_BLOCK_SIZE = 1024 * 1024


class RoundTripError(InventoryError):
    """Raised when an STZ resource cannot round-trip without a byte delta."""


@dataclass(frozen=True)
class TextRecord:
    key: int
    ordinal: int
    source_text: str
    encoded_text: bytes
    relative_offset: int


@dataclass(frozen=True)
class ParsedResource:
    header: tuple[int, ...]
    data: bytes
    ptex_offset: int
    ptex_raw_size: int
    ptex_stored_size: int
    ptex_stored: bytes
    ptex_raw: bytes
    relocation_offset: int
    relocation_raw_size: int
    relocation_stored_size: int
    relocation_stored: bytes
    relocation_raw: bytes
    texture_offset: int
    texture_raw_size: int
    texture_stored_size: int
    texture_stored: bytes
    ptex_chunks: tuple[dict, ...]
    relocation_chunks: tuple[dict, ...]
    text_records: tuple[TextRecord, ...]
    text_chunk: dict
    semantic_sha256: str


def align(value: int, boundary: int) -> int:
    return (value + boundary - 1) // boundary * boundary


def validate_zlib_stream(
    stream: BinaryIO, offset: int, raw_size: int, stored_size: int
) -> None:
    """Validate one zlib stream without retaining its decompressed bytes."""
    if raw_size == 0 and stored_size == 0:
        return
    if raw_size == 0 or stored_size == 0:
        raise RoundTripError("STZ zlib stream has inconsistent declared sizes")

    stream.seek(offset)
    decompressor = zlib.decompressobj()
    remaining = stored_size
    produced = 0
    try:
        while remaining:
            block = read_exact(stream, min(VALIDATION_BLOCK_SIZE, remaining))
            remaining -= len(block)
            pending = block
            while pending:
                limit = min(
                    VALIDATION_BLOCK_SIZE, raw_size - produced + 1
                )
                data = decompressor.decompress(pending, limit)
                produced += len(data)
                if produced > raw_size:
                    raise RoundTripError(
                        "STZ zlib stream expands beyond its declared size"
                    )
                next_pending = decompressor.unconsumed_tail
                if not next_pending:
                    break
                if next_pending == pending and not data:
                    raise RoundTripError("STZ zlib stream made no progress")
                pending = next_pending
        produced += len(decompressor.flush(raw_size - produced + 1))
    except zlib.error as error:
        raise RoundTripError(f"Invalid STZ zlib stream: {error}") from error

    if (
        produced != raw_size
        or not decompressor.eof
        or decompressor.unused_data
        or decompressor.unconsumed_tail
    ):
        raise RoundTripError("STZ zlib stream does not match its declared size")


def semantic_inventory_sha256(records: tuple[TextRecord, ...]) -> str:
    digest = hashlib.sha256()
    digest.update(b"Xbox360STZText\0")
    digest.update(struct.pack(">I", len(records)))
    for record in records:
        digest.update(struct.pack(">II", record.key, len(record.encoded_text)))
        digest.update(record.encoded_text)
    return digest.hexdigest()


def canonical_text_chunk(
    chunk: dict, *, allow_reserved_capacity: bool = False
) -> tuple[tuple[TextRecord, ...], bytes]:
    """Parse TEXT into a canonical byte model.

    Unchanged round trips require the source chunk to use the minimum aligned
    capacity. Text writes may deliberately retain the source chunk's larger
    reserved capacity, so that replacing a string cannot move later chunks.
    """
    data = chunk["data"]
    payload_end = 16 + chunk["used"]
    if chunk["used"] < 12:
        raise RoundTripError("TEXT chunk is truncated")
    if data[16:24] != bytes(8):
        raise RoundTripError("TEXT reserved payload bytes are not zero")

    count = struct.unpack_from(">I", data, 24)[0]
    if count == 0:
        raise RoundTripError("TEXT chunk has no records")
    table_end = 28 + count * 8
    if table_end > payload_end:
        raise RoundTripError("TEXT table exceeds its payload")

    records = []
    pointer_bytes: dict[int, bytes] = {}
    seen_keys = set()
    for ordinal in range(1, count + 1):
        key, relative = struct.unpack_from(
            ">II", data, 28 + (ordinal - 1) * 8
        )
        if key in seen_keys:
            raise RoundTripError(f"Duplicate TEXT key {key:08X}")
        seen_keys.add(key)

        string_offset = 16 + relative
        if string_offset < table_end or string_offset >= payload_end:
            raise RoundTripError(
                f"TEXT {key:08X} string pointer is outside its payload"
            )
        terminator = data.find(b"\0", string_offset, payload_end)
        if terminator < 0:
            raise RoundTripError(f"TEXT {key:08X} string is not NUL terminated")
        encoded = data[string_offset:terminator]
        try:
            source_text = encoded.decode("utf-8")
        except UnicodeDecodeError as error:
            raise RoundTripError(
                f"TEXT {key:08X} is not valid UTF-8"
            ) from error

        previous = pointer_bytes.setdefault(string_offset, encoded)
        if previous != encoded:
            raise RoundTripError(
                f"TEXT {key:08X} shares a pointer with different bytes"
            )
        records.append(
            TextRecord(
                key=key,
                ordinal=ordinal,
                source_text=source_text,
                encoded_text=encoded,
                relative_offset=relative,
            )
        )

    ordered_pointers = sorted(pointer_bytes)
    expected_pointer = align(table_end, TEXT_TABLE_ALIGNMENT)
    if ordered_pointers[0] != expected_pointer:
        raise RoundTripError("TEXT string table is not canonically aligned")
    if any(data[table_end:expected_pointer]):
        raise RoundTripError("TEXT table-to-string gap is not zero")

    for pointer in ordered_pointers:
        if pointer != expected_pointer:
            raise RoundTripError("TEXT strings are not contiguous")
        expected_pointer += len(pointer_bytes[pointer]) + 1
    if expected_pointer != payload_end:
        raise RoundTripError("TEXT payload has bytes outside its string range")
    minimum_chunk_size = align(payload_end, TEXT_CHUNK_ALIGNMENT)
    if chunk["size"] < minimum_chunk_size:
        raise RoundTripError("TEXT chunk is smaller than its canonical payload")
    if not allow_reserved_capacity and chunk["size"] != minimum_chunk_size:
        raise RoundTripError("TEXT chunk has unsupported reserved capacity")
    if any(data[payload_end:]):
        raise RoundTripError("TEXT chunk padding is not zero")

    payload = bytearray(8)
    payload.extend(struct.pack(">I", count))
    payload.extend(bytes(count * 8))
    payload.extend(
        bytes(align(len(payload), TEXT_TABLE_ALIGNMENT) - len(payload))
    )
    rebuilt_offsets = {}
    for pointer in ordered_pointers:
        rebuilt_offsets[pointer] = len(payload)
        payload.extend(pointer_bytes[pointer])
        payload.append(0)

    for record in records:
        struct.pack_into(
            ">II",
            payload,
            12 + (record.ordinal - 1) * 8,
            record.key,
            rebuilt_offsets[16 + record.relative_offset],
        )

    chunk_size = (
        chunk["size"]
        if allow_reserved_capacity
        else align(16 + len(payload), TEXT_CHUNK_ALIGNMENT)
    )
    rebuilt = (
        struct.pack(">4sIII", b"TEXT", chunk_size, len(payload), CHUNK_MAGIC)
        + bytes(payload)
        + bytes(chunk_size - 16 - len(payload))
    )
    if rebuilt != data:
        raise RoundTripError(
            "TEXT payload is valid but not byte-canonical; refusing a delta"
        )
    return tuple(records), rebuilt


def parse_resource(
    data: bytes, *, allow_reserved_text_capacity: bool = False
) -> ParsedResource:
    file_size = len(data)
    stream = BytesIO(data)
    header = read_stz_index(stream, file_size)
    stream_ranges = (
        ("PTEX", header[9], header[10], header[11]),
        ("relocation", header[12], header[13], header[14]),
        ("texture", header[15], header[16], header[17]),
    )
    previous_end = STZ_HEADER_SIZE
    for label, offset, raw_size, stored_size in stream_ranges:
        if (raw_size == 0) != (stored_size == 0):
            raise RoundTripError(
                f"{label} stream has inconsistent declared sizes"
            )
        if offset < previous_end:
            raise RoundTripError(f"{label} stream overlaps or precedes prior data")
        previous_end = offset + stored_size

    ptex_offset, ptex_raw_size, ptex_stored_size = header[9:12]
    relocation_offset, relocation_raw_size, relocation_stored_size = header[12:15]
    texture_offset, texture_raw_size, texture_stored_size = header[15:18]
    ptex_raw = decompress_stream(
        stream, ptex_offset, ptex_raw_size, ptex_stored_size
    )
    relocation_raw = decompress_stream(
        stream,
        relocation_offset,
        relocation_raw_size,
        relocation_stored_size,
    )
    validate_zlib_stream(
        stream, texture_offset, texture_raw_size, texture_stored_size
    )

    ptex_chunks = tuple(iter_chunks(ptex_raw))
    relocation_chunks = (
        tuple(iter_chunks(relocation_raw)) if relocation_raw else ()
    )
    text_chunk = single_chunk(list(ptex_chunks), "TEXT")
    if text_chunk is None:
        raise RoundTripError("PTEX stream has no TEXT chunk")
    records, _ = canonical_text_chunk(
        text_chunk, allow_reserved_capacity=allow_reserved_text_capacity
    )

    return ParsedResource(
        header=header,
        data=data,
        ptex_offset=ptex_offset,
        ptex_raw_size=ptex_raw_size,
        ptex_stored_size=ptex_stored_size,
        ptex_stored=data[ptex_offset : ptex_offset + ptex_stored_size],
        ptex_raw=ptex_raw,
        relocation_offset=relocation_offset,
        relocation_raw_size=relocation_raw_size,
        relocation_stored_size=relocation_stored_size,
        relocation_stored=data[
            relocation_offset : relocation_offset + relocation_stored_size
        ],
        relocation_raw=relocation_raw,
        texture_offset=texture_offset,
        texture_raw_size=texture_raw_size,
        texture_stored_size=texture_stored_size,
        texture_stored=data[
            texture_offset : texture_offset + texture_stored_size
        ],
        ptex_chunks=ptex_chunks,
        relocation_chunks=relocation_chunks,
        text_records=records,
        text_chunk=text_chunk,
        semantic_sha256=semantic_inventory_sha256(records),
    )


def rebuild_unchanged_text(data: bytes) -> tuple[bytes, dict]:
    parsed = parse_resource(data)
    records, rebuilt_text_chunk = canonical_text_chunk(parsed.text_chunk)
    if records != parsed.text_records:
        raise RoundTripError("TEXT semantics changed during canonical rewrite")

    text_offset = parsed.text_chunk["offset"]
    text_size = parsed.text_chunk["size"]
    rebuilt_ptex = (
        parsed.ptex_raw[:text_offset]
        + rebuilt_text_chunk
        + parsed.ptex_raw[text_offset + text_size :]
    )
    if rebuilt_ptex != parsed.ptex_raw:
        raise RoundTripError("Unchanged TEXT rewrite changed the PTEX stream")

    rebuilt_ptex_stored = zlib.compress(rebuilt_ptex, ZLIB_LEVEL)
    rebuilt_relocation_stored = (
        zlib.compress(parsed.relocation_raw, ZLIB_LEVEL)
        if parsed.relocation_raw
        else b""
    )
    if rebuilt_ptex_stored != parsed.ptex_stored:
        raise RoundTripError(
            "PTEX zlib bytes are not reproducible at level 9; refusing a delta"
        )
    if rebuilt_relocation_stored != parsed.relocation_stored:
        raise RoundTripError(
            "RELO zlib bytes are not reproducible at level 9; refusing a delta"
        )

    replacements = (
        (parsed.ptex_offset, parsed.ptex_stored_size, rebuilt_ptex_stored),
        (
            parsed.relocation_offset,
            parsed.relocation_stored_size,
            rebuilt_relocation_stored,
        ),
    )
    output = bytearray()
    cursor = 0
    for offset, stored_size, replacement in replacements:
        output.extend(data[cursor:offset])
        output.extend(replacement)
        cursor = offset + stored_size
    output.extend(data[cursor:])
    rebuilt = bytes(output)

    reparsed = parse_resource(rebuilt)
    if reparsed.header != parsed.header:
        raise RoundTripError("Rebuilt outer index differs from the source")
    if reparsed.semantic_sha256 != parsed.semantic_sha256:
        raise RoundTripError("Rebuilt TEXT semantics differ from the source")
    if rebuilt != data:
        raise RoundTripError("Round trip produced a byte delta; output refused")

    report = {
        "status": "byte-identical",
        "byte_identical": True,
        "byte_delta": 0,
        "text_records": len(records),
        "semantic_inventory_sha256": parsed.semantic_sha256,
        "text_chunk": {
            "offset": text_offset,
            "size": text_size,
            "used": parsed.text_chunk["used"],
            "canonical_alignment": TEXT_CHUNK_ALIGNMENT,
            "byte_identical": rebuilt_text_chunk == parsed.text_chunk["data"],
        },
        "streams": {
            "ptex": {
                "offset": parsed.ptex_offset,
                "raw_size": parsed.ptex_raw_size,
                "stored_size": parsed.ptex_stored_size,
                "zlib_level": ZLIB_LEVEL,
                "zlib_byte_identical": True,
            },
            "relocation": {
                "offset": parsed.relocation_offset,
                "raw_size": parsed.relocation_raw_size,
                "stored_size": parsed.relocation_stored_size,
                "zlib_level": ZLIB_LEVEL,
                "zlib_byte_identical": True,
            },
            "texture": {
                "offset": parsed.texture_offset,
                "raw_size": parsed.texture_raw_size,
                "stored_size": parsed.texture_stored_size,
                "zlib_size_validated": True,
                "content_reinterpreted": False,
            },
        },
        "chunk_tags": [chunk["tag"] for chunk in parsed.ptex_chunks],
        "validation": {
            "outer_index": "ok",
            "stream_ranges": "non-overlapping",
            "chunk_framing": "ok",
            "zlib_sizes": "ok",
            "semantic_inventory_equality": True,
        },
        "text_replacement": "not-implemented",
    }
    return rebuilt, report


def write_bytes_atomic(output: Path, payload: bytes, overwrite: bool) -> None:
    if output.exists() and not overwrite:
        raise RoundTripError(f"Output already exists: {output}")
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary_name = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="wb",
            dir=output.parent,
            prefix=f".{output.name}.",
            suffix=".tmp",
            delete=False,
        ) as stream:
            temporary_name = stream.name
            stream.write(payload)
        os.replace(temporary_name, output)
    finally:
        if temporary_name and Path(temporary_name).exists():
            Path(temporary_name).unlink()


def roundtrip_file(
    source: Path, output: Path, overwrite: bool = False
) -> dict:
    source = source.resolve()
    repo_root = Path(__file__).resolve().parents[1]
    if not source.is_file():
        raise RoundTripError(f"Source is not a file: {source}")
    if not VARIANT_RE.fullmatch(source.name):
        raise RoundTripError(f"Unsupported resource name: {source.name}")

    try:
        target = ensure_output_outside_game(output, repo_root, source)
    except InventoryError as error:
        raise RoundTripError(str(error)) from error
    if target == source:
        raise RoundTripError("Refusing to overwrite the read-only input")
    if target.exists() and not overwrite:
        raise RoundTripError(f"Output already exists: {target}")

    rebuilt, report = rebuild_unchanged_text(source.read_bytes())
    write_bytes_atomic(target, rebuilt, overwrite)
    if sha256_file(target) != sha256_bytes(rebuilt):
        raise RoundTripError("Written output hash does not match validated bytes")

    report.update(
        {
            "source": str(source),
            "output": str(target),
            "source_size": source.stat().st_size,
            "output_size": target.stat().st_size,
            "source_sha256": sha256_file(source),
            "output_sha256": sha256_file(target),
        }
    )
    if report["source_sha256"] != report["output_sha256"]:
        raise RoundTripError("Written output differs from the source hash")
    return report


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source",
        type=Path,
        required=True,
        help="Selected input STZ file; opened read-only",
    )
    parser.add_argument(
        "--out",
        type=Path,
        required=True,
        help="Rebuilt STZ output path; must be outside game/",
    )
    parser.add_argument(
        "--overwrite",
        action="store_true",
        help="Replace an existing output file",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        result = roundtrip_file(args.source, args.out, args.overwrite)
    except (InventoryError, OSError) as error:
        print(f"error: {error}")
        return 2
    print(json.dumps(result, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
