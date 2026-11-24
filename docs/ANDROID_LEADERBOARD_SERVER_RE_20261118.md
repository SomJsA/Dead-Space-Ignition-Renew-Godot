# Dead Space Ignition leaderboard / private-service reverse engineering: 2026-11-18

## Result

The title does not expose a narrow, title-owned HTTP API that a LAN server can
replace. Its leaderboard-facing code enters through the in-process XAM message
and enumerator boundary:

```text
UI leaderboard selection
  -> 0x824B69A0 / 0x824B706B8 request construction
  -> 0x824B37F8 request queue
  -> 0x824B6C90 or 0x824B6D18
  -> XMsgStartIORequest(0xFB, 0xB0021)
     or XamUserCreateStatsEnumerator + XamEnumerate
```

The practical private-service MVP is therefore an in-process local stats
provider inside ReXGlue, not an HTTP server pretending to be Xbox Live. Real
Xbox Live transport is below the title and includes certificate, signature and
token checks; reconstructing that stack is not a safe or narrow MVP.

## Boundaries and inputs

This investigation was read-only. It did not modify `game/`, Android or PC
production code, did not use ADB or the tablet, did not contact Xbox Live, and
did not use real account credentials.

Inputs:

- `game/unpacked/default.xex`
- `game/unpacked/ArcadeInfo.xml`
- `game/unpacked/Resource/SumoTool/Frontend_EN.stz`
- `projects/ds_ignition/generated/default/*`
- `_tmp_rexglue_sdk_20261115/src/xam/*`
- existing XAM/profile/save evidence in this repository

Key hashes are recorded in
`analysis/android_leaderboard_server_re_20261118.json`.

## Identity and score metadata

The title id is `58410A7B` (decimal `1480657531`). The current local profile is
not a Live account:

```text
XUID:       B13EBABEBABEBABE
name:       User
sign-in:    local only
Live:       disabled
```

`ArcadeInfo.xml` declares:

```text
ScoreName:  Best Time
view:       64
column:     2
type:       Double
sort:       Ascending
decimals:   4
```

The XML does not prove whether the double is seconds or another duration unit.
That unit remains unresolved.

Frontend text confirms four leaderboard categories:

| Text key | English text |
| --- | --- |
| `6356F876` | Leaderboards - Ignition |
| `355CEE28` | Leaderboards - Trace Route |
| `5502B2D8` | Leaderboards - Hardware Crack |
| `DB94D804` | Leaderboards - System Override |

The embedded UI strings also name overall completion time, all-route best
times, route A/B/C/D best times, rank, gamer name, date/time and `Best Time`.
`Trace Route` is the Packet Attack family in the game's UI vocabulary.

## Internal view tables

`0x824B69A0` selects a leaderboard template using two state fields:

```text
manager+80  top-level table index, observed range 0..5
manager+84  136-byte record index within that table
```

The master table at `0x8252D6C8` contains six pointers:

```text
0x820D9148
0x820DACE8
0x820DC888
0x820DE428
0x820DFFC8
0x820E1B68
```

Each currently contains the same eight 136-byte view templates. Their first
word is:

```text
view ids: 13, 14, 15, 16, 17, 18, 19, 20
```

View 16 also contains the extra words `0x00000001` and `0x00010000`. All six
256-byte arrays currently hash to the same value:

```text
9b4acbf5a41326c7a6902d4d773b44bc2584cc94a561161d2d3d7a4a016288d8
```

This means the category or route distinction is carried by the `manager+80/+84`
selection state, not by different raw view-id lists. The mapping from selector
pairs to the four displayed category labels is still unresolved.

`0x824B63F8` then builds the outgoing stats view:

```text
manager+820 = selected view id
manager+824 = selected column count + 1
manager+828 = pointer to manager+848 storage
```

## Read path

`0x8214CB10` wraps `XMsgStartIORequest` with:

```text
app:       0xFB
message:   0x000B0021 (XUserReadStats)
length:    28 bytes
return:    997 / ERROR_IO_PENDING when overlapped
```

Payload:

```text
u32 title_id
u32 xuid_count
u32 xuid_array_ptr
u32 spec_count
u32 specs_ptr
u32 results_size
u32 results_ptr
```

`0x824B6C90` supplies:

```text
title_id       0 (meaning current title to XAM)
xuid_count     byte at manager+29
xuid_array     manager+1000
spec_count     1
specs          manager+3792
results_size   2664
results        manager+1128
overlapped     manager+1100
```

There is a second read path:

```text
0x824B6D18
  -> 0x8214CC48 or 0x8214CBE8
  -> XamUserCreateStatsEnumerator
  -> 0x8214C7D0
  -> XamEnumerate
```

The two enumerator wrappers are not identical:

| Wrapper | `by_rank` | Pivot source |
| --- | ---: | --- |
| `0x8214CC48` | 0 | caller-supplied 64-bit value |
| `0x8214CBE8` | 1 | zero-extended 32-bit input, with current-user index plus one in `0x824B6D18` |

`0x824B6D18` uses a 2664-byte result buffer, requires a successful enumerator
capacity no larger than 2664, calls `XamEnumerate` with flags 0, and marks state
on return code 997.

## Write path

`0x823320F8` wraps:

```text
app:       0xFB
message:   0x000B0025 (XSessionWriteStats)
length:    24 bytes
```

The title's aligned payload is:

```text
offset 0  u32 session_object_ptr
offset 4  padding
offset 8  u64 xuid
offset 16 u32 num_views
offset 20 u32 views_ptr
```

`0x824B65F8` selects one view, builds it through `0x824B63F8`, passes
`num_views=1`, and enters `0x824B36A0`. `0x824B4340` finishes the pending
write state and requires 997 for an asynchronous transition.

`XSessionFlushStats` is defined by the runtime message table as
`0x000B0026` with the same natural 24-byte layout, but no generated title call
to that message was found.

The current SDK uses a packed 20-byte parser:

```text
xuid       offset 4
num_views  offset 12
views_ptr  offset 16
```

That is ABI-incompatible with the title. The `xuid`, `num_views` and
`views_ptr` fields are decoded from the wrong bytes. This is a blocker for
score upload even if a local persistence layer is added.

## Current ReXGlue behavior

The current SDK is an API-compatible stub, not a scoring backend:

- `XUserReadStats` parses and logs the 28-byte request, then returns success
  without filling the results buffer.
- `XSessionWriteStats` and `XSessionFlushStats` currently parse a packed
  20-byte layout, while the title sends 24 bytes with the XUID naturally
  aligned at offset 8. They return success without persisting a ranked result,
  but the parsed field values are already wrong.
- `XamUserCreateStatsEnumerator` emits only an empty results header and view-id
  headers. It does not emit score rows, XUIDs, gamertags, ranks, columns or
  timestamps.
- `XamEnumerate` copies that empty payload and returns
  `X_ERROR_NO_MORE_FILES` on the next call.

The runtime limits are visible in `_tmp_rexglue_sdk_20261115/src/xam/xam_user.cpp`:

```text
max rows:                 100
max specs:                10
max attributes per spec:  64
spec record:              136 bytes
results header:             8 bytes
view header:               16 bytes
row record:                48 bytes
column record:             24 bytes
```

This explains why a success return can still produce a blank or unusable
leaderboard in the title.

## Live endpoints and security

The XEX image contains the usual Xbox Live client route strings, including:

```text
/xstats/xstatenumbyrank.ashx
/xstats/xstatenumbyrating.ashx
/xstats/xstatenumbyuser.ashx
/xstats/statpost.ashx
/xstats/xstatread.ashx
/xstats/xstatsreset.ashx
/lsp/enumerate.ashx
/xsig/ValidateCertificate.ashx
/xsig/VerifySignature.ashx
/xbos/XeVerifyToken.ashx
```

Addresses and the complete observed `/xstats/*` list are in the evidence JSON.
These strings belong to the system/Live client layer embedded in the image.
They are not evidence of an unauthenticated title-owned LAN API.

The generated title code has no direct `XamLive` or LSP call. The
leaderboard-facing generated calls are `XMsgStartIORequest`,
`XamUserCreateStatsEnumerator`, `XamEnumerate`, profile APIs and
`XamShowAchievementsUI`.

Implication:

- A plain HTTP mock cannot be dropped in at a discoverable title URL.
- A LAN replacement would have to sit below the title and reproduce Xbox Live
  authentication, signing and server trust.
- No real credentials, tokens or certificates should be used or forged.

## Achievements

`0x8214A5B0` is the title-side wrapper for `XamShowAchievementsUI`. The current
ReXGlue achievement manager persists local unlock ids and timestamps, but does
not synchronize them to Live. `XamUserCreateAchievementEnumerator` is exported
by the runtime but is not called by the generated title imports.

## Recommended MVP

Do not start with a network server. Implement a local stats provider behind the
existing XAM boundary:

1. Store one local score database keyed by title `58410A7B`, logical board key,
   local XUID and timestamp.
2. Populate `XUserReadStats` results for the one-view ascending Best Time shape.
3. Populate `XamUserCreateStatsEnumerator` and `XamEnumerate` with real rows and
   columns using the same selected view data.
4. Replace the 20-byte write/flush parser with the title's 24-byte aligned
   layout.
5. Accept `XSessionWriteStats` and `XSessionFlushStats` without network access.
6. Keep the synthetic local XUID and never import real Live credentials.
7. Validate finite positive durations, board names, row counts and duplicate
   XUID policy before writing.

The safe local fixture is
`analysis/leaderboard_local_fixture_20261118.json`. It deliberately sets
`wire_compatibility=false` and uses synthetic accounts only. The test in
`tools/test_leaderboard_local_fixture.py` verifies the sorting and identity
contract.

## Still unresolved

- Mapping selector 0..5 and record 0..7 to the four UI category labels.
- Mapping `ArcadeInfo view=64` to internal view ids 13..20.
- Establishing whether the `Double` duration is seconds, milliseconds or
  another unit.
- Recovering the exact `X_USER_STAT` row/column binary layout from a stronger
  header or runtime capture.
- Any real Live authentication or HTTPS contract.

## Validation

```powershell
python tools/test_leaderboard_local_fixture.py -v
python -m json.tool analysis/android_leaderboard_server_re_20261118.json > $null
python -m json.tool analysis/leaderboard_local_fixture_20261118.json > $null
git diff --check
```
