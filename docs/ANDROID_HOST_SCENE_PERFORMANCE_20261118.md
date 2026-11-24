# Android host-scene performance gate: 2026-11-18

## Conclusion

Stable 30 FPS cannot be reached by replacing one shader or transfer path.
Measured Hardware Crack behavior is:

- normal path: 353.8 ms median present, about 2.8 FPS;
- all render-target transfers disabled: 156.4 ms, about 6.4 FPS;
- all guest draws disabled: roughly 53.3 ms, about 18.8 FPS.

The viable route is a host-owned Hardware Crack scene renderer and presenter,
with guest logic, input translation, script transitions and outcomes retained.

## Guest draw family

The primary cost marker is the full-screen depth/stencil family:

- vertex shader `1E6883FCCDE1F688`;
- rectangle list with three indices;
- no pixel shader;
- color mask zero;
- depth write enabled;
- at least one non-`Keep` stencil operation.

Skipping this family reduced queue wait from 538.4 ms to 55.2 ms. Replacing it
with `vkCmdClearAttachments` alone was incorrect because later passes consume
its depth/stencil state. Remove it only when the host replaces the entire scene.

Pixel shader `404BA1D40DB021F9` is a 50-sample title/background convolution, not
a minigame takeover target. The one-sample approximation changes the image and
belongs to a later title/menu phase.

## Exact identity tuple

Before changing behavior, record:

```text
VS hash
PS hash or NULL
primitive/index count
color mask
depth/stencil state
RenderPassKey.key
framebuffer pitch
attachment[0..4].RenderTargetKey
```

`RenderTargetKey` must include `base_tiles`, `pitch_tiles_at_32bpp`,
`msaa_samples`, `is_depth` and `resource_format`. Transfer records must include
mode, source/destination keys, tile span and rectangle count.

The dormant probe should also record:

- current `.crack`/`.tur`/`.hack` scene path;
- guest caller return address;
- scene-instance generation;
- whether the draw belongs to the leased host scene.

## Hardware Crack first

Enter host mode only when `HardwareCrack/*.crack` is requested. Do not trigger
on the startup `HardwareCrackSet` bundle, which is preloaded.

The default first instance is `HardwareCrack\Hack_1_3.crack` at script offset
`0xAA68`. The action path remains
`sub_824C1E58 -> sub_824C19C8`, with the bridge feeding semantic actions rather
than screen-coordinate joystick injection.

Implementation order:

1. add a property-gated, decision-free identity probe;
2. capture one PC Hardware Crack level: scene object, update callback, render
   callback, result write and render tuple;
3. implement the cached Hardware Crack action queue and host renderer behind
   `debug.hleig.host_scene=hardware_crack`;
4. suppress the guest render batch only for that scene lease;
5. release the lease after the guest writes its outcome, then fall back to guest
   rendering for the next script state.

The first item is implemented as
[`rexglue-android-draw-identity-probe.patch`](../patches/rexglue-android-draw-identity-probe.patch).
It is dormant unless `debug.hleig.draw_identity=1`, logs under
`HLEIG-DRAWID`, and never feeds its values back into rendering. The exact log
fields and evidence schema are documented in
[`ANDROID_DRAW_IDENTITY_PROBE_20261118.md`](ANDROID_DRAW_IDENTITY_PROBE_20261118.md).
The probe was runtime-validated with 1,230 draws, 779 transfers and 225 resolve
records in a 12-second title/menu capture. Hardware Crack still needs its own
leased-scene capture.

## 30 FPS acceptance

For a fixed 12-second Hardware Crack run:

- host-render p95 frame time is at most 33.3 ms over 300 frames;
- guest logic advances at 30 ticks/s;
- no active guest Xenos draws are submitted for the leased scene;
- touch action acknowledgement occurs within one guest tick;
- success, failure, retry and script return match the guest baseline;
- battery temperature remains below 45 C and the app does not outrun charging.

Any mismatch, stale snapshot, unknown state or script transition immediately
restores the existing guest renderer.

## Follow-up scenes

- Packet Attack uses `PacketAttack/*.tur` and must first identify the tri-lobe
  glyph binding. Do not repeat a whole-page atlas replacement.
- System Override uses `SoftwareHack/*.hack` and needs a separate state/rule
  audit because its resource layout differs.
- Transfer micro-optimizations remain fallback work; they are not the path to
  30 FPS.
