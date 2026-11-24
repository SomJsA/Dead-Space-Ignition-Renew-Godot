# Android visible-title late draw ablation: 2026-11-19

## Setup

This run isolates guest Vulkan draw execution from presentation at the visible
title state:

```text
debug.hleig.phase_trace=1
debug.hleig.draw_ablation=late
debug.hleig.android_present_mode=inline
debug.hleig.vulkan_black_frame=0
debug.hleig.hardware_crack_probe=0
```

`late` retains PM4 parsing, primitive processing, shader translation, texture
requests, render-target update, transfers, resolves, pipeline setup and present.
It skips only the final `CmdVkDraw` / `CmdVkDrawIndexed`.

The process warmed for 92 seconds, then 15 seconds of phase records were
captured. The title image was intentionally not valid under ablation.

## Result

| Field | normal visible title | late ablation |
| --- | ---: | ---: |
| Phase records | 42-44 / 15 s | 59 / 15 s |
| Frame interval p50 / p95 | `399-400 / 421-466 ms` | `267 / 284 ms` |
| PM4 p50 | `393-397 ms` | `272428 us` |
| Draw entry p50 | `3.3-3.4 ms` | `3293 us` |
| RT update p50 | `1.6-1.7 ms` | `1652 us` |
| Transfer p50 | `0.32 ms` | `307 us` |
| Resolve p50 | `0.45 ms` | `432 us` |
| Queue submit p50 | `73-103 us` in warm A/B | `251729 us` |
| Present-stage submit API p50 | not separated in warm A/B | `53 us` |
| Present p50 | `376-385 ms` | `252939 us` |
| Present calls | 1-2 | 1 |

The raw `submit_us` field is the complete Vulkan submission call made inside
PM4 translation, not the short final `present_submit_us` API interval. A later
audit recomputed the 59 phase records and corrected the p50 values above. The
separate `submit_wait_us` p50 is about `28 us`, so delayed fence completion is
not the dominant cost in this sample.

The late ablation skipped 141 draws per frame and improved the frame interval
from about 400 ms to 267 ms. Guest GPU draw execution is therefore a real cost:
roughly 120-150 ms.

But approximately 253 ms of present remains even when all guest Vulkan draws are
removed. The next problem is not simply the title shader or draw count. It is
the remaining GPU/compositor/present completion path.

## Interpretation

This result separates the 400 ms title cost into at least two groups:

```text
guest draw execution / downstream GPU work: approximately 120-150 ms
remaining present/completion/backpressure:  approximately 250 ms
CPU draw translation/RT/transfer/resolve:  below 10 ms combined
```

Do not compare this with `early` ablation. `early` also bypasses normal
render-target update, transfer and resolve generation. `late` is the useful
measurement for the remaining guest draw contribution.

The next valid experiment is the present-mode/backpressure probe:

- identify the actual FIFO/mailbox/immediate mode;
- test supported mode overrides in separate processes;
- determine whether `VK_SUBOPTIMAL_KHR` or a present semaphore/fence is
  serializing the queue;
- keep `draw_ablation=off` for all such runs.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_visible_title_late_ablation_20261119.logcat.txt` | 48805 | `651C11C17106EFA144801EED2C7ECDEBABAC6FC95E78B04CAC04E0B6017669A4` |
| `analysis/android_visible_title_late_ablation_20261119.png` | 111426 | `6EEF98855B06028CAD0BE492D9B92200746289BCE04048BC052BD1EF2DCCC652` |

The device was force-stopped, `draw_ablation` was restored to `off`, and the
screen returned to `mWakefulness=Asleep`. Battery was 100% and temperature
approximately 25.6 C.
