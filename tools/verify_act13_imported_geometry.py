"""Verify an imported Act 13 draw segment alongside the live Godot ray layer."""

from argparse import ArgumentParser
from datetime import datetime
import json
from pathlib import Path
import re

import numpy as np
from PIL import Image

from verify_act13_live_rays import DIAGNOSTIC_RGB, verify as verify_rays


def compare_material_pixels(reference, screenshot, viewport, row_start=0):
    image = np.asarray(Image.open(screenshot).convert("RGB"), dtype=np.int16)
    scale, (left, top) = viewport
    ys, xs = np.where(reference[:, :, 3] == 255)
    expected = reference[ys, xs, :3]
    actual = image[(top + (ys + row_start + 0.5) * scale).astype(int),
                   (left + (xs + 0.5) * scale).astype(int)]
    occluded_by_rays = np.any([np.all(actual == color, axis=1) for color in DIAGNOSTIC_RGB], axis=0)
    errors = np.max(np.abs(actual[~occluded_by_rays] - expected[~occluded_by_rays]), axis=1)
    if len(errors) < 2000 or np.mean(errors <= 5) < 0.975:
        raise ValueError(f"Imported material differs in {screenshot.name}, "
                         f"fraction within five channel steps: {np.mean(errors <= 5):.3f}")
    return {
        "opaque_reference_pixels": len(expected),
        "sampled_pixels": len(errors),
        "occluded_by_live_rays": int(occluded_by_rays.sum()),
        "fraction_within_five_channel_steps": float(np.mean(errors <= 5)),
        "p95_channel_error": float(np.percentile(errors, 95)),
    }


def measure_presentation(route, log):
    windows = sorted(route.glob("geometry-surface-*.txt"))
    if len(windows) < 3:
        raise ValueError("Missing samples from the Godot SurfaceFlinger layer")
    intervals_ns = set()
    # The first history window can include frames before the imported layer.
    for window in windows[1:]:
        presented = set()
        for line in window.read_text(encoding="utf-8").splitlines()[1:]:
            row = line.split()
            if len(row) == 3 and all(value.isdigit() for value in row):
                actual = int(row[1])
                if 0 < actual < (1 << 63) - 1:
                    presented.add(actual)
        ordered = sorted(presented)
        intervals_ns.update(zip(ordered, ordered[1:]))
    # Only measure intervals within retained histories. Separate windows may
    # miss presentations during observation and are not guaranteed consecutive.
    intervals = np.asarray([end - start for start, end in intervals_ns]) / 1e6
    if len(intervals) < 100 or np.sum(intervals) < 2000:
        raise ValueError("Too little valid SurfaceFlinger history")
    updates = []
    for line in log.splitlines():
        if "HLEIG-HWC-ENGINE" in line:
            match = re.search(r"generation=(\d+) epoch=(\d+)", line)
            if match:
                updates.append((datetime.strptime(line[:18], "%m-%d %H:%M:%S.%f"), *map(int, match.groups())))
    if len(updates) < 4 or updates[0][1] != updates[-1][1]:
        raise ValueError("Missing continuous original logic updates")
    elapsed = (updates[-1][0] - updates[0][0]).total_seconds()
    return {
        "surface_windows": len(windows) - 1,
        "present_intervals": len(intervals),
        "covered_seconds": float(np.sum(intervals) / 1000),
        "present_fps": float(1000 / np.mean(intervals)),
        "present_p95_ms": float(np.percentile(intervals, 95)),
        "present_p99_ms": float(np.percentile(intervals, 99)),
        "present_max_ms": float(np.max(intervals)),
        "original_logic_updates_per_second": (updates[-1][2] - updates[0][2]) / elapsed,
    }


def verify(route, camera, baseline, baseline_report):
    reference = np.asarray(Image.open(baseline).convert("RGBA"), dtype=np.int16)
    expected = json.loads(baseline_report.read_text(encoding="utf-8"))
    projection = expected["render_projection"]
    projected_by_strip = projection.get("projected_draws_by_strip")
    paired = projected_by_strip is not None and projected_by_strip[1] > 0
    if reference.shape != (720 if paired else 368, 1280, 4):
        raise ValueError("Desktop image does not match the verified original scissor size")
    log = (route / "logcat.txt").read_text(encoding="utf-8", errors="replace")
    marker = "HLEIG_ACT13_GEOMETRY_DRAWN "
    draws = [json.loads(line.split(marker, 1)[1]) for line in log.splitlines() if marker in line]
    if len(draws) != 1:
        raise ValueError("Expected one rasterization of the imported draw segment")
    source = draws[0]
    if (source["source_frame"], source["scissored_draws"], source["textures"], source["viewport_updates"]) != (
            expected["source_frame"], projection["projected_draws"], projection["bound_textures"], 1):
        raise ValueError("The device did not present the same captured draws as the desktop comparison")
    if paired and (source["strips_drawn"] != projected_by_strip
                   or source["shared_meshes"] != projection["shared_meshes_between_strips"]):
        raise ValueError("Device and desktop drew different strips or shared different meshes")
    rays = verify_rays(route, camera, exact_palette=True)
    material_pixels = {}
    for name, result in rays["samples"].items():
        viewport = result["physical_viewport_scale"], result["physical_viewport_offset"]
        screenshot = route / f"{name}.png"
        if paired:
            material_pixels[name] = {
                "upper": compare_material_pixels(reference[:368], screenshot, viewport),
                "lower": compare_material_pixels(reference[368:], screenshot, viewport, row_start=368),
            }
        else:
            material_pixels[name] = compare_material_pixels(reference, screenshot, viewport)
    return {"scope": "Imported base textures in surface strips, with live ray geometry",
            "captured_draw_segment": source, "material_pixels": material_pixels,
            "rays": rays, "presentation": measure_presentation(route, log)}


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("route", type=Path)
    parser.add_argument("camera", type=Path)
    parser.add_argument("desktop_image", type=Path)
    parser.add_argument("desktop_report", type=Path)
    parser.add_argument("report", type=Path)
    args = parser.parse_args()
    result = verify(args.route, args.camera, args.desktop_image, args.desktop_report)
    args.report.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(f"Verified {result['captured_draw_segment']['scissored_draws']} imported draws alongside original live rays")
