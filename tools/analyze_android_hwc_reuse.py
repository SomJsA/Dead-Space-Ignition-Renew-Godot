#!/usr/bin/env python3
"""Measure exact pixel reuse between successive live Hardware Crack captures."""

import argparse
import json
from pathlib import Path

import numpy as np

from replay_android_hwc_composition import (
    can_use_flat_composition,
    compose_flat,
    difference,
    output_uvs,
    parse,
    pixel_center_correction,
    replay,
    texture_sample,
)


def active_rect(mask):
    rows, columns = np.nonzero(mask)
    if rows.size == 0:
        return None
    return [int(columns.min()), int(rows.min()), int(columns.max()) + 1, int(rows.max()) + 1]


def expand_to_tiles(dirty, tile_size):
    height, width = dirty.shape
    tile_rows = np.arange(0, height, tile_size)
    tile_columns = np.arange(0, width, tile_size)
    tile_mask = np.logical_or.reduceat(dirty, tile_rows, axis=0)
    tile_mask = np.logical_or.reduceat(tile_mask, tile_columns, axis=1)
    expanded = np.repeat(np.repeat(tile_mask, tile_size, axis=0), tile_size, axis=1)
    return expanded[:height, :width], int(tile_mask.sum()), int(tile_mask.size)


def same_sampling(old_fetch, new_fetch):
    for slot in range(5):
        # The base and mip pages can rotate without changing the sampling recipe.
        semantic_masks = (0xFFFFFFFF, 0xFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFF)
        if any((old ^ new) & mask for old, new, mask in
               zip(old_fetch[slot], new_fetch[slot], semantic_masks)):
            return False
    return True


def analyze_pair(old, new, tile_size):
    _, old_regs, old_fetch, _, old_images, old_reference = old
    _, new_regs, new_fetch, _, new_images, new_reference = new
    before_uv = output_uvs(old, pixel_center_correction(old_regs))
    after_uv = output_uvs(new, pixel_center_correction(new_regs))
    results = {
        "device_output_change": difference(old_reference, new_reference),
        "input_change": {},
    }
    input_changes = {}
    same_dimensions = True
    for slot, image in new_images.items():
        before = old_images[slot]
        same_dimensions &= before.shape == image.shape
        if before.shape == image.shape:
            delta = np.abs(before.astype(np.int16) - image.astype(np.int16))
            dirty = np.any(delta != 0, axis=-1)
            clearly_changed = np.any(delta > 16, axis=-1)
        else:
            dirty = np.ones(image.shape[:2], dtype=bool)
            clearly_changed = dirty
        input_changes[slot] = dirty
        results["input_change"][f"slot_{slot}"] = {
            "changed_texels": int(dirty.sum()),
            "total_texels": int(dirty.size),
            "bounds": active_rect(dirty),
            "bounds_over_16": active_rect(clearly_changed),
        }

    if not (same_dimensions and can_use_flat_composition(old) and can_use_flat_composition(new) and
            np.array_equal(before_uv, after_uv) and same_sampling(old_fetch, new_fetch)):
        full, _ = replay(new, pixel_center_correction(new_regs))
        results.update(reused_output_pixels=0, reason="sampling or compositor state changed",
                       recomposed_vs_device=difference(full, new_reference))
        return results

    dirty = np.zeros(after_uv.shape[:2], dtype=bool)
    for slot in (0, 2, 3, 4):
        changed = input_changes[slot].astype(np.uint8)[..., None] * 255
        influence = texture_sample(changed, new_fetch[slot], after_uv, 0 if slot == 0 else 0.5)
        dirty |= influence[..., 0] > 0

    update, touched_tiles, total_tiles = expand_to_tiles(dirty, tile_size)
    cached = compose_flat(old_images, old_fetch, before_uv)
    cached[update] = compose_flat(new_images, new_fetch, after_uv[update])
    dense = compose_flat(new_images, new_fetch, after_uv)
    if not np.array_equal(cached, dense):
        raise ValueError("texture dirty bounds missed output pixels")
    results.update(
        changed_output_pixels=int(dirty.sum()),
        expanded_output_pixels=int(update.sum()),
        reused_output_pixels=int(update.size - update.sum()),
        changed_output_bounds=active_rect(dirty),
        updated_tiles=touched_tiles,
        total_tiles=total_tiles,
        pixel_match_with_dense=True,
        recomposed_vs_device=difference(cached, new_reference),
    )
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tile-size", type=int, default=16)
    parser.add_argument("captures", type=Path, nargs="+")
    args = parser.parse_args()
    if len(args.captures) < 2 or args.tile_size < 1:
        parser.error("pass at least two captures and a positive tile size")
    results = {}
    old = parse(args.captures[0])
    for before, after in zip(args.captures, args.captures[1:]):
        new = parse(after)
        results[f"{before.stem} → {after.stem}"] = analyze_pair(old, new, args.tile_size)
        old = new
    print(json.dumps({"tile_size": args.tile_size, "comparisons": results}, indent=2))


if __name__ == "__main__":
    main()
