# Android black-frame first pixel sample: 2026-11-19

## Scope

This is the first physical-device run of the default-off content probe from
commit `b646df5`.

The probe was enabled only for this bounded run:

```text
debug.hleig.vulkan_black_frame=1
debug.hleig.phase_trace=0
debug.hleig.draw_ablation=off
debug.hleig.android_present_mode=inline
debug.hleig.hardware_crack_probe=0
```

No draw, transfer, resolve, clear, present or input behavior was suppressed.
The run lasted 25 seconds. The app was force-stopped and the device returned to
`mWakefulness=Asleep`.

## Runtime path

The first active guest output arrived late:

```text
time    08:04:25.088
swap_id 1
result  source_ok
guest   1280x720
display 1280x720
format  6
rb_swap 1
```

The first refresh and publication succeeded:

```text
guest_refresh_begin swap_id=1 mailbox=1 version=0 path=compute_gamma fxaa=0 pwl=0
guest_refresh_end   swap_id=1 mailbox=1 version=0 result=submitted
guest_publish       swap_id=1 mailbox=1 version=0 result=published submit=submitted
```

The final presenter did consume it and did draw:

```text
final_consume paint=84 swap_id=1 mailbox=1 version=0 image=1 refresh_ok=1
flow          paint=84 swap_id=1 has_effect=1 effect=0 output=1920x1080 at=0,60
final_draw    paint=84 swap_id=1 has_effect=1 effect=0 rect=0,60 1920x1080
clear_after   paint=84 swap_id=1 pending=0 has_effect=1 full_clear_after_guest=0
```

Before the timeout, the run recorded 132 swapchain acquires, 49 guest swaps,
49 guest publishes and 48 active final consumes.

## Pixel samples

All three taps for `swap_id=1` returned successfully and all were black:

```text
tap=source
  result=ok format=37 at=636,356 size=8x8
  non_black=0/64 mean_rgb=0.00,0.00,0.00

tap=guest_gamma
  result=ok format=64 at=636,356 size=8x8
  non_black=0/64 mean_rgb=0.00,0.00,0.00
  gamma=compute fxaa=0

tap=swapchain
  result=ok format=37 at=956,596 size=8x8
  non_black=0/64 mean_rgb=0.00,0.00,0.00
  has_effect=1
```

This rules out, for this first active sample, the hypotheses that
`has_effect` was false, that a full clear was issued after the guest draw, or
that the final content draw was skipped.

The black pixels existed in the guest swap source before the final presenter
copy/draw. The current sample cannot distinguish:

- a legitimate black intro/fade frame;
- a guest source image whose layout/view/format is being interpreted as black;
- a guest game path that has not produced visible content yet.

The first active sample is therefore a source-side black result, not proof that
the whole startup interval is broken at the final swapchain stage.

Every observed present result was:

```text
VK_SUBOPTIMAL_KHR (0x1000001003)
```

Present latency in this diagnostic run was highly variable:

```text
first active present: 341 us
later examples:       229142 us, 347823 us, 773908 us
```

These values are diagnostic only. The content probe adds one-shot readbacks and
fence waits and must not be used as a performance baseline.

## Android layer evidence

SurfaceFlinger listed the target activity and SurfaceView layers:

```text
ActivityRecord com.hleig.xbox360/.DeadSpaceIgnitionActivity
SurfaceView[com.hleig.xbox360/com.hleig.xbox360.DeadSpaceIgnitionActivity]
SurfaceView[...](BLAST)
```

The bounded screenshot was black, but all three content taps already showed
black before the final surface draw. The layer is present; this run does not
justify a compositor-only diagnosis.

## Required next sample

The content probe must be extended with a bounded delayed sample selector:

```text
debug.hleig.vulkan_black_frame_sample_after_ms=30000|60000|90000
```

Only the first active guest output at or after that threshold should be
sampled. Each process must still have a hard maximum of one three-tap group.
Sampling only `swap_id=1` cannot distinguish a legitimate black intro from
persistent black guest output.

If a delayed sample becomes non-black while the screenshot becomes visible,
the startup result is a timing/fade issue. If delayed samples remain black while
the mailbox and final draw remain active, investigate source view, format,
layout, swizzle and guest scene selection next.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_bfc_first_20261119.logcat.txt` | 169017 | `85200319065AFB9403A9AAF4A30CC8A4A4D54332A7A2A0F92DBE117A70A40586` |
| `analysis/android_bfc_first_20261119.png` | 111137 | `9B04BFBDC92A2F542F195799C329D0464E283164817FEE9058674DFD63B6E8D4` |
| `analysis/android_bfc_first_window_20261119.txt` | 70086 | `8418C15EF114D5F6A728EDAC9BAC1F4AC2598C987084CB814F3ED2A895CF02A9` |
| `analysis/android_bfc_first_sf_list_20261119.txt` | 4348 | `4D80058C900AD012A6CF5FDB5239ECEBC60419439B96811072985E3C823764F0` |

APK:

```text
bytes: 15767902
SHA-256: D4094910CE9CA26CB417745B68A8D7C978FB7E50F4281B2C74B75CFFEFDD6054
```

Final device state: 100% battery, about 24.4 C, app force-stopped, screen
asleep.
