# Android host movie continuation: 2026-11-18

## Result

The Android host movie path now advances past `EaHd.bik` into the real guest
title/menu flow. The previous black and green outcomes were caused by two
independent mistakes:

1. calling destructive movie cleanup directly instead of letting
   `sub_824C03E0` own the native completion sequence;
2. treating `0x8267CA5C` as UI slots instead of the four cached
   `XamUserGetSigninState` values.

The current ReXGlue `UserProfile::GetSigninState()` returns `1`. The guest exit
path requires the selected user's state to be zero before it starts the
31-tick `root+388` countdown. A temporary zero state for the selected user,
applied for one `sub_824C03E0` call and then restored, is sufficient to enter
that path.

## Sign-in state override

The generated guest code loads `engine+2400` with `lwz` and masks the low eight
bits:

```text
user = *(be_u32 *)(engine + 2400) & 0xFF
```

An earlier experiment replaced this selector word with `0x000000FF`. It
started the countdown, but the guest later reused the original index to touch
`root+395+user`. That produced a sign-in-status warning and, on a second movie,
an out-of-bounds crash. The selector must remain unchanged.

The final implementation keeps user 0 selected and temporarily replaces only
`signin_manager[user]` with zero for one `sub_824C03E0` call:

```text
manager = *(be_u32 *)(0x8267CA5C)
user    = *(be_u32 *)(engine + 2400) & 0xFF
save manager + 4 + user * 4
write zero
call original sub_824C03E0
restore exact saved state
```

No other frame, global XAM state, or user is modified.

## Observed sequence

```text
host MediaPlayer finished EaHd
sub_824AE768 stopped the guest Bink tracks
F820/F800 relayed truth arg0 = 0x40040000
root +24 = 1, root +25 = 1
root +388 advanced 1..30
31st call entered cleanup
cleanup begin
cleanup end elapsed_us = 358963
root +24 = 0, +25 = 0, +384 = 1, +388 = 0
guest requested Blood.bik
```

The misspelled short capture that wrote only one byte at `engine+2400`
remained at `+388=0`. The corrected big-endian word capture reached the title
screen, which isolates endianness as the cause of that failed iteration.

## Normal mode

The clean production-shaped run used:

```text
debug.hleig.host_movie=1
debug.hleig.movie_trace=0
debug.hleig.movie_stack_trace=0
debug.hleig.movie_fast=0
```

The host bridge started `EaHd.mp4`, reported natural completion, and the game
continued to request `Blood.bik`. `Blood.mp4` is not staged yet, so the host
bridge correctly fell back to guest Bink after logging the missing asset. The
captured frame is the visible title screen, not a simulator clear.

After `Blood.bik` was transcoded to H.264/AAC at its native 1280x720 resolution
and staged as `Blood.mp4`, the device completed:

```text
EaHd.mp4 -> cleanup -> Blood.mp4 -> cleanup -> Blood.mp4 again
```

The repeated `Blood.bik` request is the title/menu background loop. No SIGSEGV
or sign-in-status warning occurred in the final run.

## Evidence

- Diagnostic log:
  [`android_movie_signin_gate_be32_20261118.txt`](../analysis/android_movie_signin_gate_be32_20261118.txt)
  (SHA-256
  `5B02B46F4CB5548B49AC4AE9B28707947FC700BA8395D90238063622048318D4`)
- Diagnostic title screenshot:
  [`android_movie_signin_gate_be32_20261118.png`](../analysis/android_movie_signin_gate_be32_20261118.png)
  (SHA-256
  `08AB0556732A4AF9FA8B510A357B016B2FF4006124924AEE8B96F86664A1AA03`)
- Normal host-mode log:
  [`android_host_movie_normal_mode_20261118.txt`](../analysis/android_host_movie_normal_mode_20261118.txt)
  (SHA-256
  `F0E65A81E65E8F3715A7785B68B4786700899509EB501934884087D1E1F0877E`)
- Normal host-mode screenshot:
  [`android_host_movie_normal_mode_20261118.png`](../analysis/android_host_movie_normal_mode_20261118.png)
  (SHA-256
  `5A6DB5076D59FED4E3D04B9018A45DA47BCE7E1BDF1A44149C6932D38F808FD0`)
- Final consecutive host-movie log:
  [`android_host_movie_consecutive_statefix_20261118.txt`](../analysis/android_host_movie_consecutive_statefix_20261118.txt)
  (SHA-256
  `18FC9BA755CFAE428473F4689382B128213FB1B26090A6B3D93404C00B68FB5F`)
- Final title/background frame:
  [`android_host_movie_consecutive_statefix_20261118.png`](../analysis/android_host_movie_consecutive_statefix_20261118.png)
  (SHA-256
  `0315A9BBE90203F52138D1C936E8FA60CEBF6FF887EE9E14174880DAB33A1B91`)
- `Blood.bik` transcode record:
  [`android_blood_transcode_20261118.json`](../analysis/android_blood_transcode_20261118.json)
  (SHA-256
  `561F8503B607A1221C982D1B5D0622393465586049A317592802E91EE83B92DE`)

The intermediate selector-based crash remains useful negative evidence:
[`android_host_movie_consecutive_20261118.txt`](../analysis/android_host_movie_consecutive_20261118.txt)
ends with `SIGSEGV` at `0x10000001c` inside truth-context selection.

## Device safety

All runs used ADB only. The final process was force-stopped, every
`debug.hleig.*` property was reset to `0`, and the display returned to
`mWakefulness=Asleep`. Final battery state was 100% and 25.1 C on AC power.

## Next

1. Route A/touch skip through the same native stop, relay and sign-in-state
   window.
2. Stage the remaining Bink videos with the subtitle/language split.
3. Mark looping menu/background movies separately from one-shot story movies.
4. Keep guest fallback for any missing or failed MP4.

## Title warning follow-up

The visible title can be covered by the guest modal:

```text
There has been a change in your sign-in status.
You have been returned to the title screen.
OK (A)
```

This warning consumes Start. On the current low-frame-rate device path it can
also return after several minutes. ADB validation now uses A first, then Start
within a few seconds. Both buttons need a 1200 ms virtual pulse; shorter 180,
420 and 800 ms attempts were observed to be ignored.

The warning is not proof that the movie cleanup state restore failed. The
cleanup and title transition complete, but ReXGlue's persistent user state is
still different from what the guest expects and periodically raises the
guest-native warning. The next sign-in work should remove or suppress that
state transition at its source instead of treating the modal as normal input.

The successful menu and diagnostic-overlay evidence is recorded in
[`ANDROID_DIAGNOSTIC_OVERLAY_20261118.md`](ANDROID_DIAGNOSTIC_OVERLAY_20261118.md).

## Offline-transcoded story videos

The first missing story videos are now generated outside Android and staged
through ADB:

```text
Comic1_1.mp4   1280x720 H.264 24 fps + AAC 48 kHz stereo, 124.4 s
TRMANUAL1.mp4 1280x720 H.264 24 fps + AAC 48 kHz stereo, 51.32 s
```

Source Bink files were read-only. The MP4 outputs live under ignored
`build/host_movies` and the device app-specific external movie directory.
Their source/output/device SHA-256 values match the machine-readable record
[`android_host_movie_stage_comic1_trmanual1_20261118.json`](../analysis/android_host_movie_stage_comic1_trmanual1_20261118.json).

This removes guest Bink decode for the two videos that were observed to fall
back during the first-act flow. It does not claim a gameplay FPS fix; the
guest minigame still has to meet the separate 30 FPS gate.
