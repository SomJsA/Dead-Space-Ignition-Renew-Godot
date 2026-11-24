"""Pair a native Act 13 ray update with Godot draw telemetry and a physical screenshot."""

from argparse import ArgumentParser
from pathlib import Path
import json
import re

import numpy as np
from PIL import Image


NATIVE_RAYS = re.compile(
    r"v=1 generation=(\d+) epoch=(\d+) scene=([0-9A-F]+) owner=([0-9A-F]+) "
    r"green=(\d+) red=(\d+) words=([0-9A-Fa-f]+)"
)
LINE_WIDTH = 2
ENDPOINT_TOLERANCE = 0.001
DIAGNOSTIC_RGB = ((43, 235, 82), (253, 66, 66))


def read_native_updates(log, camera, viewport):
    for line in log.splitlines():
        if "HLEIG-HWC-RAYS" not in line:
            continue
        match = NATIVE_RAYS.search(line)
        if not match:
            continue
        generation, update, scene, owner, green, red, words = match.groups()
        counts = (int(green), int(red))
        coordinates = np.frombuffer(bytes.fromhex(words), dtype=">f4")
        if coordinates.size != 6 * sum(counts) or min(counts) < 1:
            raise ValueError(f"Invalid native ray lengths at update {update}")
        points = coordinates.reshape(-1, 3)
        clip = np.column_stack((points, np.ones(len(points)))) @ camera
        if not np.isfinite(clip).all() or np.min(clip[:, 3]) < 0.01:
            raise ValueError(f"Invalid native projection at update {update}")
        normalized = clip[:, :2] / clip[:, 3:]
        screen = (normalized * (1, -1) + 1) * viewport / 2
        yield (int(generation), int(update), scene, owner), np.split(screen, [counts[0] * 2])


def closest_native_update(updates, draw):
    actual = [np.asarray(beam) for beam in draw["pixels"]]
    candidates = []
    for identity, beams in updates:
        generation, update, scene, owner = identity
        if (generation, scene, owner) != (draw["generation"], draw["scene"], draw["owner"]):
            continue
        if any(reference.shape != observed.shape for reference, observed in zip(beams, actual, strict=True)):
            continue
        error = max(float(np.linalg.norm(reference - observed, axis=1).max())
                    for reference, observed in zip(beams, actual, strict=True))
        if error <= ENDPOINT_TOLERANCE:
            candidates.append((abs(update - draw["update"]), error, update, beams))
    if not candidates:
        raise ValueError(f"No matching native geometry for Godot update {draw['update']}")
    distance, error, update, beams = min(candidates, key=lambda candidate: candidate[:3])
    if distance > 120:
        raise ValueError(f"Matching ray geometry is too far from Godot update {draw['update']}")
    return error, update, beams


def segment_distances(points, starts, ends):
    vectors = ends - starts
    relative = points[:, None, :] - starts
    norm = np.sum(vectors * vectors, axis=1)
    fraction = np.sum(relative * vectors, axis=2) / np.where(norm == 0, 1, norm)
    return np.linalg.norm(relative - np.clip(fraction, 0, 1)[..., None] * vectors, axis=2)


def screenshot_rays(screenshot, viewport, diagnostic_canvas=False, exact_palette=False):
    rgb = np.asarray(Image.open(screenshot).convert("RGB"), dtype=np.int16)
    height, width = rgb.shape[:2]
    pixel_size = np.array([width, height])
    scale = float(np.min(pixel_size / viewport))
    offset = (pixel_size - viewport * scale) / 2
    if diagnostic_canvas:
        # Read the uniform host background to account for Android window insets.
        # The measured bounds are independent of the two projected strokes.
        backdrop = rgb[(height * 3) // 4, width // 32]
        if backdrop.max() != backdrop.min() or not 24 < backdrop[0] < 180:
            raise ValueError(f"Missing the diagnostic canvas background in {screenshot.name}")
        covered = np.all(rgb == backdrop, axis=2)
        rows = np.flatnonzero(covered.sum(axis=1) > width / 2)
        columns = np.flatnonzero(covered.sum(axis=0) > height / 2)
        if not len(rows) or not len(columns):
            raise ValueError(f"Cannot measure the viewport in {screenshot.name}")
        offset = np.asarray([columns[0], rows[0]])
        viewport_size = np.asarray([columns[-1], rows[-1]]) - offset + 1
        scale = float(np.min(viewport_size / viewport))
        if np.max(np.abs(viewport_size - viewport * scale)) > 1:
            raise ValueError(f"Unexpected viewport aspect ratio in {screenshot.name}")
    if exact_palette:
        masks = tuple(np.all(rgb == color, axis=2) for color in DIAGNOSTIC_RGB)
    else:
        red, green, blue = rgb.transpose(2, 0, 1)
        masks = ((green > 180) & (green > red + 80) & (green > blue + 80),
                 (red > 180) & (red > green + 80) & (red > blue + 80))
    return pixel_size, scale, offset, masks


def verify_strokes(screenshot, viewport, rays, exact_palette=False):
    pixel_size, scale, offset, masks = screenshot_rays(screenshot, viewport, diagnostic_canvas=True,
                                                       exact_palette=exact_palette)
    tolerance = max(3.0, LINE_WIDTH * scale)
    results = []
    for mask, beam in zip(masks, rays, strict=True):
        ys, xs = np.where(mask)
        pixels = np.column_stack((xs + 0.5, ys + 0.5))
        start = beam[::2] * scale + offset
        end = beam[1::2] * scale + offset
        if len(pixels) < 30:
            raise ValueError(f"Missing visible stroke in {screenshot.name}")
        distances = segment_distances(pixels, start, end).min(axis=1)
        samples = start[:, None, :] + np.linspace(0.05, 0.95, 21)[None, :, None] * (end - start)[:, None, :]
        sample_points = samples.reshape(-1, 2)
        visible = np.all((sample_points > tolerance) & (sample_points < pixel_size - tolerance), axis=1)
        if not visible.any():
            raise ValueError(f"No visible native samples in {screenshot.name}")
        distances_to_stroke = np.linalg.norm(sample_points[visible, None, :] - pixels, axis=2).min(axis=1)
        hit_fraction = float(np.mean(distances_to_stroke <= tolerance))
        outside = int(np.count_nonzero(distances > tolerance))
        if outside or hit_fraction < 0.95:
            raise ValueError(f"Physical stroke differs in {screenshot.name}: {outside} pixels outside, "
                             f"{hit_fraction:.1%} sample coverage, maximum distance {distances.max():.2f} px")
        results.append({"segments": len(start), "stroke_pixels": len(pixels),
                        "maximum_stroke_distance_device_px": float(distances.max()),
                        "sample_coverage": hit_fraction})
    return {"physical_viewport_scale": scale, "physical_viewport_offset": offset.tolist(), "beams": results}


def verify_original_centers(screenshot, viewport, rays):
    _, scale, offset, masks = screenshot_rays(screenshot, viewport)
    covered = []
    for beam, mask in zip(rays, masks, strict=True):
        ys, xs = np.where(mask)
        pixels = np.column_stack((xs + 0.5, ys + 0.5))
        points = beam * scale + offset
        samples = points[::2, None, :] + np.linspace(0.15, 0.85, 21)[None, :, None] * (
            points[1::2, None, :] - points[::2, None, :])
        distances = np.linalg.norm(samples.reshape(-1, 2)[:, None, :] - pixels, axis=2).min(axis=1)
        fraction = float(np.mean(distances <= 3))
        if fraction < 0.85:
            raise ValueError(f"Original centerline coverage is only {fraction:.1%} in {screenshot.name}")
        covered.append({"sample_coverage_within_3px": fraction,
                        "maximum_distance_to_original_color_px": float(distances.max())})
    return {"image": str(screenshot), "beams": covered}


def verify(route_dir, calibration, original_initial=None, exact_palette=False):
    calibration = json.loads(calibration.read_text(encoding="utf-8"))
    if calibration.get("source") != "retired_draw_constants":
        raise ValueError("Expected a camera derived from the original retired draw constants")
    camera = np.asarray(calibration["camera"], dtype=np.float64)
    viewport = np.asarray(calibration["viewport"], dtype=np.float64)
    run = json.loads((route_dir / "verification.json").read_text(encoding="utf-8"))
    screen_samples = run["stable_screen_samples"]
    if set(screen_samples) != {"initial", "rotation-before", "rotation-after"}:
        raise ValueError("Expected initial, before rotation and after rotation screenshots")
    confirmed = run["replayed_actions"]
    if len(confirmed) < 12 or confirmed[11]["original_action"] != "State_HWCRotatePiece":
        raise ValueError("The original runtime did not confirm the rotation input")
    epochs = [screen_samples[name]["draw_update"]["update"]
              for name in ("initial", "rotation-before", "rotation-after")]
    if not epochs[0] < epochs[1] < epochs[2]:
        raise ValueError("The ray poses are not in original update order")
    log = (route_dir / "logcat.txt").read_text(encoding="utf-8", errors="replace")
    updates = list(read_native_updates(log, camera, viewport))
    samples = {}
    for name, sample in screen_samples.items():
        draw = sample["draw_update"]
        error, update, beams = closest_native_update(updates, draw)
        samples[name] = {"godot_update": draw["update"], "native_update": update,
                         "maximum_endpoint_error_source_px": error,
                         **verify_strokes(route_dir / sample["test_screen"], viewport, beams,
                                          exact_palette=exact_palette)}
        if name == "initial" and original_initial:
            samples[name]["archived_original_centerlines"] = verify_original_centers(
                original_initial, viewport, beams)
    before = screen_samples["rotation-before"]["draw_update"]["pixels"]
    after = screen_samples["rotation-after"]["draw_update"]["pixels"]
    if before == after:
        raise ValueError("The original rotation produced no visible ray geometry change")
    return {"scope": "Live projected ray geometry and diagnostic stroke pixels",
            "hosted_apk": run["hosted_apk"], "confirmed_inputs": len(confirmed),
            "native_updates": len(updates), "camera_captures": calibration["camera_captures"],
            "samples": samples}


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("route_dir", type=Path)
    parser.add_argument("calibration", type=Path)
    parser.add_argument("report", type=Path)
    parser.add_argument("--original-initial", type=Path, help="Archived original screenshot at the same initial board pose")
    args = parser.parse_args()
    result = verify(args.route_dir, args.calibration, args.original_initial)
    args.report.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(f"Verified {len(result['samples'])} physical ray poses with matched original geometry")
