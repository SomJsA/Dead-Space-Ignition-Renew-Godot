# Android present and draw-ablation phase trace

Date: 2026-11-19 (Asia/Hong_Kong)

## Status

Reusable ReXGlue patch:

```text
patches/rexglue-android-present-phase-trace.patch
```

Patch SHA-256:

```text
14F228804796B06162F0FFEF7FE18518EF3BB571791CE564993765053135121C
```

The patch was generated from the existing dirty ReXGlue working copy at:

```text
C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118
```

It contains only the difference between the immediately-before-edit snapshot
and the final edited files. Unrelated existing changes in that working copy are
not included.

Implemented:

- default-off, property-cached `debug.hleig.phase_trace=1`;
- one bounded `event=frame` line per guest swap, with no per-draw logs;
- cached `debug.hleig.draw_ablation=off|parse|early|late`;
- cached `debug.hleig.android_present_mode=inline|ui|guest`;
- requested and actual effective present modes logged separately;
- one bounded `event=paint_mode` line when the actual presenter mode changes;
- `parse` ablation after PM4 decoding and before `IssueDraw`;
- static checker under `tools/check_android_present_phase_trace.ps1`.

No Android device run was performed for this revised patch.

## Runtime evidence that invalidated the first patch

Two device rounds, one requested as `inline` and one requested as `ui`, both
executed final present on the same SDL UI thread. In each capture:

- `HLEIG-PHASE` ran on the GPU Commands thread;
- the final Vulkan present ran on a different `SDLThread`;
- the present thread was approximately 5-7 TIDs away from the GPU Commands TID.

The first patch treated `android_present_mode=inline` as if it forced inline
present. It did not. `inline` merely left the existing
`GetDesiredPaintModeFromUIThread` heuristic unchanged, and that heuristic
returns `kUIThreadOnRequest` when:

- the surface has implicit vertical sync; or
- any overlay layer exists.

Therefore the previous "inline vs ui" device comparison was effectively UI vs
UI. Its requested labels did not describe the actual paint mode. The revised
diagnostics explicitly separate:

```text
requested_present_mode
effective_present_mode
```

The actual effective value is recorded from `SetPaintModeFromUIThread` when the
presenter changes `paint_mode_`, not inferred from the requested property.

## Present mode semantics

Default:

```text
debug.hleig.android_present_mode=inline
```

`inline` is retained as the default compatibility label, but it means:

```text
use the existing GetDesiredPaintModeFromUIThread heuristic
```

It does not force `kGuestOutputThreadImmediately`. On the current Android
surface it is expected to report:

```text
requested_present_mode=inline effective_present_mode=ui
```

Force UI-thread present:

```text
debug.hleig.android_present_mode=ui
```

This forces `kUIThreadOnRequest`. It preserves the guest-output copy/gamma,
submission tracker, triple-buffer mailbox, present semaphores, three-frame
submission fence and reconnect state machine.

Force guest-output-thread present for bounded diagnostics:

```text
debug.hleig.android_present_mode=guest
```

This forces `kGuestOutputThreadImmediately`, so final `PaintAndPresent` runs on
the GPU Commands path. This mode exists only to make the A/B real. It is not the
default and should be used only for bounded captures because it can serialize
`vkQueuePresentKHR` with later PM4 processing.

The actual inline path remains available through the normal heuristic when the
surface is paintable and neither implicit vsync nor overlays select the UI
path. There is no mid-run automatic downgrade from a stalled forced UI mode.

Configuration is read once per process. Changing a property requires restarting
the app.

## Logging contract

Frame line:

```text
HLEIG-PHASE event=frame frame=...
  requested_present_mode=inline|ui|guest
  effective_present_mode=unknown|none|ui|guest
  draw_ablation=off|parse|early|late
  pm4_us=... pm4_calls=...
  draw_parse_us=... draw_parse_skips=...
  draw_entry_us=... draw_entries=...
  draw_early_us=... draw_early_skips=...
  draw_late_us=... draw_late_skips=...
  rt_update_us=... rt_updates=...
  transfer_us=... transfer_calls=...
  resolve_us=... resolve_calls=...
  submit_wait_us=... submit_wait_calls=...
  submit_us=... submit_calls=...
  swap_refresh_us=... swap_refreshes=...
  guest_output_submit_us=... guest_output_submit_calls=...
  present_submit_us=... present_submit_calls=...
  present_api_us=... present_api_calls=...
  present_total_us=... present_calls=...
  notify_us=... notify_calls=...
```

The actual log is one physical line. Fields are wrapped above for readability.

Paint-mode selection line, emitted only when the effective mode changes:

```text
HLEIG-PHASE event=paint_mode requested_present_mode=... effective_present_mode=...
```

There are no `HLEIG-PHASE` statements in draw, command translation, transfer or
resolve loops. The implementation uses atomic counters rather than a mutex per
phase or per draw.

## Draw ablation positions

| Mode | Exact position |
| --- | --- |
| `off` | Default; no draw is skipped. |
| `parse` | PM4 draw packet has been read, draw registers and DMA metadata have been written, remaining packet payload has been consumed, then the path returns before `VulkanCommandProcessor::IssueDraw`. |
| `early` | Inside `IssueDraw`, before `BeginSubmission`, primitive processing, shader translation, texture requests, render-target update, transfer/resolve generation and Vulkan draw encoding. |
| `late` | Normal CPU-side `IssueDraw`, render-target update, transfer and resolve work remain, but the final `CmdVkDraw` or `CmdVkDrawIndexed` is skipped. |

`early` is therefore not a draw-only experiment: it also bypasses the normal
per-draw render-target transfer/resolve path. `late` is the closest experiment
for retaining setup while removing the Vulkan draw packet.

## Correct A/B method

Use one scene, one resolution, one input state and short bounded captures.
Restart the app before each property set because configuration is cached.

Control on the current surface:

```powershell
adb shell setprop debug.hleig.phase_trace 1
adb shell setprop debug.hleig.draw_ablation off
adb shell setprop debug.hleig.android_present_mode inline
```

Expected control:

```text
requested_present_mode=inline
effective_present_mode=ui
event=paint_mode requested_present_mode=inline effective_present_mode=ui
```

Forced guest A:

```powershell
adb shell setprop debug.hleig.phase_trace 1
adb shell setprop debug.hleig.draw_ablation off
adb shell setprop debug.hleig.android_present_mode guest
```

Expected A:

```text
requested_present_mode=guest
effective_present_mode=guest
```

Forced UI B:

```powershell
adb shell setprop debug.hleig.phase_trace 1
adb shell setprop debug.hleig.draw_ablation off
adb shell setprop debug.hleig.android_present_mode ui
```

Expected B:

```text
requested_present_mode=ui
effective_present_mode=ui
```

For each capture, correlate:

- GPU Commands TID from the `event=frame` phase line;
- final present TID from existing `HLEIG-VK present` logs;
- `present_total_us`, `present_api_us` and `present_calls`;
- `submit_wait_us` and `submit_calls`;
- guest script dispatch rate and PM4 read-pointer progress;
- `SurfaceFlinger` frame timeline and composition duration;
- screenshot hash, input acknowledgement and thermal/battery gates.

The A/B is valid only when the effective values and thread IDs match the
requested modes. A requested `inline` capture with effective `ui` is a control,
not the guest-thread arm.

Bounded log command:

```powershell
adb logcat -v threadtime -s HLEIG-PHASE:I HLEIG-VK:I HLEIG-SCRIPT:I
```

## Build validation

Isolated build directory:

```text
out-android-phase-trace-20261119
```

Target:

```powershell
cmake --build out-android-phase-trace-20261119 `
  --target rexgpu-xenos-vulkan -j 2
```

Result: Android arm64 Vulkan target linked successfully.

Runtime artifact:

```text
out/android-arm64/librexgpu-xenos-vulkan.so
bytes: 53097216
SHA-256: DDEBDFE8D3C007A3CFAF94F7974BC20FFB2F821F2F2F80EA18E0CF252B891611

out/android-arm64/librexgpu-xenos-null.so
bytes: 4858296
SHA-256: 4A2A9C7D75C07D40A2F0B4449AAB73DA04E5AB7606DCAF2D860B29EBBBA00C28
```

The full Android `ds_ignition` target then linked successfully. The null Xenos
backend also embeds the phase-trace object, so its Android link now includes
`log`; without that CMake rule the full build stops at
`undefined symbol: __android_log_print`.

## Static validation

Command:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass `
  -File tools/check_android_present_phase_trace.ps1
```

Result:

```text
PASS phase trace defaults off
PASS draw ablation defaults off
PASS Android present defaults inline
PASS phase trace property is cached by the trace config
PASS draw ablation property is cached by the trace config
PASS Android present mode property is cached by the trace config
PASS all draw ablation modes are parsed
PASS guest present mode is parsed
PASS phase lines distinguish requested and effective present modes
PASS paint mode changes have one bounded diagnostic line
PASS parse ablation returns after PM4 decode and before IssueDraw
PASS early ablation is at IssueDraw entry
PASS late ablation is before Vulkan draw encoding
PASS UI present mode uses kUIThreadOnRequest
PASS guest present mode explicitly forces kGuestOutputThreadImmediately
PASS actual presenter paint mode changes are recorded
PASS guest-output refresh remains on the existing driver path
PASS guest-output submission tracker remains active
PASS three-frame submission fence remains active
PASS phase trace flushes once at swap notification
PASS Android null Xenos backend resolves the phase trace log symbol
PASS phase logs are bounded to frame and paint-mode changes
PASS draw and command sources have no phase log statements
Android present phase trace static checks passed.
```

The patch is also checked against a fresh tree containing only the pre-edit
snapshot files before being copied to `patches/`.

## Frame-boundary limitation

`EndFrame()` runs immediately after `NotifySwap()`. In the forced guest mode,
final present normally occurs before this flush. In UI mode, final present may
occur after the flush and be accumulated into the next frame. The requested and
effective mode fields make this distinction visible.

All durations are host wall-clock or Vulkan API wall time. They are not GPU
timestamp query results.

## Runtime A/B result

The rebuilt APK was installed on device `dc6ffe9`. New fields made the
requested/effective distinction visible.

```text
requested=guest, effective=guest: 9 phase frames
requested=ui,    effective=ui:   10 phase frames
```

Stable medians:

| Field | forced guest | forced UI |
| --- | ---: | ---: |
| Frame interval p50 | 366 ms | 350 ms |
| `submit_us` p50 | 341437 | 324480 |
| `present_api_us` p50 | 343370 | 325673 |
| `present_total_us` p50 | 344179 | 326088 |

Forced guest did not unlock PM4 progress or improve cadence. It also exposed a
measurement problem: present-mode change logs alternated `guest` and `ui`, and
guest-phase records often contained `present_api_calls=2`. The UI painter
intentionally downgrades `kGuestOutputThreadImmediately` to
`kUIThreadOnRequest` while painting, then the requested guest setting can set
it back. Guest and UI presentation therefore overlap in this diagnostic mode.

This is not a clean final architecture, but it is enough to reject the claim
that simply moving final present off the GPU Commands thread already fixes the
350 ms floor. The duplicate UI/guest present path must be eliminated before a
final causal A/B.

Runtime evidence:

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_present_guest_20261119.logcat.txt` | 38504 | `77378285EBD0DFE510A19F77C87EDA207C22E5D14634774B89C9BB6A0F21B824` |
| `analysis/android_present_guest_threads_20261119.txt` | 5128 | `9D81585995103DDFAEBBA3A726B5CB817EC24C094A7D12ECA22D7E44F5D06C85` |
| `analysis/android_present_ui_forced_20261119.logcat.txt` | 16965 | `825F3C09899E72B490FCD6A14A7606317E067FD82AC392BDF51A2660C3F45416` |
| `analysis/android_present_ui_forced_threads_20261119.txt` | 5218 | `134B2B259A3E2A91A634BDF557FC523FE1E36E207347F8AAECD4250AF6C5CA5D` |

## Still unverified

- A clean guest-only run with all UI paint requests suppressed or acknowledged.
- Whether duplicate UI/guest presentation contributes materially to the
  325-345 ms present floor.
- UI mode has no automatic stalled-present to inline downgrade.
- `resolve_us` and `transfer_us` are CPU command-recording scopes, not GPU
  timestamps.
