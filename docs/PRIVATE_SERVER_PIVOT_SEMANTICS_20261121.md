# Private Stats Enumerator Pivot Semantics (2026-11-21)

## Result

`XUserCreateStatsEnumerator` uses the same `pivot` parameter for two
different selector types:

- `by_rank=1`: `pivot` is a one-based rank start.
- `by_rank=0`: `pivot` is a non-zero XUID selector.

The existing private server applied `pivot` only when `by_rank` was true.
That made a ByXuid enumerator return the first rows instead of rows starting
at the selected XUID's global rank.

## Evidence

Generated title call sites pass a 64-bit value to the common enumerator:

```text
sub_824B6D18
  pivot != 0 -> sub_8214CC48, by_rank=0
  pivot == 0 -> sub_8214CBE8, by_rank=1, rank=current-user index + 1
```

See `projects/ds_ignition/generated/default/ds_ignition_recomp.11.cpp`
around `0x824B6D18`.

The independent XLiveLessness declarations distinguish the wrappers by name
and argument type:

```text
XUserCreateStatsEnumeratorByRank(title, rank_start, ...)
XUserCreateStatsEnumeratorByXuid(title, enumeration_xuid_pivot, ...)
```

See `_tmp_xlln_20261115/xlivelessness/xlive/xfuncs.hpp:455-459` and the wrapper
implementations in `xuser.cpp:2316-2344`. The ByXuid wrapper rejects a zero
pivot and forwards the 64-bit XUID unchanged.

## Implemented Behavior

- `by_rank=true`, `pivot=0` starts at rank 1.
- `by_rank=true`, `pivot=N` starts at global rank N.
- `by_rank=false`, `pivot=0` means no pivot for the REST/read compatibility
  path.
- `by_rank=false`, `pivot=XUID` starts at that XUID's global rank.
- A ByXuid pivot that has no row on the selected view returns an empty result
  instead of silently falling back to rank 1.
- Ranks remain global ranks after slicing.

The service still records `title_reachable=false`; this fixes the local
semantic provider and does not claim the game has already issued or consumed
an enumerator request.

The 2026-11-21 request trace reached the local selection builder
`sub_82494358` (return `1`) but did not reach `sub_8248F158`,
`sub_82470908`, `sub_824706B8`, or `sub_824B69A0`; the XAM capture remained
sign-in-only. The remaining blocker is therefore upstream of the request
builder. See `docs/LEADERBOARD_REQUEST_TRACE_20261121.md`.

The separate pre-XAM identity check was also re-read during this review. The
16-bit pattern checked by `sub_824BBC20` and `sub_824B69A0` is not a reason to
replace the synthetic `B13E...` XUID: `sub_824BBC20` returns false for the
pattern, while `sub_824B69A0` treats the same pattern as a reject marker. The
current stats blocker therefore remains the unproven selected-record/state
condition, not a proven XUID-prefix rejection.

## Isolated SDK Follow-up

The earlier isolated SDK provider still had two semantic gaps that the Python
service did not have:

- `XamUserCreateStatsEnumerator` always passed the local XUID and therefore
  could return only the local row for a ByRank request, and could not load the
  ByXuid pivot.
- `LeaderboardStatsCore` ranked on the first requested column, so view 64
  ranked column 1 even though `ArcadeInfo.xml` records Best Time as column 2.

The isolated SDK was updated to use an empty XUID filter for ByRank, use the
pivot XUID for ByXuid, preserve global ranks, return an empty view for a
missing ByXuid pivot, and rank view 64 by column 2. ByRank now also scans the
local `<title>/<XUID>/stats.bin` directories so a global query does not depend
on the local user having been loaded first. The standalone C++ core test covers
the pivot and sort cases:

```text
by-xuid pivot preserve global rank
missing by-xuid pivot returns empty rows
view 64 sorts by Best Time column 2
```

Build/test commands:

```powershell
cmake --build C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_observe_20261121\out\build\leaderboard-core-observe --config Release
ctest --test-dir C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_observe_20261121\out\build\leaderboard-core-observe -C Release --output-on-failure
cmake --build C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_observe_20261121\out\build\android-arm64-observe --config Release --target rexxam
```

## View 64 Sort Column

The same review found that the service ranked on the first requested column.
For view 64 the title requests columns `(1, 2)`, while `ArcadeInfo.xml` records
the Best Time key as view `64`, column `2`, `Double`, `Ascending`.

The service now separates:

- requested columns, which control payload order and membership;
- `sort_column_id`, which controls ranking and tie-breaking.

Known metadata defaults view 64 to `sort_column_id=2`, ascending. The four UI
categories still have no proven selector mapping, and the time unit remains
unresolved.

## Validation

Added regression coverage for SQLite and JSON stores, the transport-neutral
enumerator request, frozen 28/24/136/48-byte protocol fixtures, a real loopback
HTTP write/read/restart flow, concurrent writes, exact-score idempotency, empty
pivot results, and a stricter capture-validator result gate.

Current synthetic result: `python -m unittest discover -s private-server/tests -v`
passes 92/92 tests. PowerShell observe-helper tests pass 20/20.

The stronger validator mode is:

```powershell
python private-server/tools/validate_observe_capture.py <capture.jsonl> `
  --require-consumable-result
```

It requires a row with non-zero XUID and valid global rank, a non-empty
NUL-terminated gamertag, and at least one valid 48/24 column. A structurally
valid zero-column or unnamed row does not pass this mode. Plain
`--require-result` still accepts a legal zero-column non-empty row, and the
validator reports row and column presence separately.
