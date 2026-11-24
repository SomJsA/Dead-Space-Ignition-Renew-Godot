from __future__ import annotations

import importlib.util
import json
import shutil
import struct
import subprocess
import tempfile
import unittest
from pathlib import Path


MODULE_PATH = Path(__file__).with_name("host_movie_pipeline.py")
SPEC = importlib.util.spec_from_file_location("host_movie_pipeline", MODULE_PATH)
assert SPEC and SPEC.loader
pipeline = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(pipeline)


def sample_probe(
    width: int = 1280,
    height: int = 720,
    fps: str = "24/1",
    duration: float = 10.0,
    audio_rate: str = "48000",
) -> dict:
    return {
        "format_name": "bink",
        "duration_seconds": duration,
        "video": {
            "codec_name": "binkvideo",
            "width": width,
            "height": height,
            "r_frame_rate": fps,
            "avg_frame_rate": fps,
        },
        "audio": {
            "codec_name": "binkaudio_dct",
            "sample_rate": audio_rate,
            "channels": 2,
        },
    }


def output_probe(
    source: dict,
    fps: str | None = None,
    audio_rate: str | None = None,
) -> dict:
    source_video = source["video"]
    source_audio = source["audio"]
    return {
        "format_name": "mov,mp4,m4a,3gp,3g2,mj2",
        "duration_seconds": source["duration_seconds"],
        "video": {
            "codec_name": "h264",
            "width": source_video["width"],
            "height": source_video["height"],
            "r_frame_rate": fps or source_video["r_frame_rate"],
            "avg_frame_rate": fps or source_video["avg_frame_rate"],
        },
        "audio": {
            "codec_name": "aac",
            "sample_rate": audio_rate or source_audio["sample_rate"],
            "channels": source_audio["channels"],
        },
    }


class HostMoviePipelineTests(unittest.TestCase):
    def test_policy_keeps_background_underlay_and_direct_decode(self) -> None:
        policy = pipeline.movie_policy("Resource\\Movies\\Blood.BIK", sample_probe())
        self.assertEqual("title_background", policy["family"])
        self.assertEqual("background_underlay", policy["presentation"])
        self.assertTrue(policy["direct_transcode"])
        self.assertFalse(policy["pc_capture_required"])
        self.assertFalse(policy["guest_bink_fallback_allowed"])

    def test_policy_marks_manual_and_comic_as_fullscreen(self) -> None:
        for name in ("Comic1_1.bik", "TRMANUAL1.bik", "EaHd.bik"):
            policy = pipeline.movie_policy(name, sample_probe())
            self.assertEqual("fullscreen_overlay", policy["presentation"])
            self.assertFalse(policy["guest_bink_fallback_allowed"])

    def test_source_selection_prefers_unpacked(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            paths = [
                root / "ab_tests" / "run" / "Resource" / "Movies" / "Movie.bik",
                root
                / "x360rs_verified"
                / "58410A7B"
                / "Resource"
                / "Movies"
                / "Movie.bik",
                root / "unpacked" / "Resource" / "Movies" / "Movie.bik",
            ]
            for index, path in enumerate(paths):
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(bytes([index]) * 32)
            collected = pipeline.collect_sources(root, hash_all=True)
            self.assertEqual(1, collected["summary"]["canonical_count"])
            self.assertEqual(
                "unpacked/Resource/Movies/Movie.bik",
                collected["canonical"][0]["relative"],
            )
            self.assertEqual(3, len(collected["duplicate_groups"][0]["copies"]))

    def test_ffmpeg_command_preserves_source_geometry_and_timing(self) -> None:
        spec = pipeline.conversion_spec()
        command = pipeline.ffmpeg_command(
            "ffmpeg",
            Path("source.bik"),
            Path("temporary.partial.mp4"),
            spec,
            "a" * 64,
        )
        self.assertIn("libx264", command)
        self.assertIn("aac", command)
        self.assertIn("passthrough", command)
        self.assertIn("+faststart", command)
        self.assertNotIn("-vf", command)
        self.assertNotIn("scale", command)
        self.assertNotIn("-r", command)
        self.assertEqual("17", command[command.index("-crf") + 1])
        self.assertEqual("slow", command[command.index("-preset") + 1])

    def test_validation_rejects_resize_frame_rate_and_audio_change(self) -> None:
        source = sample_probe()
        changed = output_probe(source, fps="25/1", audio_rate="44100")
        changed["video"]["width"] = 1920
        with tempfile.TemporaryDirectory() as temporary:
            fake = Path(temporary) / "movie.mp4"
            fake.write_bytes(b"")
            errors = pipeline.validate_output(
                source, changed, fake, require_faststart=False
            )
        self.assertTrue(any("width" in error for error in errors))
        self.assertTrue(any("frame rate" in error for error in errors))
        self.assertTrue(any("sample rate" in error for error in errors))

    def test_faststart_parser(self) -> None:
        def box(kind: str) -> bytes:
            return struct.pack(">I4s", 8, kind.encode("ascii"))

        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            faststart = root / "fast.mp4"
            faststart.write_bytes(box("ftyp") + box("moov") + box("mdat"))
            slowstart = root / "slow.mp4"
            slowstart.write_bytes(box("ftyp") + box("mdat") + box("moov"))
            self.assertTrue(pipeline.is_faststart(faststart))
            self.assertFalse(pipeline.is_faststart(slowstart))

    def test_movie_selection_is_case_insensitive(self) -> None:
        manifest = {
            "movies": [
                {"name": "EaHd.bik"},
                {"name": "Comic1_1.bik"},
            ]
        }
        selected = pipeline.selected_movies(
            manifest, ["eAHd.BIK", "comic1_1"], False, None
        )
        self.assertEqual(["Comic1_1.bik", "EaHd.bik"], [m["name"] for m in selected])

    @unittest.skipUnless(
        shutil.which("ffmpeg") and shutil.which("ffprobe"),
        "ffmpeg and ffprobe are required",
    )
    def test_real_transcode_resume_validation(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            game_root = root / "game"
            source = game_root / "unpacked" / "Resource" / "Movies" / "Tiny.bik"
            source.parent.mkdir(parents=True)
            subprocess.run(
                [
                    "ffmpeg",
                    "-hide_banner",
                    "-v",
                    "error",
                    "-f",
                    "lavfi",
                    "-i",
                    "testsrc2=size=160x90:rate=12:duration=0.6",
                    "-f",
                    "lavfi",
                    "-i",
                    "sine=frequency=440:sample_rate=44100:duration=0.6",
                    "-c:v",
                    "libx264",
                    "-pix_fmt",
                    "yuv420p",
                    "-c:a",
                    "aac",
                    "-shortest",
                    "-f",
                    "mp4",
                    str(source),
                ],
                check=True,
            )
            probe = pipeline.probe_media(source, "ffprobe")
            movie = {
                "name": "Tiny.bik",
                "source_relative": source.relative_to(game_root).as_posix(),
                "source_sha256": pipeline.sha256_file(source),
                "probe": probe,
                "policy": pipeline.movie_policy("Tiny.bik", probe),
                "output_name": "Tiny.mp4",
            }
            output_root = root / "host_movies"
            spec = pipeline.conversion_spec(
                preset="ultrafast", crf=28, audio_bitrate="96k"
            )
            conversion = pipeline.transcode_movie(
                movie,
                game_root,
                output_root,
                "ffmpeg",
                "ffprobe",
                spec,
                decode=True,
            )
            movie["conversion"] = conversion
            self.assertEqual("complete", conversion["status"])
            valid, errors = pipeline.existing_output_valid(
                movie,
                output_root,
                "ffprobe",
                spec,
                True,
                "ffmpeg",
            )
            self.assertTrue(valid, json.dumps(errors, indent=2))

            coverage_movie = {
                key: value
                for key, value in movie.items()
                if key not in ("conversion", "probe")
            }
            coverage_movie.update(
                {
                    "source_probe": probe,
                    "output_bytes": conversion["output_bytes"],
                    "output_sha256": conversion["output_sha256"],
                }
            )
            valid, errors = pipeline.existing_output_valid(
                coverage_movie,
                output_root,
                "ffprobe",
                None,
                True,
                "ffmpeg",
            )
            self.assertTrue(valid, json.dumps(errors, indent=2))


if __name__ == "__main__":
    unittest.main(verbosity=2)
