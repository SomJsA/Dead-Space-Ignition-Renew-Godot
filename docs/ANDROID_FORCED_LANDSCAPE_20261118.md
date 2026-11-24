# Android forced landscape fix: 2026-11-18

## Root cause

Both Activities declared `android:screenOrientation="sensorLandscape"`, but
SDL called `setOrientation()` after creating its native window. In a resizable
window with no explicit SDL orientation hint, the bundled SDLActivity promoted
the request to:

```text
SCREEN_ORIENTATION_FULL_USER
```

The system therefore stayed at `ROTATION_0` while the tablet was physically
portrait. The Vulkan surface became `1200x1920`, the title rendered inside a
horizontal letterbox, touch geometry was rebuilt for the wrong View aspect,
and the measured frame rate fell to about 1.2 FPS with an 816 ms frame.

## Fix

`DeadSpaceIgnitionActivity` now overrides SDL's orientation callback:

```java
@Override
public void setOrientationBis(
        int width, int height, boolean resizable, String hint) {
    setRequestedOrientation(
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
}
```

This keeps the manifest intent authoritative even when SDL starts from a
portrait-sized window.

## Device verification

After reinstalling and restarting:

```text
mCurrentAppOrientation=SCREEN_ORIENTATION_SENSOR_LANDSCAPE
mCurrentRotation=ROTATION_90
app bounds=Rect(0, 0 - 1920, 1200)
land=true
```

The Activity remained the resumed foreground task. The 8-second capture is
still the expected black startup clear, but it now uses a landscape surface
instead of a portrait letterbox.

Evidence:

- Landscape startup capture:
  [`android_forced_landscape_8s_20261118.png`](../analysis/android_forced_landscape_8s_20261118.png)
  (SHA-256
  `4A0DB6A0B7F82ADD54D71AB14D9E58AD7800AEB79E6F5AA84472D955CB439435`)
- Rotation and guest-paint log:
  [`android_forced_landscape_20261118.txt`](../analysis/android_forced_landscape_20261118.txt)
  (SHA-256
  `45B4E066C06273D11FD1FFEA7DCEB9FD098DDBF13FA528ACFB60EC22E66EECA3`)

Verification build:

```text
.\gradlew.bat testDebugUnitTest assembleDebug
50 tests, 0 failures
BUILD SUCCESSFUL
```

The fixed instance is intentionally left running in landscape for direct user
inspection. The known cold-start black/green intervals remain a separate
startup-presentation and performance problem.

## Before/after

The portrait state was captured before the fix:

```text
surface 1200x1920
FPS 1.2  low 0.2  avg 1.3
frame 816.6 ms  p95 904.8
```

- Portrait/letterboxed control:
  [`android_current_user_view_20261118_small.jpg`](../analysis/android_current_user_view_20261118_small.jpg)
  (SHA-256
  `19A579B7DBAF6D7EDCA4B6CCD50646767DBEDB53BCBDEE236955954684EA8720`)

After forcing `SENSOR_LANDSCAPE`, the same cold path reached a normal
landscape title:

```text
surface 1920x1200
FPS 2.6  low 2.0  avg 3.5
frame 382.2 ms  p95 405.4
```

- Landscape title after fix:
  [`android_landscape_live_20261118_small.jpg`](../analysis/android_landscape_live_20261118_small.jpg)
  (SHA-256
  `D0C46322C702E83018E641C0E3EE3E9EDBB7947D127B21604C8D661C4D899CA3`)

The orientation fix removes roughly 2.2x of wall-clock frame time in this
startup sample and restores correct touch geometry, but it still leaves the
title around 2.6 FPS. It is not presented as the gameplay 30 FPS solution.
