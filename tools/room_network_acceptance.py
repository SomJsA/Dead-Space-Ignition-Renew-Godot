"""Run an isolated HLEIG service with controllable conditions for room acceptance."""

import argparse
from dataclasses import dataclass, field
from ipaddress import IPv4Address, IPv4Network
import json
from pathlib import Path
import secrets
import sys
from threading import Lock
from time import monotonic, sleep


TEST_NETWORKS = tuple(IPv4Network(network) for network in
                      ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"))


@dataclass
class Round:
    observed: tuple = ()
    spikes: set = field(default_factory=set)
    dropped_finishes: set = field(default_factory=set)
    outage_started: float | None = None
    outage_finished: bool = False
    rejected_inputs: int = 0
    rejected_controls: int = 0


class RoomNetworkAcceptance:
    def __init__(self, dispatch, api_error, emit, *, stress, outage_seat, outage_controls=False,
                 clock=monotonic, delay=sleep):
        self.dispatch = dispatch
        self.api_error = api_error
        self.emit = emit
        self.stress = stress
        self.outage_seat = outage_seat
        self.outage_controls = outage_controls
        self.clock = clock
        self.delay = delay
        self.started = clock()
        self.rounds = {}
        self.lock = Lock()

    def event(self, action, room, round_number, **data):
        self.emit(dict(event=action, room_id=room, round=round_number,
                       elapsed_ms=round(1000 * (self.clock() - self.started)), **data))

    def before(self, operation, payload, seat):
        if not self.stress or operation not in {"inputs", "pause", "resume", "control-applied", "state"}:
            return
        key = payload.get("room_id"), payload.get("round")
        known_round = isinstance(key[0], str) and type(key[1]) is int
        if operation != "inputs":
            if self.outage_controls and operation != "state" and seat == self.outage_seat:
                with self.lock:
                    current = self.rounds.get(key) if known_round else None
                    if (current is not None and current.outage_started is not None
                            and self.clock() - current.outage_started < 4):
                        current.rejected_controls += 1
                        if current.rejected_controls == 1:
                            self.event("control-outage-rejected", *key, slot=seat, operation=operation)
                        raise self.api_error(503, "acceptance_control_outage", "controlled interruption")
            self.delay((100 + round(self.clock() * 1000 + 13 * seat) % 31) / 1000)
            return
        after = payload.get("after")
        if type(after) is not int:
            return
        extra_ms = 130 + ((after + 2) * (13 if seat == 1 else 17) + 23 * (seat - 1)) % 50
        with self.lock:
            # Only a previously authenticated request can establish a known round.
            round_state = self.rounds.get(key) if known_round else None
            if round_state is not None:
                now = self.clock()
                if after >= 120 and seat not in round_state.spikes:
                    round_state.spikes.add(seat)
                    extra_ms += 550
                    self.event("latency-spike", *key, slot=seat, after=after, injected_ms=extra_ms)
                if seat == self.outage_seat and not round_state.outage_finished:
                    if after >= 240 and round_state.outage_started is None:
                        round_state.outage_started = now
                        self.event("input-outage-start", *key, slot=seat, after=after)
                    if round_state.outage_started is not None:
                        duration = now - round_state.outage_started
                        if duration < 4:
                            round_state.rejected_inputs += 1
                            raise self.api_error(503, "acceptance_input_outage", "controlled interruption")
                        round_state.outage_finished = True
                        self.event("input-outage-end", *key, slot=seat, duration_ms=round(duration * 1000),
                                   rejected_inputs=round_state.rejected_inputs,
                                   rejected_controls=round_state.rejected_controls)
        self.delay(extra_ms / 1000)

    def __call__(self, operation, platform, device, payload):
        request_seat = 2 if "guest_key" in payload else 1
        self.before(operation, payload, request_seat)
        with self.lock:
            state = self.dispatch(operation, platform, device, payload)
            key = state["room_id"], state["round"]
            round_state = self.rounds.setdefault(key, Round())
            control = state["control"]
            mark = (state["phase"], control["sequence"] if control else None)
            changed = mark != round_state.observed
            round_state.observed = mark
            if changed or operation not in {"inputs", "state"}:
                players = state["players"]
                report = {}
                if operation == "loaded":
                    report = {"initial_state": payload["initial_state"]}
                elif operation in {"control-applied", "finish"}:
                    report = {name: payload[name] for name in ("frame", "state_hash")}
                    if operation == "finish":
                        report["winner"] = payload["winner"]
                    else:
                        report["sequence"] = payload["sequence"]
                self.event("room-state", *key, operation=operation, slot=state["slot"], mode=state["mode"],
                           level=state["level"], phase=state["phase"], next_frame=state["next_frame"],
                           ready=[p["slot"] for p in players if p["ready"]],
                           loaded=[p["slot"] for p in players if p["loaded"]],
                           control=control, end=state["end"], report=report)
            if self.stress and operation == "finish" and state["slot"] not in round_state.dropped_finishes:
                round_state.dropped_finishes.add(state["slot"])
                self.event("finish-response-lost", *key, slot=state["slot"], frame=payload["frame"])
                raise self.api_error(503, "acceptance_lost_reply", "finish was committed before reply loss")
            return state


def serve(args):
    address = IPv4Address(args.bind)
    if not any(address in network for network in TEST_NETWORKS):
        raise ValueError("Use one explicit loopback or private IPv4 address for the isolated test")
    server_root = args.server_root.resolve(strict=True)
    if not (server_root / "hleig_private/http_server.py").is_file():
        raise ValueError("Point --server-root to the extracted HLEIG server archive")
    sys.path.insert(0, str(server_root))
    from hleig_private import ApiError, LeaderboardStore, PrivateStatsApplication, PrivateStatsServer

    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    token = secrets.token_hex(32)
    app = PrivateStatsApplication(LeaderboardStore(output / "test-scores.sqlite3"))
    with PrivateStatsServer((str(address), args.port), app, token) as server:
        with (output / "room-events.jsonl").open("x", encoding="utf-8", buffering=1) as events:
            def emit(event):
                events.write(json.dumps(event, separators=(",", ":")) + "\n")

            server.rooms.dispatch = RoomNetworkAcceptance(server.rooms.dispatch, ApiError, emit,
                                                           stress=args.stress, outage_seat=args.outage_seat,
                                                           outage_controls=args.outage_controls)
            token_path = output / "test-api-token.txt"
            with token_path.open("x", encoding="ascii") as stream:
                stream.write(token + "\n")
            try:
                print(f"http://{address}:{server.server_port}", flush=True)
                server.serve_forever()
            finally:
                token_path.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--server-root", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", default=8787, type=int)
    parser.add_argument("--stress", action="store_true")
    parser.add_argument("--outage-seat", default=2, choices=(1, 2), type=int)
    parser.add_argument("--outage-controls", action="store_true")
    try:
        serve(parser.parse_args())
    except KeyboardInterrupt:
        pass
    except (OSError, ValueError) as error:
        parser.exit(2, f"{error}\n")


if __name__ == "__main__":
    main()
