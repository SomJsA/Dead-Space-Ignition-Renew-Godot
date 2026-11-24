# Android virtual input layout probe: 2026-11-18

## Result

The landscape `VirtualXInputView` receives ADB touch input. On the current
1920x1200 window it lays out the A button at approximately `(1841,1018)`.

A synthetic tap there produced:

```text
layout 1920x1112 A=1846.7192,943.6432
layout 1920x1200 A=1840.92,1018.32007
button down index=0 x=1841.0 y=1018.0
button up index=0
```

The first layout pass is the intermediate 1920x1112 content surface; the final
Activity layout is 1920x1200. The second geometry is the one that should be
used for ADB touch coordinates.

## Diagnostic gate

`VirtualXInputView` now emits layout/button traces only when
`HLEIG-INPUT:I` is loggable:

```powershell
adb -s dc6ffe9 shell setprop log.tag.HLEIG-INPUT INFO
```

The property was reset after the probe. No unconditional release logging was
added.

## Consequence for movie skip

The guest movie double-A probe used the final A center and did not produce a
movie callback. The overlay itself is not dropping the touch; the remaining
issue is the guest movie skip/confirmation state or the expectation that A is
only valid after the skip prompt appears.

## Evidence

[`android_virtual_input_layout_probe_20261118.txt`](../analysis/android_virtual_input_layout_probe_20261118.txt)

SHA-256:
`15DCDE20AC3A158186D7B1CDCB33260F3634C5369C9BFC1076A87E55FDA55F5D`

Device state after the bounded probe: process stopped, `mWakefulness=Asleep`,
game data untouched.

## Landscape controller refinement

The single-view geometry was subsequently split into a pure-Java landscape
band, pointer ownership, dead-zone mapping, and multi-touch state. The
1920x1172 anchor table, coordinate behavior, and unit-test/build evidence are in
[`ANDROID_LANDSCAPE_XINPUT_LAYOUT_20261118.md`](ANDROID_LANDSCAPE_XINPUT_LAYOUT_20261118.md).
