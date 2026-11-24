"""Inventory Bink movie streams without modifying or re-encoding source files."""
from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
from fractions import Fraction
from pathlib import Path


def probe(path: Path) -> dict:
    result = subprocess.run(
        [
            "ffprobe",
            "-v",
            "error",
            "-show_entries",
            "stream=index,codec_name,width,height,r_frame_rate,duration",
            "-show_entries",
            "format=duration",
            "-of",
            "json",
            str(path),
        ],
        check=True,
        capture_output=True,
        text=True,
    )
    data = json.loads(result.stdout)
    video = next(
        (stream for stream in data.get("streams", []) if stream.get("width")),
        None,
    )
    audio = next(
        (
            stream
            for stream in data.get("streams", [])
            if stream.get("codec_name", "").startswith("binkaudio")
        ),
        None,
    )
    duration = data.get("format", {}).get("duration")
    if duration is None and video is not None:
        duration = video.get("duration")
    frame_rate = video.get("r_frame_rate") if video else None
    frame_rate_decimal = None
    if frame_rate:
        frame_rate_decimal = float(Fraction(frame_rate))
    payload = path.read_bytes()
    return {
        "file": path.name,
        "bytes": len(payload),
        "sha256": hashlib.sha256(payload).hexdigest(),
        "duration_seconds": float(duration) if duration is not None else None,
        "width": video.get("width") if video else None,
        "height": video.get("height") if video else None,
        "frame_rate": frame_rate,
        "frame_rate_decimal": frame_rate_decimal,
        "video_codec": video.get("codec_name") if video else None,
        "audio_codec": audio.get("codec_name") if audio else None,
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--movies-dir", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    movies = [probe(path) for path in sorted(args.movies_dir.glob("*.bik"))]
    resolutions = sorted(
        {(movie["width"], movie["height"]) for movie in movies if movie["width"]}
    )
    frame_rates = sorted(
        {movie["frame_rate"] for movie in movies if movie["frame_rate"]}
    )
    result = {
        "movies_dir": str(args.movies_dir),
        "movie_count": len(movies),
        "total_bytes": sum(movie["bytes"] for movie in movies),
        "resolutions": resolutions,
        "frame_rates": frame_rates,
        "movies": movies,
        "source_written": False,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({
        "movie_count": result["movie_count"],
        "total_bytes": result["total_bytes"],
        "resolutions": result["resolutions"],
        "frame_rates": result["frame_rates"],
        "output": str(args.output),
    }, indent=2))


if __name__ == "__main__":
    main()
