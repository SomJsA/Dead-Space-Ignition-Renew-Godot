"""Focused tests for capacity-preserving Xbox 360 STZ text writes."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zlib

try:
    from .xbox360_stz_roundtrip import RoundTripError, parse_resource
    from .xbox360_stz_text_write import (
        Replacement,
        TextMapping,
        TextWriteError,
        encode_text,
        load_mapping,
        rebuild_with_text_replacements,
        write_text_file,
    )
except ImportError:
    from xbox360_stz_roundtrip import RoundTripError, parse_resource
    from xbox360_stz_text_write import (
        Replacement,
        TextMapping,
        TextWriteError,
        encode_text,
        load_mapping,
        rebuild_with_text_replacements,
        write_text_file,
    )

try:
    import jsonschema
except ImportError:
    jsonschema = None


ROOT = Path(__file__).resolve().parents[1]


def align(value: int, boundary: int) -> int:
    return (value + boundary - 1) // boundary * boundary


def make_chunk(tag: bytes, payload: bytes, alignment: int = 64) -> bytes:
    size = align(16 + len(payload), alignment)
    return (
        struct.pack(">4sIII", tag, size, len(payload), 0x44332211)
        + payload
        + bytes(size - 16 - len(payload))
    )


def make_text_chunk(records: list[tuple[int, str]]) -> bytes:
    payload = bytearray(8)
    payload.extend(struct.pack(">I", len(records)))
    payload.extend(bytes(len(records) * 8))
    payload.extend(bytes(align(len(payload), 16) - len(payload)))

    string_offsets: dict[bytes, int] = {}
    for index, (key, text) in enumerate(records):
        encoded = text.encode("utf-8") + b"\0"
        if encoded not in string_offsets:
            string_offsets[encoded] = len(payload)
            payload.extend(encoded)
        struct.pack_into(
            ">II",
            payload,
            12 + index * 8,
            key,
            string_offsets[encoded],
        )
    return make_chunk(b"TEXT", bytes(payload))


def make_stz(
    ptex: bytes,
    relocation: bytes = b"",
    texture: bytes = b"",
) -> bytes:
    compressed_ptex = zlib.compress(ptex, 9)
    compressed_relocation = (
        zlib.compress(relocation, 9) if relocation else b""
    )
    compressed_texture = zlib.compress(texture, 9) if texture else b""
    relocation_offset = align(72 + len(compressed_ptex), 8)
    texture_offset = align(
        relocation_offset + len(compressed_relocation), 8
    )
    header = [
        72,
        0,
        0,
        72,
        0,
        0,
        72,
        0,
        0,
        72,
        len(ptex),
        len(compressed_ptex),
        relocation_offset,
        len(relocation),
        len(compressed_relocation),
        texture_offset,
        len(texture),
        len(compressed_texture),
    ]
    output = bytearray(struct.pack(">18I", *header))
    output.extend(compressed_ptex)
    output.extend(bytes(relocation_offset - len(output)))
    output.extend(compressed_relocation)
    output.extend(bytes(texture_offset - len(output)))
    output.extend(compressed_texture)
    return bytes(output)


class Xbox360StzTextWriteTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "inputs"
        self.source.mkdir()
        self.fixture_bytes = make_stz(
            make_chunk(b"SCNE", b"\x01\x02\x03\x04")
            + make_text_chunk(
                [(1, "Play"), (2, "Continue"), (3, "Play")]
            ),
            relocation=make_chunk(b"RELO", b"relocation-fixture"),
            texture=b"texture-fixture",
        )
        self.fixture = self.source / "Frontend_EN.stz"
        self.fixture.write_bytes(self.fixture_bytes)

    def test_identity_mapping_remains_byte_identical(self):
        mapping = TextMapping(
            encoding="utf-8",
            replacements=(
                self.replacement(1, "Play"),
                self.replacement(2, "Continue"),
                self.replacement(3, "Play"),
            ),
            source_sha256=None,
        )
        rebuilt, report = rebuild_with_text_replacements(
            self.fixture_bytes, mapping
        )
        self.assertEqual(rebuilt, self.fixture_bytes)
        self.assertTrue(report["byte_identical"])
        self.assertEqual(report["status"], "byte-identical")

    def replacement(self, key: int, text: str):
        return Replacement(key=key, text=text)

    def test_utf8_replacement_preserves_capacity_and_non_text_bytes(self):
        before = self.fixture.read_bytes()
        mapping = TextMapping(
            encoding="utf-8",
            replacements=(
                self.replacement(1, "Go"),
                self.replacement(2, "继续"),
            ),
            source_sha256=None,
        )
        rebuilt, report = rebuild_with_text_replacements(before, mapping)
        source = parse_resource(before)
        output = parse_resource(
            rebuilt, allow_reserved_text_capacity=True
        )

        self.assertEqual(self.fixture.read_bytes(), before)
        self.assertNotEqual(rebuilt, before)
        self.assertEqual(report["text_replacement"], "capacity-preserving")
        self.assertEqual(
            output.text_chunk["size"], source.text_chunk["size"]
        )
        text_by_key = {
            record.key: record.source_text
            for record in output.text_records
        }
        self.assertEqual(text_by_key[1], "Go")
        self.assertEqual(text_by_key[2], "继续")
        self.assertEqual(text_by_key[3], "Play")
        self.assertEqual(output.relocation_raw, source.relocation_raw)
        self.assertEqual(output.texture_stored, source.texture_stored)
        self.assertTrue(
            report["validation"]["non_text_ptex_bytes_preserved"]
        )

    def test_capacity_overflow_is_refused_without_output(self):
        mapping = TextMapping(
            encoding="utf-8",
            replacements=(self.replacement(1, "x" * 10000),),
            source_sha256=None,
        )
        output = self.root / "outputs" / "Frontend_EN.stz"
        mapping_path = self.root / "mapping.json"
        mapping_path.write_text(
            json.dumps(
                {
                    "schema_version": 1,
                    "encoding": "utf-8",
                    "replacements": [
                        {"key": "00000001", "text": "x" * 10000}
                    ],
                }
            ),
            encoding="utf-8",
        )
        with self.assertRaisesRegex(TextWriteError, "capacity"):
            write_text_file(self.fixture, output, mapping_path)
        with self.assertRaisesRegex(TextWriteError, "capacity"):
            rebuild_with_text_replacements(self.fixture_bytes, mapping)
        self.assertFalse(output.exists())

    def test_utf16_encoding_is_validated_then_refused_for_this_layout(self):
        self.assertEqual(
            encode_text("A中", "utf-16-be"),
            b"\x00A\x4e\x2d",
        )
        self.assertEqual(
            encode_text("A中", "utf-16-le"),
            b"A\x00\x2d\x4e",
        )
        mapping = TextMapping(
            encoding="utf-16",
            replacements=(self.replacement(1, "中"),),
            source_sha256=None,
        )
        with self.assertRaisesRegex(TextWriteError, "UTF-16 writes are refused"):
            rebuild_with_text_replacements(self.fixture_bytes, mapping)

    def test_unknown_key_nul_and_unsupported_name_are_refused(self):
        with self.assertRaisesRegex(TextWriteError, "not present"):
            rebuild_with_text_replacements(
                self.fixture_bytes,
                TextMapping(
                    encoding="utf-8",
                    replacements=(self.replacement(0xDEADBEEF, "x"),),
                    source_sha256=None,
                ),
            )
        with self.assertRaisesRegex(TextWriteError, "literal NUL"):
            encode_text("bad\0text", "utf-8")
        unsupported = self.root / "unsupported.stz"
        unsupported.write_bytes(b"not-an-stz")
        with self.assertRaisesRegex(TextWriteError, "Unsupported resource name"):
            write_text_file(
                unsupported,
                self.root / "outputs" / "unsupported.stz",
                self.root / "unused-mapping.json",
            )

    def test_non_zero_gap_and_unknown_header_metadata_are_refused(self):
        parsed = parse_resource(self.fixture_bytes)
        ptex_end = parsed.ptex_offset + parsed.ptex_stored_size
        bad_gap = bytearray(self.fixture_bytes)
        bad_gap[ptex_end] = 1
        with self.assertRaisesRegex(TextWriteError, "gap"):
            rebuild_with_text_replacements(
                bytes(bad_gap),
                TextMapping(
                    encoding="utf-8",
                    replacements=(self.replacement(1, "Go"),),
                    source_sha256=None,
                ),
            )

        bad_header = bytearray(self.fixture_bytes)
        struct.pack_into(">I", bad_header, 16, 1)
        with self.assertRaisesRegex(TextWriteError, "unresolved"):
            rebuild_with_text_replacements(
                bytes(bad_header),
                TextMapping(
                    encoding="utf-8",
                    replacements=(self.replacement(1, "Go"),),
                    source_sha256=None,
                ),
            )

    def test_mapping_loader_and_schema(self):
        mapping_path = self.root / "mapping.json"
        payload = {
            "schema_version": 1,
            "encoding": "utf-8",
            "source_sha256": "A" * 64,
            "replacements": [{"key": "00000001", "text": "开始游戏"}],
        }
        mapping_path.write_text(
            json.dumps(payload, ensure_ascii=False), encoding="utf-8"
        )
        mapping = load_mapping(mapping_path)
        self.assertEqual(mapping.encoding, "utf-8")
        self.assertEqual(mapping.source_sha256, "a" * 64)

        duplicate_path = self.root / "duplicate.json"
        duplicate_path.write_text(
            '{"schema_version":1,"encoding":"utf-8",'
            '"encoding":"utf-8","replacements":[]}',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(TextWriteError, "Duplicate mapping JSON"):
            load_mapping(duplicate_path)

        missing_text_path = self.root / "missing-text.json"
        missing_text_path.write_text(
            '{"schema_version":1,"encoding":"utf-8",'
            '"replacements":[{"key":"00000001"}]}',
            encoding="utf-8",
        )
        with self.assertRaisesRegex(TextWriteError, "missing text"):
            load_mapping(missing_text_path)

        if jsonschema is not None:
            schema = json.loads(
                (
                    ROOT / "localization" / "xbox360-text-write.schema.json"
                ).read_text(encoding="utf-8")
            )
            jsonschema.Draft202012Validator.check_schema(schema)
            jsonschema.Draft202012Validator(schema).validate(payload)

    def test_output_under_game_is_refused_and_source_is_unchanged(self):
        before = self.fixture.read_bytes()
        mapping_path = self.root / "mapping.json"
        mapping_path.write_text(
            json.dumps(
                {
                    "schema_version": 1,
                    "encoding": "utf-8",
                    "replacements": [
                        {"key": "00000001", "text": "Go"}
                    ],
                }
            ),
            encoding="utf-8",
        )
        denied = self.root / "external" / "game" / "Frontend_EN.stz"
        with self.assertRaisesRegex(TextWriteError, "under game"):
            write_text_file(self.fixture, denied, mapping_path)
        self.assertEqual(self.fixture.read_bytes(), before)
        self.assertFalse(denied.exists())

    def test_file_write_verifies_source_guard_and_leaves_source_unchanged(self):
        before = self.fixture.read_bytes()
        mapping_path = self.root / "mapping.json"
        mapping_payload = {
            "schema_version": 1,
            "encoding": "utf-8",
            "source_sha256": hashlib.sha256(before).hexdigest(),
            "replacements": [{"key": "00000001", "text": "Go"}],
        }
        mapping_path.write_text(
            json.dumps(mapping_payload), encoding="utf-8"
        )
        output = self.root / "outputs" / "Frontend_EN.stz"
        report = write_text_file(self.fixture, output, mapping_path)

        self.assertEqual(self.fixture.read_bytes(), before)
        self.assertTrue(output.is_file())
        self.assertFalse(report["byte_identical"])
        parsed = parse_resource(
            output.read_bytes(), allow_reserved_text_capacity=True
        )
        self.assertEqual(
            {record.key: record.source_text for record in parsed.text_records}[
                1
            ],
            "Go",
        )

        mapping_payload["source_sha256"] = "0" * 64
        mapping_path.write_text(
            json.dumps(mapping_payload), encoding="utf-8"
        )
        denied = self.root / "outputs" / "guarded.stz"
        with self.assertRaisesRegex(TextWriteError, "does not match"):
            write_text_file(self.fixture, denied, mapping_path)
        self.assertFalse(denied.exists())

    def test_noncanonical_source_is_refused(self):
        parsed = parse_resource(self.fixture_bytes)
        bad = bytearray(parsed.ptex_raw)
        count = struct.unpack_from(">I", bad, parsed.text_chunk["offset"] + 24)[0]
        table_end = parsed.text_chunk["offset"] + 28 + count * 8
        bad[table_end] = 1
        bad_resource = make_stz(
            bytes(bad),
            relocation=make_chunk(b"RELO", b"relocation-fixture"),
            texture=b"texture-fixture",
        )
        with self.assertRaises(RoundTripError):
            rebuild_with_text_replacements(
                bad_resource,
                TextMapping(
                    encoding="utf-8",
                    replacements=(self.replacement(1, "Go"),),
                    source_sha256=None,
                ),
            )


if __name__ == "__main__":
    unittest.main()
