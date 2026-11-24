#!/usr/bin/env python3

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image


TOOL = Path(__file__).with_name("match_game_frame.py")
SPEC = importlib.util.spec_from_file_location("match_game_frame", TOOL)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = MODULE
SPEC.loader.exec_module(MODULE)


class MatchGameFrameTests(unittest.TestCase):
    def _write(self, root: Path, name: str, pixels: np.ndarray) -> Path:
        path = root / name
        Image.fromarray(pixels.astype(np.uint8)).save(path)
        return path

    def test_identical_frame_matches(self) -> None:
        pixels = np.random.default_rng(1).integers(
            0, 256, size=(120, 200, 3), dtype=np.uint8
        )
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            image = self._write(root, "image.png", pixels)
            reference = self._write(root, "reference.png", pixels)
            result = MODULE.match_frames(image, reference, (20, 10, 100, 80))
        self.assertAlmostEqual(result.correlation, 1.0, places=6)
        self.assertAlmostEqual(result.mean_abs_difference, 0.0, places=6)

    def test_unrelated_frame_does_not_match(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            image = self._write(
                root,
                "image.png",
                np.random.default_rng(2).integers(
                    0, 256, size=(120, 200, 3), dtype=np.uint8
                ),
            )
            reference = self._write(
                root,
                "reference.png",
                np.random.default_rng(3).integers(
                    0, 256, size=(120, 200, 3), dtype=np.uint8
                ),
            )
            result = MODULE.match_frames(image, reference, (20, 10, 100, 80))
        self.assertLess(abs(result.correlation), 0.30)

    def test_roi_outside_image_is_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            pixels = np.zeros((20, 30, 3), dtype=np.uint8)
            image = self._write(root, "image.png", pixels)
            reference = self._write(root, "reference.png", pixels)
            with self.assertRaisesRegex(ValueError, "exceeds image size"):
                MODULE.match_frames(image, reference, (20, 10, 20, 20))

    def test_roi_parser_rejects_empty_dimension(self) -> None:
        with self.assertRaisesRegex(Exception, "positive size"):
            MODULE.parse_roi("1,2,0,4")


if __name__ == "__main__":
    unittest.main()
