"""Capacity-preserving text writes for selected Xbox 360 STZ resources.

The writer replaces existing TEXT keys without changing the source TEXT chunk
capacity or the raw size of the PTEX stream. It preserves all non-TEXT chunk
bytes, updates the outer stream offsets when the recompressed PTEX stream
changes size, and refuses resources whose container layout is not proven safe.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import re
import struct
from typing import Any
import zlib

try:
    from .xbox360_stz_inventory import (
        CHUNK_MAGIC,
        STZ_HEADER_SIZE,
        VARIANT_RE,
        InventoryError,
        ensure_output_outside_game,
        sha256_bytes,
        sha256_file,
    )
    from .xbox360_stz_roundtrip import (
        TEXT_CHUNK_ALIGNMENT,
        TEXT_TABLE_ALIGNMENT,
        ParsedResource,
        RoundTripError,
        TextRecord,
        align,
        canonical_text_chunk,
        parse_resource,
        write_bytes_atomic,
    )
except ImportError:
    from xbox360_stz_inventory import (
        CHUNK_MAGIC,
        STZ_HEADER_SIZE,
        VARIANT_RE,
        InventoryError,
        ensure_output_outside_game,
        sha256_bytes,
        sha256_file,
    )
    from xbox360_stz_roundtrip import (
        TEXT_CHUNK_ALIGNMENT,
        TEXT_TABLE_ALIGNMENT,
        ParsedResource,
        RoundTripError,
        TextRecord,
        align,
        canonical_text_chunk,
        parse_resource,
        write_bytes_atomic,
    )


ZLIB_LEVEL = 9
MAX_MAPPING_BYTES = 16 * 1024 * 1024
KEY_RE = re.compile(r"^[0-9A-Fa-f]{8}$")
ENCODING_ALIASES = {
    "utf-8": "utf-8",
    "utf8": "utf-8",
    "utf-16": "utf-16-be",
    "utf-16-be": "utf-16-be",
    "utf16-be": "utf-16-be",
    "utf-16-le": "utf-16-le",
    "utf16-le": "utf-16-le",
}


class TextWriteError(RoundTripError):
    """Raised when a requested text write cannot be proven safe."""


@dataclass(frozen=True)
class Replacement:
    key: int
    text: str


@dataclass(frozen=True)
class TextMapping:
    encoding: str
    replacements: tuple[Replacement, ...]
    source_sha256: str | None


@dataclass(frozen=True)
class PlannedString:
    source_offset: int
    encoded_text: bytes
    keys: tuple[int, ...]
    order: tuple[int, ...]


def normalize_encoding(value: str) -> str:
    if not isinstance(value, str):
        raise TextWriteError("Text encoding must be a string")
    normalized = ENCODING_ALIASES.get(value.strip().casefold())
    if normalized is None:
        raise TextWriteError(f"Unsupported text encoding: {value}")
    return normalized


def encode_text(text: str, encoding: str) -> bytes:
    """Encode one replacement and validate strict decode equality."""
    if not isinstance(text, str):
        raise TextWriteError("Replacement text must be a string")
    if "\0" in text:
        raise TextWriteError("Replacement text contains a literal NUL character")
    normalized = normalize_encoding(encoding)
    codec = "utf-8" if normalized == "utf-8" else normalized
    try:
        encoded = text.encode(codec, errors="strict")
        decoded = encoded.decode(codec, errors="strict")
    except UnicodeError as error:
        raise TextWriteError(f"Replacement cannot be encoded as {normalized}") from error
    if decoded != text:
        raise TextWriteError(f"Replacement does not round-trip as {normalized}")
    return encoded


def require_legacy_text_encoding(encoding: str) -> None:
    """Reject encodings the untyped, single-NUL TEXT format cannot represent."""
    normalized = normalize_encoding(encoding)
    if normalized != "utf-8":
        raise TextWriteError(
            "This TEXT layout has no encoding marker and is validated as UTF-8; "
            "UTF-16 writes are refused"
        )


def parse_replacement_key(value: Any, index: int) -> int:
    if not isinstance(value, str) or not KEY_RE.fullmatch(value):
        raise TextWriteError(
            f"Replacement {index} key must be an eight-digit hexadecimal string"
        )
    return int(value, 16)


def reject_duplicate_json_keys(pairs: list[tuple[str, Any]]) -> dict[str, Any]:
    result = {}
    for key, value in pairs:
        if key in result:
            raise TextWriteError(f"Duplicate mapping JSON field: {key}")
        result[key] = value
    return result


def load_mapping(path: Path) -> TextMapping:
    if not path.is_file():
        raise TextWriteError(f"Mapping is not a file: {path}")
    size = path.stat().st_size
    if size > MAX_MAPPING_BYTES:
        raise TextWriteError("Mapping file exceeds the 16 MiB safety limit")
    try:
        payload = json.loads(
            path.read_text(encoding="utf-8"),
            object_pairs_hook=reject_duplicate_json_keys,
        )
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise TextWriteError(f"Cannot read mapping JSON: {error}") from error
    if not isinstance(payload, dict):
        raise TextWriteError("Mapping root must be an object")
    allowed_keys = {
        "schema_version",
        "encoding",
        "source_sha256",
        "replacements",
    }
    unknown = set(payload) - allowed_keys
    if unknown:
        raise TextWriteError(
            f"Unknown mapping field(s): {', '.join(sorted(unknown))}"
        )
    if payload.get("schema_version") != 1:
        raise TextWriteError("Mapping schema_version must be 1")
    encoding = normalize_encoding(payload.get("encoding"))

    source_sha256 = payload.get("source_sha256")
    if source_sha256 is not None and (
        not isinstance(source_sha256, str)
        or not re.fullmatch(r"[0-9a-fA-F]{64}", source_sha256)
    ):
        raise TextWriteError("source_sha256 must be 64 hexadecimal characters")

    raw_replacements = payload.get("replacements")
    if not isinstance(raw_replacements, list):
        raise TextWriteError("Mapping replacements must be an array")
    replacements = []
    seen_keys = set()
    for index, item in enumerate(raw_replacements, 1):
        if not isinstance(item, dict):
            raise TextWriteError(f"Replacement {index} must be an object")
        unknown = set(item) - {"key", "text"}
        if unknown:
            raise TextWriteError(
                f"Replacement {index} has unknown field(s): "
                f"{', '.join(sorted(unknown))}"
            )
        if "text" not in item:
            raise TextWriteError(f"Replacement {index} is missing text")
        key = parse_replacement_key(item.get("key"), index)
        if key in seen_keys:
            raise TextWriteError(f"Duplicate replacement key: {key:08X}")
        seen_keys.add(key)
        replacements.append(Replacement(key=key, text=item.get("text")))
    return TextMapping(
        encoding=encoding,
        replacements=tuple(replacements),
        source_sha256=(
            source_sha256.casefold() if source_sha256 is not None else None
        ),
    )


def plan_text_strings(
    records: tuple[TextRecord, ...],
    encoded_by_key: dict[int, bytes],
) -> tuple[PlannedString, ...]:
    """Preserve source pointer groups unless a replacement splits one."""
    source_groups: dict[int, list[TextRecord]] = {}
    keys = {record.key for record in records}
    unknown = set(encoded_by_key) - keys
    if unknown:
        formatted = ", ".join(f"{key:08X}" for key in sorted(unknown))
        raise TextWriteError(f"Replacement key(s) not present in TEXT: {formatted}")

    for record in records:
        source_groups.setdefault(record.relative_offset, []).append(record)

    planned = []
    for source_offset in sorted(source_groups):
        group = source_groups[source_offset]
        unchanged = [
            record for record in group if record.key not in encoded_by_key
        ]
        if unchanged:
            encoded = unchanged[0].encoded_text
            if any(record.encoded_text != encoded for record in unchanged):
                raise TextWriteError(
                    "TEXT pointer group contains inconsistent source bytes"
                )
            planned.append(
                PlannedString(
                    source_offset=source_offset,
                    encoded_text=encoded,
                    keys=tuple(record.key for record in unchanged),
                    order=tuple(record.ordinal for record in unchanged),
                )
            )

        changed_by_bytes: dict[bytes, list[TextRecord]] = {}
        for record in group:
            encoded = encoded_by_key.get(record.key)
            if encoded is not None:
                changed_by_bytes.setdefault(encoded, []).append(record)
        changed_groups = sorted(
            changed_by_bytes.items(),
            key=lambda item: min(record.ordinal for record in item[1]),
        )
        for encoded, changed in changed_groups:
            planned.append(
                PlannedString(
                    source_offset=source_offset,
                    encoded_text=encoded,
                    keys=tuple(record.key for record in changed),
                    order=tuple(record.ordinal for record in changed),
                )
            )
    return tuple(planned)


def build_text_chunk(
    records: tuple[TextRecord, ...],
    encoded_by_key: dict[int, bytes],
    capacity: int,
) -> tuple[bytes, dict]:
    """Build a TEXT chunk without changing its source storage capacity."""
    if capacity < TEXT_CHUNK_ALIGNMENT or capacity % TEXT_CHUNK_ALIGNMENT:
        raise TextWriteError("TEXT source capacity is not 64-byte aligned")
    planned = plan_text_strings(records, encoded_by_key)
    count = len(records)

    payload = bytearray(8)
    payload.extend(struct.pack(">I", count))
    payload.extend(bytes(count * 8))
    payload.extend(
        bytes(align(len(payload), TEXT_TABLE_ALIGNMENT) - len(payload))
    )

    string_offsets = {}
    for planned_string in planned:
        relative_offset = len(payload)
        for ordinal in planned_string.order:
            string_offsets[ordinal] = relative_offset
        payload.extend(planned_string.encoded_text)
        payload.append(0)

    record_by_ordinal = {record.ordinal: record for record in records}
    for ordinal, relative_offset in string_offsets.items():
        record = record_by_ordinal[ordinal]
        struct.pack_into(
            ">II",
            payload,
            12 + (record.ordinal - 1) * 8,
            record.key,
            relative_offset,
        )

    used = len(payload)
    if 16 + used > capacity:
        raise TextWriteError(
            f"TEXT replacement requires {16 + used} bytes but capacity is "
            f"{capacity}"
        )
    chunk = (
        struct.pack(">4sIII", b"TEXT", capacity, used, CHUNK_MAGIC)
        + bytes(payload)
        + bytes(capacity - 16 - used)
    )
    parsed_records, rebuilt = canonical_text_chunk(
        {
            "tag": "TEXT",
            "offset": 0,
            "size": capacity,
            "used": used,
            "data": chunk,
        },
        allow_reserved_capacity=True,
    )
    if rebuilt != chunk or len(parsed_records) != count:
        raise TextWriteError("Constructed TEXT chunk failed canonical validation")

    report = {
        "capacity_bytes": capacity,
        "used_bytes": used,
        "headroom_bytes": capacity - 16 - used,
        "minimum_aligned_bytes": align(16 + used, TEXT_CHUNK_ALIGNMENT),
        "string_count": len(planned),
        "shared_pointer_groups": sum(
            len(planned_string.keys) > 1 for planned_string in planned
        ),
    }
    return chunk, report


def validate_writable_container(parsed: ParsedResource) -> tuple[bytes, bytes]:
    header = parsed.header
    if header[1] or header[2] or header[4] or header[5] or header[7] or header[8]:
        raise TextWriteError("STZ header contains unresolved non-zero metadata")
    for label, offset in (
        ("PTEX", parsed.ptex_offset),
        ("relocation", parsed.relocation_offset),
        ("texture", parsed.texture_offset),
    ):
        if offset % 8:
            raise TextWriteError(f"{label} stream offset is not 8-byte aligned")

    ptex_end = parsed.ptex_offset + parsed.ptex_stored_size
    relocation_end = parsed.relocation_offset + parsed.relocation_stored_size
    texture_end = parsed.texture_offset + parsed.texture_stored_size
    if not (
        STZ_HEADER_SIZE
        <= parsed.ptex_offset
        <= ptex_end
        <= parsed.relocation_offset
        <= relocation_end
        <= parsed.texture_offset
        <= texture_end
        <= len(parsed.data)
    ):
        raise TextWriteError("STZ stream ranges are not writable in source order")

    prefix_gap = parsed.data[STZ_HEADER_SIZE : parsed.ptex_offset]
    ptex_to_relocation = parsed.data[ptex_end : parsed.relocation_offset]
    relocation_to_texture = parsed.data[
        relocation_end : parsed.texture_offset
    ]
    for label, gap in (
        ("header-to-PTEX", prefix_gap),
        ("PTEX-to-RELO", ptex_to_relocation),
        ("RELO-to-texture", relocation_to_texture),
    ):
        if any(gap):
            raise TextWriteError(f"{label} gap contains non-zero unknown bytes")
    return ptex_to_relocation, relocation_to_texture


def rebuild_with_text_replacements(
    data: bytes, mapping: TextMapping
) -> tuple[bytes, dict]:
    require_legacy_text_encoding(mapping.encoding)
    parsed = parse_resource(data)
    ptex_to_relocation, relocation_to_texture = validate_writable_container(
        parsed
    )

    source_by_key = {record.key: record for record in parsed.text_records}
    encoded_by_key = {}
    replacement_report = []
    for replacement in mapping.replacements:
        source = source_by_key.get(replacement.key)
        if source is None:
            raise TextWriteError(
                f"Replacement key not present in TEXT: {replacement.key:08X}"
            )
        encoded = encode_text(replacement.text, mapping.encoding)
        if b"\0" in encoded:
            raise TextWriteError(
                f"TEXT {replacement.key:08X} encoding contains an embedded NUL"
            )
        encoded_by_key[replacement.key] = encoded
        replacement_report.append(
            {
                "key": f"{replacement.key:08X}",
                "source_utf8_bytes": len(source.encoded_text),
                "replacement_encoded_bytes": len(encoded),
                "replacement_sha256": sha256_bytes(encoded),
            }
        )

    rebuilt_text_chunk, capacity_report = build_text_chunk(
        parsed.text_records,
        encoded_by_key,
        parsed.text_chunk["size"],
    )
    text_offset = parsed.text_chunk["offset"]
    text_size = parsed.text_chunk["size"]
    source_prefix = parsed.ptex_raw[:text_offset]
    source_suffix = parsed.ptex_raw[text_offset + text_size :]
    rebuilt_ptex = source_prefix + rebuilt_text_chunk + source_suffix
    if len(rebuilt_ptex) != len(parsed.ptex_raw):
        raise TextWriteError("TEXT rewrite changed the PTEX raw size")

    rebuilt_ptex_stored = zlib.compress(rebuilt_ptex, ZLIB_LEVEL)
    ptex_stored_delta = (
        len(rebuilt_ptex_stored) - parsed.ptex_stored_size
    )
    new_ptex_end = parsed.ptex_offset + len(rebuilt_ptex_stored)
    new_relocation_offset = align(
        new_ptex_end + len(ptex_to_relocation), 8
    )
    new_relocation_end = (
        new_relocation_offset + parsed.relocation_stored_size
    )
    new_texture_offset = align(
        new_relocation_end + len(relocation_to_texture), 8
    )
    new_texture_end = new_texture_offset + parsed.texture_stored_size
    trailing = parsed.data[
        parsed.texture_offset + parsed.texture_stored_size :
    ]

    header = list(parsed.header)
    header[11] = len(rebuilt_ptex_stored)
    header[12] = new_relocation_offset
    header[15] = new_texture_offset
    output = bytearray(parsed.data[: parsed.ptex_offset])
    struct.pack_into(">18I", output, 0, *header)
    output.extend(rebuilt_ptex_stored)
    output.extend(bytes(new_relocation_offset - new_ptex_end))
    output.extend(parsed.relocation_stored)
    output.extend(bytes(new_texture_offset - new_relocation_end))
    output.extend(parsed.texture_stored)
    output.extend(trailing)
    if len(output) != new_texture_end + len(trailing):
        raise TextWriteError("Rebuilt container length is inconsistent")
    rebuilt = bytes(output)

    reparsed = parse_resource(rebuilt, allow_reserved_text_capacity=True)
    if reparsed.relocation_raw != parsed.relocation_raw:
        raise TextWriteError("Rebuilt relocation stream changed")
    if reparsed.texture_stored != parsed.texture_stored:
        raise TextWriteError("Rebuilt texture stream changed")
    if reparsed.text_chunk["size"] != text_size:
        raise TextWriteError("Rebuilt TEXT capacity changed")
    if reparsed.ptex_raw[:text_offset] != source_prefix:
        raise TextWriteError("Rebuilt PTEX prefix changed")
    if reparsed.ptex_raw[text_offset + text_size :] != source_suffix:
        raise TextWriteError("Rebuilt PTEX suffix changed")

    expected_by_key = {
        record.key: encoded_by_key.get(record.key, record.encoded_text)
        for record in parsed.text_records
    }
    for record in reparsed.text_records:
        if record.encoded_text != expected_by_key[record.key]:
            raise TextWriteError(
                f"Rebuilt TEXT {record.key:08X} does not match its request"
            )

    expected_headers = {
        index: parsed.header[index]
        for index in range(len(parsed.header))
        if index not in {11, 12, 15}
    }
    actual_headers = {
        index: reparsed.header[index]
        for index in range(len(reparsed.header))
        if index not in {11, 12, 15}
    }
    if actual_headers != expected_headers:
        raise TextWriteError("Rebuilt header changed fields outside stream offsets")

    byte_identical = rebuilt == data
    report = {
        "status": "byte-identical" if byte_identical else "written",
        "byte_identical": byte_identical,
        "encoding": mapping.encoding,
        "text_replacement": (
            "none" if not mapping.replacements else "capacity-preserving"
        ),
        "replacements": replacement_report,
        "text_chunk": capacity_report,
        "streams": {
            "ptex": {
                "raw_size": len(rebuilt_ptex),
                "source_stored_size": parsed.ptex_stored_size,
                "rebuilt_stored_size": len(rebuilt_ptex_stored),
                "stored_size_delta": ptex_stored_delta,
                "zlib_level": ZLIB_LEVEL,
            },
            "relocation": {
                "source_offset": parsed.relocation_offset,
                "rebuilt_offset": new_relocation_offset,
                "stored_size": parsed.relocation_stored_size,
                "stored_bytes_preserved": True,
            },
            "texture": {
                "source_offset": parsed.texture_offset,
                "rebuilt_offset": new_texture_offset,
                "stored_size": parsed.texture_stored_size,
                "stored_bytes_preserved": True,
            },
        },
        "validation": {
            "source_semantic_sha256_preserved": parsed.semantic_sha256
            == reparsed.semantic_sha256,
            "text_capacity_preserved": True,
            "non_text_ptex_bytes_preserved": True,
            "relocation_payload_preserved": True,
            "texture_stored_bytes_preserved": True,
            "outer_stream_ranges": "non-overlapping",
            "unknown_header_fields": "zero",
        },
        "source_semantic_sha256": parsed.semantic_sha256,
        "output_semantic_sha256": reparsed.semantic_sha256,
        "source_size": len(data),
        "output_size": len(rebuilt),
    }
    return rebuilt, report


def write_text_file(
    source: Path, output: Path, mapping_path: Path, overwrite: bool = False
) -> dict:
    source = source.resolve()
    repo_root = Path(__file__).resolve().parents[1]
    if not source.is_file():
        raise TextWriteError(f"Source is not a file: {source}")
    if not VARIANT_RE.fullmatch(source.name):
        raise TextWriteError(f"Unsupported resource name: {source.name}")
    mapping = load_mapping(mapping_path)

    try:
        target = ensure_output_outside_game(output, repo_root, source)
    except InventoryError as error:
        raise TextWriteError(str(error)) from error
    if target == source:
        raise TextWriteError("Refusing to overwrite the read-only input")
    if target.exists() and not overwrite:
        raise TextWriteError(f"Output already exists: {target}")

    source_data = source.read_bytes()
    source_sha256 = sha256_bytes(source_data)
    if mapping.source_sha256 and mapping.source_sha256 != source_sha256:
        raise TextWriteError("Source SHA-256 does not match the mapping guard")
    rebuilt, report = rebuild_with_text_replacements(source_data, mapping)
    write_bytes_atomic(target, rebuilt, overwrite)
    if sha256_file(target) != sha256_bytes(rebuilt):
        raise TextWriteError("Written output hash does not match validated bytes")

    report.update(
        {
            "source": str(source),
            "output": str(target),
            "source_sha256": source_sha256,
            "output_sha256": sha256_file(target),
        }
    )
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
        "--mapping",
        type=Path,
        required=True,
        help="UTF-8 JSON replacement mapping",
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
        result = write_text_file(
            args.source, args.out, args.mapping, args.overwrite
        )
    except (InventoryError, OSError) as error:
        print(f"error: {error}")
        return 2
    print(json.dumps(result, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
