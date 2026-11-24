# Xbox 360 final handoff: 2026-11-21

The [build and acceptance index](BUILD_AND_EVIDENCE_INDEX.md) records the current
workspace checkpoint, build inputs and evidence. The detailed history remains in
[HANDOFF_20261121.md](HANDOFF_20261121.md).

## Goal and budget

The active goal includes the workspace and build checkpoint, local leaderboard
read/write acceptance, the Hardware Crack gameplay loop and formal Windows and
Android acceptance. It has no token budget cap. The prior 600 million token
goal recorded this budget snapshot at handoff.

```text
used:      33,873,852
remaining: 566,126,148
```

Completion requires evidence for all four workstreams, including Android
33.3 ms and Windows 1x 60 FPS on the declared test configurations.

## Latest verified game state

The latest Android Trace Route test acceptance is
`device-run-extended-cold-20261121-144158`. It used the same test APK as v21i.
The screen-driven script confirmed the two rows, retried the frame pair after
a 23.21% change and passed with 1.79%. The title took about 383 seconds within
the explicit 540-second test window. The XAM capture covers the profile gate.
[Acceptance](../artifacts/leaderboard-provider-formatter-20261121/device-run-extended-cold-20261121-144158/acceptance.json)
and [manual visual review](../artifacts/leaderboard-provider-formatter-20261121/device-run-extended-cold-20261121-144158/manual-visual-review.json).

Historical v21i build and score evidence follows.

```text
APK:   hleig-leaderboard-formatter-registry-v21-debug.apk
SHA:   CDA60FCED97DD8A6DCFACFED925887B78FB0614833B13DC8BAE33F0D7977AC47
rows:  Local User 00:00:01.000
       Local Two  00:01:00.000
```

Evidence:

- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/acceptance.json`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/leaderboard-private.logcat.txt`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/trace-route-table-2-small.jpg`
- `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/cleanup.json`

Both formatter entries report `tick_override_result=applied`. The second row
uses the allowed synthetic XUID `B13EBABEBABEBABF`. The guest 48-byte row was
not changed and tick remains sidecar/test-gated.

The v21i image was manually reviewed: no black frame, colour corruption,
flattening, overlap or wrong time cells. The short stable pair passed at
`changed_block_fraction=0.1339285714`.

## Post-review changes

Two independent reviews found and prompted fixes for:

- zero `value_bits` for INT32 `0` / Double `0.0`;
- INT32 high-32-bit bits being accepted by Python but rejected by ReXGlue;
- non-canonical provider record ordering;
- negative seed elapsed time and non-atomic seed output;
- provider identity being broader than the default local XUID;
- stale launcher button selection, ADB stderr handling and display override;
- seed deletion without a preflight refusal;
- UTF-8 BOM and multi-file handling for XAM captures;
- profile gate being mislabeled as complete XAM validation;
- frame-check error masking and power-gate bypass between screenshots.

v21i predates these script hardening changes. The accepted extended-cold run
records the current runner SHA-256 alongside the frozen test APK hash.

The subsequent v21j attempt used the same test APK. It recorded a passing
launcher frame and completed cleanup. The game title and leaderboard stages
have no retained record from that attempt. [Run manifest](../artifacts/leaderboard-provider-formatter-20261121/device-run-v21j/run-manifest.json)
and [cleanup](../artifacts/leaderboard-provider-formatter-20261121/device-run-v21j/cleanup.json).

The intermediate post-hardening runs isolated navigation, input timing and
full-frame stability separately. The latest run covers those corrections.
[Subsequent device runs](BUILD_AND_EVIDENCE_INDEX.md#榜单加固后的真机复验)

## Offline verification

All current offline checks pass:

```text
private-server Python  119 passed
Android acceptance     62 passed
XAM helper             20 passed
frame gate              8 passed
title matcher           4 passed
native observe ctest    1 passed
```

Useful commands:

```powershell
python -m unittest discover -s private-server/tests
python tools/test_check_game_frame.py
python tools/test_match_game_frame.py
.\scripts\test-run-android-leaderboard-private.ps1
.\scripts\test-android-xam-observe-helpers.ps1
```

The launcher title is detected by
`tools/match_game_frame.py` with correlation `>= 0.90`, not a fixed sleep.

## Private-server conclusion

Supported now:

- local ReXGlue leaderboard/stats provider;
- synthetic default identity `B13EBABEBABEBABE`;
- SQLite/JSON ranking, pagination and local persistence;
- strict 48/24 result encoding and title-side read-only display;
- atomic `stats.bin` export plus strict binary validation.

Not supported / not proven:

- a complete Xbox LIVE replacement;
- forged certificates, signatures, tokens or real accounts;
- presence, matchmaking or a playable multiplayer path;
- title-originated `XSessionWriteStats`, flush and cold-restart readback;
- complete four-category selector/view/column mapping;
- cloud saves, title updates or DLC services.

`ArcadeInfo.xml` remains `MinPlayers=1 / MaxPlayers=1`. Current provider
artifacts must stay `wire_valid=false` and `live_compatible=false`.

Private-provider smoke artifacts:

```text
provider-from-service-v21.bin
size=200
sha256=38C58EA9EDC310F70F72AB4845F5443CF320AE85E5912662BAF7D832263A1B89

provider-zero-v21.bin
size=200
sha256=874413E921796E85FE63CE5CFEDF538C955A4859139C1B958CB1D4189EE91368
```

Read [PRIVATE_SERVER_SURFACE_MATRIX_20261121.md](PRIVATE_SERVER_SURFACE_MATRIX_20261121.md)
before changing provider semantics.

## Device state

Last checked after cleanup:

```text
installed baseline:
2879A9AD7FFA97072BCB3BCED5E7B0AC3EAA62A6D7CDA5F3F6704587FAA26587
game process: stopped
test seed: absent
test properties: zero
screen: mWakefulness=Asleep
save vt3_save.bin:
5ECE30F9A16D35FEF3DEB7EC27F02BE72D612E50A64741FA9B0455A4D66C8C76
SaveGame.header:
5DB241A94D1E01A12D505F7205C613C688F3F5EBDD78D4A5F62A0726B6C2B07A
```

The Android runner now refuses to proceed if a leaderboard seed already exists.
Keep screen-off and battery/temperature cleanup mandatory.

## Known residual limits

- The semantic screen check is calibrated to the English Trace Route test
  table. Its reference frames and acceptance script are archived together.
- The slow cold-start route needs the extended title window on this device.
- `frame gate` permits up to 20% changed content blocks; it is not a semantic
  proof of correct UI.
- XAM evidence currently proves the profile gate, not a full stats
  request/result capture.
- Provider source loading still reads SQLite/JSON into memory before filtering;
  add a source-size cap before accepting large stores.
- Unicode/control-character gamertags are not fully consumer-validated; current
  title evidence is ASCII.

## Next work

The first board in all four categories now has verified ByRank and ByXuid
request mappings captured with candidate rows and time overrides disabled.
[Category mapping evidence](LEADERBOARD_CATEGORY_CAPTURE_20261121.md)

1. Capture title-originated `XSessionWriteStats`, prove the persistence barrier
   with observed session-end or flush evidence, then kill/relaunch and read
   the same row through ByRank and ByXuid.
2. Continue Hardware Crack success/failure/retry/save/fallback.
3. Continue Android 33.3 ms and Windows 1x 60 FPS work without accepting a
   corrupted frame as a performance win.
