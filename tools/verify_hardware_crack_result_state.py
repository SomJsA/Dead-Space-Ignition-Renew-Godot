#!/usr/bin/env python3
"""Fail-closed verifier for Hardware Crack result, retry, fallback and save logs."""

from __future__ import annotations

import argparse
import json
import re
import sys
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable


STATE_NAMES = {
    1: "State_Startup",
    2: "State_TitleScreen",
    3: "State_Frontend",
    4: "State_GameBridge",
    5: "State_GameManager_Load",
    6: "State_Setup",
    7: "State_WaitingToStart",
    8: "State_GameIntro",
    9: "State_GamePlaying",
    10: "State_Results",
    11: "State_Exit",
    12: "State_Restart",
    13: "State_FE_Bridge",
    14: "State_GamePaused",
    15: "State_CleanupGame",
    16: "State_GameEndMenu",
    17: "State_HWCIntro",
    18: "State_HWCSelectCell",
    19: "State_HWCPlaceMirror",
    20: "State_HWCRotatePiece",
    21: "State_HWCDeletePiece",
    22: "State_HWCPlaceHardwareComponent",
    23: "State_HWCPlaceReceiver",
    24: "State_HWCPlaceOmniReceiver",
    25: "State_HWCPlaceLaser",
    26: "State_HWCLevelComplete",
    27: "State_HWCPlaceProjector",
    28: "State_HWCPlaceCapacitor",
    29: "State_HWCPlaceAutoReflector",
    30: "State_HWCPlaceHardwareDoubleComponent",
    31: "State_HWCLoadFile",
}

COMPLETION_CALLERS = {0x82482110, 0x82482124}
SCHEMA_VERSION = 2

STATE_EVENT_RE = re.compile(
    r"event=state owner=([0-9A-Fa-f]{8}) event=(\d+)"
    r"(?:\s+name=([^\s]+))?\s+caller=([0-9A-Fa-f]{8})"
)
COMPLETION_REVOKE_RE = re.compile(
    r"event=completion_revoke owner=([0-9A-Fa-f]{8}) caller=([0-9A-Fa-f]{8})"
)
SNAPSHOT_RE = re.compile(
    r"Hardware Crack shadow (?:sampled|published) generation=(\d+) "
    r"sequence=(\d+) scene=([0-9A-Fa-f]{8}) owner=([0-9A-Fa-f]{8}) "
    r"grid=(\d+)x(\d+) player=(\d+) updates=(\d+)"
)
RECEIVER_RE = re.compile(r"(\d+),(\d+):(\d+):([01])")
ACTIVE_456_RE = re.compile(r"active_4_5_6=(\d+)/(\d+)")
ACTIVE_1314_RE = re.compile(r"active_13_14=(\d+)/(\d+)")
POWER_RE = re.compile(
    r"state owner=([0-9A-Fa-f]{8}) .*?power=(-?(?:\d+(?:\.\d*)?|\.\d+))(?:\s|$)"
)
OWNER_RE = re.compile(r"\bowner=([0-9A-Fa-f]{8})\b")
SCRIPT_PATH_RE = re.compile(r"Script path staged=(\d) readable=(\d) path=(.+)")
LEVEL_IDENTITY_RE = re.compile(
    r"Level identity accepted=1 reason=ok .*?generation=(\d+) path=(.+)"
)
SAVE_EVENT_RE = re.compile(
    r"(?:HLEIG-SAVE-TRACE|HLEIG-SAVE)[^\n]*event=([A-Za-z0-9_]+)"
)
SAVE_HASH_RE = re.compile(r"^([0-9A-Fa-f]{64})\s+(.+?)\s*$")


@dataclass(frozen=True)
class StateEvent:
    line_index: int
    owner: int
    state_id: int
    caller: int
    logged_name: str | None

    @property
    def name(self) -> str:
        return STATE_NAMES.get(self.state_id, "State_Unknown")

    @property
    def completion_caller(self) -> bool:
        return self.caller in COMPLETION_CALLERS


@dataclass
class SnapshotEvidence:
    line_index: int = 0
    owner: int = 0
    generation: int = 0
    sequence: int = 0
    width: int = 0
    height: int = 0
    receivers: list[dict[str, int]] = field(default_factory=list)
    active_4_5_6: tuple[int, int] = (0, 0)
    active_13_14: tuple[int, int] = (0, 0)

    def as_dict(self) -> dict:
        return {
            "owner": f"{self.owner:08X}",
            "line_index": self.line_index,
            "generation": self.generation,
            "sequence": self.sequence,
            "grid": [self.width, self.height],
            "receivers": self.receivers,
            "active_4_5_6": {
                "active": self.active_4_5_6[0],
                "total": self.active_4_5_6[1],
            },
            "active_13_14": {
                "active": self.active_13_14[0],
                "total": self.active_13_14[1],
            },
        }


@dataclass(frozen=True)
class PowerSample:
    line_index: int
    owner: int
    value: float


def _state_event(index: int, match: re.Match[str]) -> StateEvent:
    return StateEvent(
        line_index=index,
        owner=int(match.group(1), 16),
        state_id=int(match.group(2)),
        logged_name=match.group(3),
        caller=int(match.group(4), 16),
    )


def parse_log_files(
    paths: Iterable[Path], failure_markers: Iterable[str] = ()
) -> dict:
    events: list[StateEvent] = []
    completion_revokes: list[dict] = []
    snapshots: list[SnapshotEvidence] = []
    script_paths: list[str] = []
    level_generations: dict[str, list[int]] = defaultdict(list)
    powers: list[PowerSample] = []
    level_identities: list[dict] = []
    save_events: list[str] = []
    fallback_events: list[dict] = []
    requested_failure_markers = [marker for marker in failure_markers if marker]
    matched_failure_markers: list[str] = []

    line_index = 0
    for path in paths:
        with path.open("r", encoding="utf-8", errors="replace") as handle:
            for raw_line in handle:
                line = raw_line.rstrip("\r\n")
                line_index += 1

                for marker in requested_failure_markers:
                    if marker not in matched_failure_markers and (
                        marker.casefold() in line.casefold()
                    ):
                        matched_failure_markers.append(marker)

                match = STATE_EVENT_RE.search(line)
                if match:
                    events.append(_state_event(line_index, match))

                match = COMPLETION_REVOKE_RE.search(line)
                if match:
                    completion_revokes.append(
                        {
                            "line_index": line_index,
                            "owner": int(match.group(1), 16),
                            "caller": int(match.group(2), 16),
                        }
                    )

                match = SNAPSHOT_RE.search(line)
                if match:
                    snapshot = SnapshotEvidence(
                        line_index=line_index,
                        generation=int(match.group(1)),
                        sequence=int(match.group(2)),
                        owner=int(match.group(4), 16),
                        width=int(match.group(5)),
                        height=int(match.group(6)),
                    )
                    receivers_match = re.search(r"\breceivers=([^ ]+)", line)
                    if receivers_match and receivers_match.group(1) != "none":
                        snapshot.receivers = [
                            {
                                "column": int(item.group(1)),
                                "row": int(item.group(2)),
                                "type": int(item.group(3)),
                                "active": int(item.group(4)),
                            }
                            for item in RECEIVER_RE.finditer(receivers_match.group(1))
                        ]
                    active_456 = ACTIVE_456_RE.search(line)
                    if active_456:
                        snapshot.active_4_5_6 = (
                            int(active_456.group(1)),
                            int(active_456.group(2)),
                        )
                    active_1314 = ACTIVE_1314_RE.search(line)
                    if active_1314:
                        snapshot.active_13_14 = (
                            int(active_1314.group(1)),
                            int(active_1314.group(2)),
                        )
                    snapshots.append(snapshot)

                match = SCRIPT_PATH_RE.search(line)
                if match and int(match.group(1)):
                    script_paths.append(match.group(3))

                match = LEVEL_IDENTITY_RE.search(line)
                if match:
                    generation = int(match.group(1))
                    path = match.group(2)
                    level_generations[path].append(generation)
                    level_identities.append(
                        {
                            "line_index": line_index,
                            "generation": generation,
                            "path": path,
                        }
                    )

                match = POWER_RE.search(line)
                if match:
                    powers.append(
                        PowerSample(
                            line_index=line_index,
                            owner=int(match.group(1), 16),
                            value=float(match.group(2)),
                        )
                    )

                match = SAVE_EVENT_RE.search(line)
                if match:
                    save_events.append(match.group(1))

                if (
                    re.search(r"Ticket rejected .*phase=fallback", line)
                    or "phase=fallback" in line
                ):
                    owner_match = OWNER_RE.search(line)
                    fallback_events.append(
                        {
                            "line_index": line_index,
                            "owner": (
                                int(owner_match.group(1), 16)
                                if owner_match
                                else None
                            ),
                            "kind": (
                                "ticket-rejected-phase-fallback"
                                if "Ticket rejected" in line
                                else "phase-fallback"
                            ),
                        }
                    )

    completion_events = [
        event
        for event in events
        if event.state_id == 26 and event.completion_caller
    ]
    completion_revoke_after_event = any(
        revoke["owner"] == event.owner
        and revoke["caller"] == event.caller
        and revoke["line_index"] > event.line_index
        for event in completion_events
        for revoke in completion_revokes
    )
    known_owners = {snapshot.owner for snapshot in snapshots}
    restart_events = [
        event
        for event in events
        if event.state_id == 12
        and (not known_owners or event.owner in known_owners)
    ]
    retry_generations = {
        path: sorted(set(generations))
        for path, generations in level_generations.items()
        if len(set(generations)) > 1
    }
    positive_powers = [
        sample.value for sample in powers if sample.value > 0.0
    ]
    return {
        "line_count": line_index,
        "state_events": events,
        "completion_events": completion_events,
        "completion_revokes": completion_revokes,
        "completion_revoke_after_event": completion_revoke_after_event,
        "restart_events": restart_events,
        "snapshots": snapshots,
        "script_paths": script_paths,
        "level_generations": dict(level_generations),
        "level_identities": level_identities,
        "retry_generations": retry_generations,
        "powers": powers,
        "positive_powers": positive_powers,
        "save_events": save_events,
        "fallback_events": fallback_events,
        "matched_failure_markers": matched_failure_markers,
    }


def parse_frame_gates(path: Path | None) -> dict:
    if path is None:
        return {
            "provided": False,
            "records": 0,
            "hardware_crack_records": 0,
            "hardware_crack_passes": 0,
            "last_hardware_crack_ok": False,
        "last_record_ok": False,
            "failed_records": 0,
            "latest_hardware_crack": None,
        }

    records: list[dict] = []
    failed_records = 0
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        for raw_line in handle:
            if not raw_line.strip():
                continue
            try:
                record = json.loads(raw_line)
            except json.JSONDecodeError:
                failed_records += 1
                continue
            records.append(record)
            if not record.get("ok", False):
                failed_records += 1

    hardware = [
        record
        for record in records
        if record.get("mode") == "hardware-crack-board"
    ]
    latest = hardware[-1] if hardware else None
    return {
        "provided": True,
        "records": len(records),
        "hardware_crack_records": len(hardware),
        "hardware_crack_passes": sum(
            1 for record in hardware if record.get("ok", False)
        ),
        "last_hardware_crack_ok": bool(latest and latest.get("ok", False)),
        "last_record_ok": bool(records and records[-1].get("ok", False)),
        "failed_records": failed_records,
        "latest_hardware_crack": latest,
    }


def parse_save_hashes(path: Path | None) -> dict[str, str]:
    if path is None:
        return {}
    hashes: dict[str, str] = {}
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        for raw_line in handle:
            match = SAVE_HASH_RE.match(raw_line.rstrip("\r\n"))
            if not match:
                continue
            name = match.group(2).replace("\\", "/").split("/")[-2:]
            hashes["/".join(name)] = match.group(1).lower()
    return hashes


def evaluate_save(
    before_path: Path | None,
    after_path: Path | None,
    save_events: list[str],
) -> dict:
    before = parse_save_hashes(before_path)
    after = parse_save_hashes(after_path)
    common = sorted(set(before) & set(after))
    changed = [name for name in common if before[name] != after[name]]
    unchanged = [name for name in common if before[name] == after[name]]
    manager_events = [
        event
        for event in save_events
        if event.startswith("frontend_save")
        or event.startswith("manager_")
        or event in {"create_after", "read_after"}
    ]
    payload_changed = any(name.endswith("vt3_save.bin") for name in changed)
    return {
        "before_files": len(before),
        "after_files": len(after),
        "common_files": common,
        "changed_files": changed,
        "unchanged_files": unchanged,
        "manager_events": manager_events,
        "payload_changed": payload_changed,
        "save_progress_candidate": bool(
            before and after and common and payload_changed and manager_events
        ),
    }


def receiver_gate(snapshot: SnapshotEvidence | None) -> dict:
    if snapshot is None:
        return {
            "ready": False,
            "group_4_5_6_active": 0,
            "group_4_5_6_total": 0,
            "group_13_14_active": 0,
            "group_13_14_total": 0,
            "source": "missing",
        }

    detailed_456 = [
        receiver
        for receiver in snapshot.receivers
        if receiver["type"] in (4, 5, 6)
    ]
    detailed_1314 = [
        receiver
        for receiver in snapshot.receivers
        if receiver["type"] in (13, 14)
    ]
    if detailed_456 or detailed_1314:
        active_456 = sum(receiver["active"] for receiver in detailed_456)
        active_1314 = sum(receiver["active"] for receiver in detailed_1314)
        total_456 = len(detailed_456)
        total_1314 = len(detailed_1314)
        source = "receivers"
    else:
        active_456, total_456 = snapshot.active_4_5_6
        active_1314, total_1314 = snapshot.active_13_14
        source = "active_counts"

    group_456_ready = total_456 > 0 and active_456 == total_456
    group_1314_ready = total_1314 > 0 and active_1314 == total_1314
    return {
        "ready": group_456_ready or group_1314_ready,
        "group_4_5_6_active": active_456,
        "group_4_5_6_total": total_456,
        "group_13_14_active": active_1314,
        "group_13_14_total": total_1314,
        "source": source,
    }


def _public_event(event: StateEvent) -> dict:
    return {
        "owner": f"{event.owner:08X}",
        "id": event.state_id,
        "name": event.name,
        "logged_name": event.logged_name,
        "caller": f"{event.caller:08X}",
        "completion_caller": event.completion_caller,
    }


def _snapshot_for_event(
    event: StateEvent, snapshots: list[SnapshotEvidence]
) -> SnapshotEvidence | None:
    matching = [snapshot for snapshot in snapshots if snapshot.owner == event.owner]
    if not matching:
        return None
    before = [snapshot for snapshot in matching if snapshot.line_index <= event.line_index]
    if before:
        return max(before, key=lambda snapshot: snapshot.line_index)
    return min(matching, key=lambda snapshot: snapshot.line_index)


def _power_for_event(
    event: StateEvent, powers: list[PowerSample]
) -> list[PowerSample]:
    matching = [sample for sample in powers if sample.owner == event.owner]
    after = [sample for sample in matching if sample.line_index >= event.line_index]
    return after or matching


def _matching_revoke(
    event: StateEvent, completion_revokes: list[dict]
) -> dict | None:
    for revoke in completion_revokes:
        if (
            revoke["owner"] == event.owner
            and revoke["caller"] == event.caller
            and revoke["line_index"] > event.line_index
        ):
            return revoke
    return None


def _retry_after_event(
    event: StateEvent,
    identities: list[dict],
    known_owners: set[int],
) -> bool:
    if event.owner not in known_owners:
        return False
    before = [
        item for item in identities
        if item["line_index"] < event.line_index
    ]
    after = [
        item for item in identities
        if item["line_index"] > event.line_index
    ]
    for candidate in after:
        same_path_before = [
            item["generation"]
            for item in before
            if item["path"] == candidate["path"]
        ]
        if same_path_before and candidate["generation"] > max(same_path_before):
            return True
    return False


def verify(
    log_paths: Iterable[Path],
    frame_gate_path: Path | None = None,
    save_before_path: Path | None = None,
    save_after_path: Path | None = None,
    expect: str = "auto",
    failure_markers: Iterable[str] = (),
) -> dict:
    log_paths = list(log_paths)
    marker_list = [marker for marker in failure_markers if marker]
    evidence = parse_log_files(log_paths, marker_list)
    frame_gate = parse_frame_gates(frame_gate_path)
    save = evaluate_save(
        save_before_path, save_after_path, evidence["save_events"]
    )
    matched_failure_markers = evidence["matched_failure_markers"]

    event26_recorded = bool(evidence["completion_events"])
    frame_guard_passed = bool(
        frame_gate["provided"]
        and frame_gate["hardware_crack_passes"] > 0
        and frame_gate["last_hardware_crack_ok"]
        and frame_gate["last_record_ok"]
    )
    visual_guard_passed = bool(
        frame_gate["provided"] and frame_gate["last_record_ok"]
    )
    known_owners = {snapshot.owner for snapshot in evidence["snapshots"]}
    retry_candidate = any(
        _retry_after_event(
            event,
            evidence["level_identities"],
            known_owners,
        )
        for event in evidence["restart_events"]
    )
    bound_results: list[dict] = []
    for event in evidence["completion_events"]:
        revoke = _matching_revoke(event, evidence["completion_revokes"])
        snapshot = _snapshot_for_event(event, evidence["snapshots"])
        receiver_evidence = receiver_gate(snapshot)
        power_samples = _power_for_event(event, evidence["powers"])
        positive_power_seen = any(
            sample.value > 0.0 for sample in power_samples
        )
        stable_positive_power = any(
            sample.value > 0.5 for sample in power_samples
        )
        if (
            revoke is not None
            and snapshot is not None
            and receiver_evidence["ready"]
            and stable_positive_power
            and frame_guard_passed
        ):
            bound_results.append(
                {
                    "event": event,
                    "revoke": revoke,
                    "snapshot": snapshot,
                    "receiver": receiver_evidence,
                    "power": power_samples,
                }
            )

    success = bool(bound_results)
    guest_completion_revoke = bool(bound_results)
    latest_bound = bound_results[-1] if bound_results else None
    latest_snapshot_object = (
        latest_bound["snapshot"]
        if latest_bound is not None
        else (
            _snapshot_for_event(
                evidence["completion_events"][-1],
                evidence["snapshots"],
            )
            if evidence["completion_events"]
            else (evidence["snapshots"][-1] if evidence["snapshots"] else None)
        )
    )
    receiver_evidence = (
        latest_bound["receiver"]
        if latest_bound is not None
        else receiver_gate(latest_snapshot_object)
    )
    bound_power_values = (
        [sample.value for sample in latest_bound["power"]]
        if latest_bound is not None
        else []
    )
    positive_power_seen = bool(bound_power_values and any(
        value > 0.0 for value in bound_power_values
    ))
    stable_positive_power = bool(bound_power_values and any(
        value > 0.5 for value in bound_power_values
    ))
    fallback_after_result = any(
        fallback["owner"] == event.owner
        and fallback["line_index"] > revoke["line_index"]
        for event in evidence["completion_events"]
        for revoke in [
            _matching_revoke(event, evidence["completion_revokes"])
        ]
        if revoke is not None
        for fallback in evidence["fallback_events"]
    )
    failure_observed = bool(matched_failure_markers)

    if success:
        verdict = "success"
    elif retry_candidate:
        verdict = "retry_candidate"
    elif event26_recorded:
        verdict = "completion_missing_gate"
    else:
        verdict = "no_result"

    expected_ok = True
    expectation_reason = ""
    if expect == "success":
        expected_ok = success
        expectation_reason = (
            "" if success else
            "success requires event 26 from 82482110/82482124, "
            "completion revoke, active receiver group, stable positive power, "
            "and a passing final Hardware Crack frame gate"
        )
    elif expect == "retry":
        expected_ok = retry_candidate and frame_guard_passed
        expectation_reason = (
            "" if expected_ok else
            "retry requires State_Restart=12 or a same-path generation "
            "advance, plus a passing final Hardware Crack frame gate"
        )
    elif expect == "failure":
        expected_ok = failure_observed and visual_guard_passed
        expectation_reason = (
            "" if expected_ok else
            "no dedicated Hardware Crack failure state is proven; "
            "provide --failure-marker from an observed guest UI/log and "
            "a passing final visual gate"
        )
    elif expect == "fallback":
        expected_ok = fallback_after_result and visual_guard_passed
        expectation_reason = (
            "" if expected_ok else
            "fallback requires a result event followed by completion revoke "
            "and an observed phase=fallback/ticket-rejected marker plus "
            "a passing final visual gate"
        )

    latest_snapshot = (
        latest_snapshot_object.as_dict()
        if latest_snapshot_object is not None
        else None
    )
    public_events = [
        _public_event(event) for event in evidence["state_events"][-32:]
    ]
    report = {
        "schema_version": SCHEMA_VERSION,
        "files": {
            "logs": [str(path) for path in log_paths],
            "frame_gates": (
                str(frame_gate_path) if frame_gate_path is not None else None
            ),
            "save_before": (
                str(save_before_path) if save_before_path is not None else None
            ),
            "save_after": (
                str(save_after_path) if save_after_path is not None else None
            ),
        },
        "log_evidence": {
            "line_count": evidence["line_count"],
            "state_events": public_events,
            "completion_events": [
                _public_event(event)
                for event in evidence["completion_events"]
            ],
            "completion_revoke_after_event": guest_completion_revoke,
            "restart_events": [
                _public_event(event)
                for event in evidence["restart_events"]
            ],
            "retry_generations": evidence["retry_generations"],
            "script_paths": evidence["script_paths"][-8:],
            "latest_snapshot": latest_snapshot,
            "receiver_gate": receiver_evidence,
            "power": {
                "samples": len(evidence["powers"]),
                "negative_or_zero_ignored": sum(
                    1 for sample in evidence["powers"] if sample.value <= 0.0
                ),
                "first_positive": (
                    bound_power_values[0]
                    if bound_power_values and bound_power_values[0] > 0.0
                    else None
                ),
                "last_positive": (
                    bound_power_values[-1]
                    if bound_power_values and bound_power_values[-1] > 0.0
                    else None
                ),
                "bound_owner_samples": [
                    {
                        "owner": f"{sample.owner:08X}",
                        "line_index": sample.line_index,
                        "value": sample.value,
                    }
                    for sample in (
                        latest_bound["power"] if latest_bound is not None else []
                    )
                ],
                "stable_positive_seen": stable_positive_power,
                "exhaustion_is_failure_proof": False,
            },
            "fallback_markers": sorted(
                {event["kind"] for event in evidence["fallback_events"]}
            ),
            "fallback_events": evidence["fallback_events"][-16:],
            "failure_markers": {
                "requested": marker_list,
                "matched": matched_failure_markers,
            },
        },
        "frame_gate": frame_gate,
        "save_evidence": save,
        "classification": {
            "event26_recorded": event26_recorded,
            "guest_completion_revoke": guest_completion_revoke,
            "bound_result_count": len(bound_results),
            "frame_guard_passed": frame_guard_passed,
            "visual_guard_passed": visual_guard_passed,
            "receiver_gate_ready": receiver_evidence["ready"],
            "stable_positive_power": stable_positive_power,
            "success": success,
            "retry_candidate": retry_candidate,
            "failure_observed": failure_observed,
            "fallback_after_result": fallback_after_result,
            "save_progress_candidate": save["save_progress_candidate"],
            "event26_is_save_proof": False,
            "event26_alone_is_result_proof": False,
            "power_is_result_proof": False,
            "verdict": verdict,
        },
        "expectation": {
            "expected": expect,
            "ok": expected_ok,
            "reason": expectation_reason,
        },
        "ok": expected_ok,
    }
    return report


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Verify Hardware Crack result/retry gates without treating "
            "actions, power, or save hashes as completion proof."
        )
    )
    parser.add_argument(
        "--log",
        action="append",
        required=True,
        type=Path,
        help="logcat or filtered log file; repeat for multiple files",
    )
    parser.add_argument("--frame-gates", type=Path)
    parser.add_argument("--save-before", type=Path)
    parser.add_argument("--save-after", type=Path)
    parser.add_argument(
        "--expect",
        choices=("auto", "success", "retry", "failure", "fallback"),
        default="auto",
    )
    parser.add_argument(
        "--failure-marker",
        action="append",
        default=[],
        help="observed guest failure text; repeat as needed",
    )
    parser.add_argument("--json-out", type=Path)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    report = verify(
        log_paths=args.log,
        frame_gate_path=args.frame_gates,
        save_before_path=args.save_before,
        save_after_path=args.save_after,
        expect=args.expect,
        failure_markers=args.failure_marker,
    )
    encoded = json.dumps(report, indent=2, sort_keys=True)
    if args.json_out:
        args.json_out.parent.mkdir(parents=True, exist_ok=True)
        args.json_out.write_text(encoded + "\n", encoding="utf-8")
    print(encoded)
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
