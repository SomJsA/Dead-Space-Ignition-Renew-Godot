"""Compare same-input particle replay readbacks against a software blend reference."""
import argparse
import hashlib
import json
import re
from pathlib import Path

import numpy as np
from PIL import Image

SIZE = (720, 1280, 4)
PROOF = "particle-replay-proof.json"
INPUT_DIGESTS = ("manifest_sha256", "replay_sha256")
STATE_CHECKS = ("cleared", "occluded_by_nearer_depth", "rejected_and_recovered")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_pixels(path):
    if path.suffix == ".rgba":
        raw = path.read_bytes()
        require(len(raw) == np.prod(SIZE), f"{path}: incorrect RGBA8 byte count")
        return np.frombuffer(raw, dtype=np.uint8).reshape(SIZE).astype(np.int16)
    with Image.open(path) as image:
        require(image.size == (SIZE[1], SIZE[0]), f"{path}: incorrect frame dimensions")
        return np.array(image.convert("RGBA"), dtype=np.int16)


def read_replay(folder):
    receipt = json.loads((folder / PROOF).read_text(encoding="utf-8-sig"))
    require(all(receipt.get(check) is True for check in STATE_CHECKS),
            f"{folder}: incomplete lifecycle coverage")
    require(all(re.fullmatch(r"[0-9a-f]{64}", receipt.get(key, "")) for key in INPUT_DIGESTS),
            f"{folder}: missing input digests")
    extension = receipt["sample_format"]
    require(extension in ("png", "rgba"), f"{folder}: invalid readback format")
    count = int(receipt["frames"])
    samples = {}
    for sample in receipt["samples"]:
        frame = int(sample["frame"])
        path = folder / f"frame-{frame}.{extension}"
        require(frame not in samples, f"{folder}: repeated sample frame {frame}")
        require(hashlib.sha256(path.read_bytes()).hexdigest() == sample["pixel_sha256"],
                f"{path}: readback digest does not match")
        samples[frame] = (path, int(sample["native_draws"]))
    require(count >= 5 and len(samples) == 5, f"{folder}: incomplete replay samples")
    return receipt, samples


def compare(legacy, corrected, reference):
    old_receipt, old_samples = read_replay(legacy)
    new_receipt, new_samples = read_replay(corrected)
    require(all(old_receipt[key] == new_receipt[key] for key in (*INPUT_DIGESTS, "frames")),
            "The replays used different inputs")
    require(old_samples.keys() == new_samples.keys(), "The replays sampled different frames")
    results = []
    for frame, (old_path, draws) in sorted(old_samples.items()):
        new_path, new_draws = new_samples[frame]
        require(draws > 0 and draws == new_draws, f"Frame {frame}: different draw counts")
        old, new = read_pixels(old_path), read_pixels(new_path)
        reference_path = reference / f"cpu-frame-{frame}.png"
        expected = read_pixels(reference_path)
        rgb_diff = np.abs(old[:, :, :3] - new[:, :, :3])
        require(not np.any(rgb_diff), f"Frame {frame}: RGB changed")
        active = np.maximum(expected[:, :, :3].max(axis=2), old[:, :, :3].max(axis=2)) >= 6
        require(np.any(active), f"Frame {frame}: no pixels in the particle coverage region")
        old_error = np.abs(old[active, 3] - expected[active, 3])
        new_error = np.abs(new[active, 3] - expected[active, 3])
        require(new_error.mean() < old_error.mean(), f"Frame {frame}: Alpha error did not improve")
        results.append({
            "frame": frame,
            "reference_sha256": hashlib.sha256(reference_path.read_bytes()).hexdigest(),
            "draws": draws,
            "support_pixels": int(active.sum()),
            "rgb_different_pixels": 0,
            "legacy_alpha_mae": float(old_error.mean()),
            "rgba_alpha_mae": float(new_error.mean()),
            "legacy_alpha_p95": float(np.percentile(old_error, 95)),
            "rgba_alpha_p95": float(np.percentile(new_error, 95)),
        })
    return {
        "frames": int(old_receipt["frames"]),
        **{key: old_receipt[key] for key in INPUT_DIGESTS},
        "samples": results,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("legacy", type=Path)
    parser.add_argument("corrected", type=Path)
    parser.add_argument("reference", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        report = compare(args.legacy, args.corrected, args.reference)
    except (KeyError, OSError, TypeError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Verified {report['frames']} same-input frames and {len(report['samples'])} RGBA readbacks")


if __name__ == "__main__":
    main()
