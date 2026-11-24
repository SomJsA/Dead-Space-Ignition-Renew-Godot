# Android virtual XInput: 2026-11-16

## Input path

The Android shell now creates a transparent touch controller over the SDL
surface:

`touch -> VirtualXInputView -> SDLControllerManager -> Android joystick -> SDL gamepad -> ReXGlue XInput`

The virtual device uses SDL device ID `-100`, name `Xbox 360 Controller`,
vendor/product `0x045e:0x028e`, six axes, one hat, and the standard 16-button
mask. Both sticks, A/B/X/Y, Start, and Back are exposed.

## Verification

On the Xiaomi Android 14 phone, virtual A produced XInput button `0x1000` and
virtual Start produced `0x0010` with focus and capture active. The game menu
was reached through the gamepad path.

At the current guest rate near 1.8 FPS, short ADB taps can fall between polls.
Use an 800-1000 ms hold for automated tests:

```powershell
adb shell input swipe 1846 1034 1846 1034 900
```

Those coordinates assume the current 1920x1200 landscape layout and final A
button position. The machine-readable record is
`analysis/android_virtual_xinput_20261116.json`.

The control geometry is isolated in one Java view so it can be rearranged per
scene after the minigame controls are mapped from decompiled code.

## 2026-11-17 orientation fix

The overlay previously computed portrait coordinates over a landscape guest
picture. The Activity is now fixed to `sensorLandscape`, and the resulting ADB
capture is 1920x1200 instead of 1200x1920. See
[`ANDROID_VIRTUAL_XINPUT_ORIENTATION_20261117.md`](ANDROID_VIRTUAL_XINPUT_ORIENTATION_20261117.md).
