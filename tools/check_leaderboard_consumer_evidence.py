#!/usr/bin/env python3
"""Validate the 2026-11-21 leaderboard consumer evidence.

This checker is read-only. It verifies the generated-code constants, decoded
image tables, UI script byte order, and the machine-readable evidence JSON.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import struct
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
CHATGPT_ROOT = ROOT.parent
IMAGE_BASE = 0x82000000
TEMPLATE_COUNT = 52
TEMPLATE_STRIDE = 136

EXPECTED_SHA256 = {
    ROOT / "game/unpacked/default.xex": "65FBA1740271FE12D72AE5675B88BF333A994A1DB19B9512898DF7C305FAE674",
    ROOT / "game/unpacked/ArcadeInfo.xml": "0ABFA45D1D39EC95DC84DEFF899120F87CDC6BEEE061F913EAB0B81A6562E590",
    ROOT / "game/unpacked/scripts/FrontEndScripts.sbn": "CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.2.cpp": "E3F916D5CA7C90EAA9D516B07F5F8FEDE2B83EF4CCF6CA007069442C793281E0",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.11.cpp": "305C63979E5887C9A91787CA58E3ED5E5B2AF3ACB430A72561EFC2D33B442961",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.17.cpp": "97876D323FCEB26DEA64973F177A683973BD3502A52AADF7593B4DAA73007443",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.18.cpp": "4AC5FB75D78C91274C126DC94E8BB20CC28A2162A682ED68E9FF6519178551AA",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.23.cpp": "9074D6C7EFD42AAE1749F20F1E84DB0363C9FD135601016E92C91D6AEADFBFAF",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.25.cpp": "B8F0A22D0E7E29BFFE51C7FA3DC0F1C83C9C24561886F5A04D87E31EE66AAB64",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.31.cpp": "E8B191CDC5BDB8F07DCBE741945CE30F3B62CAAE53E109E08A07C71D820B2933",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.34.cpp": "8428A1EE55E52CB06FE5F53DFB52EFF4A6E8F3D050F5AD5A709284104CAB9706",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.36.cpp": "3B63B06202D44845B3FB4DA5820BB77667B7D35550539972579EFA60D72E3800",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.50.cpp": "6B67000004B4C85997AD636C87840854E6D50B86F1F4D83636C3BE6ED87F8578",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.58.cpp": "B6CC7FAEBBEFB543ED42415EB7589500EE0C34A751037357C9BC2EC385C14C39",
    ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.66.cpp": "E7D174043FE13ACEA69218063244A0D9BD25ED8EB3973BDA78185B7334AF727D",
    ROOT / "private-server/hleig_private/adapter/candidate_results.py": "ED35AF22B6C9E0C847A81A6B4ACB1836085FB862AB0D1C757AF4D7A216A3E130",
}

EXPECTED_SELECTOR_TO_TEMPLATE = [
    3,
    4,
    5,
    6,
    7,
    0,
    36,
    37,
    38,
    39,
    40,
    41,
    42,
    43,
    44,
    45,
    46,
    47,
    48,
    49,
    2,
    8,
    9,
    10,
    11,
    12,
    13,
    14,
    15,
    16,
    17,
    18,
    19,
    20,
    21,
    1,
    22,
    23,
    24,
    25,
    26,
    27,
    28,
    29,
    30,
    31,
    32,
    33,
    34,
    35,
    50,
    51,
]

EXPECTED_TABLE_POINTERS = [
    0x820D9148,
    0x820DACE8,
    0x820DC888,
    0x820DE428,
    0x820DFFC8,
    0x820E1B68,
]

EXPECTED_TABLE_SHA256 = (
    "5d91e0c7d31a4234a9bcf4bc602cc8f081b9a74b2702a24e820982bc4da35786"
)


class CheckError(RuntimeError):
    pass


def require(condition: bool, message: str) -> None:
    if not condition:
        raise CheckError(message)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest().upper()


def read_text(path: Path) -> str:
    require(path.is_file(), f"missing source: {path}")
    return path.read_text(encoding="utf-8", errors="replace")


def extract_function(source: str, name: str) -> str:
    start_marker = f"DEFINE_REX_FUNC({name})"
    start = source.find(start_marker)
    require(start >= 0, f"{name} not found")
    next_define = source.find("DEFINE_REX_FUNC(", start + len(start_marker))
    return source[start:] if next_define < 0 else source[start:next_define]


def check_hashes(strict_external: bool) -> None:
    for path, expected in EXPECTED_SHA256.items():
        require(path.is_file(), f"missing hashed input: {path}")
        actual = sha256(path)
        require(
            actual == expected,
            f"hash mismatch for {path.relative_to(ROOT)}: {actual} != {expected}",
        )

    external = {
        ROOT / "build/xex_probe/decoded-image.bin":
            "573D65A90BEFD03795F8629913F4795A6EEA5EDDAC458DEA3703475C306D89BE",
        CHATGPT_ROOT / "_tmp_xlln_20261115/xlivelessness/xlive/xdefs.hpp":
            "CE6745F1670049FC1DB1DE8F1FE3791518545CE42F6694FFB969D1A028B5D09E",
    }
    for path, expected in external.items():
        if not path.is_file():
            require(not strict_external, f"missing required external input: {path}")
            print(f"SKIP missing optional external input: {path}")
            continue
        actual = sha256(path)
        require(actual == expected, f"external hash mismatch for {path}: {actual}")


def check_generated_sources() -> None:
    generated = ROOT / "projects/ds_ignition/generated/default"
    parser_source = read_text(generated / "ds_ignition_recomp.2.cpp")
    parser = extract_function(parser_source, "sub_824B77D0")
    parser_tokens = [
        "ctx.r4.s64 = ctx.r4.s64 + 24;",
        "REX_LOAD_U16(ctx.r11.u32 + 0);",
        "REX_LOAD_U8(ctx.r11.u32 + 8);",
        "REX_LOAD_U64(ctx.r11.u32 + 16);",
        "ctx.r9.s64 = ctx.r9.s64 + 24;",
    ]
    for token in parser_tokens:
        require(token in parser, f"parser consumer token missing: {token}")

    for filename in (
        "ds_ignition_recomp.18.cpp",
        "ds_ignition_recomp.25.cpp",
        "ds_ignition_recomp.36.cpp",
    ):
        source = read_text(generated / filename)
        require(
            "ctx.r29.s64 = ctx.r29.s64 + 48;" in source,
            f"48-byte row stride missing from {filename}",
        )

    wrapper = extract_function(read_text(generated / "ds_ignition_recomp.23.cpp"), "sub_8214CB10")
    require("// mulli r10,r4,52" in wrapper, "52-byte capacity arithmetic missing")
    require("// mulli r6,r6,28" in wrapper, "28-byte capacity arithmetic missing")

    enumerate_source = extract_function(
        read_text(generated / "ds_ignition_recomp.11.cpp"), "sub_824B6D18"
    )
    require("ctx.r5.s64 = 2664;" in enumerate_source, "2664 enumerate capacity missing")
    require("ctx.r4.s64 = ctx.r31.s64 + 1128;" in enumerate_source, "result buffer missing")
    require("ctx.r7.s64 = ctx.r31.s64 + 1100;" in enumerate_source, "overlapped buffer missing")


def parse_selector_switch() -> list[int]:
    source = read_text(
        ROOT / "projects/ds_ignition/generated/default/ds_ignition_recomp.11.cpp"
    )
    function = extract_function(source, "sub_8248E268")
    cases = re.findall(r"case (\d+):\s*\n\s*goto (loc_[0-9A-F]+);", function)
    require(len(cases) == 52, f"expected 52 selector cases, found {len(cases)}")

    mapped: dict[int, int] = {}
    for selector_text, label in cases:
        block_match = re.search(
            rf"{re.escape(label)}:\s*\n(?P<body>.*?)(?=\nloc_|\Z)",
            function,
            flags=re.DOTALL,
        )
        require(block_match is not None, f"selector target block missing: {label}")
        value_match = re.search(
            r"ctx\.r3\.s64 = (\d+);", block_match.group("body")
        )
        require(value_match is not None, f"selector result missing: {label}")
        mapped[int(selector_text)] = int(value_match.group(1))

    result = [mapped[index] for index in range(52)]
    require(
        result == EXPECTED_SELECTOR_TO_TEMPLATE,
        f"selector mapping mismatch: {result}",
    )
    return result


def parse_view_template(image: bytes) -> tuple[list[int], list[dict[str, object]]]:
    master_offset = 0x8252D6C8 - IMAGE_BASE
    pointers = list(struct.unpack_from(">6I", image, master_offset))
    require(pointers == EXPECTED_TABLE_POINTERS, f"master pointers mismatch: {pointers}")

    reference_records: list[dict[str, object]] | None = None
    view_ids: list[int] | None = None
    for pointer in pointers:
        offset = pointer - IMAGE_BASE
        table = image[offset : offset + TEMPLATE_COUNT * TEMPLATE_STRIDE]
        require(
            len(table) == TEMPLATE_COUNT * TEMPLATE_STRIDE,
            f"truncated view table at 0x{pointer:08X}",
        )
        require(
            hashlib.sha256(table).hexdigest() == EXPECTED_TABLE_SHA256,
            f"view table hash mismatch at 0x{pointer:08X}",
        )

        records: list[dict[str, object]] = []
        current_view_ids: list[int] = []
        for index in range(TEMPLATE_COUNT):
            record = table[index * TEMPLATE_STRIDE : (index + 1) * TEMPLATE_STRIDE]
            view_id, column_count = struct.unpack_from(">II", record, 0)
            require(column_count <= 64, f"invalid column count at template {index}")
            columns = list(
                struct.unpack_from(">64H", record, 8)[:column_count]
            )
            records.append(
                {
                    "index": index,
                    "view_id": view_id,
                    "column_count": column_count,
                    "columns": columns,
                }
            )
            current_view_ids.append(view_id)

        if reference_records is None:
            reference_records = records
            view_ids = current_view_ids
        else:
            require(records == reference_records, "six view tables differ")

    assert reference_records is not None
    assert view_ids is not None
    require(view_ids == list(range(13, 64)) + [64], f"unexpected view ids: {view_ids}")

    nonzero = [record for record in reference_records if record["column_count"]]
    expected_nonzero = [
        {"index": 3, "view_id": 16, "column_count": 1, "columns": [1]},
        {"index": 51, "view_id": 64, "column_count": 2, "columns": [1, 2]},
    ]
    require(nonzero == expected_nonzero, f"unexpected column templates: {nonzero}")
    return view_ids, reference_records


def check_frontend_script() -> None:
    path = ROOT / "game/unpacked/scripts/FrontEndScripts.sbn"
    data = path.read_bytes()
    keys = [
        (0x82D4, "6356F876"),
        (0x82D9, "355CEE28"),
        (0x82DE, "DB94D804"),
        (0x82E3, "5502B2D8"),
    ]
    prefixes = [
        (0x8310, b"STR_IGN_"),
        (0x831A, b"STR_TR_"),
        (0x8323, b"STR_SO_"),
        (0x832C, b"STR_HC_"),
    ]
    for offset, expected_hex in keys:
        require(
            data[offset : offset + 4] == bytes.fromhex(expected_hex),
            f"script key mismatch at 0x{offset:X}",
        )
    for offset, prefix in prefixes:
        require(
            data[offset : offset + len(prefix)] == prefix,
            f"script prefix mismatch at 0x{offset:X}",
        )
    require(b"\\GAME_MODE" in data[0x8676:0x86A0], "GAME_MODE script string missing")
    require(
        b"\\LEADERBOARD" in data[0x869A:0x86B0],
        "LEADERBOARD script string missing",
    )


def check_json(
    view_ids: list[int],
    selector_to_template: list[int],
) -> None:
    path = ROOT / "analysis/leaderboard_consumer_re_20261121.json"
    data = json.loads(path.read_text(encoding="utf-8"))
    require(data["summary"]["consumer_row_stride"] == 48, "JSON row stride is not 48")
    require(
        data["summary"]["consumer_column_stride"] == 24,
        "JSON column stride is not 24",
    )
    require(
        data["summary"]["capacity_arithmetic_is_verified_wire_stride"] is False,
        "JSON promotes 52/28 arithmetic to wire stride",
    )
    require(
        data["result_abi"]["row"]["tail_at_48"] is False,
        "JSON encodes a row tail",
    )
    require(
        data["result_abi"]["column"]["tail_at_24"] is False,
        "JSON encodes a column tail",
    )
    require(
        data["result_abi"]["row"]["offsets"]
        == {
            "xuid": 0,
            "rank": 8,
            "padding_12": 12,
            "rating": 16,
            "gamertag": 24,
            "column_count": 40,
            "columns_pointer": 44,
        },
        "JSON row offsets are incorrect",
    )
    require(
        data["result_abi"]["column"]["offsets"]
        == {
            "column_id": 0,
            "padding_2": 2,
            "value_type": 8,
            "padding_9": 9,
            "value_bits": 16,
        },
        "JSON column offsets are incorrect",
    )
    require(data["gamertag"]["utf16le"] is False, "JSON wrongly claims UTF-16LE")
    require(data["gamertag"]["utf8_confirmed"] is False, "JSON wrongly confirms UTF-8")
    require(
        data["ui_categories"]["category_to_selector_confirmed"] is False,
        "JSON wrongly confirms category mapping",
    )
    require(
        data["summary"]["independent_arctype_field_found"] is False,
        "JSON invents an arctype field",
    )
    require(
        data["selector_enum_to_template"] == selector_to_template,
        "JSON selector-to-template mapping differs from generated code",
    )
    derived_views = [view_ids[index] for index in selector_to_template]
    require(
        data["selector_enum_to_view"] == derived_views,
        "JSON selector-to-view mapping differs from image tables",
    )
    require(
        data["candidate_review"]["wire_valid_should_remain_false"] is True,
        "JSON candidate wire-valid decision changed",
    )
    require(
        data["minimum_runtime_capture"]["default_sdk_changed"] is False,
        "capture plan must not modify the default SDK",
    )
    require(
        data["minimum_runtime_capture"]["real_live_credentials_allowed"] is False,
        "capture plan must reject real LIVE credentials",
    )


def check_documentation() -> None:
    path = ROOT / "docs/LEADERBOARD_CONSUMER_RE_20261121.md"
    text = read_text(path)
    required = [
        "row stride `48`",
        "column stride `24`",
        "不是 UTF-16LE",
        "四个 UI category 到 selector/view 的映射未确认",
        "没有名为 `arctype` 的独立 symbol",
        "最小安全运行时 capture",
        "wire_valid=false",
    ]
    for phrase in required:
        require(phrase in text, f"report missing phrase: {phrase}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--require-image",
        action="store_true",
        help="fail if decoded-image.bin or the external xdefs.hpp is absent",
    )
    args = parser.parse_args()

    try:
        check_hashes(args.require_image)
        check_generated_sources()
        selector_to_template = parse_selector_switch()

        image_path = ROOT / "build/xex_probe/decoded-image.bin"
        if image_path.is_file():
            view_ids, _ = parse_view_template(image_path.read_bytes())
        else:
            require(not args.require_image, f"missing decoded image: {image_path}")
            print("SKIP view-table checks: build/xex_probe/decoded-image.bin missing")
            view_ids = list(range(13, 64)) + [64]

        check_frontend_script()
        check_json(view_ids, selector_to_template)
        check_documentation()
    except (CheckError, KeyError, ValueError, json.JSONDecodeError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1

    print("PASS leaderboard consumer evidence")
    print("  consumer row/column: 48/24")
    print("  view templates: 52 per table, view ids 13..63 and 64")
    print("  selector mapping: 52 entries")
    print("  UI category mapping: intentionally unresolved")
    print("  candidate wire_valid: false")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
