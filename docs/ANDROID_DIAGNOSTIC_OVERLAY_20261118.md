# Android diagnostic overlay and low-FPS touch input: 2026-11-18

## Result

Android now has an opt-in diagnostic overlay and a virtual-button pulse policy
that survives the current low guest frame rate. A 1200 ms A pulse dismissed the
periodic sign-in warning, a following 1200 ms Start pulse entered the real
Ignition main menu, and the overlay remained visible without consuming touch
events.

The overlay is disabled by default and can be enabled from:

```text
Launcher -> Experimental -> Performance overlay
```

It renders at the upper-left of the SDL window with a six-pixel corner radius,
does not request focus, and does not intercept input.

## Statistics

The Java layer owns a 300-sample rolling window in `FrameStats`:

- current, minimum and average FPS;
- current, p95 and maximum frame interval;
- average, p95 and maximum present duration;
- a nearest-rank percentile calculation that is independent of Android.

`FrameStatsBridge` now resolves the native Vulkan diagnostics ABI and supplies
the actual sequence, present interval, present API duration, surface extent,
result and guest-output mailbox. The earlier placeholder message remains only
for the startup interval before the runtime becomes visible:

```text
native frame metrics unavailable
```

The overlay still shows battery percentage, battery temperature, host-movie
state and the active Start pulse while collecting. This avoids presenting
Android UI-thread cadence as if it were guest FPS.

The physical-device sample resolved live metrics after startup:

```text
FPS 2.7  low 2.2  avg 6.6
frame 365.4 ms  p95 366.0  max 449.4
present avg 65.58  p95 348.80  max 434.01 ms
seq 104 | 1920x1200 | guest ok/0 | present 0x3B9ACDEB
```

The implementation and build provenance are documented in
[`ANDROID_FRAME_DIAGNOSTICS_BRIDGE_20261118.md`](ANDROID_FRAME_DIAGNOSTICS_BRIDGE_20261118.md).

## Input finding

Guest paints on the tablet are roughly 380 to 400 ms apart during the current
slow path. The measured virtual-input results were:

| Pulse | Result |
| --- | --- |
| 2 ms | guest ignored the button |
| 180 ms A | sign-in warning remained |
| 420 ms Start | title remained |
| 800 ms A | sign-in warning remained |
| 1200 ms A | warning dismissed |
| 1200 ms Start | real main menu entered |

The periodic sign-in warning can return after several minutes. The reliable
ADB/manual sequence is:

1. if the warning is visible, send A;
2. send Start within the next few seconds;
3. wait for the menu transition before sending another action.

The reverse trace in
[`ANDROID_TITLE_INPUT_RE_20261118.md`](ANDROID_TITLE_INPUT_RE_20261118.md)
explains the timing requirement. `XamInputGetState` derives a new Start edge
from the current button mask; the notification then reaches
`XCustomGetLastActionPress`, which asks `GetKeystroke` for the Start key with
the keydown flag still set. A user-visible Java down/up pair alone is not proof
that this later consumer ran while the key was still down.

The relevant chain is:

```text
Start edge -> notification 0x06000003
  -> sub_824C0660 -> sub_824A2470
  -> sub_824B5EF8 -> sub_824B5DA8
  -> action index 2 + keydown flag 0x0001
```

The current conservative policy is:

```text
A/B/X/Y: 1200 ms
Start:   1200 ms
Back:    1000 ms
```

The release/repeat semantics remain guest-native. A second touch of the same
button cancels the pending release and continues the down state, so rapid
presses are coalesced rather than producing an immediate extra edge.

This is explicitly a low-FPS compatibility setting, not the final 30 FPS touch
feel. Once guest-present timing is available through the JNI bridge, the hold
policy should be reduced to cover the observed polling interval dynamically.

## PC parity

The parallel PC branch `codex/pc-diagnostic-overlay` implements the matching
host contract:

- FPS and one-second guest frame stats;
- frame interval min/average/p95/max;
- title/window/draw resolution;
- draw calls, vertices, process memory and DXGI local memory where available;
- optional Present CPU timing from an isolated runtime patch;
- `F10` toggle, disabled by default.

The PC build remains at the normal 3840x2160 window. Present GPU is shown as
`N/A` rather than substituting frame time.

## Evidence

- Final menu with overlay:
  [`android_overlay_hold1200_menu_final.png`](../analysis/android_overlay_hold1200_menu_final.png)
  (SHA-256
  `C2EF1267D429BDE980B4AABE132B8A2521561572EF7E5799A8CD897912612453`)
- Readable final-menu preview:
  [`android_overlay_hold1200_menu_final_small.jpg`](../analysis/android_overlay_hold1200_menu_final_small.jpg)
  (SHA-256
  `6263A1F5B4D77F8AAF7FA216125688C5C6AD3F5FF5EB32BACBA477C42ECA59FD`)
- Input and lifecycle log:
  [`android_overlay_hold1200_menu_final.full.txt`](../analysis/android_overlay_hold1200_menu_final.full.txt)
  (SHA-256
  `844AB686571AAE970DED06800E5C9892663738461A51D1558B4CCE2BA40D379A`)
- Live native frame metrics on device:
  [`android_frame_stats_device_20261118.png`](../analysis/android_frame_stats_device_20261118.png)
  (SHA-256
  `09C28F7ED923F6803F43A074279399ED60ECF2E65A4356221DF1CFEB11CEEBCB`)
- Filtered native metrics log:
  [`android_frame_stats_device_20261118.txt`](../analysis/android_frame_stats_device_20261118.txt)
  (SHA-256
  `A3F6D2CC5531B294EB31FF17E31E328AB62E9436AA9762E988330B8EAA2AA8BC`)
- 420 ms Start failure control:
  [`android_start_tap420_after_warning_small.jpg`](../analysis/android_start_tap420_after_warning_small.jpg)
  (SHA-256
  `01A0F6AFEF0B665DE711A8B0E85C225DA1DA2330D8A3910E1112E4054F2EE3CB`)
- 420 ms control log:
  [`android_start_tap420_after_warning.full.txt`](../analysis/android_start_tap420_after_warning.full.txt)
  (SHA-256
  `D092F531B5CDE1BDD32B27C72935E3043AE8BF04B3A8F14F4DC0E5E7E22F7789`)

The control log records the 420 ms down/up interval and the title screen still
visible afterwards.

## Verification

```text
.\gradlew.bat testDebugUnitTest assembleDebug
50 tests, 0 failures
BUILD SUCCESSFUL
```

Debug APK:

```text
bytes: 25361501
sha256: 2EACF1D83C4882A1F81D0EBFF8E13D1029C45B32CB7542586AEFEC3AACC7A24A
```

The final device run used ADB only. The app was force-stopped, all
`debug.hleig.*` properties were reset to `0`, and the tablet returned to
`mWakefulness=Asleep`. Final state was 100%, 24.0 C and on AC power.
