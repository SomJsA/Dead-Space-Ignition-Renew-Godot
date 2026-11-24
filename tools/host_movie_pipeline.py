"""Audit and transcode Dead Space Ignition Bink movies for the Android host player.

This tool is deliberately offline and source-read-only:

* the game tree is only read;
* derived media is written below an ignored output directory;
* completed outputs are atomically promoted and resumable;
* every promoted output is checked against source resolution, timing and audio;
* no generated media is copied back into game/.
"""
from __future__ import annotations

import argparse
import contextlib
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from fractions import Fraction
from pathlib import Path
from typing import Any, Iterable


SCHEMA_VERSION = 1
MEDIA_EXTENSIONS = {
    ".bik",
    ".bk2",
    ".mp4",
    ".m4v",
    ".mov",
    ".avi",
    ".wmv",
    ".m2v",
    ".mpg",
    ".mpeg",
    ".sfd",
    ".usm",
    ".vp6",
    ".ogv",
    ".webm",
}
CANONICAL_UNPACKED = re.compile(r"^unpacked/Resource/Movies/[^/]+$", re.I)
CANONICAL_VERIFIED = re.compile(
    r"^x360rs_verified/[0-9A-Fa-f]{8}/Resource/Movies/[^/]+$", re.I
)
DEFAULT_PRESET = "slow"
DEFAULT_CRF = 17
DEFAULT_AUDIO_BITRATE = "192k"


def utc_now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(4 * 1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def write_json_atomic(path: Path, value: Any) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.write_text(
        json.dumps(value, indent=2, sort_keys=False) + "\n",
        encoding="utf-8",
    )
    os.replace(temporary, path)


def read_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))


def normalized_relative(path: Path, root: Path) -> str:
    return path.relative_to(root).as_posix()


def source_priority(relative: str) -> int:
    if CANONICAL_UNPACKED.match(relative):
        return 0
    if CANONICAL_VERIFIED.match(relative):
        return 1
    if relative.lower().startswith("ab_tests/"):
        return 2
    return 3


def source_tier(priority: int) -> str:
    return {
        0: "unpacked",
        1: "x360rs_verified",
        2: "ab_test_copy",
        3: "other",
    }[priority]


def movie_base_name(name: str) -> str:
    return Path(name.replace("\\", "/")).stem.lower()


def movie_family(name: str) -> str:
    base = movie_base_name(name)
    if base == "blood":
        return "title_background"
    if base == "eahd":
        return "publisher_splash"
    if base.startswith("comic"):
        return "comic"
    if base.startswith("hcmanual"):
        return "hardware_crack_manual"
    if base.startswith("somanual"):
        return "system_override_manual"
    if base.startswith("trmanual"):
        return "packet_attack_manual"
    return "other"


def movie_policy(name: str, probe: dict[str, Any]) -> dict[str, Any]:
    family = movie_family(name)
    is_background = family == "title_background"
    video = probe.get("video") or {}
    direct = bool(video) and video.get("codec_name") not in (None, "")
    presentation = "background_underlay" if is_background else "fullscreen_overlay"
    reason = (
        "Direct Bink decode is available. The title background still needs a "
        "host underlay/guest-alpha compositor; capturing interactive UI into "
        "video would be incorrect."
        if is_background
        else "Direct Bink decode contains the complete one-shot picture and audio."
    )
    return {
        "family": family,
        "presentation": presentation,
        "direct_transcode": direct,
        "pc_capture_required": not direct,
        "guest_bink_fallback_allowed": False,
        "reason": reason,
    }


def parse_rate(value: str | None) -> float | None:
    if not value or value in ("0/0", "N/A"):
        return None
    try:
        return float(Fraction(value))
    except (ValueError, ZeroDivisionError):
        return None


def ffprobe_json(path: Path, ffprobe: str) -> dict[str, Any]:
    command = [
        ffprobe,
        "-v",
        "error",
        "-show_streams",
        "-show_format",
        "-of",
        "json",
        str(path),
    ]
    result = subprocess.run(
        command,
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
    )
    return json.loads(result.stdout)


def probe_media(path: Path, ffprobe: str) -> dict[str, Any]:
    raw = ffprobe_json(path, ffprobe)
    streams = raw.get("streams", [])
    video = next(
        (stream for stream in streams if stream.get("codec_type") == "video"),
        None,
    )
    audio = next(
        (stream for stream in streams if stream.get("codec_type") == "audio"),
        None,
    )
    format_data = raw.get("format", {})
    duration_value = format_data.get("duration")
    if duration_value is None and video:
        duration_value = video.get("duration")

    def compact(stream: dict[str, Any] | None) -> dict[str, Any] | None:
        if stream is None:
            return None
        return {
            "index": stream.get("index"),
            "codec_name": stream.get("codec_name"),
            "codec_long_name": stream.get("codec_long_name"),
            "codec_type": stream.get("codec_type"),
            "width": stream.get("width"),
            "height": stream.get("height"),
            "r_frame_rate": stream.get("r_frame_rate"),
            "avg_frame_rate": stream.get("avg_frame_rate"),
            "sample_rate": stream.get("sample_rate"),
            "channels": stream.get("channels"),
            "channel_layout": stream.get("channel_layout"),
            "bit_rate": stream.get("bit_rate"),
            "duration": stream.get("duration"),
            "nb_frames": stream.get("nb_frames"),
        }

    return {
        "format_name": format_data.get("format_name"),
        "duration_seconds": (
            float(duration_value) if duration_value is not None else None
        ),
        "size_bytes": int(format_data["size"]) if format_data.get("size") else None,
        "video": compact(video),
        "audio": compact(audio),
    }


def collect_sources(game_root: Path, hash_all: bool) -> dict[str, Any]:
    if not game_root.is_dir():
        raise ValueError(f"game root is not a directory: {game_root}")

    records: list[dict[str, Any]] = []
    for directory, _, names in os.walk(game_root):
        directory_path = Path(directory)
        for name in names:
            path = directory_path / name
            if path.suffix.lower() not in MEDIA_EXTENSIONS:
                continue
            relative = normalized_relative(path, game_root)
            priority = source_priority(relative)
            stat = path.stat()
            record = {
                "relative": relative,
                "name": path.name,
                "extension": path.suffix.lower(),
                "bytes": stat.st_size,
                "mtime_ns": stat.st_mtime_ns,
                "source_tier": source_tier(priority),
                "source_priority": priority,
                "sha256": None,
            }
            if hash_all or priority <= 1:
                record["sha256"] = sha256_file(path)
            records.append(record)

    records.sort(key=lambda item: item["relative"].lower())
    groups: dict[str, list[dict[str, Any]]] = {}
    for record in records:
        groups.setdefault(record["name"].lower(), []).append(record)

    canonical: list[dict[str, Any]] = []
    duplicate_groups: list[dict[str, Any]] = []
    for key in sorted(groups):
        copies = sorted(
            groups[key],
            key=lambda item: (
                item["source_priority"],
                item["relative"].lower(),
            ),
        )
        chosen = copies[0]
        if chosen["sha256"] is None:
            chosen["sha256"] = sha256_file(game_root / Path(chosen["relative"]))
        canonical.append(chosen)

        hashes = {
            item["sha256"] for item in copies if item["sha256"] is not None
        }
        duplicate_groups.append(
            {
                "name": copies[0]["name"],
                "copy_count": len(copies),
                "tiers": sorted({item["source_tier"] for item in copies}),
                "content_hashes": sorted(hashes),
                "content_conflict": len(hashes) > 1,
                "copies": [
                    {
                        "relative": item["relative"],
                        "bytes": item["bytes"],
                        "source_tier": item["source_tier"],
                        "sha256": item["sha256"],
                        "same_as_canonical": (
                            item["sha256"] == chosen["sha256"]
                            if item["sha256"] is not None
                            else None
                        ),
                    }
                    for item in copies
                ],
            }
        )

    root_counts: dict[str, dict[str, int]] = {}
    for record in records:
        bucket = record["relative"].split("/", 1)[0]
        entry = root_counts.setdefault(bucket, {"files": 0, "bytes": 0})
        entry["files"] += 1
        entry["bytes"] += record["bytes"]

    return {
        "all_files": records,
        "canonical": canonical,
        "duplicate_groups": duplicate_groups,
        "summary": {
            "media_file_count": len(records),
            "media_total_bytes": sum(item["bytes"] for item in records),
            "canonical_count": len(canonical),
            "root_counts": root_counts,
            "extensions": sorted({item["extension"] for item in records}),
        },
    }


def build_manifest(
    game_root: Path,
    ffprobe: str,
    hash_all: bool,
) -> dict[str, Any]:
    collected = collect_sources(game_root, hash_all)
    movies: list[dict[str, Any]] = []
    for source in collected["canonical"]:
        absolute = game_root / Path(source["relative"])
        probe = probe_media(absolute, ffprobe)
        movies.append(
            {
                "name": source["name"],
                "source_relative": source["relative"],
                "source_bytes": source["bytes"],
                "source_sha256": source["sha256"],
                "source_tier": source["source_tier"],
                "probe": probe,
                "policy": movie_policy(source["name"], probe),
                "output_name": Path(source["name"]).stem + ".mp4",
            }
        )

    capture_required = [
        movie["name"]
        for movie in movies
        if movie["policy"]["pc_capture_required"]
    ]
    return {
        "schema_version": SCHEMA_VERSION,
        "generated_at": utc_now(),
        "game_root": str(game_root),
        "source_written": False,
        "derived_media_committed": False,
        "runtime_contract": {
            "host_movie_required": True,
            "guest_bink_fallback_allowed": False,
            "android_target_directory": (
                "/sdcard/Android/data/com.hleig.xbox360/files/host_movies"
            ),
        },
        "audit": {
            **collected["summary"],
            "duplicate_groups": collected["duplicate_groups"],
        },
        "movies": movies,
        "pc_capture_required": capture_required,
        "conversion_spec": None,
    }


def conversion_spec(
    preset: str = DEFAULT_PRESET,
    crf: int = DEFAULT_CRF,
    audio_bitrate: str = DEFAULT_AUDIO_BITRATE,
) -> dict[str, Any]:
    return {
        "container": "mp4",
        "video_encoder": "libx264",
        "video_codec": "h264",
        "preset": preset,
        "crf": crf,
        "pixel_format": "yuv420p",
        "frame_rate": "preserve_source",
        "resolution": "preserve_source",
        "audio_encoder": "aac",
        "audio_bitrate": audio_bitrate,
        "audio_sample_rate": "preserve_source",
        "audio_channels": "preserve_source",
        "faststart": True,
        "metadata": "preserve",
    }


def spec_fingerprint(spec: dict[str, Any]) -> str:
    encoded = json.dumps(spec, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(encoded).hexdigest()


def ffmpeg_command(
    ffmpeg: str,
    source: Path,
    temporary_output: Path,
    spec: dict[str, Any],
    source_sha256: str,
) -> list[str]:
    return [
        ffmpeg,
        "-hide_banner",
        "-v",
        "error",
        "-nostdin",
        "-y",
        "-i",
        str(source),
        "-map",
        "0:v:0",
        "-map",
        "0:a:0?",
        "-map_metadata",
        "0",
        "-c:v",
        spec["video_encoder"],
        "-preset",
        spec["preset"],
        "-crf",
        str(spec["crf"]),
        "-pix_fmt",
        spec["pixel_format"],
        "-fps_mode",
        "passthrough",
        "-c:a",
        spec["audio_encoder"],
        "-b:a",
        spec["audio_bitrate"],
        "-max_muxing_queue_size",
        "4096",
        "-movflags",
        "+faststart",
        "-metadata",
        f"HLEIG_SOURCE_SHA256={source_sha256}",
        str(temporary_output),
    ]


def top_level_mp4_boxes(path: Path) -> list[tuple[str, int, int]]:
    boxes: list[tuple[str, int, int]] = []
    size_bytes = path.stat().st_size
    with path.open("rb") as stream:
        offset = 0
        while offset + 8 <= size_bytes:
            stream.seek(offset)
            header = stream.read(16)
            if len(header) < 8:
                break
            size32, kind = struct.unpack(">I4s", header[:8])
            header_size = 8
            if size32 == 1:
                if len(header) < 16:
                    break
                size = struct.unpack(">Q", header[8:16])[0]
                header_size = 16
            elif size32 == 0:
                size = size_bytes - offset
            else:
                size = size32
            if size < header_size:
                break
            boxes.append((kind.decode("latin-1"), offset, size))
            offset += size
    return boxes


def is_faststart(path: Path) -> bool:
    kinds = [kind for kind, _, _ in top_level_mp4_boxes(path)]
    return "moov" in kinds and "mdat" in kinds and (
        kinds.index("moov") < kinds.index("mdat")
    )


def duration_matches(expected: float | None, actual: float | None) -> bool:
    if expected is None or actual is None:
        return True
    tolerance = max(0.5, abs(expected) * 0.003)
    return abs(expected - actual) <= tolerance


def rate_matches(expected: str | None, actual: str | None) -> bool:
    expected_value = parse_rate(expected)
    actual_value = parse_rate(actual)
    if expected_value is None or actual_value is None:
        return True
    return abs(expected_value - actual_value) <= max(0.02, expected_value * 0.001)


def validate_output(
    source_probe: dict[str, Any],
    output_probe: dict[str, Any],
    output_path: Path,
    require_faststart: bool = True,
) -> list[str]:
    errors: list[str] = []
    source_video = source_probe.get("video") or {}
    output_video = output_probe.get("video") or {}
    source_audio = source_probe.get("audio")
    output_audio = output_probe.get("audio")

    if output_video.get("codec_name") != "h264":
        errors.append(
            f"video codec is {output_video.get('codec_name')!r}, expected 'h264'"
        )
    if output_video.get("width") != source_video.get("width"):
        errors.append(
            f"width {output_video.get('width')} != source {source_video.get('width')}"
        )
    if output_video.get("height") != source_video.get("height"):
        errors.append(
            f"height {output_video.get('height')} != source "
            f"{source_video.get('height')}"
        )
    if not rate_matches(
        source_video.get("avg_frame_rate") or source_video.get("r_frame_rate"),
        output_video.get("avg_frame_rate") or output_video.get("r_frame_rate"),
    ):
        errors.append(
            f"frame rate {output_video.get('avg_frame_rate')} != source "
            f"{source_video.get('avg_frame_rate')}"
        )
    if not duration_matches(
        source_probe.get("duration_seconds"),
        output_probe.get("duration_seconds"),
    ):
        errors.append(
            f"duration {output_probe.get('duration_seconds')} != source "
            f"{source_probe.get('duration_seconds')}"
        )
    if source_audio:
        if not output_audio:
            errors.append("source has audio but output has no audio stream")
        else:
            if output_audio.get("codec_name") != "aac":
                errors.append(
                    f"audio codec is {output_audio.get('codec_name')!r}, "
                    "expected 'aac'"
                )
            if output_audio.get("sample_rate") != source_audio.get("sample_rate"):
                errors.append(
                    f"audio sample rate {output_audio.get('sample_rate')} != source "
                    f"{source_audio.get('sample_rate')}"
                )
            if output_audio.get("channels") != source_audio.get("channels"):
                errors.append(
                    f"audio channels {output_audio.get('channels')} != source "
                    f"{source_audio.get('channels')}"
                )
    if require_faststart and not is_faststart(output_path):
        errors.append("MP4 is not faststart (moov must precede mdat)")
    return errors


def decode_check(ffmpeg: str, path: Path) -> None:
    command = [
        ffmpeg,
        "-hide_banner",
        "-v",
        "error",
        "-nostdin",
        "-i",
        str(path),
        "-map",
        "0:v:0",
        "-map",
        "0:a:0?",
        "-f",
        "null",
        "-",
    ]
    subprocess.run(command, check=True, capture_output=True, text=True)


def existing_output_valid(
    movie: dict[str, Any],
    output_root: Path,
    ffprobe: str,
    spec: dict[str, Any] | None,
    decode: bool,
    ffmpeg: str,
) -> tuple[bool, list[str]]:
    conversion = movie.get("conversion") or {}
    if not conversion and movie.get("output_sha256") and movie.get("output_bytes"):
        conversion = {
            "status": "complete",
            "source_sha256": movie.get("source_sha256"),
            "output_bytes": movie.get("output_bytes"),
            "output_sha256": movie.get("output_sha256"),
            "spec_fingerprint": None,
        }
    output_path = output_root / movie["output_name"]
    errors: list[str] = []
    if conversion.get("status") != "complete":
        return False, ["manifest status is not complete"]
    if (
        spec is not None
        and conversion.get("spec_fingerprint") != spec_fingerprint(spec)
    ):
        return False, ["conversion spec changed"]
    if conversion.get("source_sha256") != movie["source_sha256"]:
        return False, ["source hash changed"]
    if not output_path.is_file():
        return False, ["output file is missing"]
    actual_size = output_path.stat().st_size
    if actual_size != conversion.get("output_bytes"):
        errors.append(
            f"output size {actual_size} != manifest {conversion.get('output_bytes')}"
        )
    actual_sha = sha256_file(output_path)
    if actual_sha != conversion.get("output_sha256"):
        errors.append("output SHA-256 differs from manifest")
    try:
        output_probe = probe_media(output_path, ffprobe)
        source_probe = movie.get("probe") or movie.get("source_probe")
        if not source_probe:
            raise ValueError("manifest has no source probe")
        errors.extend(
            validate_output(
                source_probe,
                output_probe,
                output_path,
                require_faststart=bool((spec or {}).get("faststart")),
            )
        )
        if decode:
            decode_check(ffmpeg, output_path)
    except (subprocess.CalledProcessError, ValueError, json.JSONDecodeError) as exc:
        errors.append(f"verification failed: {exc}")
    return not errors, errors


def transcode_movie(
    movie: dict[str, Any],
    game_root: Path,
    output_root: Path,
    ffmpeg: str,
    ffprobe: str,
    spec: dict[str, Any],
    decode: bool,
) -> dict[str, Any]:
    source_path = game_root / Path(movie["source_relative"])
    output_path = output_root / movie["output_name"]
    output_root.mkdir(parents=True, exist_ok=True)
    temporary = output_path.with_name(output_path.stem + ".partial.mp4")
    if temporary.exists():
        temporary.unlink()
    command = ffmpeg_command(
        ffmpeg,
        source_path,
        temporary,
        spec,
        movie["source_sha256"],
    )
    started = utc_now()
    result = subprocess.run(
        command,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    if result.returncode != 0:
        if temporary.exists():
            temporary.unlink()
        raise RuntimeError(
            "ffmpeg failed with exit code "
            f"{result.returncode}: {result.stderr.strip()[-4000:]}"
        )
    if not temporary.is_file() or temporary.stat().st_size == 0:
        raise RuntimeError("ffmpeg produced no output")

    output_probe = probe_media(temporary, ffprobe)
    errors = validate_output(
        movie["probe"],
        output_probe,
        temporary,
        require_faststart=bool(spec.get("faststart")),
    )
    if errors:
        temporary.unlink()
        raise RuntimeError("output validation failed: " + "; ".join(errors))
    if decode:
        try:
            decode_check(ffmpeg, temporary)
        except subprocess.CalledProcessError:
            temporary.unlink()
            raise

    os.replace(temporary, output_path)
    return {
        "status": "complete",
        "output_name": movie["output_name"],
        "output_bytes": output_path.stat().st_size,
        "output_sha256": sha256_file(output_path),
        "source_sha256": movie["source_sha256"],
        "spec_fingerprint": spec_fingerprint(spec),
        "probe": output_probe,
        "started_at": started,
        "completed_at": utc_now(),
        "command": command[:-1] + [str(output_path)],
    }


@contextlib.contextmanager
def output_lock(output_root: Path) -> Iterable[None]:
    output_root.mkdir(parents=True, exist_ok=True)
    lock_path = output_root / ".pipeline.lock"
    stream = lock_path.open("a+b")
    if stream.tell() == 0:
        stream.write(b"\0")
        stream.flush()
    stream.seek(0)
    locked = False
    try:
        if os.name == "nt":
            import msvcrt

            try:
                msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
                locked = True
            except OSError as exc:
                raise RuntimeError(
                    f"another host movie pipeline owns {lock_path}"
                ) from exc
        else:
            import fcntl

            try:
                fcntl.flock(stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                locked = True
            except OSError as exc:
                raise RuntimeError(
                    f"another host movie pipeline owns {lock_path}"
                ) from exc
        yield
    finally:
        if locked:
            if os.name == "nt":
                import msvcrt

                stream.seek(0)
                msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
            else:
                import fcntl

                fcntl.flock(stream.fileno(), fcntl.LOCK_UN)
        stream.close()


def selected_movies(
    manifest: dict[str, Any],
    names: list[str],
    include_all: bool,
    limit: int | None,
) -> list[dict[str, Any]]:
    movies = manifest["movies"]
    if include_all:
        selected = list(movies)
    elif names:
        requested = {
            Path(name.replace("\\", "/")).stem.lower() for name in names
        }
        selected = [
            movie
            for movie in movies
            if Path(movie["name"]).stem.lower() in requested
        ]
        found = {Path(movie["name"]).stem.lower() for movie in selected}
        missing = sorted(requested - found)
        if missing:
            raise ValueError("requested movies not found: " + ", ".join(missing))
    else:
        raise ValueError("select movies with --all or at least one --name")
    selected.sort(key=lambda movie: movie["name"].lower())
    if limit is not None:
        selected = selected[:limit]
    return selected


def command_version(executable: str) -> str:
    result = subprocess.run(
        [executable, "-hide_banner", "-version"] if executable.endswith(
            ("ffmpeg", "ffprobe", "ffmpeg.exe", "ffprobe.exe")
        ) else [executable, "-version"],
        capture_output=True,
        text=True,
        check=True,
    )
    return result.stdout.splitlines()[0] if result.stdout else ""


def ensure_tool(executable: str, expected: str) -> str:
    resolved = shutil.which(executable)
    if not resolved:
        raise ValueError(f"{expected} executable not found: {executable}")
    return resolved


def audit_command(args: argparse.Namespace) -> int:
    ffprobe = ensure_tool(args.ffprobe, "ffprobe")
    game_root = args.game_root.resolve()
    output_root = args.output.resolve()
    manifest_path = (args.manifest or output_root / "manifest.json").resolve()
    manifest = build_manifest(game_root, ffprobe, args.hash_all)
    if manifest_path.exists():
        previous = read_json(manifest_path)
        if previous.get("schema_version") == SCHEMA_VERSION:
            previous_by_name = {
                movie["name"].lower(): movie for movie in previous.get("movies", [])
            }
            for movie in manifest["movies"]:
                old = previous_by_name.get(movie["name"].lower())
                if old and old.get("conversion"):
                    movie["conversion"] = old["conversion"]
            manifest["conversion_spec"] = previous.get("conversion_spec")
    with output_lock(output_root):
        write_json_atomic(manifest_path, manifest)
    print(
        json.dumps(
            {
                "manifest": str(manifest_path),
                "media_file_count": manifest["audit"]["media_file_count"],
                "media_total_bytes": manifest["audit"]["media_total_bytes"],
                "canonical_count": manifest["audit"]["canonical_count"],
                "pc_capture_required": manifest["pc_capture_required"],
            },
            indent=2,
        )
    )
    return 0


def convert_command(args: argparse.Namespace) -> int:
    ffmpeg = ensure_tool(args.ffmpeg, "ffmpeg")
    ffprobe = ensure_tool(args.ffprobe, "ffprobe")
    game_root = args.game_root.resolve()
    output_root = args.output.resolve()
    manifest_path = (args.manifest or output_root / "manifest.json").resolve()
    spec = conversion_spec(args.preset, args.crf, args.audio_bitrate)

    with output_lock(output_root):
        if manifest_path.is_file():
            manifest = read_json(manifest_path)
            if manifest.get("schema_version") != SCHEMA_VERSION:
                raise ValueError(
                    f"unsupported manifest schema {manifest.get('schema_version')}"
                )
            if Path(manifest.get("game_root", "")).resolve() != game_root:
                manifest = build_manifest(game_root, ffprobe, args.hash_all)
        else:
            manifest = build_manifest(game_root, ffprobe, args.hash_all)
        manifest["conversion_spec"] = spec
        selected = selected_movies(
            manifest, args.name, args.all, args.limit
        )
        summary: list[dict[str, Any]] = []
        failures = 0
        for movie in selected:
            if not args.force:
                valid, reasons = existing_output_valid(
                    movie,
                    output_root,
                    ffprobe,
                    spec,
                    args.decode_check,
                    ffmpeg,
                )
                if valid:
                    summary.append(
                        {
                            "name": movie["name"],
                            "status": "skipped_valid",
                            "output": movie["output_name"],
                        }
                    )
                    print(f"[skip] {movie['name']}: existing output is valid")
                    continue
            else:
                reasons = ["forced"]

            if args.dry_run:
                summary.append(
                    {
                        "name": movie["name"],
                        "status": "dry_run",
                        "reasons": reasons,
                    }
                )
                print(f"[dry-run] {movie['name']}")
                continue

            print(f"[convert] {movie['name']}", flush=True)
            started = dt.datetime.now(dt.timezone.utc)
            try:
                conversion = transcode_movie(
                    movie,
                    game_root,
                    output_root,
                    ffmpeg,
                    ffprobe,
                    spec,
                    args.decode_check,
                )
            except Exception as exc:
                failures += 1
                movie["conversion"] = {
                    "status": "failed",
                    "source_sha256": movie["source_sha256"],
                    "spec_fingerprint": spec_fingerprint(spec),
                    "failed_at": utc_now(),
                    "error": str(exc),
                }
                write_json_atomic(manifest_path, manifest)
                summary.append(
                    {
                        "name": movie["name"],
                        "status": "failed",
                        "error": str(exc),
                    }
                )
                print(f"[failed] {movie['name']}: {exc}", file=sys.stderr)
                if args.stop_on_error:
                    break
                continue
            movie["conversion"] = conversion
            write_json_atomic(manifest_path, manifest)
            elapsed = (dt.datetime.now(dt.timezone.utc) - started).total_seconds()
            summary.append(
                {
                    "name": movie["name"],
                    "status": "complete",
                    "output": movie["output_name"],
                    "output_bytes": conversion["output_bytes"],
                    "output_sha256": conversion["output_sha256"],
                    "elapsed_seconds": round(elapsed, 3),
                }
            )
            print(
                f"[complete] {movie['name']} -> {movie['output_name']} "
                f"({conversion['output_bytes']} bytes, {elapsed:.1f}s)"
            )
        manifest["converted_at"] = utc_now()
        write_json_atomic(manifest_path, manifest)
    print(json.dumps({"manifest": str(manifest_path), "results": summary}, indent=2))
    return 1 if failures else 0


def verify_command(args: argparse.Namespace) -> int:
    ffmpeg = ensure_tool(args.ffmpeg, "ffmpeg")
    ffprobe = ensure_tool(args.ffprobe, "ffprobe")
    output_root = args.output.resolve()
    manifest_path = (args.manifest or output_root / "manifest.json").resolve()
    manifest = read_json(manifest_path)
    spec = manifest.get("conversion_spec")
    selected = selected_movies(
        manifest, args.name, args.all, args.limit
    )
    results: list[dict[str, Any]] = []
    failures = 0
    for movie in selected:
        if not movie.get("probe") and not movie.get("source_probe"):
            source_relative = movie.get("source_relative")
            if not source_relative:
                failures += 1
                results.append(
                    {
                        "name": movie.get("name"),
                        "valid": False,
                        "errors": ["manifest has no source path or source probe"],
                        "output": str(output_root / movie["output_name"]),
                    }
                )
                continue
            movie["source_probe"] = probe_media(
                args.game_root.resolve() / Path(source_relative),
                ffprobe,
            )
        valid, errors = existing_output_valid(
            movie,
            output_root,
            ffprobe,
            spec,
            args.decode_check,
            ffmpeg,
        )
        if not valid:
            failures += 1
        results.append(
            {
                "name": movie["name"],
                "valid": valid,
                "errors": errors,
                "output": str(output_root / movie["output_name"]),
            }
        )
    print(
        json.dumps(
            {
                "manifest": str(manifest_path),
                "checked": len(results),
                "failures": failures,
                "results": results,
            },
            indent=2,
        )
    )
    return 1 if failures else 0


def adb_commands_command(args: argparse.Namespace) -> int:
    manifest = read_json(args.manifest.resolve())
    output_root = args.output.resolve()
    completed = [
        movie
        for movie in manifest["movies"]
        if (movie.get("conversion") or {}).get("status") == "complete"
        and (output_root / movie["output_name"]).is_file()
    ]
    completed.sort(key=lambda movie: movie["output_name"].lower())
    device = f" -s {args.serial}" if args.serial else ""
    lines = [
        f"adb{device} shell mkdir -p {args.destination}",
    ]
    for movie in completed:
        local = output_root / movie["output_name"]
        lines.append(
            f"adb{device} push \"{local.as_posix()}\" "
            f"\"{args.destination}/{movie['output_name']}\""
        )
    text = "\n".join(lines) + "\n"
    if args.output_script:
        args.output_script.parent.mkdir(parents=True, exist_ok=True)
        args.output_script.write_text(text, encoding="utf-8")
    print(text, end="")
    return 0 if completed else 1


def add_common_arguments(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--game-root", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--manifest", type=Path)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--ffprobe", default="ffprobe")


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Audit and transcode Bink movies without writing game data."
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    audit = subparsers.add_parser("audit", help="scan game media and write a manifest")
    add_common_arguments(audit)
    audit.add_argument(
        "--hash-all",
        action="store_true",
        help="hash every duplicate copy instead of only canonical tiers",
    )
    audit.set_defaults(handler=audit_command)

    convert = subparsers.add_parser("convert", help="transcode selected movies")
    add_common_arguments(convert)
    convert.add_argument("--name", action="append", default=[])
    convert.add_argument("--all", action="store_true")
    convert.add_argument("--limit", type=int)
    convert.add_argument("--hash-all", action="store_true")
    convert.add_argument("--preset", default=DEFAULT_PRESET)
    convert.add_argument("--crf", type=int, default=DEFAULT_CRF)
    convert.add_argument("--audio-bitrate", default=DEFAULT_AUDIO_BITRATE)
    convert.add_argument("--decode-check", action="store_true")
    convert.add_argument("--force", action="store_true")
    convert.add_argument("--dry-run", action="store_true")
    convert.add_argument("--stop-on-error", action="store_true")
    convert.set_defaults(handler=convert_command)

    verify = subparsers.add_parser("verify", help="validate existing outputs")
    add_common_arguments(verify)
    verify.add_argument("--name", action="append", default=[])
    verify.add_argument("--all", action="store_true")
    verify.add_argument("--limit", type=int)
    verify.add_argument("--decode-check", action="store_true")
    verify.set_defaults(handler=verify_command)

    adb_commands = subparsers.add_parser(
        "adb-commands", help="print ADB push commands for completed outputs"
    )
    adb_commands.add_argument("--manifest", type=Path, required=True)
    adb_commands.add_argument("--output", type=Path, required=True)
    adb_commands.add_argument("--serial")
    adb_commands.add_argument(
        "--destination",
        default="/sdcard/Android/data/com.hleig.xbox360/files/host_movies",
    )
    adb_commands.add_argument("--output-script", type=Path)
    adb_commands.set_defaults(handler=adb_commands_command)
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        return int(args.handler(args))
    except (ValueError, RuntimeError, subprocess.CalledProcessError, OSError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
