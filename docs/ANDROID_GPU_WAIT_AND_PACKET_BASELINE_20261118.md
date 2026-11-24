# Android GPU wait and Packet Attack baseline

Date: 2026-11-18 (Asia/Hong_Kong)

Scope: ADB-only investigation on device `dc6ffe9`. No PC game process was used,
no file under `game/` was changed, and the display was returned to
`mWakefulness=Asleep` immediately after the bounded identity capture.

## Build identity

| Item | Value |
| --- | --- |
| Package | `com.hleig.xbox360` |
| Version | `0.2-android-launcher` (`versionCode=2`) |
| APK | 25,430,723 bytes |
| APK SHA-256 | `AA5EEB182B95347335677FEBE3F38F08FE945090EC6AE46C9A8B25A90AB7AE43` |
| Installed APK SHA-256 | identical to the local debug APK |
| Installed `libmain.so` Build ID | `2eee3a4b2facfea95824d800af863044dfe975ad` |
| Android ABI | `arm64-v8a` |

The local and installed APK hashes match, and the installed unstripped host
build in `projects/ds_ignition/out/build/android-arm64-mainfix/libmain.so`
carries the same build ID. The runtime symbols in the samples therefore match
the referenced build.

## Busy wait is downstream of GPU completion

`sub_8215AE58` is a D3D GPU progress/hang detector, not a script VM wait.
Its static strings include GPU-hung, D3D9D/D3D9I and PIX crash-dump wording.
`sub_82111830` repeatedly calls that detector.

A default-off mid-assembly experiment yielded every sixteenth poll with
`sched_yield`. It made the title frame interval worse:

- frame interval approximately 355-370 ms before;
- approximately 370-400 ms with the experiment;
- system CPU increased from roughly 87% to 179%.

The hook still cost about 7.26% CPU when its property was disabled. The
experiment was deleted from the source and CMake and is not present in the
current build. Do not retry it as a 30 FPS fix.

## Pure Packet Attack CPU baseline

The clean 12-second sample was taken before the later draw-identity capture:

```text
simpleperf record -e cpu-cycles:u -f 1000 --call-graph fp \
  -p 7989 --duration 12
```

The sample contains 32,260 observations and 0.803% unresolved callchains.
Top self costs were:

| Symbol | Self |
| --- | ---: |
| `__imp__sub_8215AE58` | 30.23% |
| `__kernel_clock_gettime` | 17.03% |
| `__imp__sub_82111830` | 10.88% |
| `sub_82390DC8` | 9.95% |
| `savegpr` / `restgpr` | 5.09% / 4.86% |
| `@plt` | 4.08% |
| `__imp__sub_8211F2B8` | 2.80% |

The wait detector is therefore the dominant CPU symptom, but yielding alone
does not remove the GPU dependency that causes it.

Evidence:

- `build/analysis_archive_20261119/analysis/android_packet_pure_baseline_20261118.perf.data`
  (local ignored archive),
  11,987,364 bytes, SHA-256
  `155377003EA53CA6FFA7100221DF506902C11F551486082CEDD44B88B5B826E3`;
- [`android_packet_pure_baseline_20261118.report.txt`](../analysis/android_packet_pure_baseline_20261118.report.txt),
  SHA-256
  `42BBDF211D52E8692CB3BD3CE7DA086829F23949DDD756D01AFFE7AFC5CD5555`;
- [`android_packet_pure_baseline_20261118.children.txt`](../analysis/android_packet_pure_baseline_20261118.children.txt),
  SHA-256
  `FB06FD01C181D4942FE090D2EED3671E39661E5F036C8C9D0914950AD03EF905`.

## Packet Attack logic and presentation split

`RuntimeScriptProbeTick()` measures the actual script dispatch loop. In the
clean Packet Attack sample it mostly advanced at 28-32 dispatches/s. A later
sample immediately before the identity capture also produced repeated
`rate_hz=30.3` windows.

Presentation is independently serialized:

- consecutive `HLEIG-VK present` calls were commonly 0.7-0.9 seconds apart;
- the same windows often reported 720-900 ms inside `vkQueuePresentKHR`;
- Android `OpenGLRenderer` composition also reported 0.8-1.4 second frames
  under the same GPU load.

This is direct evidence that guest logic can remain authoritative near 30 Hz
while the current guest render/present path runs at roughly 1.2-1.4 FPS.
Optimizing a shader or transfer alone cannot satisfy the host display target.

## Packet Attack draw identity

The identity probe was enabled only after the game was already sitting on the
Packet Attack three-lobe board. The bounded capture ran for 8 seconds and was
then disabled:

```powershell
adb shell setprop debug.hleig.draw_identity 1
adb logcat -c
adb logcat -v threadtime -s HLEIG-DRAWID:I HLEIG-SCRIPT:I HLEIG-VK:I
adb shell setprop debug.hleig.draw_identity 0
adb shell input keyevent 223
```

The probe is decision-free, but the logcat volume itself changes performance.
This capture is an identity table only and is not a performance baseline.

Observed records:

| Record | Count | Unique |
| --- | ---: | ---: |
| draw | 15,478 | 144 complete identities |
| transfer | 1,242 | 65 complete identities |
| resolve | 309 | 20 complete identities |

The capture contains 35 distinct vertex shaders and 44 distinct pixel shaders,
including `NULL`. Transfer modes `0, 1, 2, 3, 4, 5, 7, 9` are present.

The dominant Packet Attack/UI draw families are:

| Occurrences | VS | PS | Primitive | Indices | Render pass | Pitch |
| ---: | --- | --- | ---: | ---: | --- | ---: |
| 4,187 | `E249929DCADB4D8F` | `202C375F8559CCE8` | 4 | 6 | `0000008D` | 1280 |
| 3,600 | `3291EB6B17552818` | `5FFE2B7BA8E3093F` | 4 | 78 | `0000008D` | 1280 |
| 1,560 | `9830A538530FABD7` | `74A6809AF68DCF27` | 4 | 6 | `0000008D` | 1280 |
| 894 | `5F2340B14E44E60A` | `3222945D337B8737` | 4 | 6 | `0000008D` | 1280 |
| 720 | `978E33F4BF2A4F06` | `91FBF79958B949AB` | 4 | 6 | `0000008C` | 640 |

The first four families use depth target
`00688300,768,16,1,1,1` and color target
`00088000,0,16,1,0,0`. They are the first candidates for the host-owned
Packet Attack presenter and later suppression audit. They are not yet proven
to be exclusively board content; menus and overlays must be checked against
the live scene lease before any draw is skipped.

Evidence:

- [`android_packet_draw_identity_20261118.txt`](../analysis/android_packet_draw_identity_20261118.txt),
  4,531,617 bytes, SHA-256
  `4B5F1B5AE266948B0633AA6F2B6E11A022F4CADE57897BFA8B63F56A5C0067A8`;
- [`android_packet_draw_identity_20261118.json`](../analysis/android_packet_draw_identity_20261118.json),
  SHA-256
  `241BB064433174C8ED1E041FDF8594DD649EA851B455727C459B39F39B05B966`;
- [`android_packet_clean_board_ready4_20261118.png`](../analysis/android_packet_clean_board_ready4_20261118.png),
  SHA-256
  `f8482da91648a0e8f53cf528446a909f5ddaeed4fa277803d009db51f03e9697`.

The compact JSON is reproducible with:

```powershell
python tools/summarize_android_draw_identity.py `
  analysis/android_packet_draw_identity_20261118.txt `
  analysis/android_packet_draw_identity_20261118.json
```

## Sign-in compatibility

The recurring sign-in warning is suppressed at the Android XAM boundary:
`sub_8214A5A0` returns a nonzero local no-UI completion instead of entering
the unsupported Xbox Live UI path. A 90-second title run produced no recurring
sign-in-status warning. This compatibility path still requires save/profile
and complete playthrough regression.

Evidence:

- [`android_signin_nonzero_90s_20261118.png`](../analysis/android_signin_nonzero_90s_20261118.png);
- [`ANDROID_XAM_PROFILE_COMPAT_20261118.md`](ANDROID_XAM_PROFILE_COMPAT_20261118.md).

## Next gate

1. Add a bounded, read-only Packet Attack snapshot at the post-update boundary.
2. Show scene/owner generation, action/course phase, selected slot, steering,
   resource counters and child mode in a non-clickable Android overlay.
3. Compare the shadow snapshot with the clean Packet Attack board.
4. Freeze one complete draw table with a stable scene generation before adding
   any host-owned presenter or draw suppression.
5. Never suppress present for the whole frame. Unknown scene identity, pointer
   range, phase or resource generation must immediately fall back to guest
   rendering.
