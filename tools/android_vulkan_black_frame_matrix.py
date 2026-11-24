"""Classify Android ReXGlue Vulkan black-frame logcat evidence.

The tool is read-only and is intended for captures produced by
rexglue-android-vulkan-black-frame-probe.patch. It also understands the older
HLEIG-SWAP, HLEIG-GUEST and HLEIG-VK evidence markers.
"""
from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import re
import sys
from typing import Any

try:
    from PIL import Image
except ImportError:
    Image = None


VK_SUCCESS = 0
VK_SUBOPTIMAL_KHR = 1000001003
NON_BLACK_THRESHOLD = 8


def parse_key_values(text: str) -> dict[str, str]:
    values: dict[str, str] = {}
    for token in text.split():
        if "=" in token:
            key, value = token.split("=", 1)
            values[key] = value
    return values


def image_statistics(path: Path) -> dict[str, Any]:
    if Image is None:
        return {"path": str(path), "error": "Pillow is not installed"}

    with Image.open(path) as opened:
        image = opened.convert("RGB")
        width, height = image.size
        central = image.crop((width // 4, height // 4, width * 3 // 4, height * 3 // 4))
        central_width, central_height = central.size
        pixels = central.load()
        sample_step = max(1, min(central_width, central_height) // 256)
        samples = 0
        non_black = 0
        channel_sum = [0, 0, 0]
        for y in range(0, central_height, sample_step):
            for x in range(0, central_width, sample_step):
                red, green, blue = pixels[x, y]
                samples += 1
                channel_sum[0] += red
                channel_sum[1] += green
                channel_sum[2] += blue
                if max(red, green, blue) > NON_BLACK_THRESHOLD:
                    non_black += 1

    return {
        "path": str(path),
        "width": width,
        "height": height,
        "central_samples": samples,
        "central_non_black_samples": non_black,
        "central_non_black_ratio": non_black / samples if samples else 0.0,
        "central_mean_rgb": [value / samples for value in channel_sum] if samples else [0.0] * 3,
        "non_black_threshold": NON_BLACK_THRESHOLD,
        "central_black": non_black == 0,
    }


def parse_log(path: Path) -> dict[str, Any]:
    state: dict[str, Any] = {
        "surface_connected": False,
        "surface_type": None,
        "surface_size": None,
        "swapchain_created": False,
        "swapchain_extent": None,
        "render_pass": None,
        "paint_count": 0,
        "acquire_results": Counter(),
        "present_results": Counter(),
        "submit_results": Counter(),
        "first_guest_paint": None,
        "last_guest_paint": None,
        "first_effect_paint": None,
        "first_guest_draw_paint": None,
        "first_clear_draw_paint": None,
        "source_null_count": 0,
        "source_ok_count": 0,
        "refresh_submitted_count": 0,
        "refresh_failed_count": 0,
        "probe_events": [],
    }

    patterns = {
        "connect": re.compile(r"connect surface type=(\d+) size=(\d+) x (\d+)"),
        "swapchain": re.compile(r"swapchain=\S+ extent=(\d+)x(\d+) unusable=(\d+)"),
        "paint": re.compile(r"\bpaint #(\d+)"),
        "acquire": re.compile(r"acquire #(\d+) result=(-?\d+) image=(\d+)"),
        "guest": re.compile(
            r"HLEIG-GUEST: paint #(\d+) mailbox=(\d+) image=(\d+) "
            r"properties=(\d+)x(\d+) aspect=(\d+):(\d+)"
        ),
        "flow": re.compile(
            r"HLEIG-GUEST: paint #(\d+) flow effect=(\d+) output=(\d+)x(\d+) "
            r"at (-?\d+),(-?\d+) letterboxes=(\d+)"
        ),
        "swap_null": re.compile(r"HLEIG-SWAP: swap #(\d+) result=null"),
        "submit_old": re.compile(r"HLEIG-VK: submit #(\d+) result=(-?\d+)"),
        "present_old": re.compile(r"HLEIG-VK: present #(\d+) result=(-?\d+) image=(\d+)"),
    }

    with path.open("r", encoding="utf-8", errors="replace") as log_file:
        for line in log_file:
            match = patterns["connect"].search(line)
            if match:
                state["surface_connected"] = True
                state["surface_type"] = int(match.group(1))
                state["surface_size"] = [int(match.group(2)), int(match.group(3))]

            match = patterns["swapchain"].search(line)
            if match:
                state["swapchain_created"] = int(match.group(3)) == 0
                state["swapchain_extent"] = [int(match.group(1)), int(match.group(2))]

            match = patterns["paint"].search(line)
            if match:
                state["paint_count"] = max(state["paint_count"], int(match.group(1)) + 1)

            match = patterns["acquire"].search(line)
            if match:
                state["acquire_results"][int(match.group(2))] += 1

            match = patterns["guest"].search(line)
            if match and int(match.group(2)) != 0xFFFFFFFF:
                frame = int(match.group(1))
                if state["first_guest_paint"] is None:
                    state["first_guest_paint"] = frame
                state["last_guest_paint"] = frame

            match = patterns["flow"].search(line)
            if match and int(match.group(2)) != 0 and state["first_effect_paint"] is None:
                state["first_effect_paint"] = int(match.group(1))

            match = patterns["swap_null"].search(line)
            if match:
                state["source_null_count"] += 1

            match = patterns["submit_old"].search(line)
            if match:
                state["submit_results"][int(match.group(2))] += 1

            match = patterns["present_old"].search(line)
            if match:
                state["present_results"][int(match.group(2))] += 1

            if " HLEIG-BF: " not in line:
                continue
            event_text = line.split(" HLEIG-BF: ", 1)[1].strip()
            event = parse_key_values(event_text)
            stage = event.get("stage")
            if not stage:
                continue
            if len(state["probe_events"]) < 512:
                state["probe_events"].append(event)

            frame = int(event.get("frame", "-1"))
            if stage == "surface" and event.get("result") == "ok":
                state["surface_connected"] = True
                state["surface_type"] = int(event.get("type", "-1"))
                state["surface_size"] = [
                    int(value)
                    for value in event.get("requested", "0x0").replace("x", " ").split()
                ]
                state["swapchain_created"] = True
                state["swapchain_extent"] = [
                    int(value)
                    for value in event.get("extent", "0x0").replace("x", " ").split()
                ]
            elif stage == "render_pass":
                state["render_pass"] = event
            elif stage == "acquire":
                state["acquire_results"][int(event.get("result", "-1"))] += 1
            elif stage == "guest":
                if event.get("mailbox") != "4294967295":
                    if state["first_guest_paint"] is None:
                        state["first_guest_paint"] = frame
                    state["last_guest_paint"] = frame
            elif stage == "flow" and event.get("effect") == "1":
                if state["first_effect_paint"] is None:
                    state["first_effect_paint"] = frame
            elif stage == "final_draw":
                if event.get("source") == "guest" and state["first_guest_draw_paint"] is None:
                    state["first_guest_draw_paint"] = frame
                if event.get("source") == "clear" and state["first_clear_draw_paint"] is None:
                    state["first_clear_draw_paint"] = frame
            elif stage == "submit":
                state["submit_results"][int(event.get("result", "-1"))] += 1
            elif stage == "present":
                state["present_results"][int(event.get("result", "-1"))] += 1
            elif stage == "guest_swap":
                if event.get("result") == "source_null":
                    state["source_null_count"] += 1
                elif event.get("result") == "source_ok":
                    state["source_ok_count"] += 1
            elif stage == "guest_refresh":
                if event.get("result") == "submitted":
                    state["refresh_submitted_count"] += 1
                elif event.get("result") == "submit_failed":
                    state["refresh_failed_count"] += 1

    return state


def classify(state: dict[str, Any], image: dict[str, Any] | None) -> dict[str, Any]:
    present_successes = state["present_results"].get(VK_SUCCESS, 0) + state["present_results"].get(
        VK_SUBOPTIMAL_KHR, 0
    )
    present_failures = sum(
        count
        for result, count in state["present_results"].items()
        if result not in (VK_SUCCESS, VK_SUBOPTIMAL_KHR)
    )

    if not state["surface_connected"]:
        return diagnosis(
            "surface_not_reached",
            "No Android Vulkan surface connection was observed.",
            "VulkanPresenter::ConnectOrReconnectPaintingToSurfaceFromUIThread",
        )
    if not state["swapchain_created"]:
        return diagnosis(
            "swapchain_not_created",
            "The Android surface exists, but no usable swapchain was observed.",
            "VulkanPresenter::PaintContext::CreateSwapchainForVulkanSurface",
        )
    if present_failures and not present_successes:
        return diagnosis(
            "present_path_failed",
            "Swapchain acquire/submit reached presentation, but every present result was an error.",
            "VulkanPresenter::DriverPaintAndPresent switch(present_result)",
        )
    if state["source_ok_count"] == 0 and state["source_null_count"]:
        return diagnosis(
            "guest_source_unavailable",
            "Guest swap commands reached IssueSwap, but RequestSwapTexture never produced a view.",
            "VulkanCommandProcessor::IssueSwap around RequestSwapTexture",
        )
    if state["refresh_failed_count"]:
        return diagnosis(
            "guest_refresh_submit_failed",
            "A guest-output refresh was published after its command submission failed.",
            "VulkanCommandProcessor::IssueSwap guest-output refresher callback",
        )
    if state["first_guest_paint"] is None:
        return diagnosis(
            "pre_guest_output_clear_only",
            "The presenter is healthy but is only clearing black because no guest output was published.",
            "Presenter::RefreshGuestOutput / IssueSwap frontbuffer source",
        )
    if state["first_effect_paint"] is None:
        return diagnosis(
            "guest_output_not_painted",
            "A guest mailbox image exists, but the paint flow kept has_effect=false.",
            "Presenter::GetGuestOutputPaintFlow and invalid host/surface dimensions",
        )
    final_draw_probe_present = any(
        event.get("stage") == "final_draw" for event in state["probe_events"]
    )
    if final_draw_probe_present and state["first_guest_draw_paint"] is None:
        return diagnosis(
            "guest_final_draw_missing",
            "The paint flow selected an effect, but no final guest-output draw was observed.",
            "VulkanPresenter::CreateGuestOutputPaintPipeline / vkCmdDraw",
        )
    if image and not image.get("error"):
        if image["central_black"]:
            return diagnosis(
                "guest_image_black",
                "Surface, mailbox, guest draw and present all completed, yet the central image is black.",
                "GuestOutputImage refresher contents, sampled view/layout, or gamma output",
            )
        return diagnosis(
            "visible_guest_output",
            "The same path produced a non-black central guest image; clear/present is not the blocker.",
            "Measure guest frame cadence and scene-specific draw cost next",
        )
    return diagnosis(
        "guest_output_presented_visual_unverified",
        "Guest output completed the draw/present path; supply a screenshot to separate content-black from visible.",
        "Capture a foreground screenshot and rerun this tool with --image",
    )


def diagnosis(code: str, summary: str, next_hook: str) -> dict[str, Any]:
    return {"code": code, "summary": summary, "next_hook": next_hook}


def build_matrix(log_path: Path, image_path: Path | None) -> dict[str, Any]:
    state = parse_log(log_path)
    image = image_statistics(image_path) if image_path else None
    serializable_state = dict(state)
    for key in ("acquire_results", "present_results", "submit_results"):
        serializable_state[key] = dict(sorted(state[key].items()))
    return {
        "schema": 1,
        "inputs": {
            "log": str(log_path),
            "image": str(image_path) if image_path else None,
        },
        "timeline": serializable_state,
        "image": image,
        "diagnosis": classify(state, image),
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path, help="logcat capture")
    parser.add_argument("--image", type=Path, help="foreground PNG/JPEG capture")
    parser.add_argument("--out", type=Path, help="write JSON here instead of stdout")
    parser.add_argument("--compact", action="store_true", help="emit one-line JSON")
    args = parser.parse_args(argv)

    if not args.log.is_file():
        parser.error(f"log does not exist: {args.log}")
    if args.image and not args.image.is_file():
        parser.error(f"image does not exist: {args.image}")

    matrix = build_matrix(args.log, args.image)
    text = json.dumps(matrix, indent=None if args.compact else 2, sort_keys=True) + "\n"
    if args.out:
        args.out.parent.mkdir(parents=True, exist_ok=True)
        with args.out.open("w", encoding="utf-8", newline="\n") as output_file:
            output_file.write(text)
    else:
        sys.stdout.write(text)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
