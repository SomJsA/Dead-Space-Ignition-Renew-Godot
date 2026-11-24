# Android texture binding probe: 2026-11-17

This change is an Android-only diagnostic. It was compiled successfully, but
not executed because the phone is not currently present in ADB.

## Purpose

The Xbox PacketAttack BC2 page search found no direct tri-lobe match. The next
useful evidence must come from the actual draw, not another asset guess.

The binding probe records, for every unique draw/shader texture binding:

- vertex or pixel stage;
- shader ucode hash;
- fetch-constant mask and index;
- guest texture base;
- width and height;
- Xenos texture format;
- base allocation size;
- pitch in blocks;
- endianness;
- tiled and packed-mip flags;
- maximum mip level;
- depth or array size;
- dimension;
- signedness and host swizzle.

The log tag is `HLEIG-TEXBIND`.

## Activation

The probe is dormant unless the Android system property is set:

```powershell
adb -s dc6ffe9 shell setprop debug.hleig.texture_bindings 1
adb -s dc6ffe9 logcat -c
adb -s dc6ffe9 logcat -s HLEIG-TEXBIND:I
```

Disable it after capture:

```powershell
adb -s dc6ffe9 shell setprop debug.hleig.texture_bindings 0
```

The property and binding set are checked at draw time, so a fresh property
value does not require changing the game data.

## Patch

The reusable patch is
[`rexglue-android-texture-binding-probe.patch`](../patches/rexglue-android-texture-binding-probe.patch).
Apply it after the production
[`rexglue-android-dead-stencil-transfer.patch`](../patches/rexglue-android-dead-stencil-transfer.patch).

Validation performed:

- minimal probe-only patch generation;
- `git apply --check` passed against the external Android SDK tree;
- the patched Android `rexgpu-xenos-vulkan` target built successfully;
- probe changes were then removed from the SDK and the production APK was
  rebuilt with SHA-256
  `8e6fb1bdeecb1d8d2847f327ff6c17174e5dec78c2c164a53dac20743e2eb418`.

## Runtime sequence after reconnecting the phone

1. Install the probe-enabled APK.
2. Set `debug.hleig.texture_bindings=1`.
3. Use long ADB holds to reach Ignition and the Packet Attack board.
4. Capture at least one complete board-frame interval.
5. Group `HLEIG-TEXBIND` entries by shader hash and texture format.
6. Search for the tri-lobe draw's small texture or unsupported/non-BC2 format.
7. If no matching texture binding exists, inspect the node geometry and
   fragment shader rather than replacing an atlas page.

Machine-readable state is in
[`android_texture_binding_probe_20261117.json`](../analysis/android_texture_binding_probe_20261117.json).
