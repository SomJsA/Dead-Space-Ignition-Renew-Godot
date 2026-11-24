# Android performance probe: 2026-11-16

## Measured baseline

The phone build renders 1280x720 guest output into a 1920x1112 Vulkan surface
and presents a 1920x1080 rectangle with letterboxing.

- Guest paint interval: approximately 550-565 ms
- Guest rate: approximately 1.8 FPS
- Target: stable 30 FPS on a declared tablet
- Current target status: not met

Vulkan timing rules out the presentation path as the primary limiter:

- acquire: about 25-220 microseconds
- queue submit: about 56-1732 microseconds
- queue present: about 309-1422 microseconds

`simpleperf` over 15 seconds attributes most CPU samples to `SDLThread` and
`Main XThread`, while the GPU command thread is below one percent. The dominant
guest self-time symbol is `sub_8215AE58`, a synchronization/spin loop.

## Experiments ruled out

Each experiment was measured against the same startup window and rolled back
when it did not help:

- replacing a `db16cyc` delay spin with `std::this_thread::yield()`;
- disabling Vulkan/Android VSync;
- disabling SDL HIDAPI joystick support;
- pinning guest threads to the highest-frequency CPU cluster;
- Android ThinLTO;
- `-mcpu=cortex-a78`, which caused `SIGILL`.

The affinity experiment moved `Main XThread` from CPU0 to CPU4 but did not
improve the frame rate. The bottleneck is guest CPU/synchronization behavior,
not acquire, clear, submit, present, or compiler scheduling.

The machine-readable record is
`analysis/android_performance_probe_20261116.json`.

The 2026-11-17 queue-specific follow-up supersedes the earlier draw-packet
attribution. Guest queue wait-idle is about 538 ms, while the approximately
0.54 s packet timing includes GPU completion. Warm `.xsh` / `.xpso` data does
not remove it. The detailed shader isolation and next targets are in
[`ANDROID_GPU_SHADER_PROFILE_20261117.md`](ANDROID_GPU_SHADER_PROFILE_20261117.md).

The depth/render-target follow-up rejected `vkCmdClearAttachments` as a
replacement for the full-screen depth rectangles and showed that a one-sample
background shader saves only about 28 ms. The active investigation has moved
to the host render-target transfer and EDRAM resolve/store path; see
[`ANDROID_DEPTH_RT_PROBE_20261117.md`](ANDROID_DEPTH_RT_PROBE_20261117.md).

The transfer probe is now the highest-value result: a diagnostic global skip
reduced median title present time from 542 ms to 156 ms and the interactive
title screen still rendered. Production still needs mode-aware redundant
transfer elimination because a permanent global skip is not safe. Evidence is
in
[`ANDROID_RT_TRANSFER_PROBE_20261117.md`](ANDROID_RT_TRANSFER_PROBE_20261117.md).

A narrow production fast path now removes only dead incoming stencil transfers
for the verified full-screen depth/stencil overwrite draw. Median present time
is about 334.7 ms at the title, down from 538-541 ms, and about 353 ms in the
Ignition comic gameplay scene. The main menu, initial gameplay transition and
Hardware Crack minigame render correctly; save/profile and the other two
minigames remain open. See
[`ANDROID_DEAD_STENCIL_TRANSFER_FASTPATH_20261117.md`](ANDROID_DEAD_STENCIL_TRANSFER_FASTPATH_20261117.md).

## 2026-11-17 follow-up

ADB-only queue and packet probes found that the steady-state blocker is a
`PM4_DRAW_INDX_2` (`opcode 0x36`) draw and its `PM4_INDIRECT_BUFFER` parent,
not Vulkan acquire/clear/present or `PM4_WAIT_REG_MEM`. The app-private
ReXGlue shader cache was generated, but a second launch retained the same
draw cost. The detailed evidence is in
[`ANDROID_DRAW_HOTSPOT_20261117.md`](ANDROID_DRAW_HOTSPOT_20261117.md).

The prewarm and render-scale follow-up is negative but useful: a warm
`.xsh` / `.xpso` cache still leaves the title at 32 presents per 12 seconds
(median present 363.8 ms), lowering only the host display to 1280x800 does not
help, and the reported 960x540 video-mode aspect does not reduce the actual
1280x720 guest paint. Two more aggressive transfer-removal variants were
visually or behaviorally invalid and were reverted. See
[`ANDROID_PREWARM_SCALE_PROBE_20261117.md`](ANDROID_PREWARM_SCALE_PROBE_20261117.md).

Transfer command instrumentation now shows the dominant steady-state shape:
about 2,898 transfer draws and 924 stencil clear rectangles per 5.17-second
title/menu interval, or roughly 207 transfer draws per frame. Mode 5
depth-to-stencil emits eight draws per group because shader stencil export is
not enabled. The observed stencil-mask union is `0xFF`, so selective bit
removal is invalid. See
[`ANDROID_TRANSFER_COMMAND_PROFILE_20261117.md`](ANDROID_TRANSFER_COMMAND_PROFILE_20261117.md).
