"""Read-only inventory for selected Xbox 360 STZ TEXT resources.

The reader covers the 72-byte big-endian STZ index used by the selected
Frontend, MCMsgs, and subtitles_proj resources, plus their PTEX TEXT table.
It deliberately does not decompress texture streams, resolve font/layout
metadata, or implement a resource writer.
"""
from __future__ import annotations

import argparse
from collections import Counter
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import tempfile
from typing import BinaryIO
import zlib


STZ_HEADER_SIZE = 72
CHUNK_MAGIC = 0x44332211
MAX_DECOMPRESSED_STREAM = 512 * 1024 * 1024
FAMILY_ORDER = ("Frontend", "MCMsgs", "subtitles_proj")
LANGUAGE_ORDER = ("EN", "FR", "GE", "IT", "SP")
LANGUAGE_TAGS = {
    "EN": "en",
    "FR": "fr",
    "GE": "de",
    "IT": "it",
    "SP": "es",
}
VARIANT_RE = re.compile(
    r"^(Frontend|MCMsgs|subtitles_proj)_(EN|FR|GE|IT|SP)\.stz$",
    re.IGNORECASE,
)


class InventoryError(ValueError):
    """Raised when an input cannot be inventoried safely."""


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def read_exact(stream: BinaryIO, size: int) -> bytes:
    data = stream.read(size)
    if len(data) != size:
        raise InventoryError("STZ stream is truncated")
    return data


def read_stz_index(stream: BinaryIO, file_size: int) -> tuple[int, ...]:
    if file_size < STZ_HEADER_SIZE:
        raise InventoryError("STZ header is truncated")
    stream.seek(0)
    header = struct.unpack(">18I", read_exact(stream, STZ_HEADER_SIZE))
    if header[0] != STZ_HEADER_SIZE or any(
        header[index] != STZ_HEADER_SIZE for index in (3, 6, 9)
    ):
        raise InventoryError("Unsupported STZ index layout")
    for offset, raw_size, stored_size in (
        (header[9], header[10], header[11]),
        (header[12], header[13], header[14]),
        (header[15], header[16], header[17]),
    ):
        if offset < STZ_HEADER_SIZE:
            raise InventoryError("STZ stream offset precedes the header")
        if offset + stored_size > file_size:
            raise InventoryError("STZ stream exceeds file size")
        if raw_size > MAX_DECOMPRESSED_STREAM:
            raise InventoryError("STZ decompressed stream exceeds the safety limit")
    return header


def decompress_stream(
    stream: BinaryIO, offset: int, raw_size: int, stored_size: int
) -> bytes:
    if raw_size == 0 and stored_size == 0:
        return b""
    stream.seek(offset)
    compressed = read_exact(stream, stored_size)
    decompressor = zlib.decompressobj()
    try:
        data = decompressor.decompress(compressed, raw_size + 1)
        if len(data) > raw_size:
            raise InventoryError("STZ stream expands beyond its declared size")
        data += decompressor.flush(raw_size + 1 - len(data))
    except zlib.error as error:
        raise InventoryError(f"Invalid STZ compressed stream: {error}") from error
    if (
        len(data) != raw_size
        or not decompressor.eof
        or decompressor.unused_data
        or decompressor.unconsumed_tail
    ):
        raise InventoryError("STZ stream does not match its declared size")
    return data


def iter_chunks(data: bytes) -> list[dict]:
    chunks = []
    offset = 0
    while offset < len(data):
        if offset + 16 > len(data):
            raise InventoryError(f"Truncated chunk header at {offset:#x}")
        tag_raw, size, used, magic = struct.unpack_from(">4sIII", data, offset)
        if (
            size < 16
            or offset + size > len(data)
            or used > size - 16
            or magic != CHUNK_MAGIC
        ):
            raise InventoryError(f"Invalid {tag_raw!r} chunk at {offset:#x}")
        try:
            tag = tag_raw.decode("ascii")
        except UnicodeDecodeError as error:
            raise InventoryError(f"Non-ASCII chunk tag at {offset:#x}") from error
        chunks.append(
            {
                "tag": tag,
                "offset": offset,
                "size": size,
                "used": used,
                "data": data[offset : offset + size],
            }
        )
        offset += size
    return chunks


def single_chunk(chunks: list[dict], tag: str) -> dict | None:
    matches = [chunk for chunk in chunks if chunk["tag"] == tag]
    if len(matches) > 1:
        raise InventoryError(f"Duplicate {tag} chunk")
    return matches[0] if matches else None


def read_font_count(ptex_chunks: list[dict]) -> int:
    chunk = single_chunk(ptex_chunks, "FONT")
    if chunk is None:
        return 0
    data = chunk["data"]
    if chunk["used"] < 12:
        raise InventoryError("FONT chunk is truncated")
    count = struct.unpack_from(">I", data, 24)[0]
    if 28 + count * 32 > 16 + chunk["used"]:
        raise InventoryError("FONT descriptor table exceeds its payload")
    return count


def read_text_records(ptex_chunks: list[dict]) -> list[dict]:
    chunk = single_chunk(ptex_chunks, "TEXT")
    if chunk is None:
        return []
    data = chunk["data"]
    payload_end = 16 + chunk["used"]
    if chunk["used"] < 12:
        raise InventoryError("TEXT chunk is truncated")
    count = struct.unpack_from(">I", data, 24)[0]
    table_end = 28 + count * 8
    if table_end > payload_end:
        raise InventoryError("TEXT table exceeds its payload")

    records = []
    seen_keys = set()
    for ordinal in range(1, count + 1):
        key, relative = struct.unpack_from(
            ">II", data, 28 + (ordinal - 1) * 8
        )
        key_text = f"{key:08X}"
        if key_text in seen_keys:
            raise InventoryError(f"Duplicate TEXT key {key_text}")
        seen_keys.add(key_text)
        string_offset = 16 + relative
        if string_offset < table_end or string_offset >= payload_end:
            raise InventoryError(f"TEXT {key_text} string pointer is outside its payload")
        terminator = data.find(b"\0", string_offset, payload_end)
        if terminator < 0:
            raise InventoryError(f"TEXT {key_text} string is not NUL terminated")
        try:
            source_text = data[string_offset:terminator].decode("utf-8")
        except UnicodeDecodeError as error:
            raise InventoryError(f"TEXT {key_text} is not valid UTF-8") from error
        records.append(
            {
                "key": key_text,
                "ordinal": ordinal,
                "source_text": source_text,
            }
        )
    return records


def codepoints(text: str) -> list[str]:
    return [f"U+{value:04X}" for value in sorted({ord(char) for char in text})]


def resource_sort_key(path: Path) -> tuple[int, int, str]:
    match = VARIANT_RE.fullmatch(path.name)
    if not match:
        return (99, 99, path.name)
    family = next(
        canonical
        for canonical in FAMILY_ORDER
        if canonical.casefold() == match.group(1).casefold()
    )
    language = match.group(2).upper()
    return (
        FAMILY_ORDER.index(family),
        LANGUAGE_ORDER.index(language),
        path.name,
    )


def discover_resources(source_root: Path) -> list[Path]:
    if not source_root.is_dir():
        raise InventoryError(f"Source root is not a directory: {source_root}")
    resources = [
        path
        for path in source_root.iterdir()
        if path.is_file() and VARIANT_RE.fullmatch(path.name)
    ]
    if not resources:
        raise InventoryError("No Frontend, MCMsgs, or subtitles_proj STZ resources found")
    return sorted(resources, key=resource_sort_key)


def record_map_entry(
    resource_id: str, record: dict, redact_source_text: bool
) -> dict:
    source_text = record["source_text"]
    encoded = source_text.encode("utf-8")
    return {
        "record_id": f"{resource_id}:TEXT:{record['key']}",
        "record_identity": {
            "kind": "TEXT",
            "key": record["key"],
            "ordinal": record["ordinal"],
            "status": "decoded",
        },
        "source_text": {
            "text": None if redact_source_text else source_text,
            "sha256": sha256_bytes(encoded),
            "utf8_bytes": len(encoded),
            "status": "redacted" if redact_source_text else "decoded",
        },
        "reviewed_zh_cn": {
            "text": None,
            "status": "unreviewed",
            "reviewer": None,
            "reviewed_at": None,
        },
        "encoding_layout": {
            "source_encoding": "utf-8",
            "source_encoding_status": "validated",
            "layout_status": "unresolved",
            "object_id": None,
            "font_key": None,
            "max_width": None,
            "line_breaks": "source-preserved",
        },
        "required_glyphs": {
            "source_codepoints": codepoints(source_text),
            "reviewed_zh_cn_codepoints": [],
            "status": "source-only",
        },
    }


def inventory_resource(path: Path, redact_source_text: bool) -> dict:
    match = VARIANT_RE.fullmatch(path.name)
    if not match:
        raise InventoryError(f"Unsupported resource name: {path.name}")
    family = next(
        canonical
        for canonical in FAMILY_ORDER
        if canonical.casefold() == match.group(1).casefold()
    )
    source_language_tag = match.group(2).upper()
    resource_id = f"{family}_{source_language_tag}"
    file_size = path.stat().st_size

    with path.open("rb") as stream:
        header = read_stz_index(stream, file_size)
        ptex = decompress_stream(stream, header[9], header[10], header[11])
        relo = decompress_stream(stream, header[12], header[13], header[14])

    ptex_chunks = iter_chunks(ptex)
    relo_chunks = iter_chunks(relo) if relo else []
    text_records = read_text_records(ptex_chunks)
    if not text_records:
        raise InventoryError(f"{path.name} has no TEXT records")
    font_count = read_font_count(ptex_chunks)

    try:
        display_path = path.resolve().relative_to(
            Path(__file__).resolve().parents[1]
        ).as_posix()
    except ValueError:
        display_path = path.name

    return {
        "resource_id": resource_id,
        "family": family,
        "source_language_tag": source_language_tag,
        "language_tag": LANGUAGE_TAGS[source_language_tag],
        "source_path": display_path,
        "source_sha256": sha256_file(path),
        "source_size": file_size,
        "container": {
            "status": "validated-supported-fields",
            "header_layout": "72-byte-big-endian-index",
            "ptex": {
                "offset": header[9],
                "raw_size": header[10],
                "stored_size": header[11],
                "raw_sha256": sha256_bytes(ptex),
            },
            "relocation": {
                "offset": header[12],
                "raw_size": header[13],
                "stored_size": header[14],
                "raw_sha256": sha256_bytes(relo),
                "chunk_count": len(relo_chunks),
                "status": "stream-decoded-only",
            },
            "texture": {
                "offset": header[15],
                "raw_size": header[16],
                "stored_size": header[17],
                "status": "metadata-only",
            },
            "chunk_tags": [chunk["tag"] for chunk in ptex_chunks],
            "text_count": len(text_records),
            "font_count": font_count,
        },
        "records": [
            record_map_entry(resource_id, record, redact_source_text)
            for record in text_records
        ],
    }


def ensure_output_outside_game(
    output: Path, repo_root: Path, source_root: Path
) -> Path:
    target = output.resolve()
    if any(part.casefold() == "game" for part in target.parts):
        raise InventoryError("Refusing to write output under game/")

    game_roots = {(repo_root / "game").resolve()}
    for candidate in (source_root, *source_root.parents):
        if candidate.name.casefold() == "game":
            game_roots.add(candidate.resolve())
    for game_root in game_roots:
        if target == game_root or game_root in target.parents:
            raise InventoryError("Refusing to write output under game/")
    return target


def write_json_atomic(output: Path, payload: dict, overwrite: bool) -> None:
    if output.exists() and not overwrite:
        raise InventoryError(f"Output already exists: {output}")
    output.parent.mkdir(parents=True, exist_ok=True)
    temporary_name = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            newline="\n",
            dir=output.parent,
            prefix=f".{output.name}.",
            suffix=".tmp",
            delete=False,
        ) as stream:
            temporary_name = stream.name
            json.dump(payload, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
        os.replace(temporary_name, output)
    finally:
        if temporary_name and Path(temporary_name).exists():
            Path(temporary_name).unlink()


def inventory(
    source_root: Path, output: Path, redact_source_text: bool, overwrite: bool
) -> dict:
    repo_root = Path(__file__).resolve().parents[1]
    source_root = source_root.resolve()
    output = ensure_output_outside_game(output, repo_root, source_root)
    resources = [
        inventory_resource(path, redact_source_text)
        for path in discover_resources(source_root)
    ]

    family_counts = Counter(resource["family"] for resource in resources)
    language_counts = Counter(
        resource["source_language_tag"] for resource in resources
    )
    all_records = [
        record for resource in resources for record in resource["records"]
    ]
    source_hashes = {
        record["source_text"]["sha256"] for record in all_records
    }
    try:
        source_root_display = source_root.relative_to(repo_root).as_posix()
    except ValueError:
        source_root_display = source_root.name

    result = {
        "schema_version": 1,
        "generated_at": datetime.now(timezone.utc)
        .replace(microsecond=0)
        .isoformat()
        .replace("+00:00", "Z"),
        "generator": "tools/xbox360_stz_inventory.py",
        "scope": {
            "families": list(FAMILY_ORDER),
            "source_language_tags": list(LANGUAGE_ORDER),
            "source_root": source_root_display,
            "selection_rule": "direct child STZ files matching "
            "(Frontend|MCMsgs|subtitles_proj)_(EN|FR|GE|IT|SP).stz",
        },
        "capabilities": {
            "selected_stz_container_read": "validated-for-output-resources",
            "selected_text_table_read": "validated-for-output-resources",
            "font_layout": "unresolved",
            "container_write": "capacity-preserving-text-write",
            "text_replacement": "utf-8-byte-string-only",
            "game_modified": False,
        },
        "resources": resources,
        "counts": {
            "resource_count": len(resources),
            "expected_resource_count": len(FAMILY_ORDER) * len(LANGUAGE_ORDER),
            "complete_variant_set": len(resources)
            == len(FAMILY_ORDER) * len(LANGUAGE_ORDER),
            "record_count": len(all_records),
            "unique_source_text_count": len(source_hashes),
            "by_family": {
                family: family_counts.get(family, 0) for family in FAMILY_ORDER
            },
            "by_source_language": {
                language: language_counts.get(language, 0)
                for language in LANGUAGE_ORDER
            },
        },
    }
    write_json_atomic(output, result, overwrite)
    return result


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source-root",
        type=Path,
        default=Path("game/unpacked/Resource/SumoTool"),
        help="Directory containing the selected STZ files",
    )
    parser.add_argument(
        "--out",
        type=Path,
        required=True,
        help="JSON map output path; must be outside game/",
    )
    parser.add_argument(
        "--redact-source-text",
        action="store_true",
        help="Keep source hashes and identities but omit source strings",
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
        result = inventory(
            source_root=args.source_root,
            output=args.out,
            redact_source_text=args.redact_source_text,
            overwrite=args.overwrite,
        )
    except (InventoryError, OSError) as error:
        print(f"error: {error}")
        return 2
    print(json.dumps(result["counts"], ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
