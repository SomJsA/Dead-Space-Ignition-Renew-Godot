"""Build local Xbox 360 preview data, Windows launcher and embedded APK input."""

import argparse
from hashlib import sha256
import json
import shutil
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZIP_STORED, ZipFile

SOURCE_FONT_NAMES = ("mstiffhei-title.ttf", "SweiShearSansCJKsc-Regular-story.ttf")
CHECKPOINT_FILES = (
    "B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin",
    "B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header",
)
DATA_NAME = "hleig-data.zip"


def make_data(args):
    target = args.output / DATA_NAME
    temporary = target.with_suffix(".zip.tmp")
    with ZipFile(temporary, "w", compression=ZIP_DEFLATED, compresslevel=1,
                 allowZip64=False) as package:
        for path in sorted(args.game.rglob("*")):
            if path.is_file():
                relative = path.relative_to(args.game).as_posix()
                package.write(path, f"x360rs_verified/58410A7B/{relative}")
        for name in CHECKPOINT_FILES:
            package.write(args.checkpoint / name, f"checkpoint/{name}")
        for name in SOURCE_FONT_NAMES:
            package.write(args.fonts / name, f"fonts/{name}")
        package.write(args.draft, f"localization/{args.draft.name}")
        movies = {path.stem.lower(): path for path in args.movies.glob("*.mp4")}
        package.write(movies["eahd"], "host_movies/EaHd.mp4", compress_type=ZIP_STORED)
        for track in sorted(args.subtitles.glob("*.zh-CN.srt")):
            stem = track.name.removesuffix(".zh-CN.srt")
            movie = movies[stem.lower()]
            package.write(movie, f"host_movies/{stem}.mp4", compress_type=ZIP_STORED)
            for caption in (track, track.with_name(f"{stem}.en.srt")):
                package.write(caption, f"host_movies/{caption.name}")
    temporary.replace(target)
    print(f"{target} {target.stat().st_size:,} bytes")


def make_windows(args):
    repo = Path(__file__).resolve().parents[1]
    target = args.output / "Ignition-Xbox360-Windows-launcher.zip"
    required = ("ds_ignition.exe", "SDL3.dll", "rexapp.dll",
                "rexapu.dll", "rexapu-sdl3.dll", "rexbase.dll", "rexxbdm.dll",
                "rexfilesystem.dll", "rexgpu.dll", "rexgpu-xenos-d3d12.dll",
                "rexgpu-xenos-null.dll", "rexgpu-xenos-vulkan.dll", "rexhid.dll",
                "rexhid-sdl3.dll", "rexhid-xinput.dll", "rexkernel.dll",
                "rexppc.dll", "rexui.dll", "rexui-sdl3.dll", "rexxam.dll")
    if (args.windows / "TracyClient.dll").is_file():
        required += ("TracyClient.dll",)
    presenter = None
    if args.room_presenter:
        build = args.room_presenter
        receipt = json.loads((build / "manifest.json").read_text(encoding="utf-8"))
        module = build / "rexgpu.dll"
        if receipt.get("phase_trace") is not False or receipt.get("exports_unchanged") is not True:
            raise ValueError("Room presenter must preserve the GPU ABI and disable phase tracing")
        for path, key in ((module, "module_sha256"),
                          (args.windows / "rexgpu.dll", "base_module_sha256"),
                          (args.windows / "ds_ignition.exe", "title_sha256")):
            if sha256(path.read_bytes()).hexdigest() != receipt[key]:
                raise ValueError(f"{path.name} does not match the room presenter receipt ({key})")
        presenter = module
    temporary = target.with_suffix(".zip.tmp")
    with ZipFile(temporary, "w", compression=ZIP_DEFLATED, compresslevel=6) as package:
        for path in sorted(args.windows / name for name in required):
            source = presenter if presenter and path.name == "rexgpu.dll" else path
            package.write(source, f"runtime/{path.name}")
        if presenter:
            package.writestr("runtime/room-repeat-present.sha256", receipt["module_sha256"] + "\n")
        package.write(repo / "scripts/start-portable-preview.ps1", "Start-Ignition.ps1")
        package.write(args.launcher, "IgnitionLauncher.exe")
    temporary.replace(target)
    print(f"{target} {target.stat().st_size:,} bytes")


def embed(args):
    if args.apk.stat().st_size + args.data.stat().st_size >= 2 * 1024**3 - 1024**2:
        raise ValueError("Embedded APK would exceed the 2 GiB packaging budget")
    shutil.copyfile(args.apk, args.target)
    with ZipFile(args.target, "a", compression=ZIP_STORED, allowZip64=False) as package:
        name = "assets/" + DATA_NAME
        if name in package.namelist():
            raise ValueError(f"The base APK already contains {name}")
        package.write(args.data, name)
    print(f"{args.target} {args.target.stat().st_size:,} bytes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(required=True)
    data = commands.add_parser("data")
    for name in ("game", "fonts", "checkpoint", "draft", "movies", "subtitles", "output"):
        data.add_argument(f"--{name}", type=Path, required=True)
    data.set_defaults(run=make_data)
    windows = commands.add_parser("windows")
    windows.add_argument("--windows", type=Path, required=True)
    windows.add_argument("--launcher", type=Path, required=True)
    windows.add_argument("--output", type=Path, required=True)
    windows.add_argument("--room-presenter", type=Path,
                         help="Include the verified System Override internal test presenter build")
    windows.set_defaults(run=make_windows)
    full = commands.add_parser("embed")
    for name in ("apk", "data", "target"):
        full.add_argument(f"--{name}", type=Path, required=True)
    full.set_defaults(run=embed)
    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
