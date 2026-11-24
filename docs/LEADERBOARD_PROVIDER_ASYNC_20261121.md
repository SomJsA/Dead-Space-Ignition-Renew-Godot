# Leaderboard provider async result: 2026-11-21

## Result

The latest seeded-store run reached the real XAM provider, produced one
non-empty 48/24 result row, returned `997` pending, and the title consumed the
row. The candidate response hook was disabled and emitted no event.

Latest provider trace:

```text
event=store_read xuid=B13EBABEBABEBABE bytes=8768
event=size by_rank=1 view=13 requested_columns=0 required=120
event=leaderboard_enumerate status=000003E5
  view_count=1 view_id=13 total_rows=1 returned_rows=1
  first_xuid=B13EBABEBABEBABE rank=1 gamertag=Local User
  column_count=2
```

This supersedes the earlier empty-provider-only interpretation:

- with no matching local view-13 record, the provider returned only an
  8-byte header;
- with a persisted synthetic view-13 record, it derived the missing column
  projection and returned a 120-byte one-row result;
- the result became visible to the title only after the `results_in_buffer`
  synchronous-write fix used by the async enumerator.

## Evidence

- [latest frame](../artifacts/leaderboard-request-trace-expanded-20261121/v17-03-provider-async-small.jpg)
- [provider trace](../artifacts/leaderboard-request-trace-expanded-20261121/lb-v17.logcat.txt)
- [test APK](../artifacts/leaderboard-request-trace-expanded-20261121/hleig-leaderboard-provider-async-debug.apk)
- [cleanup](../artifacts/leaderboard-request-trace-expanded-20261121/final-cleanup-v17-20261121.json)

The screen passed the generic frame gate, but the Time cell displayed
`99:59:59.999`. This is not an empty result and not a missing row.

The same run also exposed a transient full-green startup frame. The expanded
gate now rejects it from the central game region even though the diagnostic
overlay and virtual controls made the full-frame histogram look diverse.

## Static zero-column spec

The title still selects a real ROM spec with:

```text
Trace Route -> selector 5 -> record index 0
spec address 0x820DACE8
0000000D 00000000
view 13, requested column count 0
```

The provider therefore needs persisted view-13 data to derive the projection.
Whether the title should select a different spec or the provider should own
this derivation remains open.

## Time formatting

The candidate/provider column 2 double enters UI row `+48`, while the title
time formatter `sub_8243DC10` instead reads an integer tick field:

```text
ctx.r4 + 12 -> state
state + 4   -> integer ticks
state + 0   -> formatter/output owner
```

The formatter divides ticks by the global clock value, derives hours, minutes,
seconds and milliseconds, and clamps hours above 99 to:

```text
99:59:59.999
```

Therefore the visible maximum was an overflow/placeholder path, not a unit
conversion of the double. A later two-row controlled run established the
relationship:

```text
provider double 1000.0  -> formatter 7680 ticks   -> 00:00:01.000
provider double 60000.0 -> formatter 460800 ticks -> 00:01:00.000
```

The observed clock is 60 and the formatter uses 128 sub-ticks per clock:

```text
ticks = milliseconds * clock * 128 / 1000
```

The default-off test override at `sub_8243DC10` verified this projection. The
provider itself still needs a production mechanism to synchronize the integer
tick field; otherwise the title renders the original `FFFFFFFF` sentinel.

Evidence:

- `analysis/leaderboard_time_formatter_20261121.json`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/acceptance.json`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/leaderboard-private.logcat.txt`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/trace-route-table-2-small.jpg`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v20/two-row-ticks.logcat.txt`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v20/v20-table-stable-small.jpg`

The v21i registry run uses an atomic `(generation, view)` session and accepts
only the explicit synthetic XUID namespace. Both rows apply successfully:

```text
source_ms=1000.000000  tick_override_result=applied  effective_ticks=7680
source_ms=60000.000000 tick_override_result=applied  effective_ticks=460800
```

The second row XUID is `B13EBABEBABEBABF`, so the safety match is an explicit
bounded namespace rather than an exact single XUID. Stale generations,
non-sentinel ticks, missing clocks and invalid conversions clear or consume the
pending record without writing guest state.

## Still blocked

- real title `XSessionWriteStats` and flush capture;
- production write/read cold-restart closure;
- all four UI categories to selector/view/column mapping;
- exact Time unit and display scaling;
- multiplayer, presence and matchmaking, for which no playable title path is
  evidenced.
