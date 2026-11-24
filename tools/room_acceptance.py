"""Collect an internal Android room capture and compare it with the Windows seat."""
import argparse
from itertools import zip_longest
import json
from pathlib import Path
import re
import subprocess
import sys
import time


PACKAGE = "com.hleig.xbox360.internal"
AUDIT_NAME = re.compile(r"[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\.txt")
MODES = ("trace-route", "system-override", "hardware-crack")


def adb(*arguments):
    result = subprocess.run(["adb", *arguments], check=True, capture_output=True,
                            text=True, encoding="utf-8", errors="replace", timeout=20)
    return result.stdout


def device(serial):
    active = []
    for line in adb("devices", "-l").splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[1] == "device":
            active.append(parts[0])
    if serial is None and len(active) == 1:
        return active[0]
    if serial in active:
        return serial
    if not active:
        raise ValueError("No authorized ADB device is connected")
    raise ValueError("Select a connected device with --serial")


def arm(serial):
    target = ("-s", device(serial), "shell")
    package = adb(*target, "dumpsys", "package", PACKAGE)
    version = re.search(r"^\s*versionName=([^\s]+-audit)\s*$", package, re.MULTILINE)
    if not version:
        raise ValueError("The Android room audit build is not installed")
    activities = adb(*target, "dumpsys", "activity", "activities")
    if re.search(r"(?:mResumedActivity|topResumedActivity).*DeadSpaceIgnitionActivity", activities):
        raise ValueError("End the current game before arming the next room capture")
    adb(*target, "input", "keyevent", "223")
    for _ in range(5):
        power = adb(*target, "dumpsys", "power")
        if re.search(r"mWakefulness=(?:Asleep|Dozing)\b", power):
            break
        time.sleep(.2)
    else:
        raise ValueError("ADB could not verify that the idle device screen is off")
    battery = adb(*target, "dumpsys", "battery")
    fields = dict(re.findall(r"^\s*(level|scale|temperature):\s*(\d+)\s*$", battery, re.MULTILINE))
    level, scale, temperature = (int(fields.get(key, "0")) for key in ("level", "scale", "temperature"))
    if not scale or "temperature" not in fields:
        raise ValueError("ADB did not return the battery level and temperature")
    if 100 * level <= 5 * scale or temperature >= 450:
        raise ValueError("Battery conditions are outside the test limits")
    adb(*target, "run-as", PACKAGE, "mkdir", "-p", "files")
    adb(*target, "run-as", PACKAGE, "touch", "files/room-audit.next")
    return {"version": version[1], "armed": True, "screen_off": True,
            "battery_percent": 100 * level / scale, "battery_celsius": temperature / 10}


def pull(serial, capture, output, *, board=False, actors=False):
    if not AUDIT_NAME.fullmatch(capture):
        raise ValueError("Use the audit filename reported under HLEIG-ROOM-AUDIT")
    target = device(serial)
    if board:
        capture += ".board"
    elif actors:
        capture += ".actors"
    command = ["adb", "-s", target, "exec-out", "run-as", PACKAGE,
               "cat", f"files/room-audit/{capture}"]
    with output.open("xb") as stream:
        try:
            subprocess.run(command, stdout=stream, stderr=subprocess.PIPE, check=True, timeout=30)
            if not stream.tell():
                raise ValueError("The Android frame capture is empty")
        except (subprocess.SubprocessError, ValueError):
            stream.close()
            output.unlink()
            raise
    return {"android_capture": capture, "file": str(output), "bytes": output.stat().st_size}


def frame_records(path, mode):
    state_pattern = re.compile("[0-9a-f]{8}") if mode == "trace-route" else re.compile("[0-9a-f]{64}")
    state_width = 16 if mode == "trace-route" else 1
    paired_input = re.compile("[0-9a-f]{48}")
    with path.open("rt", encoding="ascii") as stream:
        for frame, line in enumerate(stream):
            words = line.split()
            if (len(words) != 2 + state_width or words[0] != str(frame)
                    or not paired_input.fullmatch(words[1])
                    or any(not state_pattern.fullmatch(value) for value in words[2:])):
                raise ValueError(f"{path.name} has an invalid or nonconsecutive frame at index {frame}")
            yield words[1], words[2:]


def completed_round(path, mode, room_id=None, round_number=None):
    with path.open(encoding="utf-8") as stream:
        events = [json.loads(line) for line in stream]
    rounds = {}
    for event in events:
        if not isinstance(event, dict):
            raise ValueError("The room journal contains an invalid record")
        if event.get("event") != "room-state" or event.get("mode") != mode:
            continue
        room, number = event["room_id"], event["round"]
        if (room_id is not None and room != room_id) or (round_number is not None and number != round_number):
            continue
        rounds.setdefault((room, number), []).append(event)
    finished = [(key, records) for key, records in rounds.items()
                if any((event["end"] or {}).get("reason") == "finished" for event in records)]
    if len(finished) != 1:
        raise ValueError("The journal must identify one finished room and round. Use --room-id and --round if needed.")

    (room, number), records = finished[0]
    loaded = [event for event in records if event["operation"] == "loaded"]
    reports = [event for event in records if event["operation"] == "finish"]
    end = next(event["end"] for event in records if (event["end"] or {}).get("reason") == "finished")
    digests = {event["report"]["initial_state"] for event in loaded}
    reported_results = {(event["report"]["frame"], event["report"]["winner"], event["report"]["state_hash"])
                        for event in reports}
    started = any(event["operation"] == "start" and event["ready"] == [1, 2]
                  and event["phase"] == "loading" for event in records)
    ran_from_zero = any(event["phase"] == "running" and event["next_frame"] == 0
                        and event["loaded"] == [1, 2] for event in loaded)
    if (not started or not ran_from_zero or len(digests) != 1 or len(reported_results) != 1
            or {event["slot"] for event in loaded} != {1, 2} or {event["slot"] for event in reports} != {1, 2}):
        raise ValueError("The journal lacks matching load and finish reports from both seats")
    (frame, winner, state_hash), = reported_results
    if frame != end.get("frame") or winner != end.get("winner"):
        raise ValueError("The reported result differs from the server's completed round")
    levels = {event["level"] for event in loaded + reports}
    if len(levels) != 1:
        raise ValueError("The loaded and completed level differ")
    return {"room_id": room, "round": number, "level": levels.pop(),
            "initial_state": digests.pop(), "finish_frame": frame, "winner": winner, "state_hash": state_hash}


def compare(windows, android, mode, finish_frame=None):
    if windows.samefile(android):
        raise ValueError("Windows and Android captures must be separate files")
    counts = {"windows": 0, "android": 0}
    paired = input_differences = gameplay_differences = auxiliary_only = 0
    first_difference = None
    auxiliary = {7, 15} if mode == "trace-route" else set()
    for frame, (left, right) in enumerate(zip_longest(frame_records(windows, mode),
                                                      frame_records(android, mode))):
        counts["windows"] += left is not None
        counts["android"] += right is not None
        if left is None or right is None:
            continue
        paired += 1
        inputs_differ = left[0] != right[0]
        different = [index for index, (a, b) in enumerate(zip(left[1], right[1])) if a != b]
        gameplay_changed = any(index not in auxiliary for index in different)
        input_differences += inputs_differ
        gameplay_differences += gameplay_changed
        auxiliary_only += bool(different) and not gameplay_changed
        if first_difference is None and (inputs_differ or gameplay_changed):
            first_difference = {"frame": frame, "paired_input_differs": inputs_differ,
                                "state_fields": different}
    through_finish = (None if finish_frame is None else
                      counts["windows"] == counts["android"] == finish_frame + 1)
    consistent = (paired > 0 and counts["windows"] == counts["android"]
                  and not input_differences and not gameplay_differences and through_finish is not False)
    return {"mode": mode, "frames": counts, "paired_frames": paired,
            "different_input_pairs": input_differences, "gameplay_differences": gameplay_differences,
            "auxiliary_only_differences": auxiliary_only, "first_mismatch": first_difference,
            "reported_finish_frame": finish_frame, "both_captures_reach_reported_finish": through_finish,
            "consistent": consistent}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("arm").add_argument("--serial")
    copy = commands.add_parser("pull")
    copy.add_argument("--serial")
    copy.add_argument("--capture", required=True)
    sidecar = copy.add_mutually_exclusive_group()
    sidecar.add_argument("--board", action="store_true", help="Pull the board sidecar")
    sidecar.add_argument("--actors", action="store_true", help="Pull the System Override actor sidecar")
    copy.add_argument("--out", required=True, type=Path)
    match = commands.add_parser("compare")
    match.add_argument("--windows", required=True, type=Path)
    match.add_argument("--android", required=True, type=Path)
    match.add_argument("--mode", choices=MODES, required=True)
    finish = match.add_mutually_exclusive_group()
    finish.add_argument("--finish-frame", type=int)
    finish.add_argument("--events", type=Path)
    match.add_argument("--room-id")
    match.add_argument("--round", type=int)
    args = parser.parse_args()
    try:
        if args.command == "arm":
            result = arm(args.serial)
        elif args.command == "pull":
            result = pull(args.serial, args.capture, args.out, board=args.board, actors=args.actors)
        else:
            if args.finish_frame is not None and args.finish_frame < 0:
                raise ValueError("The reported finish frame must be nonnegative")
            if args.events is None and (args.room_id is not None or args.round is not None):
                raise ValueError("Specify --events to select a room or round")
            receipt = (completed_round(args.events, args.mode, args.room_id, args.round)
                       if args.events else None)
            result = compare(args.windows, args.android, args.mode,
                             receipt["finish_frame"] if receipt else args.finish_frame)
            if receipt:
                result["server_receipt"] = receipt
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(2, f"{error}\n")
    print(json.dumps(result, indent=2))
    return 0 if result.get("consistent", True) else 1


if __name__ == "__main__":
    sys.exit(main())
