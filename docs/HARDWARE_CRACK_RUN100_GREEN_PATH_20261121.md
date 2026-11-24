# Hardware Crack Run 100: green-path hypothesis

Date: 2026-11-21 (Asia/Hong_Kong)

## Scope

Run 100 tested the shortest static mirror path inferred from the
`Hack_1_3.crack` laser and receiver records. It used only the normal save and
virtual XInput. No game data, save payload or guest result field was modified.

The run required a passing Hardware Crack frame gate before the first action.
Every action was followed by another frame-gate check.

## Sequence

Starting from guest cursor `(5,4)`, the run sent:

```text
A
DPAD_DOWN; A
DPAD_LEFT x4; A; A; A
DPAD_UP x4; A
DPAD_RIGHT x2; A; A; A
```

The resulting player-mirror cells were:

| Runtime cell | Final state |
| --- | --- |
| `(5,4)` | type 2, owner 0 |
| `(5,5)` | type 2, owner 0 |
| `(1,5)` | type 2, owner 0 |
| `(1,1)` | type 2, owner 0 |
| `(3,1)` | type 2, owner 0 |

Placement and rotation were accepted through events 19 and 20. The cursor
movement also matched one graph step per D-pad command after the first
movement sample.

## Result

The receiver state remained:

```text
3,3:4:0;1,7:5:0
```

No receiver became active. There was no event 26 completion, no event 12
restart and no changed save hash. The verifier classified the run as
`no_result`, not success or proven failure.

The final Hardware Crack frame gate passed. Twenty-one Hardware Crack frame
records passed and three transient board-transition records failed before the
stable board. The three failed attempts were rejected by the mandatory game
frame gate and are not counted as rendering evidence.

## What This Invalidates

The previously proposed static 45-degree mirror angles do not activate the
green receiver. Since all five mirror cells were present in the live snapshot,
the failure cannot be attributed to a missing placement or D-pad coordinate.
The remaining explanations are:

1. the initial rotation state or A rotation increment is different;
2. the mirror's effective direction is stored in a field not yet decoded;
3. the reflected beam does not follow the assumed 45/135 discretization;
4. a fixed component or level rule blocks the proposed path;
5. the double-sided mirror does not behave as the simple single-path model.

Do not repeat the same sequence.

## Telemetry Correction

The first `occupied=` implementation appended the cell list before the
receiver-group counters. Android's per-line log limit truncated the tail of
long snapshots, so `active_4_5_6` and `active_13_14` were missing even though
the receiver list was complete.

The ordering is now:

```text
receivers + active_4_5_6/active_13_14 + occupied
```

This keeps the result-relevant counters inside the log line. The detailed
occupied list can still be truncated near its tail; the authoritative full
board remains the in-process snapshot.

## Cleanup

The runner restored the baseline APK, matched both save hashes, stopped the
game and confirmed `mScreenState=OFF`. Peak observed battery temperature was
23.7 C.

## Evidence

- [Timeline](../../HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-100-hwc-green-path/timeline.txt)
- [Device log](../../HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-100-hwc-green-path/route.logcat.txt)
- [Result gate](../../HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-100-hwc-green-path/result-gate.json)
- [Frame gates](../../HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-100-hwc-green-path/frame-gates.jsonl)
- [First mirror placement](../../HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-100-hwc-green-path/action-19-A.jpg)
