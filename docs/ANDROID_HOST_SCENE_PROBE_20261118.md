# Android host-scene snapshot probe: 2026-11-18

## Status

A default-off, read-only snapshot path for the first interactive minigame is now
compiled into the Android title. It does not suppress or replace guest rendering
yet.

Enable only for diagnostics:

```text
debug.hleig.host_scene_probe=1
```

The normal runtime value remains `0`.

## Data path

```text
sub_82481288(scene)
  -> scene+0x24 owner
  -> owner+0x40C width
  -> owner+0x410 height
  -> owner+0x518 20x20 pointer grid
  -> cell+0x64 type
  -> cell+0x70 owner
  -> owner+0xC48 current player
  -> packed JNI snapshot
  -> HardwareCrackOverlayView
```

The native side performs bounded reads only, copies the cells into contiguous
host arrays and publishes at most every 100 ms. It never writes guest memory and
never changes the guest result, input or save state.

## Android overlay

`HardwareCrackOverlayView` is non-clickable, non-focusable and starts `GONE`.
It becomes visible only after a valid snapshot arrives. The virtual controller
and performance overlay remain the interactive and diagnostic layers.

## Verification

Completed:

- C++ cross-build of `libmain.so`;
- Gradle unit tests and debug APK assembly;
- normal title startup with the probe property disabled;
- a property-on title run with no crash before the target scene callback.

Not yet verified:

- target scene snapshot versus guest pixels;
- width/height pointer-table consistency across all level resources;
- result-write or script-transition invalidation;
- leased suppression of guest draw/present.

Do not enable guest render suppression until the target scene has produced
matching snapshots on the physical device.
