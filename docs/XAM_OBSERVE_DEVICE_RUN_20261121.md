# XAM Observer / Private Leaderboard Device Run (2026-11-21)

## Result

The isolated test build now starts and reaches the Trace Route leaderboard UI,
but the title still does not issue a stats XAM request in the current synthetic
profile. `title_reachable` and `wire_valid` therefore remain false.

The first test build crashed during startup:

```text
XAMState::XAMState
  -> ContentManager::ResolveGameUserContentPath
  -> IObjectTable::Get<ILoadedModule>
  -> null dereference at 0x118
```

The cause was eager test-only `LeaderboardStore` construction in the XAM state
constructor. The fixed build defers store creation until first use and only
creates it after the executable module object is available. The fixed build no
longer reproduced the startup crash.

After the device run, a further test-only fix made the enumerator size-query
and write use the same row limit. That final P1 build has not been rerun on the
device because the unresolved pre-XAM request-state blocker still prevents any
stats request. Its unit/round-trip checks pass; the device result above belongs
to the preceding
`A6EC59...` test APK.

## UI Evidence

| Stage | Observation |
| --- | --- |
| Launcher | Healthy |
| Startup/title/autosave | Healthy after normal slow transitions |
| Main menu | Healthy |
| Leaderboard category | Healthy |
| Trace Route | Leaderboard table rendered |
| Initial filter | `Your friends are not yet ranked on this Leaderboard` |
| Alternate filter | `You are not yet ranked on this Leaderboard` |

The original “not signed in to Xbox LIVE” warning no longer appears after the
narrow sign-in gate. This proves only that the first profile-state block was
passed. It does not prove that the title reached the local stats provider.

Evidence directory:

```text
artifacts/xam-observe-20261121/final-device-lazy-fix/
```

Key images:

- `13-leaderboard-category-small.jpg`
- `14-trace-route-12s-small.jpg`
- `21-filter-after-x-small.jpg`
- `22-global-filter-table-small.jpg`
- `23-filter-cycle-2-small.jpg`

## Capture Evidence

The JSONL capture contains:

```text
events:                         137
profile_online_signin events:   137
profile_online_privilege:       0
XUserReadStats requests:        0
XSessionWriteStats requests:    0
XSessionFlushStats requests:    0
XamEnumerate results:           0
```

The sign-in events have the intended narrow shape:

```text
user_index=0
subject_xuid=B13EBABEBABEBABE
native_value=1
effective_value=2
```

The required result-profile validation fails as expected:

```text
capture has no profile_online_privilege gate event
capture has no successful xam_result event
```

## Blocker

No privilege call and no `XUserReadStats` or `XamUserCreateStatsEnumerator`
request followed the successful sign-in gate. The previously suspected
pre-XAM profile/XUID format predicate in `sub_824BBC20` is not a sufficient
explanation:

- low nibble `9`
- `0xC0` bits nonzero

The synthetic XUID `B13EBABEBABEBABE` makes `sub_824BBC20` return `false`, but
`sub_824B69A0` treats the same bit pattern as a **reject marker**: a non-matching
`B13E...` continues instead of being rejected. The actual blocker is therefore
still unproven; the leading candidates are an empty selected-record pointer
array and the request-state checks around `state+72` / `state+800`. No guest PC
trace was captured. The project did not replace the XUID with a real-format
account or fabricate identity credentials.

## Recovery

- Original APK restored: `2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587`
- `vt3_save.bin` and header hashes unchanged
- Game process stopped
- Test properties cleared
- Screen OFF

The final APK after the round-trip fix is:

```text
4AFA4DEE9C7370C5FCB36E3E1FA873AB8B2E8AF2A3385FC95A4F763885BBF77C
```

It remains a test-only artifact and is not installed on the device.

## What Would Unblock It

The next experiment should be a read-only guest trace at `sub_824B69A0` and its
caller that captures `r4[0]`, the `r8` pointer array, the `r4+16` field, and the
request-state bytes. The trace must establish whether the selected-record array
is empty or whether a state transition is failing. Do not silently rewrite the
save/profile XUID or bypass the check in production code.

Only after a stats request is observed should the next run require:

1. a non-empty `xam_result` with a valid 48/24 row and column;
2. rank, gamertag and time visible in the title UI;
3. unchanged menu/transition rendering and save hashes;
4. explicit restore verification for the APK and test properties.

Follow-up request-state tracing on 2026-11-21 reached the local selection
builder `sub_82494358` but not `sub_8248F158`, `sub_8248EFC8`,
`sub_82470908`, `sub_824706B8`, or `sub_824B69A0`. See
`docs/LEADERBOARD_REQUEST_TRACE_20261121.md`; the current blocker is upstream
of the request builder.
