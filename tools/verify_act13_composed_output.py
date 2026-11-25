"""Compare full viewport readbacks from identical recorded state histories."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

import numpy as np
from PIL import Image

SIZE = [1280, 720]
RECEIPT = "composition-readback.json"
PAIR_FIELDS = ("state_stream_sha256", "samples_replayed", "identity", "terminal",
               "size", "scene_manifests")
STATE_FIELDS = ("sample", "update", "swap", "component_revision", "history_sha256")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def read_receipt(folder):
    receipt = json.loads((folder / RECEIPT).read_text(encoding="utf-8-sig"))
    require(receipt["schema"] == 1 and receipt["size"] == SIZE and receipt["terminal"],
            f"{folder}: unsupported or incomplete viewport receipt")
    readbacks = receipt["readbacks"]
    samples = [row["sample"] for row in readbacks]
    require(len(samples) >= 2 and samples == sorted(set(samples))
            and samples[-1] == receipt["samples_replayed"], f"{folder}: missing final board readback")
    return receipt


def pixels(folder, frame):
    name = frame["file"]
    require(Path(name).name == name and name.endswith(".png"), f"Invalid readback name {name}")
    image_path = folder / name
    require(sha256(image_path.read_bytes()).hexdigest() == frame["png_sha256"],
            f"{image_path}: readback digest does not match")
    with Image.open(image_path) as image:
        require(list(image.size) == SIZE and image.mode == "RGBA",
                f"{image_path}: expected an RGBA8 full viewport image")
        return np.array(image, dtype=np.int16)


def compare(reference, candidate, *, same_blend=False):
    expected = read_receipt(reference)
    actual = read_receipt(candidate)
    for name in PAIR_FIELDS:
        require(expected[name] == actual[name], f"Receipt field differs: {name}")
    if same_blend:
        require(expected["particle_blend"] == actual["particle_blend"], "Particle blend mode differs")
    results = []
    for before, after in zip(expected["readbacks"], actual["readbacks"], strict=True):
        for field in STATE_FIELDS:
            require(before[field] == after[field], f"Readback {before['sample']} differs in {field}")
        difference = np.abs(pixels(reference, before) - pixels(candidate, after))
        rgb = difference[:, :, :3]
        max_channel = rgb.max(axis=2)
        alpha = difference[:, :, 3]
        results.append({
            **{key: before[key] for key in STATE_FIELDS},
            "rgb_mean_absolute_error": float(rgb.mean()),
            "rgb_pixel_max_error_p95": float(np.percentile(max_channel, 95)),
            "rgb_pixel_max_error": int(max_channel.max()),
            "rgb_pixels_changed": int(np.count_nonzero(max_channel)),
            "alpha_mean_absolute_error": float(alpha.mean()),
            "alpha_maximum_error": int(alpha.max()),
            "rgba_identical": not bool(np.any(difference)),
        })
    return {
        **{key: expected[key] for key in PAIR_FIELDS},
        "reference_rendering_method": expected["rendering_method"],
        "candidate_rendering_method": actual["rendering_method"],
        "reference_particle_blend": expected["particle_blend"],
        "candidate_particle_blend": actual["particle_blend"],
        "readbacks": results,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reference", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--same-blend", action="store_true")
    args = parser.parse_args()
    try:
        report = compare(args.reference, args.candidate, same_blend=args.same_blend)
    except (KeyError, OSError, TypeError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    identical = sum(row["rgba_identical"] for row in report["readbacks"])
    print(f"Verified {len(report['readbacks'])} paired readbacks; {identical} byte-identical RGBA images")


if __name__ == "__main__":
    main()
