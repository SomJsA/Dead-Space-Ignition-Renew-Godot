# Android virtual XInput face-layout correction: 2026-11-19

## Scope

This change corrects the physical orientation of the Android virtual Xbox
face cluster. It does not change the Vulkan renderer, guest draw behavior,
title data, or scene leases.

The prior implementation rotated the ABXY diamond 90 degrees:

```text
      X
Y           A
      B
```

The corrected, standard Xbox orientation is:

```text
      Y
X           B
      A
```

## Implementation

`VirtualXInputGeometry` now anchors the four semantic buttons as follows:

- `Y` above the face center;
- `X` left of the face center;
- `B` right of the face center;
- `A` below the face center.

The touch hit testing and controller event route are unchanged. The app still
emits semantic Xbox buttons through `SDLControllerManager`; it does not inject
guest game state or raw screenshot coordinates.

`VirtualXInputGeometryTest.tabletLandscapeUsesTwoHandedBottomBandAnchors` now
asserts all four independent directions instead of only checking a relative
left/right relation.

## Verification

Build and JVM tests passed:

```text
.\gradlew.bat testDebugUnitTest assembleDebug --no-daemon
BUILD SUCCESSFUL
```

The rebuilt APK was installed on device `dc6ffe9` and the non-exported SDL
Activity was launched through root ADB for a bounded ten-second capture.
Observed final layout:

```text
layout 1920x1200 rotation=1 landscape=true
left stick   = 278.4,1028.4
right stick  = 1468.8,1028.4
A button     = 1725.1,1105.4
```

The screenshot visibly confirms `Y` above, `X` left, `B` right, and `A` below.
The two sticks remain in the lower left and lower right bands, and Back/Start
remain above the center.

This capture also confirms that the title is still black and not yet playable:
the diagnostic overlay reported `FPS 17.6`, `low 6.6`, `avg 9.4`, and
`present 0x3B9ACDEB`. The face-layout fix must not be interpreted as a first
frame or performance fix.

## Evidence

- `analysis/android_xinput_face_layout_20261119.png`
  - SHA-256:
    `A9A65E75CF37EE67B6CA23762F3F687B983340987E0677B045AC7852A09246C1`
- `analysis/android_xinput_face_layout_20261119.logcat.txt`
  - SHA-256:
    `791AB576EDD74A9CED1EB83F429BF245626CAF114CF3DC3BA39008D39059B569`

The device was forced stopped and returned to `mWakefulness=Asleep` after the
capture. Battery was 97% and temperature about 26 C.

## Remaining work

- Multi-finger ergonomics still need a bounded hands-on pass.
- Window insets and cutout safety are a separate layout issue and were not
  folded into this correction.
- The first-frame black-screen path remains owned by the Hardware Crack host
  render closure and Vulkan present investigation.
