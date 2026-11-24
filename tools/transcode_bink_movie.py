"""Transcode one Bink movie for a future host-side Android video backend.

The source file is read-only. The output is a standalone H.264/HEVC/AV1 file
with the original timing and optional Bink audio converted to AAC.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
from pathlib import Path


CODECS = {
    "h264": ["-c:v", "libx264", "-preset", "medium", "-crf", "20"],
    "hevc": ["-c:v", "libx265", "-preset", "medium", "-crf", "23", "-tag:v", "hvc1"],
    "av1": ["-c:v", "libsvtav1", "-preset", "6", "-crf", "28"],
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def transcode(source: Path, output: Path, codec: str, upscale: bool) -> dict:
    output.parent.mkdir(parents=True, exist_ok=True)
    command = [
        "ffmpeg",
        "-y",
        "-v",
        "error",
        "-i",
        str(source),
        "-map",
        "0:v:0",
        "-map",
        "0:a:0?",
        *CODECS[codec],
        "-pix_fmt",
        "yuv420p",
    ]
    if upscale:
        command += ["-vf", "scale=1920:1080:flags=lanczos"]
    command += [
        "-c:a",
        "aac",
        "-b:a",
        "192k",
        "-movflags",
        "+faststart",
        str(output),
    ]
    subprocess.run(command, check=True)
    return {
        "source": str(source),
        "source_sha256": sha256(source),
        "output": str(output),
        "output_sha256": sha256(output),
        "output_bytes": output.stat().st_size,
        "codec": codec,
        "upscaled_from_720p": upscale,
        "source_written": False,
        "game_asset_promoted": False,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--codec", choices=tuple(CODECS), default="h264")
    parser.add_argument(
        "--upscale-1080p",
        action="store_true",
        help="Upscale 720p source; this does not restore missing source detail.",
    )
    args = parser.parse_args()
    print(json.dumps(
        transcode(args.source, args.output, args.codec, args.upscale_1080p),
        indent=2,
    ))


if __name__ == "__main__":
    main()
