# Android present phase trace runtime baseline: 2026-11-19

## Scope

This checkpoint integrates commit `6d10fe5` and the ReXGlue patch
`patches/rexglue-android-present-phase-trace.patch` into a debug APK, then runs
two bounded Android baselines:

- requested present mode `inline`;
- requested present mode `ui`.

Both runs used:

```text
debug.hleig.phase_trace=1
debug.hleig.draw_ablation=off
debug.hleig.host_scene_probe=0
debug.hleig.packet_shadow=0
debug.hleig.packet_draw_lease=0
debug.hleig.packet_level_identity=0
```

No guest draw, render-target transfer, resolve, depth/stencil, input or save
behavior was suppressed.

## Build and device

Runtime library source:

```text
C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118
```

Staged runtime artifact:

```text
out/android-arm64/librexgpu-xenos-vulkan.so
bytes: 53048264
SHA-256: 1667F6678FF00B1BBF3D98824C747C56D2C57B9168EF79A4F3EE4D5F52EE99F7
```

Debug APK:

```text
bytes: 15214453
SHA-256: 23593EA33C7BF4CBC27D7D18A58FAD02B93EEB34ACF240329413589FD3D8EE4F
```

Gradle `testDebugUnitTest assembleDebug` passed. Device `dc6ffe9` was launched
only through ADB and root Activity start. It remained within the safety gate:
99-100% battery, about 25.2 C, and returned to `mWakefulness=Asleep` after each
run.

## Runtime result

Both 15-second runs emitted 21 `HLEIG-PHASE` records after startup. Stable
phase medians/p95 were:

| Field | `inline` | `ui` |
| --- | ---: | ---: |
| Phase records | 21 | 21 |
| Frame interval p50/p95 | `350 / 484 ms` | `349 / 450 ms` |
| `pm4_us` p50/p95 | `355862 / 467706` | `356280 / 458692` |
| `draw_entry_us` p50/p95 | `2161 / 40231` | `2098 / 41000` |
| `rt_update_us` p50/p95 | `1104 / 39283` | `1128 / 40029` |
| `transfer_us` p50/p95 | `265 / 38437` | `264 / 39155` |
| `submit_us` p50/p95 | `337400 / 349219` | `334211 / 347716` |
| `present_api_us` p50/p95 | `338016 / 350045` | `335601 / 348469` |
| `present_total_us` p50/p95 | `339067 / 350477` | `336361 / 348800` |

Stable frames still contained draws and render-target work:

```text
draw_entries   = 148
rt_updates     = 130
transfer_calls = 138
resolve_calls  = 16
```

Every observed final present returned:

```text
result = 0x1000001003
```

That value is `VK_SUBOPTIMAL_KHR`; it is not by itself evidence that the image
content is correct.

The screenshots are byte-identical black frames with the diagnostic overlay.
Both report `native frame metrics unavailable`. The screen therefore remains
black while native phase and Vulkan present records advance.

## Why the first A/B is not a decoupling comparison

Thread-name capture changes the interpretation:

- `HLEIG-PHASE` is emitted on `GPU Commands`;
- the final `VulkanPresenter::DriverPaintAndPresent` record is emitted on an
  `SDLThread`, not on `GPU Commands`;
- this is true for both requested `inline` and requested `ui`.

One observed `inline` process was `24521`:

```text
HLEIG-PHASE frame=8  tid=25385  GPU Commands
HLEIG-VK present #91 tid=25380  SDLThread
```

One observed `ui` process was `24285`:

```text
HLEIG-VK present #19 tid=25103  SDLThread
GPU Commands tid=25109
```

The requested value in the phase line is `inline` or `ui`, but it is not the
effective paint mode selected after Android surface heuristics.

`Presenter::GetDesiredPaintModeFromUIThread()` preserves the existing
`kUIThreadOnRequest` selection when the surface has implicit vsync or overlay
layers. The current `inline` property does not force
`kGuestOutputThreadImmediately`; it leaves that heuristic in control. On this
device both requested modes therefore converged on the same SDL UI-thread
present path.

The near-identical timing is expected from that convergence. It does not prove
that moving final present off the GPU Commands thread cannot improve PM4
progress.

## Required follow-up

The patch must add:

- `requested_present_mode` and `effective_present_mode` in `HLEIG-PHASE`;
- a bounded paint-mode selection/change log;
- a diagnostic-only `android_present_mode=guest` mode that explicitly forces
  `kGuestOutputThreadImmediately`;
- `android_present_mode=ui` continuing to force `kUIThreadOnRequest`;
- `inline` preserving the existing heuristic and remaining the default.

Only a fresh-process `guest` versus `ui` run on the same title state can answer
whether final present blocks PM4 progress. The `guest` mode must remain
diagnostic and must not become a shipping default until visual correctness,
mailbox freshness and input-to-photon latency are measured.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_phase_trace_inline_20261119.logcat.txt` | 24818 | `6C501DA1FF6F91EB8C08EF18DA4A753016AE4B78BD320C366DF97F39B730FCA0` |
| `analysis/android_phase_trace_ui_20261119.logcat.txt` | 24728 | `BCD62E0F108539D01B8B1F01BE6177836BA8BF7EE45D637D65A3729EC31B3D61` |
| `analysis/android_phase_trace_inline_20261119.png` | 83011 | `102B21F66B7D71F44F1AB8854BD004C67B99A0E3ABF3A22600B802C613C988DB` |
| `analysis/android_phase_trace_ui_20261119.png` | 83011 | `102B21F66B7D71F44F1AB8854BD004C67B99A0E3ABF3A22600B802C613C988DB` |
| `analysis/android_phase_trace_inline_threads_20261119.txt` | 5308 | `0229B69593D535871D71B62F0EA7F8694E1EDF2804BA0594C20606A6FB0C6951` |
| `analysis/android_phase_trace_inline_threads_20261119.logcat.txt` | 12411 | `E42B9AC882B721196800CF1669D46C0F63A7ABD61F75E432474C558C6878EC6F` |
| `analysis/android_phase_trace_ui_threads_20261119.txt` | 5668 | `D68478EC5254D0FE5BEDBB869F93B1782FAC259D0B43696226758250F5B8C201` |
| `analysis/android_phase_trace_ui_threads_20261119.logcat.txt` | 6436 | `19A8C55450517BFB7FD58272806C36E8EB0EC438F9342C066216B1C1B85DD24E` |

## Remaining work

- Produce the corrected `guest` versus `ui` A/B.
- Determine why Java `FrameStatsBridge` reports native frame metrics
  unavailable while `HLEIG-PHASE` and `HLEIG-VK` are active.
- Determine why all present calls return `VK_SUBOPTIMAL_KHR`.
- Separate present backpressure from the black-frame content path.
- Keep draw ablation off for all Hardware Crack object/snapshot validation.
