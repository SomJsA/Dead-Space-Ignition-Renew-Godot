# Android virtual XInput orientation fix: 2026-11-17

## Observed problem

The game surface rendered a landscape 1280x720 guest image, but the Activity
window remained in portrait orientation and measured 1200x1920. The transparent
`VirtualXInputView` calculates all controls from its own `width` and `height`,
so it was laying out a portrait gamepad over a rotated landscape game surface.

The result was:

- right stick at `0.73 * 1200`;
- lower-right face buttons near the same area;
- visible Y/right-stick overlap;
- ADB coordinates that did not intuitively match the apparent game layout.

## Fix

`DeadSpaceIgnitionActivity` is now declared as:

```xml
android:screenOrientation="sensorLandscape"
```

The transparent controller and SDL surface now share the landscape coordinate
space.

## Verification

Through ADB:

- before the fix, `screencap` produced a 1200x1920 portrait image;
- after the fix, the resumed Activity captured at 1920x1200;
- the lower-right face cluster and right stick no longer use portrait width
  positions;
- the process and screen were stopped/put to sleep immediately after the check.

Machine-readable evidence is in
[`android_virtual_xinput_orientation_20261117.json`](../analysis/android_virtual_xinput_orientation_20261117.json).
