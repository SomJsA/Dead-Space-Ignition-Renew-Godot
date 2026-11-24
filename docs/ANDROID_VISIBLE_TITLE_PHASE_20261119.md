# Android visible-title phase profile: 2026-11-19

## Result

The first profiled visible Android title state runs at about 2.4 FPS because
the frame interval is dominated by Vulkan submit/present wall time, not by draw
translation or render-target transfer.

This run used:

```text
debug.hleig.phase_trace=1
debug.hleig.draw_ablation=off
debug.hleig.android_present_mode=inline
debug.hleig.vulkan_black_frame=0
debug.hleig.hardware_crack_probe=0
```

The process ran for 95 seconds. The final 40 visible-title phase records were
analyzed; no draw or transfer suppression was active.

## Visible-title phase stats

| Phase | p50 / p95 |
| --- | ---: |
| Frame interval | `399 / 433 ms` |
| PM4 scope | `392891 / 419792 us` |
| Draw entry | `3298 / 5712 us` |
| Render-target update | `1614 / 2673 us` |
| Transfer | `317 / 912 us` |
| Resolve | `456 / 2074 us` |
| Submit | `375064 / 406406 us` |
| Present API | `375982 / 407382 us` |
| Present total | `376471 / 407719 us` |
| Swap refresh | `1400 / 2894 us` |
| Guest-output submit | `1381 / 2853 us` |

The frame record count increased from earlier traces because phase records were
enabled through the visible title interval. The final screenshot shows the
correct titled scene with the diagnostic overlay, not a clear-only frame.

## Interpretation

The p50 frame interval is 399 ms. Present API alone is 376 ms, approximately
94% of the frame interval. Draw translation, render-target update, transfer and
resolve together are below 6 ms at p50.

The PM4 scope overlaps the other work and must not be added to the phase
totals. The `submit_us` and `present_api_us` values are also not assumed to be
independent wall-clock costs yet; they may be correlated by queue or
swapchain backpressure. What is clear is that the expensive interval is at the
submission/presentation boundary, not in the draw work.

Every visible present sample still returned:

```text
VK_SUBOPTIMAL_KHR (0x1000001003)
```

The next experiment must run at the visible-title state, not at the initial
black startup, and compare:

```text
requested=guest, effective=guest
requested=ui,    effective=ui
```

The comparison must record:

- the exact `vkQueueSubmit` start/end and acquire/present API threads;
- whether submit and present overlap or serialize on one queue;
- present p50/p95/max and frame interval in the same time window;
- whether `VK_SUBOPTIMAL_KHR` triggers swapchain recreation or repeated
  backpressure;
- whether any UI painter still races the forced guest mode.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_visible_title_phase_20261119.logcat.txt` | 201188 | `0CB058789560C2CD8F3386993B0E36E694F9E44C7D930807AEA8CDF04ECFABDF` |
| `analysis/android_visible_title_phase_20261119.png` | 1372327 | `C6C06C340AC8EF3E031002D5796DC40B6F648825D54D1F37D648409931BC1CE1` |

The APK used was the same first-visible-frame build documented in
`ANDROID_FIRST_VISIBLE_FRAME_20261119.md`.

The device was force-stopped, the probe properties were reset, and
`mWakefulness` returned to `Asleep`. Battery was 100% and temperature about
24.9 C.
