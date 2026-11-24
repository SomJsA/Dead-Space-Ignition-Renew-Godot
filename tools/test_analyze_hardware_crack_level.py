import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from analyze_hardware_crack_level import compare, read_level


def crack(width=2, height=2, parts=()):
    header = struct.pack(">HBBI", 7, width, height, len(parts))
    header += struct.pack(">9I", 28, 28, 0, 0, 8, 0, 0, 0, 0)
    body = bytearray()
    for part_type, angle, field8, x, y in parts:
        record = bytearray(52)
        struct.pack_into(">IfI", record, 0, part_type, angle, field8)
        record[12:14] = bytes((x, y))
        body += record
    return header + body


class AnalyzeHardwareCrackLevelTest(unittest.TestCase):
    def test_parses_active_parts_and_receiver(self):
        payload = crack(parts=[(4, 0.0, 0, 1, 1)])
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "level.crack"
            path.write_bytes(payload)
            level = read_level(path)
        self.assertEqual(level["active_part_count"], 1)
        self.assertEqual(level["receivers"][0]["x"], 1)
        self.assertEqual(level["active_parts"][0]["raw_hex"].__len__(), 104)

    def test_compare_uses_semantics_not_tail_bytes(self):
        first = crack(parts=[(3, 0.0, 4, 0, 0)])
        second = bytearray(first)
        second[-1] ^= 0xFF
        with tempfile.TemporaryDirectory() as directory:
            a = Path(directory) / "a.crack"
            b = Path(directory) / "b.crack"
            a.write_bytes(first)
            b.write_bytes(second)
            difference = compare(read_level(a), read_level(b))
        self.assertEqual(difference["semantic_common_part_count"], 1)
        self.assertEqual(difference["normal_only_count"], 0)


if __name__ == "__main__":
    unittest.main()
