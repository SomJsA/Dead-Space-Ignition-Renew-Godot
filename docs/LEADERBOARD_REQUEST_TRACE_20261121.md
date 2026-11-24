# Leaderboard Request Trace (2026-11-21)

## Result

The default-off project-side trace was enabled only for this test APK. The
title reached the Trace Route leaderboard screen and the local selection
record builder `sub_82494358` was called and returned `1`, but the request
builder chain was not reached.

Observed trace stages:

```text
sub_82494358 entry/return: 2
sub_8248F158:             0
sub_8248E740:             0
sub_8248EFC8:             0
sub_824CC180:             0
sub_824CC3A8:             0
sub_82470908:             0
sub_824706B8:             0
sub_824B69A0:             0
```

The XAM observer capture contains 127 sign-in events, zero privilege events,
zero stats requests and zero `XamEnumerate` results. Therefore:

```text
title_reachable = false
wire_valid = false
```

This is stronger evidence than the earlier XUID-prefix hypothesis: the title
does construct the local selection record, but does not continue into the
leaderboard request builder. The next investigation must trace
`sub_8248F158` and its UI callback path, not rewrite the synthetic XUID or
write `state+0x320`.

## Trace Contract

The temporary hooks were project-side `REX_HOOK_RAW` wrappers, gated by:

```text
compile: HLEIG_LEADERBOARD_TRACE_TEST_ONLY
runtime: debug.hleig.leaderboard_trace=1
```

They did not change guest registers or return values. The default build was
reconfigured with the compile option OFF after the run.

## Visual Gate

The category page, Trace Route table and filter view all passed the generic
frame gate. The table remained at the title-owned placeholder state:

```text
Your friends are not yet ranked on this Leaderboard
You are not yet ranked on this Leaderboard
```

No stable black frame, freeze, or board corruption was observed.

## Evidence

- `artifacts/leaderboard-request-trace-20261121/leaderboard-trace-upstream-logcat.txt`
- `artifacts/leaderboard-request-trace-20261121/leaderboard-trace-callbacks-logcat.txt`
- `artifacts/leaderboard-request-trace-20261121/xam-observe.jsonl`
- `artifacts/leaderboard-request-trace-20261121/xam-observe-callback-run.jsonl`
- `artifacts/leaderboard-request-trace-20261121/lb-trace-category.png`
- `artifacts/leaderboard-request-trace-20261121/lb-trace-trace-route.png`
- `artifacts/leaderboard-request-trace-20261121/lb-trace-filter.png`
- `analysis/leaderboard_request_trace_20261121.json`

After the run, the baseline APK was restored, the process stopped, all test
properties were cleared, the screen was off, and both save hashes matched the
baseline.

## Superseding runtime result

A later trace expanded the hooks to the local selection callbacks, the real
request builder, the enumerator wrappers, and `XamEnumerate`. The title did
reach both ByRank and ByXuid enumerator creation and `XamEnumerate`; the earlier
"request builder not reached" conclusion was caused by incomplete trace
coverage.

The production provider still returned an empty result for the observed
`view=13`, `columns=0` spec. A default-off candidate response, enabled only for
the test run, then filled one 48/24 row in the guest buffer and the title
rendered:

```text
Pos 1 | Local User | non-empty Time column
```

This proves the consumer and local data path, but not producer wire
compatibility. See
[`PRIVATE_SERVER_LEADERBOARD_CANDIDATE_20261121.md`](PRIVATE_SERVER_LEADERBOARD_CANDIDATE_20261121.md).

A later seeded-store run changed the provider state: with an existing local
view-13 record, the real provider derived two columns, returned
`required=120`, and the title consumed the 48/24 row without the candidate
hook. This proves the provider projection path, but not a title-originated
`XSessionWriteStats` or cold-restart contract. See
[`LEADERBOARD_PROVIDER_ASYNC_20261121.md`](LEADERBOARD_PROVIDER_ASYNC_20261121.md).
