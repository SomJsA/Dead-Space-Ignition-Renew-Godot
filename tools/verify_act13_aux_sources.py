"""Verify the original draw provenance recorded during the instrumented Act 13 route."""
import argparse
from collections import Counter
from hashlib import sha256
import json
from pathlib import Path
import re

CHANNELS = ("components", "flares", "mirrors", "cabinet")
TRACE = re.compile(
    r"HLEIG-HWC-AUX:\s+revision=(\d+) session=(\d+) generation=(\d+) update=(\d+)"
    + "".join(rf" {name}=(\d+)/(\d+)/([SMU-])" for name in CHANNELS)
    + r"$"
)
CATEGORIES = {"S": "matched", "M": "different_or_mixed", "U": "unresolved", "-": "absent"}

HOST_TRACE = re.compile(
    r"HLEIG_ACT13_HOST_EXCHANGE generation=(\d+) update=(\d+) current=(\d+) "
    r"swap=(\d+) component=(\d+) applied=(\d+)$"
)


def verify_host(lines, first, last):
    sources = {}
    for line in lines:
        match = TRACE.search(line)
        if not match:
            continue
        revision, session, generation, update = map(int, match.groups()[:4])
        if revision:
            statuses = match.groups()[6::3]
            provenance = (session, generation, update, statuses)
            if revision in sources and sources[revision] != provenance:
                raise ValueError(f"Conflicting origins for native exchange {revision}")
            sources[revision] = provenance

    matched = 0
    fallback = 0
    delayed = 0
    maximum_lag = 0
    for line in lines[first:last + 1]:
        if "HLEIG_ACT13_HOST_EXCHANGE" not in line:
            continue
        match = HOST_TRACE.search(line)
        if match is None:
            raise ValueError("Unrecognized host exchange row")
        generation, update, current, revision, expected, applied = map(int, match.groups())
        if not revision:
            fallback += 1
            continue
        # Native logging can run just after the host copies the published packet.
        session, source_generation, source_update, statuses = sources[revision]
        if not session or (generation, update) != (source_generation, source_update):
            raise ValueError(f"Host exchange {revision} chose a different original update")
        if any(status not in ("S", "-") for status in statuses):
            raise ValueError(f"Host exchange {revision} has unverified auxiliary channels")
        if expected != applied:
            raise ValueError(f"Host exchange {revision} did not apply component revision {expected}")
        lag = current - update
        if not 0 <= lag <= 4:
            raise ValueError(f"Host exchange {revision} is outside the four-step presentation window")
        matched += 1
        delayed += lag > 0
        maximum_lag = max(maximum_lag, lag)
    if not matched or not delayed:
        raise ValueError("The route did not exercise a delayed, matched host exchange")
    return {"matched": matched, "fallback": fallback, "delayed": delayed, "maximum_lag": maximum_lag}


def verify(route, *, check_host=False):
    receipt = json.loads((route / "verification.json").read_text(encoding="utf-8"))
    raw = (route / "logcat.txt").read_bytes()
    lines = raw.decode("utf-8", errors="replace").splitlines()
    first = lines.index(receipt["present_logic_start"])
    last = lines.index(receipt["present_logic_end"], first + 1)
    identities = set()
    channel_stats = {name: Counter({category: 0 for category in CATEGORIES.values()}) for name in CHANNELS}
    unknown_swaps = 0
    trace_count = 0
    for line in lines[first:last + 1]:
        if "HLEIG-HWC-AUX:" not in line:
            continue
        match = TRACE.search(line)
        if match is None:
            raise ValueError("Unrecognized auxiliary provenance row")
        revision, session, generation, update = map(int, match.groups()[:4])
        trace_count += 1
        if update:
            if not session or not generation:
                raise ValueError("A sourced update has no session or generation")
            identities.add((session, generation, update))
        else:
            unknown_swaps += 1
        for index, name in enumerate(CHANNELS):
            sourced, draws, status = match.groups()[4 + index * 3:7 + index * 3]
            sourced, draws = int(sourced), int(draws)
            if not 0 <= sourced <= draws or (status == "-") != (draws == 0):
                raise ValueError(f"Invalid provenance counts for {name}")
            if status == "S" and (sourced != draws or not update):
                raise ValueError(f"Incomplete provenance reported as matching for {name}")
            stats = channel_stats[name]
            stats[CATEGORIES[status]] += 1
            stats["sourced_draws"] += sourced
            stats["total_draws"] += draws
            if status in "MU":
                stats.setdefault("first_unmatched_particle_revision", revision)
    if not trace_count or not identities:
        raise ValueError("No sourced auxiliary trace in the active route")
    report = {
        "gameplay_input_count": len(receipt["replayed_actions"]),
        "observed_swaps_with_particles": trace_count,
        "distinct_sourced_updates": len(identities),
        "particle_swaps_without_source": unknown_swaps,
        "channels": {name: dict(stats) for name, stats in channel_stats.items()},
        "logcat_sha256": sha256(raw).hexdigest(),
    }
    if check_host:
        report["host"] = verify_host(lines, first, last)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("route", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--verify-host", action="store_true", help="Check host exchanges against native swap provenance")
    args = parser.parse_args()
    try:
        report = verify(args.route, check_host=args.verify_host)
    except (KeyError, OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    args.output.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report))


if __name__ == "__main__":
    main()
