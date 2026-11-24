#!/usr/bin/env python3
"""Verify the read-only XAM online-gate reverse-engineering evidence.

This script checks artifact hashes, the STZ warning text, the SBN warning
branch, the generated call chain, and the baseline SDK/project gate values.
It never patches, builds, installs, or writes game/SDK data.
"""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import re
import struct
import sys
from pathlib import Path
from typing import Any

import xbox360_stz_inventory as stz


SCHEMA = "hleig.xam_online_gate_re.v1"
DEFAULT_MANIFEST = Path("analysis/xam_online_gate_re_20261121.json")
DEFAULT_SDK = Path(
    r"C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118"
)


class VerificationError(RuntimeError):
    """Raised when one evidence assertion fails."""


def fail(message: str) -> None:
    raise VerificationError(message)


def require(condition: bool, message: str) -> None:
    if not condition:
        fail(message)


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest().upper()


def jpeg_dimensions(path: Path) -> tuple[int, int]:
    data = path.read_bytes()
    require(data.startswith(b"\xff\xd8"), f"{path}: not a JPEG")
    offset = 2
    sof_markers = {
        0xC0,
        0xC1,
        0xC2,
        0xC3,
        0xC5,
        0xC6,
        0xC7,
        0xC9,
        0xCA,
        0xCB,
        0xCD,
        0xCE,
        0xCF,
    }
    while offset < len(data):
        require(data[offset] == 0xFF, f"{path}: malformed JPEG marker")
        while offset < len(data) and data[offset] == 0xFF:
            offset += 1
        require(offset < len(data), f"{path}: truncated JPEG marker")
        marker = data[offset]
        offset += 1
        if marker in {0xD8, 0xD9}:
            continue
        if marker == 0xDA:
            break
        require(offset + 2 <= len(data), f"{path}: truncated JPEG segment")
        segment_size = struct.unpack_from(">H", data, offset)[0]
        require(segment_size >= 2, f"{path}: invalid JPEG segment size")
        segment_end = offset + segment_size
        require(segment_end <= len(data), f"{path}: JPEG segment exceeds file")
        if marker in sof_markers:
            require(segment_size >= 7, f"{path}: truncated JPEG SOF")
            height, width = struct.unpack_from(">HH", data, offset + 3)
            require(width > 0 and height > 0, f"{path}: invalid JPEG dimensions")
            return width, height
        offset = segment_end
    fail(f"{path}: no JPEG SOF marker")
    raise AssertionError("unreachable")


def parse_int(value: Any, field: str) -> int:
    if isinstance(value, int):
        return value
    if isinstance(value, str):
        try:
            return int(value, 0)
        except ValueError:
            try:
                return int(value, 16)
            except ValueError:
                pass
    fail(f"{field}: expected an integer or integer string, got {value!r}")
    raise AssertionError("unreachable")


def read_json(path: Path) -> dict[str, Any]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError as error:
        raise VerificationError(f"missing manifest: {path}") from error
    except json.JSONDecodeError as error:
        raise VerificationError(f"invalid JSON in {path}: {error}") from error
    require(isinstance(payload, dict), "manifest root must be an object")
    return payload


def verify_file_spec(root: Path, spec: dict[str, Any], label: str) -> Path:
    path = root / str(spec["path"])
    require(path.is_file(), f"{label}: missing file {path}")
    size = parse_int(spec["size"], f"{label}.size")
    require(path.stat().st_size == size,
            f"{label}: size mismatch for {path}")
    expected = str(spec["sha256"]).upper()
    actual = sha256_file(path)
    require(actual == expected,
            f"{label}: SHA-256 mismatch for {path}: {actual} != {expected}")
    return path


def validate_manifest_shape(manifest: dict[str, Any]) -> None:
    require(manifest.get("schema") == SCHEMA,
            f"schema must be {SCHEMA!r}")

    execution = manifest.get("execution")
    require(isinstance(execution, dict), "execution must be an object")
    for flag in (
        "applied",
        "sdk_modified",
        "generated_modified",
        "production_code_modified",
    ):
        require(execution.get(flag) is False,
                f"execution.{flag} must be false for this analysis artifact")

    warning = manifest.get("warning")
    require(isinstance(warning, dict), "warning must be an object")
    require(warning.get("source_kind") == "title_sbn_dialog",
            "warning.source_kind must be title_sbn_dialog")
    require(warning.get("xam_message_box") is False,
            "warning.xam_message_box must be false")
    require(warning.get("xam_error_text") is False,
            "warning.xam_error_text must be false")

    gate = manifest.get("patch_plan", {}).get("gate")
    require(isinstance(gate, dict), "patch_plan.gate must be an object")
    require(gate.get("compile_macro") == "HLEIG_XAM_OBSERVE_TEST_ONLY",
            "wrong compile-time gate")
    require(gate.get("runtime_env") == "HLEIG_XAM_PROFILE_ONLINE",
            "wrong runtime environment gate")
    require(gate.get("effective_live_signin_state") == 2,
            "effective LIVE sign-in state must be 2")
    require(gate.get("privilege_masks") == [252, 251],
            "PRIVILEGE masks must be [252, 251]")
    require(gate.get("synthetic_xuid_required") is True,
            "test gate must be scoped to the synthetic XUID")
    require(gate.get("real_account_material") is False,
            "test gate must not use real account material")

    points = manifest.get("patch_plan", {}).get("patch_points")
    require(isinstance(points, list) and len(points) >= 3,
            "patch_points must list the three effective SDK entry points")
    functions = {point.get("function") for point in points}
    require(
        {
            "XamUserGetSigninState_entry",
            "XamUserGetSigninInfo_entry",
            "XamUserCheckPrivilege_entry",
        }.issubset(functions),
        "patch_points is missing an effective sign-in/privilege entry point",
    )

    ordering = manifest.get("stats_ordering")
    require(isinstance(ordering, dict), "stats_ordering must be an object")
    require(ordering.get("gate_precedes_stats") is True,
            "gate must be documented before stats")
    require(ordering.get("read_and_enumerator_are_alternatives") is True,
            "XUserReadStats and enumerator must be documented as alternatives")

    identity = manifest.get("residual_online_identity_predicate")
    require(isinstance(identity, dict),
            "residual_online_identity_predicate must be an object")
    require(identity.get("synthetic_identity") == "0xB13EBABEBABEBABE",
            "identity evidence must retain the synthetic XUID")
    require("returns false" in str(identity.get("predicate_result", "")),
            "sub_824BBC20 polarity must be documented")
    require("reject marker" in str(identity.get("stats_entry_cross_check", "")),
            "sub_824B69A0 reject-marker semantics must be documented")


def validate_stz_warning(root: Path, manifest: dict[str, Any]) -> None:
    warning = manifest["warning"]
    resource = warning["resource"]
    path = verify_file_spec(root, resource, "warning.resource")

    expected_keys = resource["expected_text"]
    require(isinstance(expected_keys, dict), "expected_text must be an object")
    with path.open("rb") as stream:
        header = stz.read_stz_index(stream, path.stat().st_size)
        stream0 = stz.decompress_stream(
            stream, header[9], header[10], header[11]
        )
    chunks = stz.iter_chunks(stream0)
    records = stz.read_text_records(chunks)
    actual = {record["key"]: record["source_text"] for record in records}
    for key, text in expected_keys.items():
        require(actual.get(key) == text,
                f"warning text mismatch for key {key}")


def validate_screenshot(root: Path, manifest: dict[str, Any]) -> None:
    spec = manifest["observation"]["screenshot"]
    path = verify_file_spec(root, spec, "observation.screenshot")
    width, height = jpeg_dimensions(path)
    require(width == parse_int(spec["width"], "screenshot.width"),
            f"{path}: screenshot width mismatch")
    require(height == parse_int(spec["height"], "screenshot.height"),
            f"{path}: screenshot height mismatch")


def validate_sbn_warning(root: Path, manifest: dict[str, Any]) -> None:
    warning = manifest["warning"]
    sbn = warning["sbn"]
    path = verify_file_spec(root, sbn, "warning.sbn")
    data = path.read_bytes()

    require(data[:8] == b"smospkg2", "SBN magic is not smospkg2")
    stride, member_count = struct.unpack_from(">II", data, 8)
    require(stride == parse_int(sbn["member_stride"], "sbn.member_stride"),
            "SBN member stride mismatch")
    require(member_count == parse_int(sbn["member_count"], "sbn.member_count"),
            "SBN member count mismatch")

    member_start = parse_int(sbn["member_start"], "sbn.member_start")
    member_end = parse_int(sbn["member_end"], "sbn.member_end")
    require(0 <= member_start < member_end <= len(data),
            "SBN leaderboards member bounds are invalid")
    require(data[member_start:member_start + 8] == b"smosbinB",
            "SBN leaderboards member does not start at a smosbinB header")
    require(data[member_end:member_end + 8] == b"smosbinB",
            "SBN leaderboards member does not end at the next smosbinB header")
    require(b"leaderboards.smos" in data[member_start:member_end],
            "SBN leaderboards member does not contain its script path marker")

    pattern_offset = parse_int(
        sbn["warning_pattern_offset"], "sbn.warning_pattern_offset"
    )
    pattern = bytes.fromhex(sbn["warning_pattern_hex"])
    require(data[pattern_offset:pattern_offset + len(pattern)] == pattern,
            "SBN warning branch bytes do not match at the recorded offset")
    require(member_start <= pattern_offset < member_end,
            "warning branch is outside the leaderboards member")

    for key, offset in sbn["key_offsets"].items():
        key_offset = parse_int(offset, f"sbn.key_offsets.{key}")
        require(data[key_offset:key_offset + 4] == bytes.fromhex(key),
                f"SBN key {key} is not at {key_offset:#x}")
        require(member_start <= key_offset < member_end,
                f"SBN key {key} is outside the leaderboards member")

    expected_occurrences = [parse_int(value, "sbn.text_key_occurrences")
                            for value in sbn["text_key_occurrences"]]
    needle = bytes.fromhex(sbn["text_key"])
    actual_occurrences = [
        offset for offset in range(len(data))
        if data.startswith(needle, offset)
    ]
    require(actual_occurrences == expected_occurrences,
            "SBN warning text key occurrences changed")


def base_path(
    workspace: Path, sdk: Path, check: dict[str, Any]
) -> Path:
    base_name = check.get("base")
    require(base_name in {"workspace", "sdk"},
            f"source check has invalid base: {base_name!r}")
    base = workspace if base_name == "workspace" else sdk
    return base / str(check["path"])


def validate_source_checks(
    workspace: Path, sdk: Path, manifest: dict[str, Any]
) -> None:
    checks = manifest.get("source_checks")
    require(isinstance(checks, list) and checks,
            "source_checks must be a non-empty list")
    line_cache: dict[Path, list[str]] = {}
    for check in checks:
        path = base_path(workspace, sdk, check)
        require(path.is_file(), f"source check: missing {path}")
        if path not in line_cache:
            line_cache[path] = path.read_text(
                encoding="utf-8", errors="strict"
            ).splitlines()
        line_number = parse_int(check["line"], "source_checks.line")
        require(1 <= line_number <= len(line_cache[path]),
                f"source check: line out of range in {path}")
        line = line_cache[path][line_number - 1]
        for needle in check["contains"]:
            require(str(needle) in line,
                    f"{path}:{line_number} does not contain {needle!r}")


def validate_baseline_invariants(
    workspace: Path, sdk: Path, manifest: dict[str, Any]
) -> None:
    project_header = (
        workspace
        / "projects/ds_ignition/xam_profile_compat/include/"
          "ds_xam_profile_compat/xam_profile_compat.h"
    ).read_text(encoding="utf-8")
    require("bool IsOnlineEnabled() const { return false; }"
            in project_header,
            "xam_profile_compat online default is not false")
    require("bool IsLiveEnabled() const { return false; }"
            in project_header,
            "xam_profile_compat LIVE default is not false")
    require("std::uint32_t MembershipTier() const { return 0; }"
            in project_header,
            "xam_profile_compat membership default is not zero")

    sdk_user = (sdk / "src/xam/xam_user.cpp").read_text(encoding="utf-8")
    for marker in (
        "HLEIG_XAM_PROFILE_ONLINE",
        "ApplyProfileOnlineSigninGate",
        "ApplyProfileOnlinePrivilegeGate",
    ):
        require(marker not in sdk_user,
                f"baseline SDK unexpectedly contains applied gate marker {marker}")

    sdk_profile = (sdk / "include/rex/xam/user_profile.h").read_text(
        encoding="utf-8"
    )
    require("u32 GetSigninState() const { return 1; }" in sdk_profile,
            "baseline UserProfile sign-in state is no longer 1")

    baseline = manifest.get("baseline_values")
    require(isinstance(baseline, dict), "baseline_values must be an object")
    require(baseline.get("sdk_signin_state") == 1,
            "documented SDK sign-in state must be 1")
    require(baseline.get("sdk_online_enabled") == 1,
            "documented XamUserIsOnlineEnabled value must be 1")
    require(baseline.get("sdk_membership_tier") == 6,
            "documented SDK membership tier must be 6")
    require(baseline.get("sdk_privilege_output") == 0,
            "documented SDK privilege output must be 0")
    require(baseline.get("project_online_enabled") is False,
            "documented project online value must be false")
    require(baseline.get("project_membership_tier") == 0,
            "documented project membership tier must be 0")


def verify(
    workspace: Path,
    sdk: Path = DEFAULT_SDK,
    manifest_path: Path | None = None,
) -> dict[str, Any]:
    workspace = workspace.resolve()
    sdk = sdk.resolve()
    manifest_path = (
        manifest_path.resolve()
        if manifest_path is not None
        else (workspace / DEFAULT_MANIFEST).resolve()
    )

    require(workspace.is_dir(), f"workspace does not exist: {workspace}")
    require(sdk.is_dir(), f"SDK reference does not exist: {sdk}")
    manifest = read_json(manifest_path)
    validate_manifest_shape(manifest)

    validate_screenshot(workspace, manifest)
    verify_file_spec(workspace, manifest["observation"]["logcat"],
                     "observation.logcat")
    validate_stz_warning(workspace, manifest)
    validate_sbn_warning(workspace, manifest)
    validate_source_checks(workspace, sdk, manifest)
    validate_baseline_invariants(workspace, sdk, manifest)
    return manifest


def modified_manifest(
    manifest: dict[str, Any], path: tuple[str, ...], value: Any
) -> dict[str, Any]:
    """Test helper that returns a deep copy with one field replaced."""
    result = copy.deepcopy(manifest)
    cursor: Any = result
    for component in path[:-1]:
        cursor = cursor[component]
    cursor[path[-1]] = value
    return result


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--workspace",
        type=Path,
        default=Path(__file__).resolve().parents[1],
        help="HLEIG-Xbox360 workspace root",
    )
    parser.add_argument(
        "--sdk",
        type=Path,
        default=DEFAULT_SDK,
        help="read-only ReXGlue SDK reference root",
    )
    parser.add_argument(
        "--manifest",
        type=Path,
        default=None,
        help="manifest path, relative to the workspace by default",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    try:
        manifest = verify(args.workspace, args.sdk, args.manifest)
    except (OSError, VerificationError, stz.InventoryError) as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 1

    print("OK: manifest schema and no-change flags")
    print("OK: screenshot and logcat evidence hashes")
    print("OK: popups_EN.stz warning/title/button text")
    print("OK: FrontEndScripts.sbn leaderboards warning branch")
    print("OK: generated sign-in, privilege, and stats call-chain anchors")
    print("OK: baseline SDK local state=1, privilege=0, online-enabled=1")
    print("OK: xam_profile_compat remains offline by default")
    print("OK: identity predicate polarity remains hypothesis-scoped")
    print(f"OK: gate remains test-only ({manifest['patch_plan']['gate']})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
