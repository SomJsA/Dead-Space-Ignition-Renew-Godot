import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from room_acceptance import PACKAGE, arm, compare, completed_round


class ArmRoomCaptureTest(unittest.TestCase):
    def test_creates_marker_directory_on_a_fresh_install(self):
        replies = ["versionName=0.12-audit", "", "", "mWakefulness=Asleep",
                   "level: 100\nscale: 100\ntemperature: 223", "", ""]
        with patch("room_acceptance.device", return_value="tablet"), \
                patch("room_acceptance.adb", side_effect=replies) as adb:
            self.assertTrue(arm("tablet")["armed"])
        commands = [entry.args[3:] for entry in adb.call_args_list]
        self.assertEqual(commands[-2:], [("run-as", PACKAGE, "mkdir", "-p", "files"),
                                         ("run-as", PACKAGE, "touch", "files/room-audit.next")])


class CompareRoomCapturesTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        folder = Path(directory.name)
        self.windows = folder / "windows.txt"
        self.android = folder / "android.txt"

    def write_frames(self, path, rows):
        path.write_text("".join(" ".join([str(frame), inputs, *state]) + "\n"
                                for frame, inputs, state in rows), encoding="ascii")

    def test_trace_separates_auxiliary_state_from_gameplay_and_input(self):
        inputs = "00" * 24
        state = ["00000000"] * 16
        auxiliary = state.copy()
        auxiliary[7] = "00000001"
        gameplay = state.copy()
        gameplay[6] = "00000001"
        self.write_frames(self.windows, [(0, inputs, state), (1, inputs, state)])
        self.write_frames(self.android, [(0, inputs, auxiliary), (1, inputs, state)])
        result = compare(self.windows, self.android, "trace-route", 1)
        self.assertTrue(result["consistent"])
        self.assertEqual(result["auxiliary_only_differences"], 1)

        self.write_frames(self.android, [(0, inputs, auxiliary), (1, "11" * 24, gameplay)])
        result = compare(self.windows, self.android, "trace-route", 1)
        self.assertFalse(result["consistent"])
        self.assertEqual(result["different_input_pairs"], 1)
        self.assertEqual(result["gameplay_differences"], 1)
        self.assertEqual(result["first_mismatch"]["frame"], 1)
        self.assertEqual(result["first_mismatch"]["state_fields"], [6])

    def test_both_files_must_reach_the_reported_finish(self):
        rows = [(0, "00" * 24, ["00" * 32])]
        self.write_frames(self.windows, rows)
        self.write_frames(self.android, rows)
        self.assertTrue(compare(self.windows, self.android, "hardware-crack", 0)["consistent"])
        self.assertFalse(compare(self.windows, self.android, "hardware-crack", 1)["consistent"])
        self.write_frames(self.android, [])
        self.assertFalse(compare(self.windows, self.android, "hardware-crack")["consistent"])

    def test_rejects_missing_frame_and_reuse_of_same_file(self):
        self.write_frames(self.windows, [(0, "00" * 24, ["00" * 32])])
        self.write_frames(self.android, [(2, "00" * 24, ["00" * 32])])
        with self.assertRaisesRegex(ValueError, "nonconsecutive"):
            compare(self.windows, self.android, "system-override")
        with self.assertRaisesRegex(ValueError, "separate files"):
            compare(self.windows, self.windows, "system-override")

    def test_journal_requires_both_start_and_finish_receipts(self):
        journal = self.windows.with_suffix(".jsonl")
        context = {"event": "room-state", "mode": "hardware-crack", "level": 2, "round": 1,
                   "room_id": "room", "end": None, "next_frame": 0}
        end = {"reason": "finished", "frame": 42, "winner": 2}
        finish = {"frame": 42, "winner": 2, "state_hash": "b" * 64}
        load = {"initial_state": "a" * 64}
        records = [
            dict(context, operation="start", phase="loading", ready=[1, 2]),
            dict(context, operation="loaded", slot=1, report=load, phase="loading", loaded=[1]),
            dict(context, operation="loaded", slot=2, report=load, phase="running", loaded=[1, 2]),
            dict(context, operation="finish", slot=1, report=finish, phase="finishing"),
            dict(context, operation="finish", slot=2, report=finish, phase="ended", end=end),
        ]
        journal.write_text("".join(json.dumps(record) + "\n" for record in records), encoding="utf-8")
        self.assertEqual(completed_round(journal, "hardware-crack")["finish_frame"], 42)
        records.pop(3)
        journal.write_text("".join(json.dumps(record) + "\n" for record in records), encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "both seats"):
            completed_round(journal, "hardware-crack")
