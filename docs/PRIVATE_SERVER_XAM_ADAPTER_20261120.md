# Test-only XAM stats adapter: 2026-11-20

> 2026-11-21 independent review: the title allocates with a `52/28` capacity
> formula, while the actual result consumer advances by `48`-byte rows and
> `24`-byte columns. The candidate now follows the consumer stride; no
> non-empty producer capture exists yet, so `wire_valid` remains `false`.
> See `private-server/REVIEW_20261121.md` and `docs/LEADERBOARD_CONSUMER_RE_20261121.md`.

## Result

A runnable, independent semantic adapter now exists under:

```text
private-server/hleig_private/adapter/
```

It translates the title's observed XAM stats requests into calls against the
local private stats service:

```text
XMsgStartIORequest(app=0xFB, message=0x000B0021)
  -> 28-byte read request
  -> guest XUID array and 136-byte stats specs
  -> local HTTP read-stats call
  -> opt-in candidate result encoder
  -> guest result buffer write

XMsgStartIORequest(app=0xFB, message=0x000B0025 / 0x000B0026)
  -> natural 24-byte write/flush request
  -> 12-byte view headers and 48-byte columns
  -> local HTTP write-stats or flush-stats call
```

The adapter is not production SDK behavior. The result encoder is disabled by
default and retains `wire_valid=false` until a same-process title capture
confirms the consumer bytes.

## Historical patch audit

`patches/rexglue-android-leaderboard-provider.patch` remains the reference for
the 24-byte write and 28-byte read entry points. Its `48/24/32` result layout is
not the final contract: the row stride `48` and column stride `24` are correct,
but the 32-byte appended gamertag is superseded by an inline 16-byte slot.
The generated title's `52/28` arithmetic is a capacity upper bound, not the
consumer stride.

Audit command:

```powershell
python private-server/tools/audit_historical_provider_patch.py
```

Observed on 2026-11-20:

```text
patch SHA256: F8FAEC8C557E7546157C7E59716D2F1D889F6DF11707C19F7A7EC35DC48769D8
forward git apply --check against baseline SDK: 0
reverse git apply --check against patched SDK: 0
leaderboard_stats_core.h: byte-for-byte match
leaderboard_stats_core.cpp: byte-for-byte match
leaderboard_store.h: byte-for-byte match
leaderboard_store.cpp: byte-for-byte match
private-server game-contract ABI/result manifest: match
historical result layout intentionally superseded: yes
overall: PASS
```

The wire requests still agree on:

| Item | Value |
| --- | ---: |
| Read request | 28 bytes |
| Write/flush request | 24 bytes |
| Stats spec | 136 bytes |
| Write view header | 12 bytes |
| Write column | 48 bytes |

The result layout evidence is split:

| Item | Value |
| --- | ---: |
| Result header | 8 bytes |
| Result view header | 16 bytes |
| Capacity arithmetic row | 52 bytes (upper bound only) |
| Capacity arithmetic column | 28 bytes (upper bound only) |
| Consumer row stride | 48 bytes |
| Consumer column stride | 24 bytes |
| Inline gamertag | candidate 16-byte slot; encoding unverified |
| Title result capacity | 2664 bytes |

The generated `XUserReadStats` wrapper computes the capacity bound:

```text
8 + 16 * views + 52 * rows + 28 * columns * rows
```

The actual consumer layout size is:

```text
8 + 16 * views + 48 * rows + 24 * columns * rows
```

## Deliberate differences from the historical provider

The adapter is a test boundary around the current SQLite/HTTP service, not a
copy of the historical in-process persistence backend. Five differences are
intentional:

1. `num_views == 0` remains a successful no-op, matching the historical XAM
   provider. No HTTP call is made.
2. Structurally invalid views, columns, pointers and non-finite doubles fail
   closed. The historical provider skipped invalid entries in some cases; that
   is too ambiguous for a network compatibility boundary.
3. The SQLite service rejects an empty `views` array. The adapter handles the
   historical zero-view request before calling it.
4. The response encoder is an explicit game-contract candidate. The adapter
   never reports a successful read until its complete encoded result has been
   written to the guest buffer.
5. The historical appended-gamertag layout is replaced by a candidate
   `48/24` consumer layout with an inline 16-byte gamertag slot. The title's
   `52/28` arithmetic remains an allocation upper bound rather than a stride.

## Error and fallback contract

There is no fallback to the old SDK stub behavior. An empty successful result
is not fabricated when the service is unavailable.

| Condition | Adapter status | Guest result |
| --- | --- | ---: |
| Valid write/read/flush | `success` | `0x00000000` |
| Zero-view write | `no_op` | `0x00000000` |
| Bad ABI, pointer, count or value | `invalid_request` | `87` |
| Candidate layout not enabled | `candidate_layout_disabled` | `1627` |
| Candidate result exceeds buffer | `insufficient_buffer` | `122` |
| Bearer authentication rejected | `backend_unauthorized` | `5` |
| HTTP timeout | `backend_timeout` | `1627` |
| Connection failure | `backend_unreachable` | `1627` |
| Malformed/rejected service response | `backend_protocol_error` or `backend_rejected` | `1627` |
| Candidate encoder/data invalid | `candidate_result_invalid` or `backend_protocol_error` | `1627` |

Default timeout is one second and is configurable. The HTTP backend accepts
plain HTTP loopback only unless non-loopback access is explicitly enabled.
HTTPS is rejected by this layer; it does not implement Xbox LIVE TLS,
certificates or signatures.

For an overlapped XAM call, the test-only host hook must preserve platform
semantics:

- the native `XMsgStartIORequest` return may remain `997` once accepted;
- completion result is `AdapterResult.guest_result`;
- a failed completion must not be converted into success;
- synchronous call sites return `AdapterResult.guest_result` directly.

## Candidate result layout

`candidate_layout_manifest()` returns:

```text
layout id:       hleig-xam-stats-game-v3
layout status:   consumer-layout-candidate
wire valid:      false
capacity:        2664
byte order:      big endian
pointer base:    guest result buffer address
capacity formula:  8 + 16 * views + 52 * rows + 28 * columns * rows
encoded formula:   8 + 16 * views + 48 * rows + 24 * columns * rows
```

Candidate guest layout. The byte widths are verified; the field placement below
is not yet wire-valid:

```text
results header:
  +0  u32 view count
  +4  u32 guest pointer to first view

view header:
  +0  u32 view id
  +4  u32 total view rows
  +8  u32 returned rows
  +12 u32 guest pointer to a contiguous row array

row header:
  +0  u64 XUID
  +8  u32 rank
  +12 u32 padding (`padding_12`, not semantic flags)
  +16 i64 rating, neutral for the current rank path
  +24 char gamertag[16], UTF-8 with a terminating zero
  +40 u32 column count
  +44 u32 guest pointer to first column

column:
  +0  u16 column id
  +2  6 bytes padding
  +8  u8 value type
  +9  7 bytes padding
  +16 u64 raw value bits
```

For a view with `N` returned rows, the trailing payload is:

```text
XUSER_STATS_ROW rows[N]       contiguous, 48 bytes each
columns[row 0][column_count]  trailing, 24 bytes each
columns[row 1][column_count]  trailing, 24 bytes each
...
```

Each row's `+44` pointer addresses its own trailing column block. Therefore
`pRows + 48` is the second row header, not the first row's columns.

The game's own 2664-byte size calculation proves only the capacity bound, while
the generated consumer proves the 48/24 stride and field placement. A same-process
post-`XamEnumerate` capture is required before marking the bytes wire-valid.

## Test-only hook design

No SDK file was modified. The compileable observation boundary now exists in
`private-server/native-hook/`. Any integration must be built from an isolated
SDK checkout and guarded by both:

```text
compile-time: HLEIG_XAM_OBSERVE_TEST_ONLY
runtime:      debug.hleig.xam_observe=1 and output path
```

When either guard is absent, the original XAM dispatch path must run unchanged.

The hook belongs at the `app == 0xFB` dispatch boundary and has the following
inputs:

```text
message
request guest address
request length
overlapped guest address
guest memory read/write callbacks
local XUID
private stats base URL/token from explicit test environment
```

Capture mode should first be observation-only. It records the request and all
dereferenced guest ranges without changing the returned XAM bytes. Response
mode is a separate runtime flag and is only allowed after the capture layout is
verified.

The Python capture contract is `CaptureSink`; the file implementation is
`JsonlCaptureSink`. Each event includes:

- app and message;
- raw 28-byte or 24-byte request;
- request and overlapped guest addresses when supplied by the hook;
- dereferenced memory ranges and SHA-256 hashes;
- semantic request and response;
- adapter status and guest result;
- optional candidate layout id and full candidate bytes.

## Required same-process capture

The following steps are documentation only. No Android device was accessed in
this task.

1. Build an isolated test-only hook with the two guards above and
   `HLEIG_XAM_STATS_CAPTURE_MODE=observe`.
2. Enter each leaderboard read path and trigger a local score write if the test
   flow permits it.
3. Capture `0xB0021`, `0xB0025`, the write-view records, the 136-byte spec and
   the post-`XamEnumerate` consumer state.
4. Keep the title's 2664-byte result buffer and dump the complete bytes after
   the adapter writes them but before title consumption mutates anything.
5. Replay the capture through the Python semantic adapter against a disposable
   SQLite database.
6. Compare non-empty row count, XUID, gamertag, rank, column ids, value bits and
   guest pointers.
7. Enable response mode only if the game renders the expected row without
   visual, state-machine or save anomalies.

Do not infer success from a `997` return alone. The completion result, buffer
contents and consumer behavior all need to agree.

## Files

```text
private-server/hleig_private/adapter/__init__.py
private-server/hleig_private/adapter/models.py
private-server/hleig_private/adapter/backend.py
private-server/hleig_private/adapter/candidate_results.py
private-server/hleig_private/adapter/capture.py
private-server/hleig_private/adapter/dispatcher.py
private-server/tests/test_xam_adapter.py
private-server/tools/audit_historical_provider_patch.py
private-server/tools/audit_evidence.py
private-server/tools/validate_observe_capture.py
private-server/native-hook/
private-server/REVIEW_20261121.md
```

## Validation

```powershell
python private-server/tools/audit_historical_provider_patch.py
python -m unittest private-server.tests.test_xam_adapter -v
python -m unittest discover -s private-server/tests -v
```

Focused adapter result after the P2/P3 fail-closed pass:

```text
Ran 92 private-server tests
OK
```

The focused suite covers:

- 24-byte natural write ABI and rejection of the old 20-byte shape;
- 28-byte read request and guest XUID/spec dereference;
- zero-view historical no-op;
- finite-double validation;
- candidate manifest, big-endian pointers and row/column fields;
- direct encoder enforcement of 10 views, 1..64 non-zero unique columns,
  `padding_12`, and the 15-byte ASCII gamertag plus NUL boundary;
- the title's `52/28` capacity formula and the consumer's `48/24` record stride;
- u16 column id at `+0`, u8 type at `+8`, and inline 16-byte gamertag slot;
- default-disabled candidate layout;
- insufficient-buffer behavior and no partial window in tests;
- timeout, auth, malformed response and XUID acknowledgement failures;
- JSONL capture serialization;
- real loopback HTTP write-then-read integration.

The service tests also verify explicit ascending/descending reads and that an
XUID-filtered query retains the row's global rank rather than reranking the
filtered subset.

## Remaining blockers and risks

1. The game is not wired to this adapter. The current APK still uses the
   in-process XAM runtime and cannot call the Python adapter directly.
2. The consumer-layout encoder is still opt-in until a non-empty producer capture
   verifies the exact bytes written by the title.
3. Category selector pairs and view ids `13..20` are still not mapped to the
   four UI labels.
4. The duration unit for the double `Best Time` value is unresolved.
5. The current service records one synthetic local gamertag per XUID write; it
   is not an Xbox LIVE profile provider.
6. No Xbox LIVE certificate, signature, token or HTTPS emulation is implemented.
7. Response-mode integration must be test-only and isolated; changing default
   SDK behavior remains out of scope.
