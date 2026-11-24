# Android landscape virtual XInput layout: 2026-11-18

## Scope

This change addresses the remaining touch-layout defect in the Android SDL
Activity:

- the controls must read as a two-handed landscape controller rather than a
  portrait arrangement;
- the geometry must remain usable on the 1920x1172 tablet window and on other
  landscape aspect ratios;
- touch must produce semantic Xbox inputs, not screenshot coordinates;
- two sticks and multiple face/system buttons must be able to remain active
  together;
- stick noise needs a radial dead zone.

This branch did not modify `game/`, native movie tracing, the SDL controller
JNI surface, or run ADB. The game-data tree is untouched.

## Layout strategy

`VirtualXInputGeometry` is a pure-Java layout and coordinate mapping layer. It
is independent of `android.graphics` and is covered by JVM unit tests.

The layout uses the current View coordinate space:

- Android has already rotated `MotionEvent` coordinates into local View
  coordinates;
- applying the physical display rotation again would rotate input twice;
- `onSizeChanged()` and `onConfigurationChanged()` rebuild the geometry from
  the current `width`, `height`, and display rotation marker;
- a transient portrait-sized View still keeps the controller horizontal instead
  of switching to a vertical arrangement.

The control band is capped at a 1.90 landscape aspect ratio and centered when
the physical display is wider. This prevents the left and right thumbs from
being pushed to the extreme edges on 21:9 or 8:3 panels.

At 1920x1172 the approximate centers are:

| Control group | Approximate position |
| --- | --- |
| Left stick center | `(278, 1004)`, visual radius `103` |
| Right stick center | `(1469, 1004)`, visual radius `95` |
| A button | `(1803, 1004)`, visual radius `49.5` |
| X / B vertical offsets | `929 / 1080` |
| Back / Start | `(904, 88)` / `(1016, 88)` |

The right stick and face cluster are separated rather than sharing the same
bottom-right cell. The face cluster is anchored to the reachable right edge of
the control band, while the system buttons stay centered at the top.

## Coordinate and input rules

`VirtualXInputController` owns pointer assignments and emits semantic events:

- one pointer can own one button or one stick at a time;
- different pointers can hold separate buttons and both sticks simultaneously;
- a button remains held until its own pointer is released;
- moving a stick pointer outside the visual ring keeps capture until
  `ACTION_UP`/`ACTION_CANCEL`, then resets that stick to zero;
- cancellation and geometry replacement release every held control.

Stick mapping is radial:

```text
dead zone:             0.16 of the stick travel radius
visible travel radius: 0.78 of the visual stick radius
output:                smoothly rescaled into the unit circle
```

This removes small touch jitter without making the first movement outside the
dead zone jump to full deflection. The values are constants on
`VirtualXInputGeometry` so a later per-scene tuning pass can change them in one
place.

## Files

- `android-app/app/src/main/java/com/hleig/xbox360/VirtualXInputGeometry.java`
- `android-app/app/src/main/java/com/hleig/xbox360/VirtualXInputController.java`
- `android-app/app/src/main/java/com/hleig/xbox360/VirtualXInputView.java`
- `android-app/app/src/main/java/com/hleig/xbox360/DeadSpaceIgnitionActivity.java`
- `android-app/app/src/test/java/com/hleig/xbox360/VirtualXInputGeometryTest.java`
- `android-app/app/src/test/java/com/hleig/xbox360/VirtualXInputControllerTest.java`

The overlay still sends A/B/X/Y, Back/Start, and both analog sticks through
`SDLControllerManager`; it does not synthesize touchscreen coordinates or invoke
guest actions directly.

The Activity now calls `releaseInput()` during pause, and the View also releases
all owned pointers when detached. This prevents a held virtual button or stick
from surviving a focus loss or suspend transition.

## Digital directions

The four directional buttons sit above the left stick. The touch controls
send SDL's native D-pad button codes through the same virtual Xbox 360 device.
Releasing a direction ends its input immediately. The extended pulse used
for face buttons and Start remains specific to those controls.

On 2026-11-20, cold PID 20693 entered `HardwareCrack\Hack_1_3.crack` via
Continue. Holding the on-screen left arrow produced XInput mask `0x0004` and
moved the guest cursor from (5,4) to (4,4). Holding up produced mask `0x0001`
and moved it to (4,3). Both analog axes were zero at the button-down samples.
The original guest board showed the resulting cursor position. Each touch
was held for 2.2 seconds in this test. The 28-interval SurfaceFlinger sample
around the gestures measured 1.149 FPS and 868.8 ms p50.

The snapshot uses the guest's column-major slot table and publishes the
active player's validated column and row. Local captures are in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-18-dpad`.
The Android build and 61 Java tests passed. The save and header hashes
matched the original, and the run finished with the process closed and
display off.

## Verification

The local SDK path is supplied through `ANDROID_HOME=D:\AndroidSdkHLEIG` so the
worktree stays clean.

```text
.\gradlew.bat testDebugUnitTest assembleDebug --no-daemon
BUILD SUCCESSFUL
40 tests, 0 failures, 0 errors, 0 skipped
```

The two new suites contribute 13 tests:

```text
VirtualXInputGeometryTest     8
VirtualXInputControllerTest   5
```

Debug APK:

```text
android-app/app/build/outputs/apk/debug/app-debug.apk
bytes: 15259213
sha256: 0D3E89CA752AC3DA87F315F7D14FB52FDCC80D45C15FFBA3D52B7836FA738610
```

The merged build was installed through ADB and captured in landscape after a
10-second bounded run. The sticks occupy the lower-left and lower-right
two-hand grip areas, ABXY forms a separated lower-right cluster, and
Back/Start remain centered at the top.

- Device screenshot:
  [`android_landscape_xinput_device_20261118.png`](../analysis/android_landscape_xinput_device_20261118.png)
  (SHA-256
  `C26EB18BD916B321113E271BAE036E4F637C0E6D482A2435BD17ADE9BF836001`)
- Filtered lifecycle log:
  [`android_landscape_xinput_device_20261118.txt`](../analysis/android_landscape_xinput_device_20261118.txt)
  (SHA-256
  `F20F77A7A252E2CADB565C6DF516FE286DFD1BADFE23109EB75E308D02CDAA27`)

The visual framing is confirmed. Physical multi-finger feel and simultaneous
stick/button ergonomics still need a human hands-on pass.

## Hardware Crack touch D-pad

The touch D-pad sits above the left stick. A cold run of the Act 13
Continue route verified left and up at XInput with both analog axes
neutral. The cursor moved from `(5,4)` to `(4,4)` to `(4,3)`.

Run 22 sent a nominal 60 ms touch on the left arrow. Android dispatched
both touch edges about 8 ms apart, between guest polls. The cursor
stayed at `(5,4)`. The board was presenting around 1.1 FPS.

The touch view now remembers the XAM sample count for the direction when
pressed. On release, it keeps the SDL key down until the guest samples
that direction, with a 1,500 ms deadline measured from the press. Pause
and touch cancellation release the button immediately. The counter is
exported by `patches/rexglue-android-dpad-readback.patch` on top of
`patches/rexglue-android-xinput-trace.patch`.

Run 23 installed APK SHA-256
`F5F6D276B8E4C4AB390EC2282B38DA665D4C6BDFB591CA7CB81392B3B656A171`.
The same Act 13 route accepted nominal 60 ms touches for left and up.
XInput reported bits `0004` and `0001`, with both stick axes at zero.
The guest cursor advanced exactly one cell per touch from `(5,4)` to
`(4,4)` to `(4,3)`. The combined APK passed 61 Android unit tests.

The final 29.281 seconds of captured SurfaceFlinger history during the
board interaction contained 35 intervals at 1.195 FPS. The p50, p95 and
p99 intervals were 857.624, 1,169.479 and 1,169.499 ms. The 1% low was
0.855 FPS, based on one interval.

Evidence is saved under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-23-dpad-readback`.
The save payload and header hashes matched their pre-run values. The
game stopped and the screen turned off at 100% battery and 26.6°C.
