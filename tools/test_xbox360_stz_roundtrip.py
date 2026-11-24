"""Tests for byte-stable Xbox 360 STZ TEXT round trips."""
from __future__ import annotations

import hashlib
from pathlib import Path
import struct
import tempfile
import unittest
import zlib

try:
    from .xbox360_stz_roundtrip import (
        RoundTripError,
        rebuild_unchanged_text,
        roundtrip_file,
    )
except ImportError:
    from xbox360_stz_roundtrip import (
        RoundTripError,
        rebuild_unchanged_text,
        roundtrip_file,
    )


ROOT = Path(__file__).resolve().parents[1]


def align(value: int, boundary: int) -> int:
    return (value + boundary - 1) // boundary * boundary


def make_chunk(
    tag: bytes, payload: bytes, alignment: int = 64
) -> bytes:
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
    compression_level: int = 9,
) -> bytes:
    compressed_ptex = zlib.compress(ptex, compression_level)
    compressed_relocation = (
        zlib.compress(relocation, compression_level) if relocation else b""
    )
    compressed_texture = (
        zlib.compress(texture, compression_level) if texture else b""
    )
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


class Xbox360StzRoundTripTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.source = self.root / "inputs"
        self.source.mkdir()
        fixtures = {
            "Frontend_EN.stz": make_stz(
                make_chunk(b"SCNE", b"\x01\x02\x03\x04")
                + make_text_chunk([(1, "Play"), (2, "Continue")]),
                relocation=make_chunk(b"RELO", b"relocation-fixture"),
                texture=b"texture-fixture",
            ),
            "MCMsgs_GE.stz": make_stz(
                make_text_chunk([(0x10, "Weiter"), (0x11, "Weiter")]),
                texture=b"",
            ),
            "subtitles_proj_EN.stz": make_stz(
                make_text_chunk(
                    [(0x20, "Line one\nLine two"), (0x21, "\ue012 Fire")]
                ),
                relocation=make_chunk(b"RELO", b"subtitle-relocation"),
                texture=b"subtitle-texture",
            ),
        }
        for name, payload in fixtures.items():
            (self.source / name).write_bytes(payload)

    def test_fixture_roundtrips_are_byte_identical_for_all_families(self):
        for name in (
            "Frontend_EN.stz",
            "MCMsgs_GE.stz",
            "subtitles_proj_EN.stz",
        ):
            with self.subTest(name=name):
                source = self.source / name
                source_before = source.read_bytes()
                output = self.root / "outputs" / name
                report = roundtrip_file(source, output)

                self.assertEqual(output.read_bytes(), source_before)
                self.assertEqual(source.read_bytes(), source_before)
                self.assertTrue(report["byte_identical"])
                self.assertEqual(report["byte_delta"], 0)
                self.assertEqual(
                    report["source_sha256"], report["output_sha256"]
                )
                self.assertEqual(
                    report["validation"]["outer_index"], "ok"
                )
                self.assertEqual(
                    report["validation"]["semantic_inventory_equality"],
                    True,
                )
                self.assertEqual(
                    report["text_replacement"], "not-implemented"
                )

    def test_rebuild_reports_semantic_inventory_identity(self):
        source = (self.source / "Frontend_EN.stz").read_bytes()
        rebuilt, report = rebuild_unchanged_text(source)
        self.assertEqual(rebuilt, source)
        self.assertEqual(report["text_records"], 2)
        self.assertEqual(
            report["semantic_inventory_sha256"],
            hashlib.sha256(
                b"Xbox360STZText\0"
                + struct.pack(">I", 2)
                + struct.pack(">II", 1, 4)
                + b"Play"
                + struct.pack(">II", 2, 8)
                + b"Continue"
            ).hexdigest(),
        )

    def test_noncanonical_text_gap_is_refused_without_output(self):
        bad_text = bytearray(
            make_text_chunk([(1, "Play"), (2, "Continue")])
        )
        count = struct.unpack_from(">I", bad_text, 24)[0]
        table_end = 28 + count * 8
        bad_text[table_end] = 1
        source = self.source / "Frontend_FR.stz"
        source.write_bytes(make_stz(bytes(bad_text)))
        output = self.root / "outputs" / "Frontend_FR.stz"

        with self.assertRaisesRegex(RoundTripError, "gap is not zero"):
            roundtrip_file(source, output)
        self.assertFalse(output.exists())

    def test_non_level_9_zlib_is_refused_without_output(self):
        records = [
            (index, f"record-{index:03d}-" + "payload" * 20)
            for index in range(1, 101)
        ]
        source = self.source / "MCMsgs_IT.stz"
        source.write_bytes(
            make_stz(
                make_text_chunk(records),
                relocation=make_chunk(
                    b"RELO", bytes(range(256)) * 16
                ),
                compression_level=1,
            )
        )
        output = self.root / "outputs" / "MCMsgs_IT.stz"

        with self.assertRaisesRegex(RoundTripError, "zlib bytes"):
            roundtrip_file(source, output)
        self.assertFalse(output.exists())

    def test_any_output_path_under_game_is_refused(self):
        source = self.source / "Frontend_EN.stz"
        denied = self.root / "elsewhere" / "game" / "roundtrip.stz"
        with self.assertRaisesRegex(RoundTripError, "under game"):
            roundtrip_file(source, denied)
        self.assertFalse(denied.parent.exists())

    def test_existing_output_requires_overwrite(self):
        source = self.source / "Frontend_EN.stz"
        output = self.root / "outputs" / "Frontend_EN.stz"
        roundtrip_file(source, output)
        with self.assertRaisesRegex(RoundTripError, "already exists"):
            roundtrip_file(source, output)
        report = roundtrip_file(source, output, overwrite=True)
        self.assertTrue(report["byte_identical"])

    def test_repository_game_output_is_refused(self):
        denied = ROOT / "game" / "xbox360-roundtrip-should-not-exist.stz"
        with self.assertRaisesRegex(RoundTripError, "under game"):
            roundtrip_file(self.source / "Frontend_EN.stz", denied)
        self.assertFalse(denied.exists())


if __name__ == "__main__":
    unittest.main()
