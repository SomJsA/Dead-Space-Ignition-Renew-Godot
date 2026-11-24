# Hardware Crack result, retry, progress, and save gates

Date: 2026-11-21 (Asia/Hong_Kong)

This is a read-only reverse-engineering and local verification pass. No ADB
command was run and no Android experiment was performed.

## 1. Bottom line

The only confirmed Hardware Crack success signal is event `26`,
`State_HWCLevelComplete`, when it is submitted from return PC `82482110` or
`82482124`.

The evidence must be combined:

```text
guest event 26 + exact completion caller
  + same-owner completion revoke
  + an all-active receiver group (types 4/5/6 or 13/14)
  + a stable positive power sample
  + a passing Hardware Crack frame gate
= success gate
```

Event `26` alone is not enough. An action event (`19`, `20`, `21`, or `27`), a
placed cell, a receiver counter, positive or negative power, a save hash change,
or a frame render also does not prove level success.

No dedicated Hardware Crack failure state is known. `State_Restart` id `12` is a
retry candidate only. If it is observed, it is still necessary to show that the
same scene/level was rebuilt and that the final frame gate passed.

## 2. Confirmed state and field evidence

`sub_82484410` maps the state namespace `1..31`. The exact Hardware Crack portion
is:

| ID | Name | Decoded string address |
| ---: | --- | --- |
| 17 | `State_HWCIntro` | `0x820E6F0C` |
| 18 | `State_HWCSelectCell` | `0x820E6F1C` |
| 19 | `State_HWCPlaceMirror` | `0x820E6F30` |
| 20 | `State_HWCRotatePiece` | `0x820E6F48` |
| 21 | `State_HWCDeletePiece` | `0x820E6F60` |
| 22 | `State_HWCPlaceHardwareComponent` | `0x820E6F78` |
| 23 | `State_HWCPlaceReceiver` | `0x820E6F98` |
| 24 | `State_HWCPlaceOmniReceiver` | `0x820E6FB0` |
| 25 | `State_HWCPlaceLaser` | `0x820E6FCC` |
| 26 | `State_HWCLevelComplete` | `0x820E6FE0` |
| 27 | `State_HWCPlaceProjector` | `0x820E6FF8` |
| 28 | `State_HWCPlaceCapacitor` | `0x820E7010` |
| 29 | `State_HWCPlaceAutoReflector` | `0x820E7028` |
| 30 | `State_HWCPlaceHardwareDoubleComponent` | `0x820E7044` |
| 31 | `State_HWCLoadFile` | `0x820E706C` |

The generic retry candidate is id `12`, `State_Restart` (`0x820E6EB0`).

The event hook reads `r4` before `sub_8246C680` or `sub_82485050`. Therefore the
state/event ID is not inferred from a following snapshot: it is the argument
the guest is about to submit. The return PC distinguishes the completion path
from the other state submissions.

| Observable | Address/decoding | Valid use | False-positive risk |
| --- | --- | --- | --- |
| State/event ID | `r4` at pre-`8246C680` / pre-`82485050`; log `event=state` | `26` success candidate; `12` retry candidate | Most IDs are action transitions, not a level result |
| Completion caller | `lr` in the same hook | Require `82482110` or `82482124` for event `26` | Event `26` with another caller is not this result path |
| Board mode | `u32(owner+0x0C)` | Diagnostic only | Observed `0`/`1`; it is not the state table |
| Local active flag | `u8(owner+0xC44)` | Diagnostic only | Run 98 proved `active44=0` does not block real actions |
| Power-like value | `f32(owner+0xB6C)`; log `power=` | Baseline and drain trend | Initial samples can be negative/uninitialized; never a result gate |
| Completion helper gate | `sub_82461AE0(owner+1264, mode)` return | Explains why event `26` can be reached | Generic helper; do not log every unrelated caller as result |
| Completion timer/gate | `f32(owner+2924)` | Secondary gate before event `26` | Not yet named; do not call it failure or success by itself |
| Cell type | `u32(cell+0x64)` | Identify cells and receiver groups | Type number alone is not activation |
| Receiver active | `u8(cell+0x89)` | Count active types `4/5/6` and `13/14` | Active cells can be incomplete or disconnected; event `26` remains authority |
| Component list | `owner+1264+0x0C` begin, `+0x10` end | Read order and group membership | Pointer bounds must be checked |
| Receiver group selector | `u8(u32(owner+1264+0x20)+0x9D)` | Non-zero selects `13/14`; zero selects `4/5/6` | Mode evidence, not a result |
| Level generation | accepted `sub_82477D38`, or direct board load | Detect rebuild/re-entry candidate | Same path can also be a normal next attempt; not automatically failure |
| Save manager state | `u32(manager+0x24/+0x28)` | Save-flow progress | Not level result |
| Save activity | `frontend_save_*`, `manager_pump_*`, `create_*`, `read_*` | Confirm a save flow occurred | A log event alone does not prove bytes changed |
| Save payload hash | `vt3_save.bin` SHA-256 | Confirm persisted payload changed | Hash change alone does not prove a valid save/load |
| Script save opcode | true script opcode `0x22`; historical interpreter probe only | Identify a save request if a future trace emits it | A generic `opcode=22` movie line is not a save request |
| Frame gate | `frame-gates.jsonl` | Check visual integrity | A transient pre-board failure can be retried; final board record must pass |

## 3. Existing Run 98 evidence

Run 98 is evidence for actions and telemetry, not a result:

```text
generation=3
path_hash=75923D56665FA004
grid=10x8
receivers=3,3:4:0;1,7:5:0
event 19 then four event 20 submissions
event 26: none
event 12: none
power: 599.983 -> 593.518
save hashes before/after: unchanged
frame gate: two early board failures, then seven passing board records
```

The first power samples were negative (`-1.767` through `-4.233`) before the
stable positive value appeared. They must be excluded from any depletion or
failure calculation.

The save trace emitted real manager/readiness/create/read events, but the save
payload and header hashes did not change. That is a valid read/bridge
observation, not save progression.

The true save opcode `0x22` is documented by the historical saveflow probe, but
Run 98 did not emit a true-opcode record. Do not count the unrelated
`HLEIG-MOVIE ... opcode=22` line as save evidence.

## 4. Read-only telemetry extension

`host_scene_hardware_crack.*` now exposes:

- the frozen state-name table for ids `1..31`;
- a pure active-cell summary for types `0..15`;
- grouped active counts for receiver types `4/5/6` and `13/14`.

The summary is derived only from an existing immutable host snapshot. It does
not read additional guest pointers and does not write guest state.

`HLEIG-HWC-SHADOW: event=state` now includes `name=State_...`.

`Hardware Crack shadow` now includes:

```text
active_4_5_6=<active>/<total>
active_13_14=<active>/<total>
```

These counters are evidence for the helper's input, not a success gate.

## 5. Natural failure and retry experiment

This experiment is intentionally not executed in this pass.

### 5.1 Preconditions

1. Require battery above 5%, temperature below 45 C, and an already verified
   game-data/save snapshot.
2. Keep the screen awake only while capturing an active checkpoint. Turn it off
   while waiting, reading logs, or pausing the experiment; end with the display
   confirmed off.
3. Start from the verified Act 13 save and the normal package.
4. Enable `debug.hleig.hardware_crack_probe=1` and
   `debug.hleig.save_trace=1`.
5. Record SHA-256 hashes for both `vt3_save.bin` and `SaveGame.header`.
6. Reach the 10x8 Hardware Crack board through normal title/menu input.
7. Require a passing `hardware-crack-board` frame gate before starting.
8. Record the initial snapshot: generation, owner, path hash, receiver list,
   `cell+0x89` values, and the first positive power sample.

Do not modify a guest field, save file, action byte, level path, or XInput
sample. Do not construct a fake failure.

### 5.2 Natural incomplete-board attempt

1. Place a legal but deliberately incomplete set of components using only
   injected controller input.
2. Keep the title foreground and observe for a bounded window of at least
   180 seconds or the first explicit guest result.
3. Capture frames and logs at each state/receiver change.
4. If event `12` appears, treat it as `retry_candidate` only after recording:

   ```text
   event=state event=12 name=State_Restart
   a new accepted level generation or a new sub_82477D38 build
   the same path or an explicitly different path
   a subsequent passing board frame gate
   ```

5. If neither event `26` nor event `12` appears, classify the attempt as
   `no_result`; do not call a timeout, a low power reading, or a rejected action
   a proven failure.
6. If the game visibly exposes a failure/retry prompt, record that UI marker as
   well. For success and retry, event evidence remains mandatory. Because no
   dedicated failure state exists, an actual guest failure prompt plus a
   passing visual gate is the only accepted local failure observation; a
   timeout, low power, or rejected action alone never qualifies.

### 5.3 Success arm

1. Complete the board through normal input.
2. Require `event=state event=26` with caller `82482110` or `82482124`.
3. Require the same-owner `event=completion_revoke`.
4. Continue to the normal post-level transition and capture the first autosave.
5. Only report save progression when all three are present:

   ```text
   frontend_save_start / manager_pump evidence
   a changed vt3_save.bin payload hash
   a valid save/load read or a subsequent Continue transition
   ```

### 5.4 Save and fallback checks

After the event, compare the two save hashes. A changed payload without a save
manager boundary is not enough. A save manager event without a changed payload
is not enough. Require a clean game frame through the transition.

If a host lease was active, verify that completion revoke or fallback happened
before the save/frame transition. A `Ticket rejected ... phase=fallback` or
equivalent phase transition is fallback evidence. The final frame gate must
show either the expected board state or the expected non-board path; a black,
washed-out, or missing board is a failure of the host experiment.

## 6. Repeatable log verification

Run:

```bash
python3 tools/verify_hardware_crack_result_state.py \
  --log route.logcat.txt \
  --log action.log.txt \
  --frame-gates frame-gates.jsonl \
  --save-before save-before.txt \
  --save-after save-after.txt \
  --expect auto \
  --json-out result-gate.json
```

Supported fail-closed expectations:

```text
auto      classify what is actually proven
success   event 26 + completion caller/revoke + active receiver group
          + stable positive power + passing final board gate
retry     event 12 for a known board owner + later same-path generation
          advance + passing board gate
failure   observed --failure-marker + passing final visual gate
fallback  result revoke + fallback marker + passing final visual gate
```

The verifier also treats these as non-proofs:

- `event=19`, `event=20`, `event=21`, or `event=27` alone;
- event `26` without receiver activation and stable positive power;
- `active44=0` or `mode12=0` alone;
- negative startup power or a positive-to-lower power trend alone;
- a changed save hash without a save manager event;
- a passing generic frame gate without a Hardware Crack board gate;
- a final board gate failure after an otherwise matching event.

## 7. Tests

The following passed locally:

```text
Hardware Crack C++ tests: all passed
verify_hardware_crack_result_state.py: 16/16 passed
python3 -m py_compile: passed
```

The verifier was also replayed against Run 98. It produced:

```text
verdict=no_result
event26=false
retry_candidate=false
receiver_gate=false (types 4/5/6: 0/2 active)
stable_positive_power=true (599.983 -> 593.518)
final hardware-crack-board gate=true
save_progress_candidate=false
```

That is the correct classification for the observed action-only run.

## 8. 2026-11-21 verifier hardening

The verifier now binds result evidence instead of taking independent global
extrema:

- event 26, completion revoke, receiver snapshot and power samples must share
  the same owner; the snapshot must be a real immutable Hardware Crack
  snapshot;
- the final frame-gate record and the final Hardware Crack board record must
  both pass, so a later transition/black-frame failure rejects success;
- retry requires a `State_Restart=12` for a known board owner and a later
  same-path generation advance; event 12 alone is only a candidate;
- fallback requires a `phase=fallback` event with the same owner strictly
  after the matching completion revoke. `completion_revoke` itself is no
  longer a fallback marker.

The verifier schema is now `2`. Local regression coverage includes
cross-owner success rejection, final transition failure rejection, retry
without a generation advance, and completion-revoke-only fallback rejection.
