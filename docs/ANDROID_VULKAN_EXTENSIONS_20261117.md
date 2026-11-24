# Android Vulkan extension probe: 2026-11-17

The probe ran over ADB while the device screen was asleep. It only created a
Vulkan instance, enumerated the physical device and exited; it did not launch
the game.

## Device

- Adreno 610;
- Vulkan API `1.1.128`;
- Xiaomi `2405CRPFDC`;
- full extension list in
  [`android_vulkan_extensions_20261117.txt`](../analysis/android_vulkan_extensions_20261117.txt).

## Stencil result

`VK_EXT_shader_stencil_export` is **not present** on this driver. Therefore the
existing depth-to-stencil transfer cannot be collapsed from eight draw calls to
one shader-stencil-export draw.

The driver does expose:

- `VK_KHR_copy_commands2`;
- `VK_KHR_separate_depth_stencil_layouts`;
- `VK_EXT_separate_stencil_usage`.

This supports a different path: a format/sample-compatible native image copy
for stencil, with stencil-only layout tracking. It does not allow arbitrary
format or MSAA conversion without a shader.

## Revised optimization direction

1. Identify depth-to-stencil transfer groups where source and destination have
   matching S8 format and MSAA count.
2. Enable the separate depth/stencil layout extension in the Vulkan device.
3. Track the stencil aspect independently from the depth aspect.
4. Use a native image-copy command for eligible stencil ranges.
5. Keep the existing eight-draw path as fallback for format, sample-count or
   host-depth-copy cases.

No rendering change is promoted yet. The game is not run below the 5% power
safety threshold.

Machine-readable summary is in
[`android_vulkan_extensions_20261117.json`](../analysis/android_vulkan_extensions_20261117.json).
