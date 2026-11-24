"""Focused tests for Android Vulkan black-frame evidence classification."""
from __future__ import annotations

import json
from pathlib import Path
import sys
import tempfile
import unittest

try:
    from .android_vulkan_black_frame_matrix import build_matrix, parse_log
except ImportError:
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    from android_vulkan_black_frame_matrix import build_matrix, parse_log

try:
    from PIL import Image
except ImportError:
    Image = None


BASE_EVENTS = [
    "11-18 12:00:00.000 1 1 I HLEIG-BF: stage=surface result=ok type=4 "
    "requested=1920x1112 extent=1920x1112 format=37 queue_family=0 fifo=1",
    "11-18 12:00:00.001 1 1 I HLEIG-BF: stage=render_pass format=37 load=CLEAR "
    "store=STORE initial=UNDEFINED final=PRESENT_SRC clear_load=1",
    "11-18 12:00:00.002 1 1 I HLEIG-BF: stage=acquire frame=0 result=0 image=0 "
    "extent=1920x1112 swapchain=0x1",
    "11-18 12:00:00.003 1 1 I HLEIG-BF: stage=submit frame=0 result=0 commands=1 "
    "us=100 wait=ACQUIRE wait_stage=COLOR_ATTACHMENT_OUTPUT signal=PRESENT",
    "11-18 12:00:00.004 1 1 I HLEIG-BF: stage=present frame=0 result=1000001003 "
    "image=0 queue_family=0 us=200",
]

GUEST_EVENTS = [
    "11-18 12:00:01.000 1 1 I HLEIG-BF: stage=guest frame=8 mailbox=1 image=1 "
    "properties=1280x720 aspect=1280:720 8bpc=1 version=0",
    "11-18 12:00:01.001 1 1 I HLEIG-BF: stage=flow frame=8 effect=1 mode=0 "
    "output=1920x1080 at=0,16 letterboxes=2",
    "11-18 12:00:01.002 1 1 I HLEIG-BF: stage=pipeline frame=8 result=ok effect=0",
    "11-18 12:00:01.003 1 1 I HLEIG-BF: stage=final_draw frame=8 source=guest "
    "effect=0 pipeline=0x2 rect=0,16 1920x1080",
    "11-18 12:00:01.004 1 1 I HLEIG-BF: stage=submit frame=8 result=0 commands=1 "
    "us=100 wait=ACQUIRE wait_stage=COLOR_ATTACHMENT_OUTPUT signal=PRESENT",
    "11-18 12:00:01.005 1 1 I HLEIG-BF: stage=present frame=8 result=0 "
    "image=1 queue_family=0 us=200",
]


class BlackFrameMatrixTest(unittest.TestCase):
    def write_log(self, root: Path, lines: list[str]) -> Path:
        path = root / "logcat.txt"
        path.write_text("\n".join(lines) + "\n", encoding="utf-8")
        return path

    def write_image(self, root: Path, color: tuple[int, int, int]) -> Path:
        if Image is None:
            self.skipTest("Pillow is not installed")
        path = root / "frame.png"
        Image.new("RGB", (320, 180), color).save(path)
        return path

    def test_clear_only_before_first_guest_output(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(
                root,
                BASE_EVENTS
                + [
                    "11-18 12:00:00.005 1 1 I HLEIG-BF: stage=guest frame=0 "
                    "mailbox=4294967295 image=0 properties=0x0 aspect=0:0 8bpc=0 version=0",
                    "11-18 12:00:00.006 1 1 I HLEIG-BF: stage=final_draw frame=0 "
                    "source=clear mechanism=render_pass_load rect=0,0 1920x1112",
                ],
            )
            matrix = build_matrix(log, None)
            self.assertEqual(matrix["diagnosis"]["code"], "pre_guest_output_clear_only")

    def test_null_swap_source(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(
                root,
                BASE_EVENTS
                + [
                    "11-18 12:00:00.005 1 1 I HLEIG-BF: stage=guest_swap frame=0 "
                    "result=source_null frontbuffer=00000000 packet=1280x720 "
                    "src_scaled=1280x720 src_unscaled=1280x720 format=6",
                ],
            )
            matrix = build_matrix(log, None)
            self.assertEqual(matrix["diagnosis"]["code"], "guest_source_unavailable")

    def test_guest_output_without_effect(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(
                root,
                BASE_EVENTS
                + [
                    "11-18 12:00:01.000 1 1 I HLEIG-BF: stage=guest frame=8 "
                    "mailbox=1 image=1 properties=1280x720 aspect=1280:720 8bpc=1 version=0",
                    "11-18 12:00:01.001 1 1 I HLEIG-BF: stage=flow frame=8 effect=0 "
                    "mode=0 output=0x0 at=0,0 letterboxes=1",
                ],
            )
            matrix = build_matrix(log, None)
            self.assertEqual(matrix["diagnosis"]["code"], "guest_output_not_painted")

    def test_guest_draw_black_image(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(root, BASE_EVENTS + GUEST_EVENTS)
            image = self.write_image(root, (0, 0, 0))
            matrix = build_matrix(log, image)
            self.assertEqual(matrix["diagnosis"]["code"], "guest_image_black")
            self.assertTrue(matrix["image"]["central_black"])

    def test_guest_draw_visible_image(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(root, BASE_EVENTS + GUEST_EVENTS)
            image = self.write_image(root, (20, 60, 90))
            matrix = build_matrix(log, image)
            self.assertEqual(matrix["diagnosis"]["code"], "visible_guest_output")
            self.assertFalse(matrix["image"]["central_black"])

    def test_old_guest_markers_are_recognized(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(
                root,
                [
                    "I HLEIG-VK: connect surface type=4 size=1920 x 1112",
                    "I HLEIG-VK: swapchain=0x1 extent=1920x1112 unusable=0",
                    "I HLEIG-VK: acquire #0 result=0 image=0",
                    "I HLEIG-GUEST: paint #8 mailbox=1 image=1 properties=1280x720 "
                    "aspect=1280:720 8bpc=1",
                    "I HLEIG-GUEST: paint #8 flow effect=1 output=1920x1080 at 0,16 "
                    "letterboxes=2",
                    "I HLEIG-BF: stage=final_draw frame=8 source=guest effect=0 "
                    "pipeline=0x2 rect=0,16 1920x1080",
                    "I HLEIG-VK: present #8 result=0 image=1",
                ],
            )
            parsed = parse_log(log)
            self.assertEqual(parsed["first_guest_paint"], 8)
            self.assertEqual(parsed["first_effect_paint"], 8)
            self.assertEqual(parsed["first_guest_draw_paint"], 8)

    def test_cli_output_is_json(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            log = self.write_log(root, BASE_EVENTS)
            matrix = build_matrix(log, None)
            self.assertEqual(json.loads(json.dumps(matrix))["schema"], 1)


if __name__ == "__main__":
    unittest.main()
