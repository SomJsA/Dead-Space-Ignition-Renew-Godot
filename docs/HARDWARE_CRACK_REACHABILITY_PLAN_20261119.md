# Hardware Crack reachability plan

Date: 2026-11-19 (Asia/Hong_Kong)

Scope: read-only analysis for reaching Act 13,
`HardwareCrack\Hack_1_3.crack`, without waking or using the tablet, without
modifying `game/`, and without forcing guest state or adding unsupported
ReXGlue command-line options.

This report does not claim that the device has been run for this analysis. It
uses existing source, save, input, movie, and runtime evidence only.

## 1. Bottom line

There is no proven legal shortcut from process launch to Act 13:

- `FrontEndScripts.sbn` requests Act 11, Act 12, and Act 13 in sequence.
- `sub_824CAC38` publishes the selected path but does not open or choose it.
- `sub_82477D38` builds the per-level object only after the guest has accepted
  that path.
- The ReXGlue option parser must not be given a synthetic Act 13 path.
- Writing `gameplay_state+0x3BC`, `level_container+0x574`, or an XInput action
  byte would fabricate state and is outside this plan.

The stable route to test is:

```text
known saved-game checkpoint
  -> guest title/menu
  -> guest Continue/default confirmation
  -> guest-selected movie/script transition
  -> exact Act 13 path publication
  -> level build
  -> HWC input/update callbacks
```

The strongest existing checkpoint candidate is:

```text
backups/third_game_checkpoint_20261115_20261115_150634
```

It was captured while Packet Attack was the active family. The companion
visual comparison records that the same completed-save route reached a real
Hardware Crack board after Continue plus a two-step movie skip. Its exact
`Hack_1_3.crack` identity was not logged because the path probe did not exist
at that time. It is therefore a strong candidate, not a captured Act 13
identity proof.

If the save is not actually loaded by the Android guest, the run falls back to
Act 11. Blind ADB input is not a reliable substitute for completing System
Override and Packet Attack because the success conditions and retry branches
are guest-authoritative and not yet reduced to deterministic action traces.

## 2. Last known Android save state

This is the last recorded Android package state, not a fresh device read:

```text
user root:
/data/user/0/com.hleig.xbox360/files/user

saved-game package:
.../B13EBABEBABEBABE/58410A7B/00000001/SaveGame

inner save:
.../SaveGame/vt3_save.bin
SHA-256 16C24A2F02C00F1FD6A45266B77D91B592510B74138F6894ADF636CD8671B932

header:
.../Headers/00000001/SaveGame.header
SHA-256 DB88DA48053E0D8E5CE742927B6BFD45B7E08AE93BCC16A350E87477DD388CF9
```

Those hashes match
`backups/three_games_completed_20261115_20261115_135935`.

The last Android load probe proved all of the following:

- the package and header paths existed at launch;
- selecting Ignition still requested `Comic1_1.bik`;
- no content open/read or save-validity transition was observed;
- copying the files alone did not prove that the guest loaded Continue.

Do not treat the mere presence of this package as a working Act 13
checkpoint.

## 3. Save candidates

| Candidate | Inner save SHA-256 | Existing evidence | Decision |
| --- | --- | --- | --- |
| `backups/third_game_checkpoint_20261115_20261115_150634` | `5ECE30F9A16D35FEF3DEB7EC27F02BE72D612E50A64741FA9B0455A4D66C8C76` | Captured during Packet Attack; matching visual route later reached Hardware Crack after Continue and a two-step skip. | Primary candidate. Require the Act 13 path hook before accepting it as the right level. |
| `userdata/manual_play_20261115` | `72D8073651AB356BF600B0A01CDF0ED977766024C7D4F11C8686D8A77AF7A0D2` | PC runs using this root reached a real Hardware Crack board. | Secondary candidate. The exact Act 13 path was not logged, so it may be a later `.crack` level. |
| `backups/three_games_completed_20261115_20261115_135935` | `16C24A2F02C00F1FD6A45266B77D91B592510B74138F6894ADF636CD8671B932` | This is the last known Android-staged package, but Android still entered `Comic1_1`. | Diagnostic/control only, not the preferred fixed checkpoint. |

The primary candidate header is:

```text
SHA-256 5DB241A94D1E01A12D505F7205C613C688F3F5EBDD78D4A5F62A0726B6C2B07A
328 bytes
```

Candidate staging must preserve the existing private save first. Future
device work should hash both source and destination files before launching.

## 4. Script and identity facts

Input script:

```text
game/x360rs_verified/58410A7B/scripts/FrontEndScripts.sbn
SHA-256 CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1
```

First campaign sequence in the `savedata` member:

| SBN offset | Label | Path |
| ---: | --- | --- |
| `0x12661` | Act 11 | |
| `0x126B8` | `Comic1_1` | `SoftwareHack\Hack_1_1.hack` |
| `0x1270F` | Act 12 | |
| `0x12762` | `Comic1_2` | `PacketAttack\Hack_1_2.tur` |
| `0x127B8` | Act 13 | |
| `0x1280B` | `Comic1_3` | `HardwareCrack\Hack_1_3.crack` |

The required runtime chain is:

```text
sub_824CAC38
  -> [0x8267CD48]+0x14+0x3BC
  -> sub_824774E8
  -> level_container+0x574
  -> sub_82477D38
  -> level_container+0x474

input_context+0x0C -> scene
scene+0x24        -> board_owner
sub_82481618      -> HWC input/action consumer
sub_8247F4A8      -> HWC logic/update
```

Only the exact campaign path
`HardwareCrack\Hack_*.crack` may be considered level identity. Reject
`HardwareCrackSet.zif`, `_hint`, `mp_test`, `ScratchPad`, `.tur`, and `.hack`.

## 5. Existing deterministic input interface

Prefer the packaged debug broadcast over screen coordinates:

```powershell
adb -s dc6ffe9 shell am broadcast `
  -a com.hleig.xbox360.DEBUG_INPUT `
  -p com.hleig.xbox360 `
  --es key A `
  --el hold_ms 1200
```

Accepted keys are `A`, `B`, `X`, `Y`, `START`, and `BACK`.

This receiver is enabled only in a debuggable build and directly calls
`VirtualXInputView.injectButton()`. It goes through the same SDL virtual-pad
path as touch, but avoids insets, gesture zones, and the current ABXY layout.

The conservative low-FPS pulse policy remains:

| Control | Hold |
| --- | ---: |
| A/B/X/Y | 1200 ms |
| Start | 1200 to 1500 ms |
| Back | 1000 ms |

Wait at least 1.5 seconds after release before the next semantic action. A
second touch of the same button cancels the pending release, so rapid repeats
are coalesced rather than producing independent edges.

### Coordinate fallback

Use coordinates only if the broadcast is unavailable. They apply only to the
current 1920x1200 landscape layout after the ABXY correction:

| Control | Center | Long-press command |
| --- | --- | --- |
| A | `1725,1105` | `adb shell input swipe 1725 1105 1725 1105 1200` |
| B | `1802,1028` | `adb shell input swipe 1802 1028 1802 1028 1200` |
| X | `1648,1028` | `adb shell input swipe 1648 1028 1648 1028 1200` |
| Y | `1725,951` | `adb shell input swipe 1725 951 1725 951 1200` |
| Back | `903,90` | `adb shell input swipe 903 90 903 90 1000` |
| Start | `1017,90` | `adb shell input swipe 1017 90 1017 90 1400` |

Do not use `input tap` for guest controls at the current 2 to 3 FPS cadence.

The launcher's existing fixed 1920x1200 automation uses:

```powershell
adb shell input tap 1400 1070
```

Before relying on that coordinate, verify the foreground is
`com.hleig.xbox360/.LauncherActivity`, `wm size` is `1920x1200`, and the
launcher contains the localized "Start game" or "启动游戏" button.

## 6. Recommended run sequence

### P0: preflight and reversible save staging

1. Confirm battery is above 5 percent and temperature below 45 C.
2. Force-stop `com.hleig.xbox360`.
3. Preserve the entire private `files/user` tree to a timestamped location.
4. Verify every staged movie needed by the route exists, especially
   `EaHd.mp4`, `Blood.mp4`, `Comic1_1.mp4`, `Comic1_2.mp4`,
   `Comic1_3.mp4`, and the relevant manual videos.
5. Stage the primary checkpoint into the exact package and header paths.
6. Hash the source and staged `vt3_save.bin` and `SaveGame.header`.
7. Clear logcat.

Suggested debug properties, set before the process starts because they are
sampled once:

```text
debug.hleig.hardware_crack_probe=1
debug.hleig.packet_level_identity=1
debug.hleig.packet_shadow=0
debug.hleig.packet_draw_lease=0
debug.hleig.draw_ablation=off
debug.hleig.phase_trace=0
debug.hleig.host_movie=1
```

`hardware_crack_probe` is the essential reachability probe.
`packet_level_identity` provides the early `.hack`/`.tur`/`.crack` path
classification.

Do not enable draw suppression, transfer suppression, or present takeover for
this reachability run.

### P1: cold start

1. Start `com.hleig.xbox360/.LauncherActivity`.
2. Tap `1400,1070` after the launcher is visible.
3. Do not send guest input yet.
4. Wait for `DeadSpaceIgnitionActivity created`, `Init succeeded`,
   `LaunchTitle succeeded`, and host movie activity.

Timing policy:

- Activity creation should occur within 5 seconds of the launcher tap.
- `EaHd.mp4` should begin within 120 seconds.
- 180 seconds from launcher tap to `HLEIG-HOSTMOVIE: Playing token=...` is the
  hard startup ceiling. A longer black/no-movie interval is a startup failure,
  not time to send extra A presses.
- If host movies are disabled, the equivalent guest-Bink milestone is the
  first `HLEIG-MOVIE` start for `EaHd.bik`.

### P2: EaHd and title/menu

1. Do not skip `EaHd`. Wait for:

```text
HLEIG-HOSTMOVIE: Finished ... reason=completed
```

2. Wait up to 30 seconds for `Blood.bik` or the title/menu state.
3. Wait at least 5 seconds after the title appears.
4. Send one 1200 ms A pulse if the sign-in-status modal is visible.
5. Wait 2 to 3 seconds.
6. Send one 1200 to 1500 ms Start pulse.
7. Wait for the real main menu; do not immediately send another Start.

The known Android warning/menu sequence needs A first, then Start within a few
seconds. The warning can return later, so a repeated A followed by Start is
allowed if the menu did not appear.

### P3: select Ignition and the saved-game path

1. Send one A pulse to select the highlighted `Ignition` item.
2. Wait 3 seconds.
3. If nothing advances and the visible prompt has not changed, send one more A
   pulse to accept the default Continue/save prompt.
4. Do not move selection blindly unless a screenshot shows that Continue is
   not selected.
5. Wait for one of these discriminating outcomes:

```text
HLEIG-HOSTMOVIE: async start name=Comic1_2.bik result=1
HLEIG-HOSTMOVIE: async start name=Comic1_3.bik result=1
HLEIG-LEVELID: script path ... path=PacketAttack\Hack_1_2.tur
HLEIG-LEVELID: script path ... path=HardwareCrack\Hack_1_3.crack
```

The following outcome means the save did not restore the desired progression:

```text
HLEIG-HOSTMOVIE: async start name=Comic1_1.bik result=1
HLEIG-LEVELID: script path ... path=SoftwareHack\Hack_1_1.hack
```

Do not continue a blind A loop after seeing `Comic1_1` or
`SoftwareHack\Hack_1_1.hack`. Diagnose save selection and loading first.

### P4: movie skip and transition

If `Comic1_2`, `Comic1_3`, or another expected comic movie starts:

1. Wait 2 seconds after `Playing`.
2. Send A for 1200 ms to request/skip.
3. Wait 2 seconds after release.
4. Send a second A for 1200 ms to confirm the skip if the prompt remains.
5. Wait up to 20 seconds for the next movie or level path.

The two A pulses must remain separate. At the current cadence, a rapid pair can
coalesce into one held edge.

### P5: Act 13 success gate

Accept reachability only when all four records occur in one process and in
monotonic order:

```text
1. HLEIG-HWC-SHADOW: Script path staged=1 path=HardwareCrack\Hack_1_3.crack
2. HLEIG-HWC-SHADOW: Level identity accepted=1 reason=ok container=... path=HardwareCrack\Hack_1_3.crack
3. HLEIG-HWC-SHADOW: Scene relation accepted=1 scene=... owner=... generation=...
4. Hardware Crack shadow published ... grid=10x8 ... path_hash=...
```

The tag for the fourth line is `HLEIG-HOSTSCENE`.

These observations prove the intended callback sequence was reached:

```text
824CAC38 -> 82477D38 -> 82481618 -> 8247F4A8
```

`Script path staged=1` alone is insufficient. `Level identity accepted=1`
alone is insufficient. The scene relation and a published bounded snapshot are
required before claiming the live board was reached.

## 7. Timing budget

| Milestone | Normal observation | Hard timeout |
| --- | ---: | ---: |
| Launcher click to Activity creation | under 5 s | 15 s |
| Activity creation to EaHd host playback | about 45 s in recorded runs | 120 s |
| EaHd playback | 13.78 s | 20 s after Playing |
| EaHd completion to Blood/title request | about 12.3 s | 30 s |
| Title warning dismissal and Start | 2 to 8 s | 30 s after title |
| Ignition/save prompt response | 2 to 5 s | 15 s |
| One comic movie skip pair | 4 to 8 s | 30 s |
| Launcher click to Act 13 identity | not yet captured | 240 s total |

The maximum acceptable cold startup wait before the title becomes actionable is
180 seconds. The maximum whole-run budget to the Act 13 identity gate is 240
seconds. Missing those bounds calls for diagnostics, not more input pulses.

## 8. Earliest diagnostic point

Use the first missing predicate:

| First missing evidence | Earliest diagnosis |
| --- | --- |
| No `DeadSpaceIgnitionActivity created` | Launcher tap, foreground activity, game-data readiness, or power gate failed. |
| Activity exists but no `LaunchTitle succeeded` | Native startup, game root, SDL, or Vulkan initialization failed before title launch. |
| Launch succeeded but no `HLEIG-HOSTMOVIE` or `HLEIG-MOVIE` EaHd start | Splash/title script did not request the first movie, or host movie was not staged. |
| EaHd completed but no `Blood.bik` within 30 s | Splash relay, sign-in state, or cleanup transition is stuck. |
| A/Start down/up logs exist but no state transition | Holds are too short, a modal consumed the edge, or the guest input consumer did not reach the menu. |
| `Comic1_1.bik` or `SoftwareHack\Hack_1_1.hack` appears after Ignition | Save was not loaded or Continue/new-game selection was wrong. Stop; do not continue the route. |
| `Comic1_2.bik` or `PacketAttack\Hack_1_2.tur` appears | Save progression is plausible; continue the movie/transition stage. |
| Act 13 path is not published after expected skips | Movie completion/skip confirmation or guest script progression is stuck. |
| `Script path staged=1` but no level identity | `82477D38` was not reached, or manager/back-reference/path/object validation failed. |
| Level identity succeeds but no scene relation | `82481618` was not reached, or scene/owner generation does not match the level. |
| Scene relation succeeds but no snapshot | `8247F4A8` was not reached, owner mismatch occurred, or the board grid/snapshot was rejected. |
| All identity logs succeed but screen remains black | Reachability is proven; this is now a clear/present or visible-output defect. |

The shortest decisive log command is:

```powershell
adb -s dc6ffe9 logcat -d -v threadtime |
  Select-String -Pattern 'HLEIG-HWC-SHADOW|HLEIG-LEVELID|HLEIG-HOSTMOVIE|HLEIG-MOVIE|HLEIG-INPUT|HLEIG-HOSTSCENE|HLEIG-SCRIPT|HLEIG-VK|HLEIG-GUEST'
```

## 9. If the checkpoint does not load

The next diagnostic should remain read-only:

1. Hook `sub_8249D608` to record save-device/readiness state.
2. Hook `sub_8249DA60` to record package mount/create.
3. Hook `sub_8249E620` or the generic guest file-open path to prove
   `savedrive:\vt3_save.bin` was requested and read.
4. Record which title/script callback runs after the Ignition menu selection.
5. Capture the Continue/New Game prompt with `screencap` for selection order.

Do not patch the save payload, force `Continue`, or invent a save-load result.
The desired proof is that the guest itself read the package and selected the
next script state.

If no valid checkpoint can be loaded, the fallback is a full guest-authoritative
playthrough from Act 11. That requires deterministic state or visual feedback
for System Override and Packet Attack. A blind fixed sequence of A/X/Y/B and
stick moves is not yet supportable.

## 10. Sources

- `docs/ANDROID_SAVE_CONTRACT_RE_20261118.md`
- `analysis/android_save_flow_first_act_20261118.txt`
- `analysis/android_save_load_probe_20261118.txt`
- `analysis/visual_quality_triage_20261115.json`
- `analysis/ps3_hybrid_vs_xbox_visual_compare_20261115.json`
- `docs/PACKET_ATTACK_NORMAL_NAVIGATION_RE_20261119.md`
- `docs/PACKET_ATTACK_RUNTIME_IDENTITY_CORRECTION_20261119.md`
- `docs/HARDWARE_CRACK_HOST_BOUNDARY_RE_20261119.md`
- `docs/HARDWARE_CRACK_RUNTIME_VERIFICATION_20261119.md`
- `docs/HARDWARE_CRACK_SHADOW_PROBE_20261119.md`
- `docs/ANDROID_HOST_MOVIE_CONTINUATION_20261118.md`
- `docs/ANDROID_DIAGNOSTIC_OVERLAY_20261118.md`
- `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp`
- `projects/ds_ignition/src/host_scene_hardware_crack.cpp`
- `android-app/app/src/main/java/com/hleig/xbox360/DeadSpaceIgnitionActivity.java`

No file under `game/` was modified. No Android device was used or awakened.

## 11. Unverified

- The primary checkpoint has not been proven on Android to select Continue
  rather than New Game.
- The exact previously reached Hardware Crack leaf was not logged; the
  `Hack_1_3.crack` attribution remains a strong candidate.
- The Continue/New Game prompt's default selection and controller focus have
  not been captured on the current APK.
- The number and order of comic skip confirmations after loading the primary
  checkpoint have not been logged.
- No current-build run has produced all four Act 13 success records.
- System Override and Packet Attack do not yet have deterministic
  completion scripts suitable for blind ADB play.
- Save package state, current battery, temperature, and screen state were not
  re-read because this task explicitly prohibited device use.
