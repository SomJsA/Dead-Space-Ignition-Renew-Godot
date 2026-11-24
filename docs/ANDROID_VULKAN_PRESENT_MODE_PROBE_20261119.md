# Android Vulkan present-mode and backpressure probe: 2026-11-19

## Scope

This change adds an independent, default-off Android Vulkan present-mode
override and backpressure probe to the current dirty ReXGlue combo work copy.
It does not change the existing content-probe or phase-trace semantics.

No device was run, `game/` was not modified, and `projects/ds_ignition` was not
modified.

## Observed pressure boundary

The supplied visible-title A/B result is the starting evidence:

| Run | Guest frames / 15 s | Interval p50 | Present API p50 | Present calls |
| --- | ---: | ---: | ---: | ---: |
| Forced guest | 42 | 400 ms | 385,275 us | 2 |
| Forced UI | 44 | 399 ms | 375,814 us | 1 |

`vkQueueSubmit` CPU p50 was only 73-103 us. Draw, render-target and transfer
work were each below 4 ms. The dominant measured blocking interval is
`vkQueuePresentKHR`, and the current path reports repeated
`VK_SUBOPTIMAL_KHR`.

This probe is therefore scoped to present-mode selection and the
acquire/present boundary, not to another draw or transfer ablation.

## Independent patch

```text
patches/rexglue-android-vulkan-present-mode-probe.patch
```

| Item | Value |
| --- | --- |
| Patch bytes | 25,457 |
| Patch SHA-256 | `3FE7BE4F90CB0E2D88BB8C809525CB44ECF5B572A912B04A00B703BF2D537B42` |
| Android property | `debug.hleig.android_vulkan_present_mode_override` |
| Log tag | `HLEIG-PMP` |
| Default property value when absent | Probe disabled |
| Explicit observe-only value | `default` |

Supported values:

```text
default
fifo
mailbox
immediate
fifo_relaxed
```

The property is cached once before process use. It is not re-read for every
swapchain rebuild.

## Selection semantics

- Property absent or empty: existing application behavior, no `HLEIG-PMP`
  output and no override.
- `default`: diagnostics enabled, existing presentation-mode selection logic
  retained.
- `fifo`: request FIFO, which Vulkan requires surfaces to support.
- `mailbox`, `immediate`, `fifo_relaxed`: request the mode only if
  `vkGetPhysicalDeviceSurfacePresentModesKHR` lists it.
- Requested mode unsupported, or present-mode query failed: select FIFO and
  record `fallback=1` with `fallback_reason=unsupported` or `query_failed`.
- Explicit override values are the only paths that change selection behavior.

The default application path does not perform the probe's extra logging or
nonblocking submission-status query.

## Swapchain evidence

Each creation or rebuild logs:

- generation and whether `oldSwapchain` was present;
- requested property, supported modes, requested Vulkan mode and selected
  Vulkan mode;
- fallback flag and reason;
- present-mode query result;
- surface min/max image count and selected `minImageCount`;
- format, color space, composite alpha, pre-transform and extent.

After `vkGetSwapchainImagesKHR`, a second bounded line records the actual image
count for the same generation.

Example shape:

```text
HLEIG-PMP stage=swapchain_create generation=1 rebuild=0 ...
  requested_property=mailbox override=1 requested_vk=mailbox selected_vk=fifo
  fallback=1 fallback_reason=unsupported query_result=0
  supported_count=3 supported=fifo,mailbox,fifo_relaxed ...
HLEIG-PMP stage=swapchain_images generation=1 actual_images=4 extent=1920x1112
```

## Acquire, wait approximation and present

The probe records:

```text
stage=acquire
stage=present_wait
stage=present
```

Acquire records paint index, swapchain generation, selected present mode,
`vkAcquireNextImageKHR` result, image index and API duration.

`stage=present_wait` is an approximation, not a direct binary-semaphore query:

- before `vkQueuePresentKHR`, the existing paint submission tracker runs a
  nonblocking fence-status update;
- `paint_submission`, `completed_submission` and `approx_signaled` are logged;
- `approx_signaled=1` means the submission fence responsible for signaling the
  render-finished semaphore was observed complete at that point.

There is no `vkDeviceWaitIdle`, `vkQueueWaitIdle`, added fence wait or new
synchronization dependency.

Present records paint index, generation, selected mode,
`vkQueuePresentKHR` result, image index and API duration.

Logging is bounded:

- first 64 paint indices;
- every 60th paint index afterward;
- additionally on acquire/present errors or API duration above 50 ms.

This keeps a short diagnostic run useful without producing an unbounded
per-frame stream after the initial evidence window.

## `VK_SUBOPTIMAL_KHR` recovery counting

The existing recovery semantics are unchanged. The probe only records when the
base presenter actually transitions to `ConnectedOutdated` because a
`kPresentedSuboptimal` result follows an earlier optimal successful paint:

```text
HLEIG-PMP stage=recovery reason=present_suboptimal count=N
```

No extra rebuild is triggered. The counter is process-local and only active
when the present-mode property is present and valid.

## Build verification

Build configuration:

```text
ReXGlue build: out-android-phase-trace-20261119
ABI: arm64-v8a
Platform: android-26
Build type: Release
```

Command:

```powershell
cmake --build out-android-phase-trace-20261119 `
  --target rexgpu-xenos-null rexgpu-xenos-vulkan -j 16
```

Result: both targets built and linked successfully.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `librexgpu-xenos-null.so` | 4,855,000 | `AA8FDB876819F10CD29F2ECA120383323FDDF925B5E19981556AEA5D7F6F5279` |
| `librexgpu-xenos-vulkan.so` | 53,166,760 | `F731C327AA71FC04D0C3E4081F2F7180822B7AF35541ED8CBEE65132DB3926C6` |

Static validation:

```text
tools/check_android_vulkan_present_mode_probe.ps1: passed
tools/check_android_black_frame_content_probe.ps1: passed
tools/check_android_present_phase_trace.ps1: passed
git apply --check against independent pre-edit baseline: passed
```

The patch was applied to an independent copy of the pre-edit dirty files and
the present-mode checker passed there as well.

## Modified files

Repository artifacts:

```text
docs/ANDROID_VULKAN_PRESENT_MODE_PROBE_20261119.md
patches/rexglue-android-vulkan-present-mode-probe.patch
```

Patch contents:

```text
include/rex/gpu/android_vulkan_present_mode_probe.h
src/gpu/xenos/CMakeLists.txt
src/gpu/xenos/host/android_vulkan_present_mode_probe.cpp
src/gpu/xenos/host/presenter.cpp
src/gpu/xenos/host/vulkan/vulkan_presenter.cpp
tools/check_android_vulkan_present_mode_probe.ps1
```

The patch does not alter `game/`, `projects/ds_ignition`, D3D12, the existing
content-probe property semantics or the existing phase-trace patch.

## Unverified

- runtime behavior of each override on the target Adreno device;
- whether mailbox, immediate or FIFO relaxed reduce
  `vkQueuePresentKHR` pressure;
- whether `VK_SUBOPTIMAL_KHR` continues under the same mode or disappears;
- whether the submission-fence approximation always matches the binary
  render-finished semaphore's exact signal timing;
- whether the device reports additional platform-specific present modes;
- whether present pressure changes after the title reaches a different scene
  or movie state.
