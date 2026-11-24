# Android transfer command profile: 2026-11-17

This probe used only ADB on the Xiaomi `2405CRPFDC` (Adreno 610). The tablet
was not used and `game/` was not modified.

## Result

The remaining frame-time problem is transfer command volume, not a single
unnecessary shader compile or a stale clear.

In a stable title/menu sample, consecutive 5.17-second intervals repeatedly
reported:

- 1,960 `PerformTransfersAndResolveClears` calls;
- 2,898 transfer draw calls;
- 924 stencil clear rectangles;
- 14 completed present intervals, about 2.7 FPS;
- median present duration 351.9 ms.

That is approximately 140 transfer entry calls, 207 transfer draws and 66
stencil clear rectangles per frame.

## Transfer modes

The same interval produced these executed transfer groups after the production
dead-stencil fast path:

| Mode | Enum | Groups |
| --- | --- | ---: |
| 0 | color to depth | 98 |
| 1 | color to color | 182 |
| 2 | depth to depth | 238 |
| 3 | depth to color | 238 |
| 4 | color to stencil bit | 14 |
| 5 | depth to stencil bit | 238 |
| 6 | color and host depth to depth | 14 |
| 7 | depth and host depth to depth | 84 |
| 9 | depth and host depth copy to depth | 28 |

Each mode 4/5 group emits eight draw calls because the Adreno device does not
enable `VK_EXT_shader_stencil_export`. Mode 5 alone therefore accounts for
about 136 of the approximately 207 transfer draws per frame.

The OR of front and back stencil read/write masks observed during the interval
was `0xFF`. Skipping selected stencil bits is not a valid production shortcut.

## Rejected experiments

- Filtering transfers whose source and destination are the same render target
  is semantically safe and reduced startup transfer draws from 2,898 to 2,655,
  but did not reduce the stable title/menu command count. It is not currently
  part of the production patch.
- A native `vkCmdCopyImage` path was implemented for depth/stencil render
  targets with identical format, MSAA count and pitch. No stable title/menu
  transfer group satisfied all conditions, so the path was removed rather than
  leaving dormant complexity.
- The observed mask union of `0xFF` rejects selective stencil-bit elimination.

## Vulkan extension probe

[`android_vulkan_extensions_probe.cpp`](../tools/android_vulkan_extensions_probe.cpp)
was run on the Adreno 610 with the screen asleep. The driver does not expose
`VK_EXT_shader_stencil_export`. It does expose `VK_KHR_copy_commands2`,
`VK_KHR_separate_depth_stencil_layouts` and
`VK_EXT_separate_stencil_usage`, so the next viable path is a native stencil
image copy with separate layout tracking. See
[`ANDROID_VULKAN_EXTENSIONS_20261117.md`](ANDROID_VULKAN_EXTENSIONS_20261117.md).

## Next

1. Reconnect the same phone and run the Vulkan extension probe.
2. If `VK_EXT_shader_stencil_export` is exposed, replace the eight stencil-bit
   draws with a single stencil-export draw per transfer.
3. If it is unavailable, batch or restructure stencil ownership transfers
   rather than attempting invalid selective-bit removal.

Machine-readable evidence is in
[`android_transfer_command_profile_20261117.json`](../analysis/android_transfer_command_profile_20261117.json).
