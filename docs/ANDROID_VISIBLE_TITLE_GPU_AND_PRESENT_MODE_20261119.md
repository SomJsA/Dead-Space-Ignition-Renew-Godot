# Android visible-title GPU and present-mode audit: 2026-11-19

## Result

The Adreno 610 is approximately 97.8% busy during the visible-title steady
state. This explains why changing the Vulkan present mode does not fix the
roughly 2.4 FPS cadence.

Device support and observed selection:

| Override request | Hardware support | Selected | Result |
| --- | --- | --- | --- |
| `default` | `mailbox`, `fifo`, two unknown enum values | `fifo` | baseline |
| `mailbox` | supported | `mailbox` | still about 2.4 FPS |
| `immediate` | unsupported | `fifo` fallback | no change possible |
| `fifo_relaxed` | unsupported | `fifo` fallback | no change possible |

The swapchain uses four images at 1920x1200 after the startup resize.

## Mailbox A/B

The visible-title mailbox run produced 42 phase frames in 15 seconds:

| Field | p50 / p95 |
| --- | ---: |
| Frame interval | `399 / 420 ms` |
| PM4 | `390795 / 414483 us` |
| Draw entry | `3365 / 5528 us` |
| Render-target update | `1697 / 3019 us` |
| Transfer | `319 / 580 us` |
| Resolve | `446 / 621 us` |
| Submit | `64 / 233 us` |
| Present API | `374761 / 400857 us` |
| Present calls | `1 / 1` |

The selected present mode was logged as `mailbox`, not a fallback. The present
API remained at roughly 375 ms, essentially identical to FIFO.

## GPU busy evidence

Two kgsl cumulative samples taken 15 seconds apart at the visible title:

```text
sample A: gpubusy=1027570 1028091
sample B: gpubusy=1047750 1048726
```

Delta:

```text
busy ticks  = 20180
total ticks = 20635
busy ratio  = 97.80%
```

The GPU is effectively saturated. A blocked `vkQueuePresentKHR` is therefore
consistent with waiting for GPU work/completion, not merely an unsupported
present mode.

## Combined with late ablation

At the visible title:

```text
normal present p50: about 375 ms
late draw ablation present p50: about 253 ms
```

The final guest draw commands account for roughly 120-150 ms, but the remaining
GPU/composition work is still about 250 ms. The 97.8% kgsl busy ratio confirms
that the remaining interval is GPU-side, not a sleeping CPU loop.

## Next work

The next useful evidence is GPU-side attribution, not another thread move:

- identify which title draw shaders/families dominate GPU execution;
- correlate the 50-sample title/background candidate with GPU busy time;
- test bounded single-family draw exclusion while retaining transfer, resolve
  and present;
- inspect whether mip generation, shader translation feedback or texture upload
  work remains active after the visible frame;
- avoid blind global draw suppression, especially for Hardware Crack depth and
  stencil passes.

Memory pressure is not the primary steady-state cause: the 15-second app memory
audit showed only 13 major faults, a 3 ms pressure increment and stable PSS.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_present_mode_default_20261119.logcat.txt` | 38010 | `5C933EB56F77F91601276A7BB3BFE2EBFD13C6901398881803BAEFC2EA06A012` |
| `analysis/android_visible_title_mailbox_20261119.logcat.txt` | 40283 | `9DB538CB9D211114BA9A6B2A70CA6EE69DE914BC755DCF89A454F581A6765648` |
| `analysis/android_visible_title_mailbox_20261119_small.png` | 175623 | `6E1747DF9EB520A94F709BA9DCC47E14B086E962B4D4B9F54502E8C25CBD522B` |
| `analysis/android_visible_title_immediate_20261119.logcat.txt` | 41101 | `23AC2B5BFA45F151975AABD29CB12FBDDBC120DC1FADFE23A6BB47D96598A72C` |
| `analysis/android_visible_title_immediate_20261119_small.png` | 180115 | `5356785CA72B6E2C4829B5EEE29A217BF0AB02C39E4A060F46F839FB9A4EE02F` |
| `analysis/android_present_mode_immediate_startup_20261119.logcat.txt` | 28039 | `6CFF3264E9E19AB06E07AC3FA9980F0946C2D5D4C85AEC97990C63E65CEF9AA2` |
| `analysis/android_present_mode_fifo_relaxed_startup_20261119.logcat.txt` | 28468 | `C679489F9E8D8E66DA5D685EA5AC8AB9A58B9F3DA52E8980E68D3D0ECF00EE77` |
| `analysis/android_visible_title_gpu_a_20261119.txt` | 81 | `CE7C85732DBF6B90EB92FA4DBED9B1274610A8AFE10A4F4787E7854853C02010` |
| `analysis/android_visible_title_gpu_b_20261119.txt` | 81 | `1FC15C270DD878FDD5E96BEDDB2CBCA8147FBFEA5B2A7AF57F0A1FFF3783DC3B` |

The app was force-stopped, properties were reset to non-authorizing values, and
the device returned to `mWakefulness=Asleep`. Battery was 100% and temperature
approximately 26.7 C after the GPU sample.
