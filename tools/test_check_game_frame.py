from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from check_game_frame import compare_frames, evaluate, measure_frame


def write_image(path: Path, pixels: np.ndarray) -> None:
    Image.fromarray(pixels.astype(np.uint8)).save(path, quality=95)


class GameFrameGateTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self) -> None:
        self.temp.cleanup()

    def test_detailed_board_passes(self) -> None:
        rng = np.random.default_rng(17)
        pixels = np.empty((600, 960, 3), dtype=np.uint8)
        pixels[:] = (18, 22, 28)
        noise = rng.integers(0, 70, size=(600, 960, 3), dtype=np.uint8)
        pixels = np.clip(pixels.astype(np.int16) + noise, 0, 255).astype(np.uint8)
        image = Image.fromarray(pixels)
        draw = ImageDraw.Draw(image)
        for x in range(300, 750, 24):
            draw.line((x, 115, x, 475), fill=(75, 160, 175), width=2)
        for y in range(115, 480, 28):
            draw.line((300, y, 750, y), fill=(85, 170, 180), width=2)
        for x in range(324, 730, 48):
            for y in range(140, 450, 48):
                draw.rectangle((x, y, x + 28, y + 20), fill=((x * 3) % 255, (y * 5) % 255, 120))
        colored = np.asarray(image).copy()
        colored[120:470, 300:750] = rng.integers(
            0, 256, size=(350, 450, 3), dtype=np.uint8
        )
        image = Image.fromarray(colored)
        path = self.root / "board.png"
        image.save(path)

        stats = measure_frame(path)
        checks = evaluate("hardware-crack-board", stats, (960, 600))
        self.assertTrue(all(check.passed for check in checks), checks)

    def test_black_frame_fails(self) -> None:
        path = self.root / "black.png"
        write_image(path, np.zeros((600, 960, 3), dtype=np.uint8))
        checks = evaluate("generic", measure_frame(path), (960, 600))
        failed = {check.name for check in checks if not check.passed}
        self.assertIn("non_blank", failed)
        self.assertIn("non_uniform", failed)

    def test_flat_board_fails(self) -> None:
        path = self.root / "flat.png"
        write_image(path, np.full((600, 960, 3), 80, dtype=np.uint8))
        checks = evaluate(
            "hardware-crack-board", measure_frame(path), (960, 600)
        )
        failed = {check.name for check in checks if not check.passed}
        self.assertIn("board_detail", failed)
        self.assertIn("board_color_diversity", failed)

    def test_hud_only_black_content_fails_generic(self) -> None:
        pixels = np.zeros((600, 960, 3), dtype=np.uint8)
        image = Image.fromarray(pixels)
        draw = ImageDraw.Draw(image)
        draw.rectangle((20, 20, 250, 110), fill=(235, 235, 235))
        draw.ellipse((820, 500, 900, 580), fill=(40, 180, 90))
        path = self.root / "hud-only.png"
        image.save(path)

        checks = evaluate("generic", measure_frame(path), (960, 600))
        failed = {check.name for check in checks if not check.passed}
        self.assertIn("content_present", failed)

    def test_color_wash_with_hud_fails_generic(self) -> None:
        pixels = np.full((600, 960, 3), (0, 128, 0), dtype=np.uint8)
        image = Image.fromarray(pixels)
        draw = ImageDraw.Draw(image)
        draw.rectangle((20, 20, 390, 120), fill=(230, 230, 230))
        draw.ellipse((820, 500, 900, 580), fill=(40, 180, 90))
        path = self.root / "green-wash.png"
        image.save(path)

        checks = evaluate("generic", measure_frame(path), (960, 600))
        failed = {check.name for check in checks if not check.passed}
        self.assertIn("content_contrast", failed)
        self.assertIn("content_structure", failed)

    def test_temporal_comparison_accepts_stable_content(self) -> None:
        rng = np.random.default_rng(29)
        current = rng.integers(10, 220, size=(600, 960, 3), dtype=np.uint8)
        previous = np.clip(
            current.astype(np.int16) + rng.integers(-2, 3, size=current.shape),
            0,
            255,
        ).astype(np.uint8)
        current_path = self.root / "stable-current.png"
        previous_path = self.root / "stable-previous.png"
        Image.fromarray(current).save(current_path)
        Image.fromarray(previous).save(previous_path)

        result = compare_frames(current_path, previous_path)
        self.assertLess(result["changed_block_fraction"], 0.20)

    def test_temporal_comparison_rejects_content_replacement(self) -> None:
        rng = np.random.default_rng(31)
        current = rng.integers(30, 220, size=(600, 960, 3), dtype=np.uint8)
        previous = np.zeros_like(current)
        current_path = self.root / "changed-current.png"
        previous_path = self.root / "changed-previous.png"
        Image.fromarray(current).save(current_path)
        Image.fromarray(previous).save(previous_path)

        result = compare_frames(current_path, previous_path)
        self.assertGreaterEqual(result["changed_block_fraction"], 0.20)

    def test_temporal_comparison_rejects_dimension_change(self) -> None:
        current_path = self.root / "wide.png"
        previous_path = self.root / "narrow.png"
        Image.fromarray(np.zeros((600, 960, 3), dtype=np.uint8)).save(current_path)
        Image.fromarray(np.zeros((600, 800, 3), dtype=np.uint8)).save(previous_path)

        with self.assertRaisesRegex(ValueError, "dimensions differ"):
            compare_frames(current_path, previous_path)


if __name__ == "__main__":
    unittest.main()
