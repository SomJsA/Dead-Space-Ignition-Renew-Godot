#!/usr/bin/env python3
"""Correlate bracketed leaderboard requests with the verified title spec table."""

from __future__ import annotations

import argparse
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
import hashlib
import json
from pathlib import Path
import re
import struct
import sys
from typing import Any

from check_leaderboard_consumer_evidence import (
    CheckError,
    EXPECTED_SELECTOR_TO_TEMPLATE,
    EXPECTED_TABLE_POINTERS,
    IMAGE_BASE,
    ROOT,
    TEMPLATE_COUNT,
    TEMPLATE_STRIDE,
    parse_view_template,
)


CATEGORIES = ("Ignition", "TraceRoute", "SystemOverride", "HardwareCrack")
QUERY_WRAPPERS = {"ByRank": "sub_8214CBE8", "ByXuid": "sub_8214CC48"}
DEFAULT_DECODED_IMAGE = ROOT / "build/xex_probe/decoded-image.bin"
CONSUMER_EVIDENCE = ROOT / "analysis/leaderboard_consumer_re_20261121.json"
MARKER_TAG = "HLEIG-LB-CAPTURE"
REQUEST_TAG = "HLEIG-LB-REQ"
PROVIDER_TAG = "HLEIG-LB-PROVIDER"
SAVE_TAG = "HLEIG-SAVE-TRACE"
DEFAULT_ANDROID_OFFSET = timezone(timedelta(hours=8))

THREADTIME = re.compile(
    r"^\s*(?P<timestamp>\S+(?:[ \t]+\d{2}:\d{2}:\d{2}\.\d+)?)"
    r"\s+(?P<pid>\d+)\s+(?P<tid>\d+)\s+[VDIWEAFS]"
    r"\s+(?P<tag>[^\s:]+)\s*:\s*(?P<body>.*)$"
)
FIELD_NAME = re.compile(r"(?:^|\s)([A-Za-z][A-Za-z0-9_]*)=")
ANDROID_WALL_CLOCK = re.compile(r"(?:(\d{4})-)?(\d{2}-\d{2})[ \t]+(\d{2}:\d{2}:\d{2}\.\d+)")


@dataclass(frozen=True)
class LogEntry:
    line: int
    timestamp: str
    pid: int
    tid: int
    tag: str
    fields: dict[str, str]

    @property
    def event(self) -> str:
        return self.fields.get("event", "")


@dataclass(frozen=True)
class SpecImage:
    data: bytes
    sha256: str
    records: list[dict[str, Any]]


@dataclass(frozen=True)
class ObserveResult:
    line: int
    timestamp_utc: datetime
    fields: dict[str, Any]


def load_spec_image(path: Path) -> SpecImage:
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest().upper()
    known = json.loads(CONSUMER_EVIDENCE.read_text(encoding="utf-8"))
    expected = known["source_hashes_sha256"]["build/xex_probe/decoded-image.bin"]
    if digest != expected:
        raise CheckError(f"decoded image SHA-256 mismatch: {digest} != {expected}")
    _, records = parse_view_template(data)
    return SpecImage(data, digest, records)


def parse_log(log: str) -> list[LogEntry]:
    entries = []
    for line, raw in enumerate(log.splitlines(), 1):
        match = THREADTIME.match(raw)
        if match is None:
            continue
        body = match["body"]
        names = list(FIELD_NAME.finditer(body))
        fields = {}
        for index, name in enumerate(names):
            end = names[index + 1].start() if index + 1 < len(names) else len(body)
            fields[name[1]] = body[name.end() : end].strip()
        entries.append(
            LogEntry(
                line, match["timestamp"], int(match["pid"]), int(match["tid"]),
                match["tag"], fields,
            )
        )
    return entries


def parse_utc_offset(value: str) -> timezone:
    match = re.fullmatch(r"([+-])(\d{2}):(\d{2})", value)
    if match is None or int(match[2]) > 23 or int(match[3]) > 59:
        raise argparse.ArgumentTypeError("Android UTC offset must be a signed HH:MM")
    offset = timedelta(hours=int(match[2]), minutes=int(match[3]))
    return timezone(-offset if match[1] == "-" else offset)


def parse_observe_results(log: str) -> list[ObserveResult]:
    results = []
    for line, raw in enumerate(log.splitlines(), 1):
        if not raw.strip():
            continue
        fields = json.loads(raw)
        if not isinstance(fields, dict):
            raise ValueError(f"observe line {line} is not a JSON object")
        if fields.get("event") != "xam_result" or fields.get("source") != "XamEnumerate":
            continue
        timestamp = fields.get("timestamp_utc")
        if not isinstance(timestamp, str):
            raise ValueError(f"observe line {line} is missing its UTC timestamp")
        utc = datetime.fromisoformat(timestamp.replace("Z", "+00:00"))
        if utc.utcoffset() != timedelta(0):
            raise ValueError(f"observe line {line} timestamp must be UTC")
        results.append(ObserveResult(line, utc, fields))
    return results


def wall_clock_contains(
    start: str, finish: str, timestamp_utc: datetime, offset: timezone
) -> bool:
    begin = ANDROID_WALL_CLOCK.fullmatch(start)
    end = ANDROID_WALL_CLOCK.fullmatch(finish)
    if begin is None or end is None:
        raise ValueError("observer binding requires Android logcat wall-clock timestamps")

    instant = timestamp_utc.astimezone(offset)
    # The default threadtime format omits the year. The observer provides it,
    # with one previous-year candidate for a Dec 31 / Jan 1 capture.
    for year in (instant.year - 1, instant.year):
        first_year = int(begin[1]) if begin[1] else year
        rollover = begin[2].startswith("12-") and end[2].startswith("01-")
        last_year = int(end[1]) if end[1] else first_year + int(rollover)
        try:
            first = datetime.fromisoformat(f"{first_year}-{begin[2]}T{begin[3]}").replace(tzinfo=offset)
            last = datetime.fromisoformat(f"{last_year}-{end[2]}T{end[3]}").replace(tzinfo=offset)
        except ValueError:
            continue
        if first <= instant <= last:
            return True
    return False


def category_windows(
    entries: list[LogEntry], category: str
) -> tuple[dict[str, tuple[LogEntry, LogEntry | None]], list[str]]:
    windows = {}
    issues = []
    pending = None
    last_marker = None
    for entry in entries:
        if entry.tag != MARKER_TAG:
            continue
        last_marker = entry
        if entry.fields.get("category") != category:
            if pending is not None:
                issues.append(f"other category marker crossed pending window at line {entry.line}")
                pending = None
            continue
        query, phase = entry.fields.get("query"), entry.fields.get("phase")
        if query not in QUERY_WRAPPERS or phase not in {"begin", "end"}:
            issues.append(f"invalid category marker at line {entry.line}")
        elif phase == "begin":
            if pending or query in windows:
                issues.append(f"overlapping or repeated {query} marker at line {entry.line}")
            else:
                pending = entry
        elif pending is None or pending.fields["query"] != query:
            issues.append(f"unexpected {query} end marker at line {entry.line}")
        else:
            windows[query] = (pending, entry)
            pending = None
    if pending is not None and pending is last_marker:
        # A terminal begin supplies a lower bound for forensics only. It cannot
        # verify the capture, and another marker would make the tail ambiguous.
        query = pending.fields["query"]
        windows[query] = (pending, None)
        issues.append(f"{query}: unclosed_window after begin marker at line {pending.line}")
    for query in QUERY_WRAPPERS:
        if query not in windows:
            issues.append(f"missing complete {query} marker window")
    return windows, issues


def request_transactions(entries: list[LogEntry]) -> tuple[list[list[LogEntry]], list[str]]:
    active: dict[tuple[int, int], list[LogEntry]] = {}
    transactions = []
    issues = []
    for entry in entries:
        thread = (entry.pid, entry.tid)
        if entry.tag == REQUEST_TAG and entry.event == "sub_824D43C8-entry":
            if thread in active:
                issues.append(f"nested category request at line {entry.line}")
            active[thread] = [entry]
        elif thread in active:
            active[thread].append(entry)
            if entry.tag == REQUEST_TAG and entry.event == "sub_824D43C8-return":
                transactions.append(active.pop(thread))
    for transaction in active.values():
        issues.append(f"missing category request return for line {transaction[0].line}")
    return transactions, issues


def parse_integer(fields: dict[str, str], key: str, base: int = 10) -> int:
    value = fields[key]
    digits = r"[0-9]+" if base == 10 else r"[0-9a-fA-F]+"
    if re.fullmatch(digits, value) is None:
        raise ValueError(f"{key} has invalid value {value!r}")
    return int(value, base)


def one_event(
    entries: list[LogEntry], tag: str, event: str, *, optional: bool = False
) -> LogEntry | None:
    matches = [entry for entry in entries if entry.tag == tag and entry.event == event]
    if optional and not matches:
        return None
    if len(matches) != 1:
        raise ValueError(f"expected one {tag} {event}, observed {len(matches)}")
    return matches[0]


def match_spec(
    image: SpecImage, selector: int, manager_selector: int, spec: int
) -> dict[str, Any]:
    # sub_824B6DD0 indexes from 0x8252D6CC, one slot into the six verified arrays.
    manager_tables = EXPECTED_TABLE_POINTERS[1:]
    if manager_selector >= len(manager_tables):
        raise ValueError(f"manager selector {manager_selector} is outside the verified table")
    if selector >= len(EXPECTED_SELECTOR_TO_TEMPLATE):
        raise ValueError(f"UI selector {selector} is outside the verified selector switch")
    base = manager_tables[manager_selector]
    index, remainder = divmod(spec - base, TEMPLATE_STRIDE)
    if remainder or not 0 <= index < TEMPLATE_COUNT:
        raise ValueError(f"spec 0x{spec:08X} is off-grid for manager selector {manager_selector}")
    if index != EXPECTED_SELECTOR_TO_TEMPLATE[selector]:
        raise ValueError(f"UI selector {selector} disagrees with observed template {index}")
    raw = image.data[spec - IMAGE_BASE : spec - IMAGE_BASE + TEMPLATE_STRIDE]
    return {
        "ui_selector": selector,
        "manager_selector": manager_selector,
        "template_index": index,
        "spec_address": f"0x{spec:08X}",
        "spec_bytes_hex": raw.hex(),
        "view_id": image.records[index]["view_id"],
        "requested_columns": image.records[index]["columns"],
    }


def summarize_enumeration(
    entries: list[LogEntry],
    wrapper_return: LogEntry,
    manager_return: LogEntry,
    view_id: int,
    provider_bytes: int | None,
) -> dict[str, Any]:
    phase = [entry for entry in entries if wrapper_return.line < entry.line < manager_return.line]
    before = one_event(phase, SAVE_TAG, "content_enumerate_before", optional=True)
    result = one_event(phase, SAVE_TAG, "leaderboard_enumerate", optional=True)
    if before is None or result is None:
        return {"scope": "unobserved", "result_line": result.line if result else None}

    fields = result.fields
    handle = parse_integer(before.fields, "handle", 16)
    base = parse_integer(fields, "buffer", 16)
    length = parse_integer(fields, "length")
    if (
        handle != parse_integer(manager_return.fields, "enumerator", 16)
        or base != parse_integer(before.fields, "buffer", 16)
        or length != parse_integer(before.fields, "buffer_length")
        or not before.line < result.line < manager_return.line
    ):
        raise ValueError("enumeration buffer, handle, or order does not match the request")

    status = parse_integer(fields, "status", 16)
    view_count = parse_integer(fields, "view_count")
    response = {
        "scope": "unverified_buffer_summary",
        "status": status,
        "result_line": result.line,
        "buffer_address": base,
        "buffer_length": length,
        "view_count": view_count,
    }
    if status not in (0, 997) or not base or length < 8:
        return response
    views = parse_integer(fields, "views_ptr", 16)
    if view_count == 0 and views in (0, base + 8) and provider_bytes in (None, 8):
        response["scope"] = "empty_header_observed"
        return response

    payload_end = base + min(length, provider_bytes) if provider_bytes is not None else base + length
    if view_count != 1 or not base + 8 <= views <= payload_end - 16:
        return response
    result_view = parse_integer(fields, "view_id")
    if result_view != view_id:
        raise ValueError(f"enumeration view {result_view} disagrees with requested view {view_id}")
    returned_rows = parse_integer(fields, "returned_rows")
    total_rows = parse_integer(fields, "total_rows")
    rows = parse_integer(fields, "rows_ptr", 16)
    if returned_rows > total_rows or not views + 16 <= rows <= payload_end - returned_rows * 48:
        return response
    response.update({"view_id": result_view, "total_rows": total_rows, "returned_rows": returned_rows})
    if returned_rows == 0:
        response["scope"] = "empty_view_observed"
        return response

    count = parse_integer(fields, "column_count")
    columns = parse_integer(fields, "columns_ptr", 16)
    xuid = parse_integer(fields, "first_xuid", 16)
    rank = parse_integer(fields, "rank")
    if (
        0 < count <= 64
        and rows + returned_rows * 48 <= columns <= payload_end - count * 24
        and xuid
        and 0 < rank <= total_rows
    ):
        response.update(
            {
                "scope": "nonempty_header_and_first_row_observed",
                "first_row": {
                    "xuid": f"{xuid:016X}",
                    "rank": rank,
                    "gamertag": fields.get("gamertag", ""),
                    "column_count": count,
                    "column_word": parse_integer(fields, "first_column"),
                    "value_type": parse_integer(fields, "first_type"),
                    "value_bits": fields["first_bits"],
                },
            }
        )
    return response


def observe_integer(fields: dict[str, Any], name: str) -> int:
    value = fields.get(name)
    if type(value) is not int or value < 0:
        raise ValueError(f"observe {name} must be a non-negative integer")
    return value


def validate_observe_prefix(
    observation: ObserveResult, request: dict[str, Any]
) -> dict[str, Any]:
    fields = observation.fields
    enum = request["enumeration"]
    required = request["provider"]["required_bytes"]
    base = observe_integer(fields, "buffer_address")
    capacity = observe_integer(fields, "capacity")
    size = observe_integer(fields, "data_size")
    data_hex = fields.get("data_hex")
    if fields.get("schema_version") != 1 or fields.get("status") != "observed":
        raise ValueError("expected an observed schema-1 XamEnumerate result")
    if (
        base != enum["buffer_address"]
        or capacity != enum["buffer_length"]
        or not 8 <= required <= size <= capacity
        or base + capacity > 0x100000000
        or not isinstance(data_hex, str)
        or len(data_hex) != size * 2
        or re.fullmatch(r"[0-9A-Fa-f]+", data_hex) is None
    ):
        raise ValueError("observer address, capacity, or captured size disagrees with the request")
    prefix = bytes.fromhex(data_hex[: required * 2])
    view_count, first_view_ptr = struct.unpack_from(">II", prefix)
    if (
        view_count != enum["view_count"]
        or first_view_ptr != base + 8
        or view_count != observe_integer(fields, "header_view_count")
        or first_view_ptr != observe_integer(fields, "header_first_view_ptr")
        or observe_integer(fields, "header_first_view_offset") != 8
    ):
        raise ValueError("observer prefix header disagrees with the enumerated view")

    result = {
        "status": "provider_prefix_verified",
        "observer_line": observation.line,
        "timestamp_utc": fields["timestamp_utc"],
        "buffer_address": f"0x{base:08X}",
        "capture_capacity": capacity,
        "provider_bytes": required,
        "ignored_capacity_tail_bytes": size - required,
        "prefix_hex": prefix.hex(),
        "view_count": view_count,
        "first_view_ptr": f"0x{first_view_ptr:08X}",
    }
    if required == 8 and view_count == 0 and enum["scope"] == "empty_header_observed":
        result["scope"] = "empty_header_prefix_verified"
        return result
    if required == 24 and view_count == 1 and enum["scope"] == "empty_view_observed":
        view_id, total_rows, returned_rows, rows_ptr = struct.unpack_from(">IIII", prefix, 8)
        if (
            view_id != request["mapping"]["view_id"]
            or view_id != enum["view_id"]
            or total_rows != enum["total_rows"]
            or returned_rows != 0
            or rows_ptr != base + 24
        ):
            raise ValueError("observer empty view disagrees with the provider result")
        result.update(
            {
                "scope": "empty_view_prefix_verified",
                "view_id": view_id,
                "total_rows": total_rows,
                "returned_rows": returned_rows,
                "rows_ptr": f"0x{rows_ptr:08X}",
            }
        )
        return result
    raise ValueError("observer prefix is outside the supported empty-result verification scope")


def bind_observe_result(
    request: dict[str, Any],
    transaction: list[LogEntry],
    begin: LogEntry,
    end: LogEntry,
    observations: list[ObserveResult],
    offset: timezone,
    used_lines: set[int],
) -> dict[str, Any]:
    enum = request["enumeration"]
    if request["candidate_response"]:
        raise ValueError("candidate response cannot establish provider bytes")
    if (
        request["provider"] is None
        or enum is None
        or enum["scope"] not in ("empty_header_observed", "empty_view_observed")
    ):
        raise ValueError("observer binding requires an attributable empty provider enumeration")
    matches = [
        result for result in observations
        if result.fields.get("buffer_address") == enum["buffer_address"]
        and wall_clock_contains(begin.timestamp, end.timestamp, result.timestamp_utc, offset)
        and wall_clock_contains(
            transaction[0].timestamp, transaction[-1].timestamp, result.timestamp_utc, offset
        )
    ]
    if len(matches) != 1:
        raise ValueError(f"expected one observer result matching time and buffer, observed {len(matches)}")
    observation = matches[0]
    if observation.line in used_lines:
        raise ValueError(f"observe line {observation.line} is already bound to another request")
    result = validate_observe_prefix(observation, request)
    used_lines.add(observation.line)
    return result


def summarize_request(entries: list[LogEntry], query: str, image: SpecImage) -> dict[str, Any]:
    start, end = entries[0], entries[-1]
    report: dict[str, Any] = {
        "pid": start.pid, "tid": start.tid, "first_line": start.line, "last_line": end.line,
        "timestamp": start.timestamp, "mapping": None, "request": None, "provider": None,
        "enumeration": None, "candidate_response": False, "issues": [],
    }
    try:
        report["candidate_response"] = any(
            entry.tag == REQUEST_TAG and entry.event == "candidate_response" for entry in entries
        )
        wrapper = QUERY_WRAPPERS[query]
        by_rank = query == "ByRank"
        setter_name = "sub_824B7600" if by_rank else "sub_824B7550"
        setter = one_event(entries, REQUEST_TAG, f"{setter_name}-entry")
        manager_open = one_event(entries, REQUEST_TAG, "sub_824B6DD0-entry")
        request_open = one_event(entries, REQUEST_TAG, "sub_824B6D18-entry")
        request_close = one_event(entries, REQUEST_TAG, "sub_824B6D18-return")
        manager_close = one_event(entries, REQUEST_TAG, "sub_824B6DD0-return")
        wrapper_entry = one_event(entries, REQUEST_TAG, f"{wrapper}-entry")
        wrapper_return = one_event(entries, REQUEST_TAG, f"{wrapper}-return")
        if not (
            start.line < setter.line < manager_open.line < request_open.line
            < wrapper_entry.line < wrapper_return.line < request_close.line
            < manager_close.line < end.line
        ):
            raise ValueError("category, manager, pivot and wrapper events are out of order")
        manager = parse_integer(manager_open.fields, "manager", 16)
        if not manager or any(
            parse_integer(entry.fields, "manager", 16) != manager
            for entry in (request_open, request_close, manager_close)
        ) or parse_integer(setter.fields, "object", 16) != manager:
            raise ValueError("request manager identity changed within one category request")
        selector = parse_integer(start.fields, "r5", 16)
        manager_selector = parse_integer(manager_open.fields, "selector")
        if manager_selector != parse_integer(manager_close.fields, "selector"):
            raise ValueError("manager selector changed within one category request")
        spec = parse_integer(request_open.fields, "spec", 16)
        if any(
            candidate != spec for candidate in (
                parse_integer(wrapper_entry.fields, "spec", 16),
                parse_integer(manager_close.fields, "spec0", 16),
            )
        ):
            raise ValueError("manager and XAM wrapper disagree on the spec pointer")
        mapping = match_spec(image, selector, manager_selector, spec)
        setter_selector = "selector" if by_rank else "mode"
        setter_index = "record_index" if by_rank else "index"
        if (
            parse_integer(setter.fields, setter_selector, 16) != manager_selector
            or parse_integer(setter.fields, setter_index, 16) != mapping["template_index"]
        ):
            raise ValueError("manager setter disagrees with the spec table position")
        report["mapping"] = mapping
        spec_trace = one_event(entries, REQUEST_TAG, "stats_spec", optional=True)
        mapping["spec_bytes_source"] = "static_image_at_runtime_spec_pointer"
        if spec_trace is not None:
            if (
                parse_integer(spec_trace.fields, "spec", 16) != spec
                or spec_trace.fields["spec_bytes"].lower() != mapping["spec_bytes_hex"]
                or not request_open.line < spec_trace.line < wrapper_entry.line
            ):
                raise ValueError("live spec bytes disagree with the verified image record")
            mapping["spec_bytes_source"] = "live_bytes_match_verified_image"
        pivot = parse_integer(wrapper_entry.fields, "rank" if by_rank else "pivot", 10 if by_rank else 16)
        manager_pivot = parse_integer(request_open.fields, "pivot", 16)
        rows = parse_integer(wrapper_entry.fields, "r5", 16)
        if (
            pivot == 0
            or manager_pivot != (0 if by_rank else pivot)
            or parse_integer(wrapper_entry.fields, "r6", 16) != 1
            or rows == 0
        ):
            raise ValueError(f"invalid {query} pivot, rows or stats spec count")
        report["request"] = {
            "query": query,
            "guest_manager": f"0x{manager:08X}",
            "manager_record_index_field": parse_integer(manager_open.fields, "record_index"),
            "ui_filter": parse_integer(start.fields, "r6", 16),
            "pivot": pivot if by_rank else f"{pivot:016X}",
            "max_rows": rows,
            "wrapper_status": parse_integer(wrapper_return.fields, "r3", 16),
        }
        if report["request"]["wrapper_status"] != 0:
            raise ValueError(f"{query} enumerator creation did not return success")

        create = one_event(entries, PROVIDER_TAG, "create", optional=True)
        size = one_event(entries, PROVIDER_TAG, "size", optional=True)
        if create is None or size is None:
            report["issues"].append("local provider create and size pair missing")
        else:
            provider = {
                "by_rank": parse_integer(create.fields, "by_rank"),
                "pivot": parse_integer(create.fields, "pivot", 16),
                "max_rows": parse_integer(create.fields, "rows"),
                "store_active": parse_integer(create.fields, "store") == 1,
                "view_id": parse_integer(size.fields, "view"),
                "requested_column_count": parse_integer(size.fields, "requested_columns"),
                "required_bytes": parse_integer(size.fields, "required"),
                "create_line": create.line,
                "size_line": size.line,
            }
            if (
                not wrapper_entry.line < create.line < size.line < wrapper_return.line
                or provider["by_rank"] != int(by_rank)
                or parse_integer(size.fields, "by_rank") != int(by_rank)
                or provider["pivot"] != pivot
                or provider["max_rows"] != rows
                or not provider["store_active"]
                or provider["view_id"] != mapping["view_id"]
                or provider["requested_column_count"] != len(mapping["requested_columns"])
                or provider["required_bytes"] < 8
            ):
                raise ValueError("provider shape or pivot disagrees with the guest request")
            report["provider"] = provider

        provider_bytes = None
        if report["provider"] is not None and not report["candidate_response"]:
            provider_bytes = report["provider"]["required_bytes"]
        report["enumeration"] = summarize_enumeration(
            entries, wrapper_return, request_close, mapping["view_id"], provider_bytes
        )
    except (KeyError, ValueError) as error:
        report["issues"].append(str(error))
    return report


def summarize_category(
    log: str,
    category: str,
    image: SpecImage,
    observe_log: str | None = None,
    android_offset: timezone = DEFAULT_ANDROID_OFFSET,
) -> dict[str, Any]:
    entries = parse_log(log)
    windows, issues = category_windows(entries, category)
    window_entries = {
        query: [
            entry for entry in entries
            if begin.line < entry.line and (end is None or entry.line < end.line)
        ]
        for query, (begin, end) in windows.items()
    }
    game_pids = {
        entry.pid for captured in window_entries.values() for entry in captured
        if entry.tag == REQUEST_TAG and entry.event == "sub_824D43C8-entry"
    }
    if len(game_pids) > 1:
        issues.append("category requests came from more than one game process")
    queries = {}
    mappings = []
    observations = parse_observe_results(observe_log) if observe_log is not None else None
    observed_lines: set[int] = set()
    for query, (begin, end) in windows.items():
        if len(game_pids) > 1:
            transactions = []
            transaction_issues = ["request parsing suppressed for ambiguous game process"]
        else:
            transactions, transaction_issues = request_transactions(window_entries[query])
        requests = [summarize_request(transaction, query, image) for transaction in transactions]
        if observations is not None:
            for request, transaction in zip(requests, transactions):
                try:
                    if end is None:
                        raise ValueError("observer binding requires a closed window")
                    request["observe_result"] = bind_observe_result(
                        request, transaction, begin, end, observations, android_offset, observed_lines
                    )
                except (KeyError, ValueError) as error:
                    request["observe_result"] = {"status": "unverified", "reason": str(error)}
                    request["issues"].append(f"observe evidence: {error}")
        if not requests:
            transaction_issues.append("no complete category request transaction")
        for request in requests:
            transaction_issues.extend(
                f"line {request['first_line']}: {issue}" for issue in request["issues"]
            )
            if request["mapping"] is not None:
                mappings.append(request["mapping"])
        issues.extend(f"{query}: {issue}" for issue in transaction_issues)
        queries[query] = {
            "window_status": "closed_window" if end is not None else "unclosed_window",
            "marker_lines": [begin.line, end.line if end is not None else None],
            "requests": requests,
            "issues": transaction_issues,
        }
    mapping = None
    if mappings:
        canonical = [
            {key: value for key, value in candidate.items() if key != "spec_bytes_source"}
            for candidate in mappings
        ]
        if any(other != canonical[0] for other in canonical[1:]):
            issues.append("ByRank and ByXuid or repeated requests disagree on the category mapping")
        elif not issues:
            mapping = canonical[0]
    report = {
        "category": category,
        "status": "request_mapping_verified" if mapping else "request_mapping_incomplete",
        "category_binding": "acquisition marker, correlate with the selected UI frame",
        "decoded_image_sha256": image.sha256,
        "mapping": mapping,
        "queries": queries,
        "issues": issues,
        "result_payload_fully_verified": False,
        "wire_valid": False,
        "production_semantics_verified": False,
    }
    if observations is not None:
        report["observe_evidence"] = {
            "scope": "empty_provider_prefixes_only",
            "android_utc_offset": str(android_offset).removeprefix("UTC") or "+00:00",
            "bound_observer_lines": sorted(observed_lines),
        }
    return report


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path, help="marker-bracketed Android logcat threadtime capture")
    parser.add_argument("--category", choices=CATEGORIES, required=True)
    parser.add_argument("--decoded-image", type=Path, default=DEFAULT_DECODED_IMAGE)
    parser.add_argument("--observe-log", type=Path, help="same-run XamEnumerate JSONL evidence")
    parser.add_argument(
        "--android-utc-offset", type=parse_utc_offset, default=DEFAULT_ANDROID_OFFSET,
        metavar="+HH:MM", help="offset of Android threadtime from UTC (default +08:00)",
    )
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        image = load_spec_image(args.decoded_image)
        log = args.log.read_text(encoding="utf-8-sig")
        observe_log = args.observe_log.read_text(encoding="utf-8-sig") if args.observe_log else None
        report = summarize_category(log, args.category, image, observe_log, args.android_utc_offset)
        output = json.dumps(report, indent=2, ensure_ascii=False)
        if args.output is None:
            print(output)
        else:
            args.output.write_text(output + "\n", encoding="utf-8")
            print(f"{report['status']}: {args.category} ({len(report['issues'])} issue(s))")
        return 0 if report["mapping"] else 1
    except (CheckError, OSError, UnicodeError, ValueError, KeyError) as error:
        print(str(error), file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
