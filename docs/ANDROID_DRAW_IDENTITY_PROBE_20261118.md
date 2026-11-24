# Android draw identity probe: 2026-11-18

This is an Android-only, decision-free diagnostic for the host-scene renderer
work. It was compile-checked and then runtime-validated on the Android device
through ADB only.

## Purpose

The host-owned Hardware Crack renderer needs the exact guest render identity
before it can replace any draw family safely. This probe records the tuple that
the title emits, without changing culling, pipeline selection, transfers,
resolves, memory ownership or presentation.

For each draw it records:

- vertex shader hash;
- pixel shader hash or `NULL`;
- primitive type and submitted index count;
- normalized color mask;
- normalized depth/stencil control value and its depth/stencil enable bits;
- `RenderPassKey.key`;
- guest surface pitch and framebuffer pitch in 32bpp EDRAM tiles;
- render-target path (`H` for host render targets, `I` for pixel-shader
  interlock);
- attachment 0 through 4 `RenderTargetKey` tuples.

A `RenderTargetKey` tuple is:

```text
key,base_tiles,pitch_tiles_at_32bpp,msaa_samples,is_depth,resource_format
```

An unbound attachment is `none`. `msaa_samples` is the raw Xenos enum value
(`0` is 1x, `1` is 2x and `2` is 4x).

Ownership transfers record:

- numeric transfer mode;
- source, destination and host-depth-source render target keys;
- EDRAM tile span (`start-end`);
- transfer rectangle count;
- transfer render pass key and destination pitch.

Transfer mode values follow the Vulkan render-target cache enum:

```text
0 color_to_depth
1 color_to_color
2 depth_to_depth
3 depth_to_color
4 color_to_stencil_bit
5 depth_to_stencil_bit
6 color_and_host_depth_to_depth
7 depth_and_host_depth_to_depth
8 color_and_host_depth_copy_to_depth
9 depth_and_host_depth_copy_to_depth
```

Resolve copy and resolve clear records include the same tile-span and rectangle
count information where applicable.

## Activation

The probe is dormant by default. It is checked only after a draw or transfer
has already been accepted, and it never feeds its values back into rendering.

```powershell
adb shell setprop debug.hleig.draw_identity 1
adb logcat -c
adb logcat -s HLEIG-DRAWID:I
```

Disable it immediately after capture:

```powershell
adb shell setprop debug.hleig.draw_identity 0
```

The log tag is `HLEIG-DRAWID`. Draw lines begin with `kind=draw`, ownership
transfers with `kind=transfer`, and resolve records with `kind=resolve`.

## Ordered Act 13 board capture

`debug.hleig.draw_identity=2` arms a capture after the current frame and
records up to two subsequent frames without deduplicating draw candidates.
The capture adds the Vulkan frame number, draw scissor registers and stencil
references and masks. Merged transfer groups report each constituent EDRAM
span and the resolve clear cutout when present. The cap is 4,096 rows per
frame. The logger emits a truncation marker at the cap. Stream logcat while
capturing and compare each frame's draw count with the phase trace before
using the frame for coverage work.

The incremental patch is
[`rexglue-android-draw-frame-capture.patch`](../patches/rexglue-android-draw-frame-capture.patch)
against the current Android SDK stack, including the present and transfer
attribution patches. `tools/summarize_android_draw_identity.py` accepts both
capture formats and counts events by frame when the frame field is present.

Cold PID 10121 loaded `HardwareCrack\Hack_1_3.crack` through Continue.
Frame 492 recorded 1,168 draw candidates, matching the phase trace, plus
132 transfer groups and 30 resolve events. Its 285 candidates with
`win_tl=01700000` and `win_br=02D00500` shared the same 2x-MSAA color and
depth attachments. Three runs of those candidates followed transfers that
covered rows above their window scissor. Frame 491 contained 1,067 draw
rows versus 1,168 in its phase trace, so the coverage observation uses
frame 492. These captures record host command construction. The capture
overhead makes them unsuitable for performance measurement.

The local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-12-frame-capture`.
The streamed log SHA-256 is
`188D1A4DE9232BB7072F1C36762CD221B3DFB808D697523C84694F2EB98D12CB`.
For screenshots of the guest scene, set `debug.hleig.hardware_crack_overlay=0`
before launching the title. With the Hardware Crack probe enabled, native
snapshot validation still runs and reports `Hardware Crack shadow sampled`.

## Runtime capture

A bounded 12-second launch/menu capture produced:

- 1,230 draw records;
- 779 transfer records;
- 225 resolve records;
- four unique vertex shaders and six unique pixel-shader identities including
  `NULL`;
- transfer modes `0-7` and `9`.

The full-screen depth/stencil target appeared with
`vs=1E6883FCCDE1F688 ps=NULL prim=8 idx=3 cm=00000000`, depth/stencil control
`00008777` or `00008776`, and concrete render-target tuples. For example:

```text
rp=00000006 pitch_px=640 pitch_tiles32=16 path=H
rt0=00308000,0,16,2,1,0

rp=00000084 pitch_px=1040 pitch_tiles32=13 path=H
rt0=00606B40,832,13,0,1,1
```

The log is
[`android_draw_identity_title_20261118.txt`](../analysis/android_draw_identity_title_20261118.txt)
with 485,462 bytes and SHA-256
`CB38D4B870AB5B41C7274AD390B68520676611D08EFA6236FF4E40F9157D5DD0`.
The compact capture record is
[`android_draw_identity_title_capture_20261118.json`](../analysis/android_draw_identity_title_capture_20261118.json)
with SHA-256
`269CEDE0021E3F019A86AF04E33BB0C8C80981B80E68D0454F10C6888EDE9518`.

## Evidence Schema

The reusable patch is
[`rexglue-android-draw-identity-probe.patch`](../patches/rexglue-android-draw-identity-probe.patch).
Apply it after the existing
[`rexglue-android-dead-stencil-transfer.patch`](../patches/rexglue-android-dead-stencil-transfer.patch)
and
[`rexglue-android-texture-binding-probe.patch`](../patches/rexglue-android-texture-binding-probe.patch).

The evidence structure is defined by
[`android_draw_identity_probe_20261118.schema.json`](../analysis/android_draw_identity_probe_20261118.schema.json).
Compile and runtime metadata is recorded in
[`android_draw_identity_probe_20261118.json`](../analysis/android_draw_identity_probe_20261118.json).

## Validation

- `git apply --check` passed against the external Android SDK tree.
- The patch was applied to that tree, then removed and rechecked.
- `rexgpu-xenos-vulkan` compiled and linked for Android ARM64.
- The probe ran on the Android device without changing rendering decisions.
- The process was force-stopped, `debug.hleig.draw_identity` was reset to `0`,
  and the screen returned to `mWakefulness=Asleep`.
- No file under `game/` was modified.
