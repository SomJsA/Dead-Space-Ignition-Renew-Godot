"""Focused tests for the read-only Xbox 360 STZ text inventory."""
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zlib

try:
    from .xbox360_stz_inventory import InventoryError, inventory
except ImportError:
    from xbox360_stz_inventory import InventoryError, inventory

try:
    import jsonschema
except ImportError:
    jsonschema = None


ROOT = Path(__file__).resolve().parents[1]


def align(value: int, boundary: int = 16) -> int:
    return (value + boundary - 1) // boundary * boundary


def make_chunk(tag: bytes, payload: bytes) -> bytes:
    size = align(16 + len(payload))
    return (
        struct.pack(">4sIII", tag, size, len(payload), 0x44332211)
        + payload
        + bytes(size - 16 - len(payload))
    )


def make_text_chunk(records: list[tuple[int, str]]) -> bytes:
    payload = bytearray(8)
    payload.extend(struct.pack(">I", len(records)))
    payload.extend(bytes(len(records) * 8))
    payload.extend(bytes(align(len(payload)) - len(payload)))
    string_offsets: dict[bytes, int] = {}
    for index, (key, text) in enumerate(records):
        raw = text.encode("utf-8") + b"\0"
        if raw not in string_offsets:
            string_offsets[raw] = len(payload)
            payload.extend(raw)
        struct.pack_into(">II", payload, 12 + index * 8, key, string_offsets[raw])
    return make_chunk(b"TEXT", bytes(payload))


def make_stz(ptex: bytes, relo: bytes = b"") -> bytes:
    compressed_ptex = zlib.compress(ptex, 9)
    compressed_relo = zlib.compress(relo, 9) if relo else b""
    relo_offset = align(72 + len(compressed_ptex))
    texture_offset = align(relo_offset + len(compressed_relo))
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
        relo_offset,
        len(relo),
        len(compressed_relo),
        texture_offset,
        0,
        0,
    ]
    output = bytearray(struct.pack(">18I", *header))
    output.extend(compressed_ptex)
    output.extend(bytes(relo_offset - len(output)))
    output.extend(compressed_relo)
    output.extend(bytes(texture_offset - len(output)))
    return bytes(output)


class Xbox360StzInventoryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "inputs"
        self.source.mkdir()
        fixtures = {
            "Frontend_EN.stz": [(1, "Play"), (2, "Continue")],
            "MCMsgs_GE.stz": [(0x10, "Weiter")],
            "subtitles_proj_EN.stz": [
                (0x20, "Line one\nLine two"),
                (0x21, "\ue012 Fire"),
            ],
        }
        for name, records in fixtures.items():
            (self.source / name).write_bytes(make_stz(make_text_chunk(records)))

    def test_inventory_records_hashes_placeholders_and_glyphs(self):
        output = self.root / "map.json"
        result = inventory(self.source, output, redact_source_text=False, overwrite=False)

        self.assertEqual(result["counts"]["resource_count"], 3)
        self.assertFalse(result["counts"]["complete_variant_set"])
        self.assertEqual(result["counts"]["record_count"], 5)
        self.assertFalse(result["capabilities"]["game_modified"])
        self.assertEqual(
            result["capabilities"]["container_write"],
            "capacity-preserving-text-write",
        )
        self.assertEqual(
            result["capabilities"]["text_replacement"],
            "utf-8-byte-string-only",
        )

        frontend = result["resources"][0]
        self.assertEqual(frontend["resource_id"], "Frontend_EN")
        self.assertEqual(
            frontend["source_sha256"],
            hashlib.sha256((self.source / "Frontend_EN.stz").read_bytes()).hexdigest(),
        )
        first = frontend["records"][0]
        self.assertEqual(first["record_id"], "Frontend_EN:TEXT:00000001")
        self.assertEqual(first["source_text"]["text"], "Play")
        self.assertIsNone(first["reviewed_zh_cn"]["text"])
        self.assertEqual(first["reviewed_zh_cn"]["status"], "unreviewed")
        self.assertEqual(first["encoding_layout"]["layout_status"], "unresolved")
        self.assertIn("U+0050", first["required_glyphs"]["source_codepoints"])

        private_use = result["resources"][2]["records"][1]
        self.assertEqual(private_use["source_text"]["text"], "\ue012 Fire")
        self.assertIn("U+E012", private_use["required_glyphs"]["source_codepoints"])

        self.assertTrue(output.is_file())
        self.assertEqual(json.loads(output.read_text(encoding="utf-8")), result)

    def test_redaction_keeps_identity_and_hashes(self):
        plain = inventory(
            self.source, self.root / "plain.json", redact_source_text=False, overwrite=False
        )
        redacted = inventory(
            self.source,
            self.root / "redacted.json",
            redact_source_text=True,
            overwrite=False,
        )
        plain_record = plain["resources"][0]["records"][0]
        redacted_record = redacted["resources"][0]["records"][0]
        self.assertIsNone(redacted_record["source_text"]["text"])
        self.assertEqual(redacted_record["source_text"]["status"], "redacted")
        self.assertEqual(
            redacted_record["source_text"]["sha256"],
            plain_record["source_text"]["sha256"],
        )
        self.assertEqual(
            redacted_record["required_glyphs"],
            plain_record["required_glyphs"],
        )

    def test_output_inside_repository_game_is_refused_before_creation(self):
        denied = ROOT / "game" / "xbox360-map-should-not-exist.json"
        with self.assertRaises(InventoryError):
            inventory(
                self.source,
                denied,
                redact_source_text=True,
                overwrite=True,
            )
        self.assertFalse(denied.exists())

    def test_output_inside_external_source_game_is_refused(self):
        external_game = self.root / "external" / "game"
        source = external_game / "resource"
        source.mkdir(parents=True)
        (source / "Frontend_EN.stz").write_bytes(
            make_stz(make_text_chunk([(1, "Play")]))
        )
        denied = external_game / "map.json"
        with self.assertRaises(InventoryError):
            inventory(
                source,
                denied,
                redact_source_text=True,
                overwrite=True,
            )
        self.assertFalse(denied.exists())

    @unittest.skipIf(jsonschema is None, "jsonschema is not installed")
    def test_generated_map_matches_checked_in_schema(self):
        output = self.root / "schema-map.json"
        result = inventory(self.source, output, redact_source_text=False, overwrite=False)
        schema = json.loads(
            (ROOT / "localization" / "xbox360-map.schema.json").read_text(
                encoding="utf-8"
            )
        )
        jsonschema.Draft202012Validator.check_schema(schema)
        jsonschema.Draft202012Validator(
            schema, format_checker=jsonschema.FormatChecker()
        ).validate(result)


if __name__ == "__main__":
    unittest.main()
