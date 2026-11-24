"""Check known English leaderboard test screens against retained device captures."""

from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image


def label_box(y: int) -> tuple[int, int, int, int]:
    return (376, y - 10, 501, y + 10)


REGIONS = {
    "autosave": {
        "success_header": (280, 192, 353, 211),
        "auto_save_message": (280, 221, 682, 266),
    },
    "signin-status-warning": {
        "warning_heading": (280, 192, 368, 211),
        "signin_status_message": (280, 221, 682, 266),
        "ok_button": (642, 377, 691, 400),
    },
    "main-menu": {
        "leaderboards": label_box(239),
        "achievements": label_box(319),
        "exit_game": label_box(402),
    },
    "categories": {
        "trace_route": label_box(279),
        "system_override": label_box(320),
        "hardware_crack": label_box(360),
    },
    "ranking-table": {
        "pos_header": (197, 160, 229, 178),
        "gamertag_header": (440, 160, 520, 178),
    },
    "ignition-ranking-table": {
        "pos_header": (166, 160, 203, 178),
        "gamertag_header": (357, 160, 449, 178),
        "time_header": (601, 160, 649, 178),
        "route_header": (774, 160, 825, 178),
    },
    "leaderboard-notice": {
        "information_title": (280, 193, 371, 211),
        "ok_button": (642, 377, 691, 400),
    },
    "trace-route-first-board": {
        "trace_route_title": (416, 81, 585, 97),
        "route_name": (375, 118, 586, 138),
        "pos_header": (197, 160, 229, 178),
        "gamertag_header": (440, 160, 520, 178),
        "time_header": (730, 160, 772, 178),
        "start_game": (720, 522, 804, 541),
    },
    "hardware-crack-first-board": {
        "hardware_crack_title": (416, 81, 603, 98),
        "route_name": (416, 117, 603, 138),
        "board_number": (481, 119, 494, 136),
        "act_number": (524, 119, 540, 136),
        "hack_number": (579, 119, 596, 136),
        "pos_header": (197, 160, 229, 178),
        "gamertag_header": (440, 160, 520, 178),
        "time_header": (730, 160, 772, 178),
        "start_game": (720, 522, 804, 541),
    },
    "hardware-crack-playfield": {
        "right_casing": (733, 136, 771, 440),
        "bottom_vents": (331, 486, 485, 519),
        "left_casing": (265, 164, 320, 379),
        "top_lights": (410, 114, 741, 137),
    },
    "trace-route-playfield": {
        "left_board_rim": (225, 145, 249, 445),
        "right_board_rim": (826, 266, 849, 446),
        "bottom_board_rim": (371, 502, 687, 539),
        "left_hud_rim": (67, 244, 92, 444),
    },
    "trace-route-table": {
        "trace_route_title": (405, 81, 585, 97),
        "route_name": (375, 118, 586, 138),
        "pos_header": (197, 160, 229, 178),
        "gamertag_header": (440, 160, 520, 178),
        "time_header": (730, 160, 772, 178),
        "rank_1": (207, 198, 221, 215),
        "rank_2": (207, 230, 221, 248),
        "local_user": (437, 198, 523, 215),
        "local_two": (437, 230, 523, 248),
        **{
            f"time_{row}_{part}": (left, top, right, bottom)
            for row, top, bottom in ((1, 198, 215), (2, 230, 248))
            for part, left, right in (
                ("hours", 701, 728),
                ("minutes", 728, 753),
                ("seconds", 753, 774),
                ("milliseconds", 773, 802),
            )
        },
    },
}
REGIONS["trace-route-unranked-notice"] = {
    **REGIONS["trace-route-first-board"],
    **REGIONS["leaderboard-notice"],
    "unranked_friends_message": (280, 220, 650, 241),
}
REGIONS["hardware-crack-unranked-notice"] = {
    **REGIONS["hardware-crack-first-board"],
    **REGIONS["leaderboard-notice"],
    "unranked_friends_message": (280, 220, 650, 241),
}
MENU_ROWS = {
    "main-menu": (197, 239, 280, 320, 361, 401),
    "categories": (239, 280, 320, 361),
}
MIN_CORRELATION = 0.75
MIN_HIGHLIGHT = 85
MIN_HIGHLIGHT_GAP = 15
REFERENCE_SIZES = {"leaderboard-notice": (1920, 1200), "trace-route-playfield": (800, 500)}


def load_frame(path: Path, *, resize_from: tuple[int, int] | None = None) -> np.ndarray:
    with Image.open(path) as image:
        if image.size == resize_from:
            image = image.resize((960, 600), Image.Resampling.LANCZOS)
        if image.size != (960, 600):
            raise ValueError(f"Expected 960x600 frame, got {image.size}")
        return np.asarray(image.convert("L"), dtype=np.float64)


def text_edges(frame: np.ndarray, bounds: tuple[int, int, int, int]) -> np.ndarray:
    left, top, right, bottom = bounds
    dy, dx = np.gradient(frame[top:bottom, left:right])
    return np.hypot(dx, dy).ravel()


def match_screen(frame: np.ndarray, reference: np.ndarray, screen: str) -> dict:
    scores = {}
    for label, bounds in REGIONS[screen].items():
        actual = text_edges(frame, bounds)
        expected = text_edges(reference, bounds)
        scores[label] = (
            float(np.corrcoef(actual, expected)[0, 1])
            if actual.std() and expected.std()
            else 0.0
        )

    # A highlighted menu row can change the appearance of one label.
    minimum_anchors = len(scores) - int(screen in MENU_ROWS)
    matched = sum(score >= MIN_CORRELATION for score in scores.values()) >= minimum_anchors
    if screen == "trace-route-playfield":
        matched = (
            scores["left_board_rim"] >= MIN_CORRELATION
            and scores["right_board_rim"] >= 0.70
            and max(scores["bottom_board_rim"], scores["left_hud_rim"]) >= MIN_CORRELATION
        )
    luminance = [
        float(frame[y - 8 : y + 8, 515:585].mean())
        for y in MENU_ROWS.get(screen, ())
    ]
    selected = None
    if matched and luminance:
        brightest, second = sorted(luminance, reverse=True)[:2]
        if brightest >= MIN_HIGHLIGHT and brightest - second >= MIN_HIGHLIGHT_GAP:
            selected = luminance.index(brightest)
    return {
        "ok": matched,
        "screen": screen,
        "anchor_correlations": scores,
        "selected_index": selected,
        "row_luminance": luminance,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("screen", choices=REGIONS)
    parser.add_argument("image", type=Path)
    parser.add_argument("reference", type=Path)
    args = parser.parse_args()
    try:
        report = match_screen(
            load_frame(args.image),
            load_frame(args.reference, resize_from=REFERENCE_SIZES.get(args.screen)),
            args.screen,
        )
    except (OSError, ValueError) as error:
        print(json.dumps({"ok": False, "error": str(error)}))
        return 2
    print(json.dumps(report))
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
