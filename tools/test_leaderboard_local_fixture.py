#!/usr/bin/env python3
"""Validate the offline leaderboard fixture used by the reverse-engineering plan."""

from __future__ import annotations

import json
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "analysis" / "leaderboard_local_fixture_20261118.json"


class LeaderboardFixtureTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.data = json.loads(FIXTURE.read_text(encoding="utf-8"))

    def test_identity_is_local_and_title_scoped(self) -> None:
        self.assertEqual(self.data["title_id"], "58410A7B")
        self.assertFalse(self.data["wire_compatibility"])
        self.assertFalse(self.data["contains_real_accounts"])

    def test_boards_are_unique_and_sorted(self) -> None:
        boards = self.data["boards"]
        keys = [board["board_key"] for board in boards]
        self.assertEqual(len(keys), len(set(keys)))
        for board in boards:
            entries = board["entries"]
            ordered = sorted(
                entries,
                key=lambda item: (
                    item["elapsed_ms"],
                    item["submitted_utc"],
                    item["xuid"],
                ),
            )
            self.assertEqual(entries, ordered, board["board_key"])
            self.assertEqual(
                len(entries),
                len({entry["xuid"] for entry in entries}),
                board["board_key"],
            )

    def test_view_ids_are_observation_candidates_only(self) -> None:
        expected = list(range(13, 21))
        for board in self.data["boards"]:
            self.assertEqual(board["observed_view_id_candidates"], expected)


if __name__ == "__main__":
    unittest.main()
