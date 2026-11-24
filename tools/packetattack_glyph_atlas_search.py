"""Search PacketAttack Xbox texture pages for the PS3 tri-lobe glyph shape.

The source files are read-only. This tool ranks small saturated green/cyan
components by rotation/flip-invariant mask IoU against the verified PS3
tri-lobe crops. It does not patch a game tree or claim atlas identity from color
alone.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
from pathlib import Path

import cv2
import numpy as np
from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[1]


def load_module(name: str, filename: str):
    path = Path(__file__).with_name(filename)
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def category_mask(rgb: np.ndarray, category: str) -> np.ndarray:
    red = rgb[:, :, 0]
    green = rgb[:, :, 1]
    blue = rgb[:, :, 2]
    if category == "green":
        mask = (green > 170) & (blue < 155) & (red < 50)
    elif category == "cyan":
        mask = (green > 170) & (blue > 135) & (red < 50)
    elif category == "neutral":
        mask = np.maximum(np.maximum(red, green), blue) > 170
    else:
        raise ValueError(f"unsupported category: {category}")
    mask_u8 = mask.astype(np.uint8) * 255
    return cv2.morphologyEx(mask_u8, cv2.MORPH_CLOSE, np.ones((3, 3), np.uint8))


def mask_from_crop(rgb: np.ndarray, category: str, bounds: tuple[int, int, int, int]) -> np.ndarray:
    x, y, width, height = bounds
    return category_mask(rgb[y:y + height, x:x + width], category)


def normalized_mask(mask: np.ndarray) -> np.ndarray:
    points = cv2.findNonZero(mask)
    if points is None:
        return np.zeros((64, 64), np.uint8)
    x, y, width, height = cv2.boundingRect(points)
    crop = mask[y:y + height, x:x + width]
    return cv2.resize(crop, (64, 64), interpolation=cv2.INTER_NEAREST)


def best_mask_iou(template: np.ndarray, candidate: np.ndarray) -> tuple[float, int, bool]:
    template_binary = normalized_mask(template) > 0
    candidate_binary = normalized_mask(candidate) > 0
    best = (0.0, 0, False)
    for rotations in range(4):
        rotated = np.rot90(candidate_binary, rotations)
        for flipped in (False, True):
            transformed = np.fliplr(rotated) if flipped else rotated
            intersection = np.logical_and(template_binary, transformed).sum()
            union = np.logical_or(template_binary, transformed).sum()
            score = float(intersection / union) if union else 0.0
            if score > best[0]:
                best = (score, rotations * 90, flipped)
    return best


def components(mask: np.ndarray, min_area: int, min_side: int, max_side: int) -> list[dict]:
    count, labels, stats, _ = cv2.connectedComponentsWithStats(mask, connectivity=8)
    result = []
    for label in range(1, count):
        x, y, width, height, area = (int(value) for value in stats[label])
        if area < min_area or width < min_side or height < min_side:
            continue
        if width > max_side or height > max_side:
            continue
        component_mask = np.where(labels[y:y + height, x:x + width] == label, 255, 0).astype(
            np.uint8
        )
        result.append(
            {
                "bounds_xywh": [x, y, width, height],
                "area": area,
                "mask": component_mask,
            }
        )
    return result


def decode_ps3_page(probe, path: Path, offset: int) -> np.ndarray:
    rgba = probe.decode_ps3_dxt5(path.read_bytes(), offset, 2048, 2048)
    return np.frombuffer(rgba, np.uint8).reshape((2048, 2048, 4))[:, :, :3]


def decode_xbox_page(contact, payload: bytes, offset: int, width: int, height: int) -> np.ndarray:
    page = payload[offset:offset + width * height]
    image = contact.decode_page(page, width, height, 0x13)
    return np.asarray(image.convert("RGB"))


def save_contact_sheet(
    output: Path,
    top: list[dict],
    page_cache: dict[int, np.ndarray],
) -> None:
    tile_size = 112
    sheet = Image.new("RGB", (tile_size * 4, tile_size * ((len(top) + 3) // 4)), "#101820")
    draw = ImageDraw.Draw(sheet)
    for index, candidate in enumerate(top):
        page = page_cache[candidate["page_offset"]]
        x, y, width, height = candidate["bounds_xywh"]
        pad = 4
        crop = Image.fromarray(
            page[max(0, y - pad):min(1024, y + height + pad),
                 max(0, x - pad):min(1024, x + width + pad)]
        )
        crop.thumbnail((tile_size - 8, tile_size - 26), Image.Resampling.NEAREST)
        tile_x = (index % 4) * tile_size
        tile_y = (index // 4) * tile_size
        sheet.paste(crop, (tile_x + 4, tile_y + 4))
        draw.text(
            (tile_x + 4, tile_y + tile_size - 22),
            f"{candidate['page_offset']:#x} {candidate['category'][0]} {candidate['score']:.3f}",
            fill="white",
        )
    output.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(output, quality=92, optimize=True)


def save_match_sheet(
    output: Path,
    ps3_rgb: np.ndarray,
    verified: dict[str, tuple[int, int, int, int]],
    page_cache: dict[int, np.ndarray],
    best_by_category: dict[str, dict],
) -> None:
    tile = 144
    sheet = Image.new("RGB", (tile * 2, tile * 4 * len(("cyan", "green", "neutral"))), "#101820")
    draw = ImageDraw.Draw(sheet)
    categories = ("cyan", "green", "neutral")
    for category_index, category in enumerate(categories):
        x, y, width, height = verified[category]
        ps3_crop = ps3_rgb[y:y + height, x:x + width]
        ps3_mask = category_mask(ps3_crop, category)
        candidate = best_by_category[category]
        candidate_page = page_cache[candidate["page_offset"]]
        x, y, width, height = candidate["bounds_xywh"]
        xbox_crop = candidate_page[y:y + height, x:x + width]
        xbox_mask = category_mask(xbox_crop, category)
        images = (
            Image.fromarray(ps3_crop),
            Image.fromarray(ps3_mask).convert("RGB"),
            Image.fromarray(xbox_crop),
            Image.fromarray(xbox_mask).convert("RGB"),
        )
        labels = (
            f"PS3 {category}",
            "PS3 mask",
            f"Xbox {candidate['page_offset']:#x} IoU {candidate['score']:.3f}",
            "Xbox mask",
        )
        for item_index, (image, label) in enumerate(zip(images, labels)):
            row = category_index * 2 + item_index // 2
            column = item_index % 2
            image = image.resize((tile - 8, tile - 24), Image.Resampling.NEAREST)
            sheet.paste(image, (column * tile + 4, row * tile + 4))
            draw.text((column * tile + 4, row * tile + tile - 18), label, fill="white")
    output.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(output, quality=94, optimize=True)


def search(
    xbox_gpu: Path,
    ps3_gpu: Path,
    output_json: Path,
    output_jpg: Path,
    output_match_jpg: Path,
) -> dict:
    transcode = load_module("texture_block_transcode_probe", "texture_block_transcode_probe.py")
    contact = load_module("xenos_runtime_contact", "xenos_runtime_contact.py")
    ps3_rgb = decode_ps3_page(transcode, ps3_gpu, 0x440000)
    verified = {
        "cyan": (1648, 872, 43, 42),
        "green": (1737, 873, 41, 41),
        "neutral": (1648, 872, 43, 42),
    }
    templates = {
        category: mask_from_crop(ps3_rgb, category, bounds)
        for category, bounds in verified.items()
    }

    xbox_payload = xbox_gpu.read_bytes()
    page_sizes = [
        (0x0, 512, 512),
        (0x40000, 1024, 1024),
        (0x140000, 1024, 1024),
        (0x240000, 1024, 1024),
        (0x340000, 1024, 1024),
        (0x440000, 1024, 1024),
        (0x540000, 1024, 1024),
        (0x640000, 1024, 1024),
    ]
    candidates = []
    pages = []
    page_cache = {}
    for page_offset, page_width, page_height in page_sizes:
        rgb = decode_xbox_page(contact, xbox_payload, page_offset, page_width, page_height)
        page_cache[page_offset] = rgb
        page_summary = {
            "page_offset": f"0x{page_offset:08x}",
            "width": page_width,
            "height": page_height,
            "components": {},
        }
        for category, template in templates.items():
            mask = category_mask(rgb, category)
            page_components = components(mask, min_area=30, min_side=8, max_side=64)
            page_summary["components"][category] = len(page_components)
            for component in page_components:
                score, rotation, flipped = best_mask_iou(template, component["mask"])
                candidates.append(
                    {
                        "page_offset": page_offset,
                        "category": category,
                        "bounds_xywh": component["bounds_xywh"],
                        "area": component["area"],
                        "score": score,
                        "rotation_degrees": rotation,
                        "flipped": flipped,
                    }
                )
        pages.append(page_summary)

    candidates.sort(key=lambda candidate: candidate["score"], reverse=True)
    top = candidates[:24]
    save_contact_sheet(output_jpg, top, page_cache)
    categories = ("cyan", "green", "neutral")
    best_by_category = {
        category: max(
            (candidate for candidate in candidates if candidate["category"] == category),
            key=lambda candidate: candidate["score"],
        )
        for category in categories
    }
    best_scores = {
        category: round(best_by_category[category]["score"], 6)
        for category in categories
    }
    identity_threshold = 0.70
    likely_matches = [
        category for category, score in best_scores.items() if score >= identity_threshold
    ]
    save_match_sheet(output_match_jpg, ps3_rgb, verified, page_cache, best_by_category)
    result = {
        "xbox_gpu": str(xbox_gpu),
        "ps3_gpu": str(ps3_gpu),
        "ps3_page_offset": "0x00440000",
        "verified_ps3_components": {
            category: {
                "bounds_xywh": list(bounds),
                "mask_pixels": int(np.count_nonzero(templates[category])),
            }
            for category, bounds in verified.items()
        },
        "pages": pages,
        "top_candidates": [
            {
                **candidate,
                "page_offset": f"0x{candidate['page_offset']:08x}",
            }
            for candidate in top
        ],
        "contact_sheet": str(output_jpg),
        "match_sheet": str(output_match_jpg),
        "best_by_category": {
            category: {
                **candidate,
                "page_offset": f"0x{candidate['page_offset']:08x}",
            }
            for category, candidate in best_by_category.items()
        },
        "best_scores": best_scores,
        "identity_threshold": identity_threshold,
        "likely_matches": likely_matches,
        "result": (
            "tri-lobe atlas identity found"
            if likely_matches
            else "no decoded BC2 page reached the shape-identity threshold"
        ),
        "interpretation": (
            "Candidates are shape-ranked only. Confirm the winning page and "
            "subresource against a runtime draw capture before replacement."
        ),
        "source_written": False,
        "game_asset_promoted": False,
    }
    output_json.parent.mkdir(parents=True, exist_ok=True)
    output_json.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--xbox-gpu", type=Path, required=True)
    parser.add_argument("--ps3-gpu", type=Path, required=True)
    parser.add_argument("--output-json", type=Path, required=True)
    parser.add_argument("--output-jpg", type=Path, required=True)
    parser.add_argument("--output-match-jpg", type=Path, required=True)
    args = parser.parse_args()
    result = search(args.xbox_gpu, args.ps3_gpu, args.output_json, args.output_jpg,
                    args.output_match_jpg)
    print(json.dumps({
        "top_candidates": result["top_candidates"][:8],
        "output_json": str(args.output_json),
        "output_jpg": str(args.output_jpg),
        "output_match_jpg": str(args.output_match_jpg),
        "source_written": False,
    }, indent=2))


if __name__ == "__main__":
    main()
