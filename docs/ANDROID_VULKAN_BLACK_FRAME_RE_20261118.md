# Android Vulkan black-frame reverse engineering: 2026-11-18

## Scope

This audit started from the committed Android baseline and an isolated ReXGlue
source worktree. It did not run ADB, did not use the tablet, did not modify
`game/`, and did not modify the main checkout's movie-trace source.

The implementation observations below come from the Android bring-up tree
containing `patches/rexglue-android-vulkan-render-probe.patch` and the later
Android probe patches. The new diagnostic and cleanup patches are independent
artifacts in this repository.

## Result

The original three-second black capture is not evidence that Android Vulkan
clear, submit, or present is broken.

At that point the presenter was already acquiring and presenting swapchain
images, but `ConsumeGuestOutput` had no active mailbox image. Android therefore
executed the intended clear-only path:

1. acquire a swapchain image;
2. begin the swapchain render pass;
3. clear the full image to opaque black through the render pass load operation;
4. submit with the acquire semaphore;
5. present with a render-finished semaphore.

The later control evidence confirms the same path can paint real guest output.
In the checked-in 2026-11-18 movie-context control log, paint 0 already has
`mailbox=4294967295`, while paint 82 has a `1280x720` mailbox image and
`has_effect=1`. The accompanying screenshot is not black: the central-sampled
mean is RGB `(0, 133, 0)`. This control image is a movie-state artifact, not
gameplay, but it proves that Android surface, final render pass, guest draw,
submit, present, and SurfaceFlinger composition are all live.

The machine-readable control classification is
[`analysis/android_vulkan_clear_present_matrix_20261118.json`](../analysis/android_vulkan_clear_present_matrix_20261118.json).

The remaining black-frame split is therefore:

| Observation | Meaning |
| --- | --- |
| Swapchain acquire/present succeeds and mailbox is inactive | Expected pre-guest clear-only black |
| Mailbox becomes active, but `has_effect=0` | Final guest-output draw was not selected |
| Guest final draw and present succeed, but screenshot is black | Guest output image contents, sampled view/layout, gamma output or source selection |
| Acquire/submit/present fails | Vulkan presenter synchronization or surface validity |

## Actual Call Graph

### Android window to swapchain

```text
SDL3UIDriver::GetNativeWindow
  SDL_PROP_WINDOW_ANDROID_WINDOW_POINTER
    -> NativeWindow::Type::kAndroid
    -> NativeSurface
    -> XenosGraphicsDriverBase::BeginPresent
    -> XenosPresentation::ConnectToWindow
    -> VulkanPresenter::ConnectOrReconnectPaintingToSurfaceFromUIThread
    -> vkCreateAndroidSurfaceKHR
    -> PaintContext::CreateSwapchainForVulkanSurface
    -> vkCreateSwapchainKHR
    -> vkGetSwapchainImagesKHR
    -> vkCreateImageView / vkCreateFramebuffer
```

Relevant source hooks:

- `SDL3UIDriver::GetNativeWindow`: `src/ui/sdl3/sdl3_ui_driver.cpp:690`
- `XenosPresentation::ConnectToWindow`: `src/gpu/xenos/host/xenos_presentation.cpp:51`
- `CreateSwapchainForVulkanSurface`: `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:618`
- Swapchain plan and creation: `vulkan_presenter.cpp:798-874`

### Guest frame to presenter mailbox

```text
VulkanCommandProcessor::IssueSwap
  -> BeginSubmission(true)
  -> VulkanTextureCache::RequestSwapTexture
  -> select guest output dimensions
  -> Presenter::RefreshGuestOutput
  -> VulkanPresenter::DriverRefreshGuestOutput
  -> guest-output refresher lambda
     -> compute gamma or graphics gamma
     -> optional FXAA
     -> EndSubmission(true)
  -> publish mailbox
  -> request paint
```

Relevant source hooks:

- `IssueSwap`: `src/gpu/xenos/vulkan/command_processor.cpp:2134`
- `RequestSwapTexture`: `src/gpu/xenos/vulkan/command_processor.cpp:2176`
- guest-output callback: `command_processor.cpp:2270`
- callback submission: `command_processor.cpp:2751`
- mailbox publication: `src/gpu/xenos/host/presenter.cpp:221`

### Present loop to final clear or guest draw

```text
GraphicsSystem::State::PresentLoop
  -> XenosGraphicsDriverBase::BeginPresent
  -> XenosGraphicsDriverBase::EndPresent
  -> XenosPresentation::Present
  -> Presenter::PaintFromUIThread
  -> Presenter::PaintAndPresent
  -> VulkanPresenter::DriverPaintAndPresent
     -> vkAcquireNextImageKHR
     -> ConsumeGuestOutput
     -> GetGuestOutputPaintFlow
     -> render-pass load clear or vkCmdClearAttachments
     -> full-screen guest output draw when has_effect
     -> vkQueueSubmit(acquire semaphore -> present semaphore)
     -> vkQueuePresentKHR
```

The 100 ms present loop runs even when no new guest frame is available. This
intentionally keeps the Android surface valid with black output, but it also
means an early screenshot cannot distinguish:

- no guest output yet;
- guest output that is genuinely black;
- guest output lost after publication;
- a final guest draw that was skipped.

Relevant source hooks:

- `PresentLoop`: `src/gpu/present_thread.cpp:38`
- `PaintFromUIThread`: `src/gpu/xenos/host/presenter.cpp:143`
- `DriverPaintAndPresent`: `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:981`
- acquire: `vulkan_presenter.cpp:1027`
- mailbox consume: `vulkan_presenter.cpp:1100`
- render-pass begin: `vulkan_presenter.cpp:1263`
- guest draw: `vulkan_presenter.cpp:1323`
- submit: `vulkan_presenter.cpp:1431`
- present: `vulkan_presenter.cpp:1481`

## Clear, Load and Store State

The swapchain attachment currently uses:

| Property | Value |
| --- | --- |
| Format | selected Android 8888 surface format, normally B8G8R8A8 |
| Samples | 1 |
| loadOp | `CLEAR` by default through `gpu.vulkan.render_pass_clear=true` |
| storeOp | `STORE` |
| initialLayout | `UNDEFINED` |
| finalLayout | `PRESENT_SRC_KHR` |
| color layout | `COLOR_ATTACHMENT_OPTIMAL` |

There are two valid black mechanisms:

1. Render-pass load clear, when `swapchain_render_pass_clear_load_op` is true.
2. `vkCmdClearAttachments`, when load clear is disabled.

When a guest effect exists, the same render pass draws a four-vertex
full-rectangle strip using the guest-output image as a sampled source. The
letterbox rectangles are cleared by the load operation or by
`vkCmdClearAttachments`.

The historical 256x256 magenta `vkCmdClearAttachments` marker remains the
strongest proof that the final command buffer reaches the Android display.

## Confirmed Error Paths

### 1. Null swap source leaves the frame/submission open

`IssueSwap` calls `BeginSubmission(true)` before requesting the swap source.
If `RequestSwapTexture` returns `VK_NULL_HANDLE`, the current code logs and
returns without `EndSubmission(true)`:

- `command_processor.cpp:2149`: submission opened
- `command_processor.cpp:2179`: null source branch
- `command_processor.cpp:2180`: direct return

Because `BeginSubmission` permits reuse of an already open submission, later
guest commands can remain attached to the stale frame. A transient invalid
swap can therefore postpone frame closure and guest-output publication.

This is a real lifecycle bug, although the available successful control log
does not prove it was the cause of the original long black interval.

Minimal fix:

```cpp
if (swap_texture_view == VK_NULL_HANDLE) {
  REXGPU_ERROR("XELOG_GPU PRESENT: swap_texture_view=NULL");
  EndSubmission(true);
  return;
}
```

### 2. Guest-refresh submission failure is discarded

The guest-output refresher contract says all update work must be submitted
before returning true. The callback currently calls:

```cpp
EndSubmission(true);
return true;
```

at `command_processor.cpp:2751-2752`. `EndSubmission` can fail in
`vkQueueSubmit`. The callback then still returns true, the presenter marks the
image as successfully refreshed, publishes it, and may sample an unwritten
image. That produces an implementation-level path to a black or stale final
draw.

Minimal fix:

```cpp
return EndSubmission(true);
```

The patch also logs the returned state when the diagnostic probe is enabled.

## Missing or Weak State

### Surface capability state is not retained

`CreateSwapchainForVulkanSurface` reads `VkSurfaceCapabilitiesKHR`, but computes
the extent from the requested Android size and min/max bounds rather than
preferring `currentExtent` when it is defined.

It also chooses `IDENTITY` whenever supported instead of comparing
`currentTransform` with the app's handled transform.

These values match in the current phone logs, so this is not proven to cause
the black frame. It is still a missing state and a plausible source of
`VK_SUBOPTIMAL_KHR`, orientation mismatch, or stale surface behavior.

The diagnostic patch logs:

- `currentExtent`, `minExtent`, `maxExtent`;
- `currentTransform`;
- `supportedTransforms`;
- chosen extent, format, color space, present mode and pre-transform.

### Repeated `VK_SUBOPTIMAL_KHR` has no bounded recovery

`PaintAndPresent` only marks a connection outdated for a suboptimal result if
an earlier paint returned exact `VK_SUCCESS`. A connection whose first result
and every later result are `VK_SUBOPTIMAL_KHR` can remain in that state.

Suboptimal presentation does not itself prevent pixels from appearing, so this
is not the first black-frame root cause. It should be handled separately with a
bounded reconnect policy after the new matrix proves whether `currentExtent` or
`currentTransform` differs from the chosen plan.

## Default-Off Diagnostic Matrix

Patch:
[`patches/rexglue-android-vulkan-black-frame-probe.patch`](../patches/rexglue-android-vulkan-black-frame-probe.patch)

Enable before process start:

```text
adb shell setprop debug.hleig.vulkan_black_frame 1
```

The property is cached on first use, so enable it before starting the app or
restart the app after changing it. Absence of the property, `0`, or any value
other than exactly `1` leaves the matrix disabled.

Structured output uses tag `HLEIG-BF`:

| Stage | Important fields | Purpose |
| --- | --- | --- |
| `surface_caps` | current/min/max extent, transform, composite alpha | Detect stale Android surface state |
| `swapchain_plan` | requested/chosen extent, format, mode, pre-transform | Detect format or transform mismatch |
| `surface` | type, requested/chosen extent | Prove Android surface creation |
| `render_pass` | load/store/layouts | Prove clear ownership |
| `acquire` | result, image index, extent | Split acquire failure |
| `guest` | mailbox, image, properties, version | Detect active guest output |
| `flow` | effect, rectangle, letterboxes | Detect skipped final draw |
| `pipeline` | create success/failure | Detect presenter pipeline failure |
| `final_draw` | guest or clear source | Identify the exact final operation |
| `submit` | result, wait/signal semaphores, duration | Detect queue failure |
| `present` | result, image, queue family, duration | Detect final presentation failure |
| `guest_swap` | source null/ok, dimensions, format | Split source selection failure |
| `guest_refresh` | image version, compute/graphics path, submit result | Detect unwritten or failed refresh |
| `guest_publish` | refreshed state | Prove mailbox publication |

No behavior is changed by this patch. With the property disabled, the helper
uses a cached false value and emits no structured lines.

## Classifier

Tool:
[`tools/android_vulkan_black_frame_matrix.py`](../tools/android_vulkan_black_frame_matrix.py)

```powershell
python tools/android_vulkan_black_frame_matrix.py `
  analysis/android_movie_splash_context_scan_20261118.txt `
  --image analysis/android_movie_splash_context_scan_20261118.png `
  --out analysis/android_vulkan_clear_present_matrix_20261118.json
```

It reads both the new `HLEIG-BF` events and the older `HLEIG-VK`,
`HLEIG-GUEST`, `HLEIG-SWAP` markers. Screenshot classification uses the central
half of the image and counts a sample as non-black only when at least one RGB
channel is above 8.

Diagnosis codes:

| Code | Next owner |
| --- | --- |
| `surface_not_reached` | Android surface/window bridge |
| `swapchain_not_created` | Vulkan swapchain creation |
| `present_path_failed` | acquire, submit or present synchronization |
| `guest_source_unavailable` | `RequestSwapTexture` and frontbuffer fetch |
| `guest_refresh_submit_failed` | guest-output refresher submission |
| `pre_guest_output_clear_only` | expected before first swap; wait for guest output |
| `guest_output_not_painted` | `GetGuestOutputPaintFlow` |
| `guest_final_draw_missing` | guest paint pipeline |
| `guest_image_black` | guest-output contents, view/layout or gamma |
| `visible_guest_output` | move to frame cadence and scene draw cost |

## Cleanup Fix

Patch:
[`patches/rexglue-android-vulkan-swap-cleanup.patch`](../patches/rexglue-android-vulkan-swap-cleanup.patch)

Apply order:

1. the current Android bring-up tree used for the phone build;
2. new `rexglue-android-vulkan-black-frame-probe.patch`;
3. optional `rexglue-android-vulkan-swap-cleanup.patch`.

The probe patch was generated against the live Android bring-up working tree,
not against a pristine upstream ReXGlue checkout. Do not reorder it before the
Android host/device/surface changes.

The cleanup patch makes two narrow changes:

- ends the guest frame when `RequestSwapTexture` returns null;
- propagates the guest-output refresher's `EndSubmission` result.

Neither patch changes game data or texture content.

## Verification

Performed in the isolated repository worktree and an isolated ReXGlue source
worktree:

- `git diff --check`: clean.
- Both patch files pass `git apply --check --reverse` against their intended
  post-application source states.
- NDK Clang 29, target `aarch64-none-linux-android26`, `-std=c++23`,
  `-Wall -Wextra -Wshadow -Werror`, `-fsyntax-only`:
  - `host/vulkan/vulkan_presenter.cpp`: passed;
  - `vulkan/command_processor.cpp`: passed.
- `python tools/test_android_vulkan_black_frame_matrix.py -v`: 7 tests passed.
- `python -m py_compile` for the classifier and test: passed.
- The control log/image classifier emitted `visible_guest_output`.

No APK rebuild, device install, ADB capture or runtime fix validation was
performed by this task.

## Applied Android runtime smoke

The current external Android ReXGlue tree had moved since the sidecar patch was
generated, so the same two lifecycle changes were applied manually to its
`vulkan/command_processor.cpp`:

- call `EndSubmission(true)` before returning when
  `RequestSwapTexture` yields `VK_NULL_HANDLE`;
- return the guest-output refresher's actual `EndSubmission(true)` result.

The Android provider rebuilt successfully. The resulting library is:

```text
librexgpu-xenos-vulkan.so
bytes: 2498016
sha256: 422CC188BA864A221FC70961CC71A76973478E73E8B05D87E9D0C6C7CF9164C4
```

A 12-second device smoke run then reached:

- `surface type=4 size=1920 x 1112`;
- `vkCreateAndroidSurfaceKHR result=0`;
- valid swapchain creation and acquire/submit/present records;
- `LaunchTitle succeeded`;
- guest output `1280x720 aspect=1280:720 8bpc=1` at paint 79;
- later guest paints followed by successful present calls;
- no `swap_texture_view=NULL`, SIGSEGV or Java crash.

The screenshot taken at the end of this short run is still a black transition
frame, so this smoke run validates the submission lifecycle, not visible scene
acceptance. The classifier remains the required tool once the black-frame
property is enabled.

Evidence:

- [`android_vulkan_swap_cleanup_smoke_20261118.txt`](../analysis/android_vulkan_swap_cleanup_smoke_20261118.txt)
  (SHA-256
  `BBE20A7B06C45E2601E149FF26E757801AF6807B438A8CD706339051CC9E8F6D`)
- [`android_vulkan_swap_cleanup_smoke_20261118.full.txt`](../analysis/android_vulkan_swap_cleanup_smoke_20261118.full.txt)
  (SHA-256
  `2DD2ECE7F3E467F0096B6B2DADC3B1E184E770AEBB447C4A303C7CDE41C28610`)
- [`android_vulkan_swap_cleanup_smoke_20261118.png`](../analysis/android_vulkan_swap_cleanup_smoke_20261118.png)
  (SHA-256
  `C26EB18BD916B321113E271BAE036E4F637C0E6D482A2435BD17ADE9BF836001`)

## Next Device Validation

When Android access is resumed:

1. Enable `debug.hleig.vulkan_black_frame` before process start.
2. Capture logcat through the first guest mailbox and at least one later guest
   frame.
3. Capture the foreground image at the same time.
4. Run the classifier and use its diagnosis code, not the raw screenshot alone.
5. If `guest_image_black`, add a one-shot guest-output readback probe before
   changing render passes or swapchain code.
6. If `pre_guest_output_clear_only`, continue along the guest swap source path
   rather than changing Android clear/present.
7. Disable the property, force-stop the app, and turn the screen off after the
   capture.
