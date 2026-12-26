"""Create a self-signing IPA from the trusted R16.7 archive and a verified import PCK."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import plistlib
import stat
import tarfile
import zipfile

APP_HASH = "242d93261e9db72f7b4aff1d8934dfc1689bdaca9ebabd79f4e2643ff08f9290"
BASE_PACK = "492abafed9f14315370df41b4ebccc0858f0c999e059fc92f4151dfeae456469"
NATIVE = "c99e9d9ee03f255f1112824e12ff8557ebcb15ee502de9598cdd92abfedf8517"
PREFIX = "Payload/HLEIG.app/"
NAME = "somjs-dead-space-ignition-port-godot-ios-arm64-R16.8-unsigned.ipa"


def sha(stream):
    content = hashlib.sha256()
    for part in iter(lambda: stream.read(1024 * 1024), b""):
        content.update(part)
    return content.hexdigest()


def hash_file(path):
    with path.open("rb") as stream:
        return sha(stream)


def verify_info(plist):
    info = plistlib.loads(plist)
    assert info["CFBundleIdentifier"] == "org.somjs.hleig.godot"
    assert info["CFBundleExecutable"] == "HLEIG"
    assert info["CFBundleDisplayName"] == "Dead Space Ignition Port"
    assert info["MinimumOSVersion"] == "16.3"
    assert info["UIFileSharingEnabled"] and info["LSSupportsOpeningDocumentsInPlace"]
    return info


def pack(archive, build, output):
    assert hash_file(archive) == APP_HASH
    inputs = json.loads((build / "BUILD.json").read_text("utf8"))
    pck = build / "HLEIG-iOS-Franco-Import.pck"
    assert inputs["baseline"] == BASE_PACK and inputs["members"] == 2133
    assert set(inputs["members_changed"]) == {"ios_lan_debug.gdc", "host_client.gdc"}
    assert inputs["bytes"] == pck.stat().st_size and inputs["sha256"] == hash_file(pck)
    for name, expected in inputs["source"].items():
        assert hash_file(build / name) == expected
    output.mkdir(parents=True, exist_ok=True)
    target = output / NAME
    assert not target.exists()
    members = {}
    with tarfile.open(archive, "r:gz") as app, zipfile.ZipFile(target, "x", zipfile.ZIP_DEFLATED, compresslevel=6) as ipa:
        for entry in app:
            if entry.isdir():
                continue
            path = PurePosixPath(entry.name)
            assert entry.isfile() and path.parts[0] == "HLEIG.app" and ".." not in path.parts
            name = path.relative_to("HLEIG.app").as_posix()
            assert name not in members and not name.startswith("_CodeSignature/")
            assert name != "embedded.mobileprovision"
            mode = 0o755 if name == "HLEIG" else 0o644
            assert entry.mode == mode
            info = zipfile.ZipInfo(PREFIX + name, (2026, 12, 26, 0, 0, 0))
            info.create_system = 3
            info.external_attr = (stat.S_IFREG | mode) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            if name == "HLEIG.pck":
                with app.extractfile(entry) as old:
                    assert sha(old) == BASE_PACK
                source = pck.open("rb")
            else:
                source = app.extractfile(entry)
            with source, ipa.open(info, "w") as stream:
                digest = hashlib.sha256()
                for block in iter(lambda: source.read(1024 * 1024), b""):
                    stream.write(block)
                    digest.update(block)
            members[name] = digest.hexdigest()
    assert len(members) == 12 and members["HLEIG"] == NATIVE
    assert members["HLEIG.pck"] == inputs["sha256"]
    with zipfile.ZipFile(target) as ipa:
        assert len(ipa.namelist()) == len(members) and not ipa.testzip()
        assert set(ipa.namelist()) == {PREFIX + name for name in members}
        assert (ipa.getinfo(PREFIX + "HLEIG").external_attr >> 16) & 0o777 == 0o755
        info = verify_info(ipa.read(PREFIX + "Info.plist"))
        for name, expected in members.items():
            with ipa.open(PREFIX + name) as item:
                assert sha(item) == expected
    result = dict(file=NAME, bytes=target.stat().st_size, sha256=hash_file(target),
                  identifier=info["CFBundleIdentifier"], min_ios=info["MinimumOSVersion"],
                  signed=False, original_archive=APP_HASH, members=members, pack=inputs)
    (output / "IPA-READBACK.json").write_text(json.dumps(result, indent=2) + "\n", "utf8")
    (output / "SHA256SUMS.txt").write_text(result["sha256"] + "  " + NAME + "\n", "ascii")
    print(NAME, result["bytes"], result["sha256"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for item in ("archive", "build", "output"):
        parser.add_argument("--" + item, type=Path, required=True)
    args = parser.parse_args()
    pack(args.archive, args.build, args.output)
