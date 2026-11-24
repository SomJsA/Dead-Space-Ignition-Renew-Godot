# Android black-frame clear/present audit: 2026-11-19

## Scope and result

This is a read-only audit of the Android Vulkan clear, guest-output copy/gamma,
swapchain acquire, submit, present and Android composition stages. No device or
tablet was used, no ReXGlue source or patch was changed, `game/` was not read or
modified, and no existing work was reset or reverted.

The evidence does not support the claim that Android has one permanent
clear/present defect. It proves these separate regimes:

1. Before the first guest swap, black is the designed result of a full-surface
   clear. The present loop still advances.
2. Some long black intervals are caused by slow guest startup or genuinely
   black intro content, not by a failed swapchain present.
3. Mailbox-active `1280x720` guest output has reached the screen in prior runs,
   through both compute-gamma and graphics-gamma paths.
4. A black screenshot taken while the guest path is incomplete cannot be
   classified as a final clear, copy, gamma or SurfaceFlinger failure.
5. The checked-in active-mailbox black screenshots do not have unambiguous
   temporal pairing with the first valid guest output. A current-build,
   provenance-clean active-mailbox black frame is still unproven.

The next diagnostic must therefore sample pixel content at three boundaries:
swap source, guest-output image after gamma/FXAA, and swapchain image before
present. More counters alone cannot distinguish a black source from a broken
copy/gamma path or a compositor/layer loss.

## Existing evidence and its limits

| Evidence | What it proves | What it does not prove |
| --- | --- | --- |
| [ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md](ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md:16) | The original 3 s black capture is not evidence of a broken clear/submit/present path. Acquire, render pass, submit and present were live. | It does not make every later black capture harmless. |
| [ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md](ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md:31) | Paint 0 had mailbox `UINT32_MAX`; paint 82 had a valid `1280x720` mailbox and `has_effect=1`. | It does not prove screenshot pixels and mailbox content were captured on the same frame. |
| [ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md](ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md:40) | The remaining split is inactive mailbox, no final effect, black guest content, or gamma/source selection. | It does not distinguish those cases without content samples. |
| [android_vulkan_clear_present_matrix_20261118.json](../analysis/android_vulkan_clear_present_matrix_20261118.json) | The movie-context control reached `visible_guest_output`; central mean RGB was `(0,133,0)`, with 100% of central samples non-black. | The control is a movie-state artifact, not proof that all later game frames are visible. |
| [ANDROID_RENDER_PROBE_20261116.md](ANDROID_RENDER_PROBE_20261116.md:47) | First swap arrived after about 6.5 s; visible intro frames were observed after roughly 100 s. | It does not explain the entire cold-start delay or prove current cadence. |
| [ANDROID_RENDER_PROBE_20261116.md](ANDROID_RENDER_PROBE_20261116.md:62) | A temporary 256x256 magenta `vkCmdClearAttachments` reached the phone. | It proves the final target/present path, not guest-output contents. |
| [ANDROID_RENDER_PROBE_20261116.md](ANDROID_RENDER_PROBE_20261116.md:75) | Both compute gamma and graphics gamma produced visible intro content in controlled runs. | It does not prove either path is correct for every format, swizzle or future frame. |
| [android_visible_intro_20261116.json](../analysis/android_visible_intro_20261116.json) | Guest output was `1280x720`, painted to `1920x1080` at `(0,60)`; present returned repeated `VK_SUBOPTIMAL_KHR`; visible captures exist. | It does not provide a current-build frame sample. |
| [ANDROID_STARTUP_VISIBILITY_TIMELINE_20261118.md](ANDROID_STARTUP_VISIBILITY_TIMELINE_20261118.md:6) | The visible sequence was black at 20 s, green at 60 s, and real title content at 100 s. | A contact sheet is not one frame; its aggregate image classification is not a per-stage diagnosis. |
| [ANDROID_GPU_WAIT_AND_PACKET_BASELINE_20261118.md](ANDROID_GPU_WAIT_AND_PACKET_BASELINE_20261118.md:81) | Guest logic can continue near 30 dispatches/s while presentation is only about 1.2-1.4 FPS, with 0.7-0.9 s present intervals. | A present sequence advancing does not imply good visible cadence or a non-black image. |
| [ANDROID_HOST_MOVIE_PIPELINE_20261118.md](ANDROID_HOST_MOVIE_PIPELINE_20261118.md:191) | Movies are host overlays/underlays; `Blood.bik` still needs guest compositing. | It does not define a single Vulkan-frame diagnosis for every movie transition. |
| [ANDROID_HOST_MOVIE_PIPELINE_20261118.md](ANDROID_HOST_MOVIE_PIPELINE_20261118.md:373) | A host movie can be visible while guest diagnostics remain around 2.6 FPS. | It does not validate Vulkan gameplay output. |

### Evidence timing caveat

The local timestamps expose a pairing problem that was not captured by the
older summary documents:

| Evidence | Observed timing |
| --- | --- |
| `android_frame_stats_device_20261118.png` | File time `16:07:21.326`. |
| First valid mailbox in `android_frame_stats_device_20261118.txt` | `16:07:28.669`, paint 83. |
| First present after that mailbox | `16:07:28.883`, present 84. |
| `android_vulkan_swap_cleanup_smoke_20261118.png` | File time `13:25:49.176`. |
| First Vulkan provider line in `android_vulkan_swap_cleanup_smoke_20261118.txt` | `13:25:52.753`. |

Consequently:

- `android_frame_stats_device_20261118.png` is a pre-first-valid-guest capture,
  not an active-mailbox-black proof.
- The classifier result `guest_image_black` for
  `android_vulkan_swap_cleanup_smoke_20261118.png` is provisional because the
  image predates the logged process startup. The classifier is only as strong
  as the log/image pairing.
- File timestamps can be affected by capture/copy tooling. Even if the exact
  delta is challenged, the existing record does not contain a frame ID that
  binds the screenshot to a specific present sequence.
- The documentation line at
  [ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md](ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md:391)
  calls the cleanup-smoke image an end-of-run black transition frame, but the
  raw artifact does not prove that pairing. Future captures need an explicit
  frame ID or sample ID.

## Already excluded

The following are excluded as the sole explanation for every historical black
frame:

1. **Android window or Vulkan surface not created.** Android surface creation,
   swapchain creation and image acquisition succeeded in the inspected runs.
2. **`vkQueuePresentKHR` never called.** Present calls continued, commonly every
   350-400 ms, and sometimes every 0.7-0.9 s under heavier load.
3. **Immediate fatal present error.** The dominant result was
   `VK_SUBOPTIMAL_KHR` (`1000001003`), not `VK_ERROR_*`. Suboptimal means the
   present was accepted but surface state should be reconsidered; it still must
   be fixed, but it does not explain all black output.
4. **Final render pass never reaches the display.** The magenta clear marker and
   later visible intro captures prove the final command buffer, SurfaceView and
   compositor path are live.
5. **Guest mailbox never becomes active.** A `1280x720` mailbox with
   `has_effect=1` was observed and later produced visible controls.
6. **Both gamma implementations are inherently unable to display.** Compute and
   graphics gamma each produced visible intro frames in controlled runs.
7. **The process is always suspended or the activity is always backgrounded.**
   The early black reproduction was captured with the activity top-resumed and
   audio active. This does not rule out a later screen-off, layer-occlusion or
   lifecycle regression.

## Not established

The current evidence does not establish:

- whether the current build has a black frame after a valid guest image has
  actually been written and consumed;
- whether that image contains non-black pixels;
- whether the final swapchain image contains those pixels before present;
- whether the screenshot was taken while a full-screen host movie `TextureView`
  covered the SDL `SurfaceView`;
- whether SurfaceFlinger selected, covered, dimmed or omitted the target layer;
- whether repeated `VK_SUBOPTIMAL_KHR` is caused by extent, transform,
  orientation, swapchain churn or present-mode policy;
- whether the user-visible black interval is only slow startup and black intro
  content or contains a real post-guest content loss.

## Call graph and ownership

The ownership chain in the inspected ReXGlue tree is:

| Stage | Owner | Current operation and decisive source locations |
| --- | --- | --- |
| Guest swap source selection | GPU command thread | `VulkanCommandProcessor::IssueSwap` opens a submission and calls `RequestSwapTexture` (`src/gpu/xenos/vulkan/command_processor.cpp:2160-2209`). Null source now calls `EndSubmission(true)` before return (`:2205-2208`). |
| Guest source format/layout | Texture cache | `RequestSwapTexture` creates/loads a `VulkanTexture`, sets `kSwapSampled`, pushes the layout barrier and returns only a `VkImageView` plus dimensions/format (`src/gpu/xenos/vulkan/texture_cache.cpp:979-1037`). |
| Guest copy/gamma/FXAA | GPU command thread | The refresher renders from the swap source into `GuestOutputImage` using compute or graphics gamma, optional FXAA and optional R/B swap (`command_processor.cpp:2300-2781`). |
| Guest refresh submission | GPU command thread | The refresher returns `EndSubmission(true)` (`command_processor.cpp:2780-2781`). A submit failure must therefore prevent successful mailbox publication. |
| Mailbox publication | Presenter | `Presenter::RefreshGuestOutput` writes properties and publishes a ready mailbox only after `DriverRefreshGuestOutput` succeeds (`src/gpu/xenos/host/presenter.cpp:222-291`). |
| Mailbox consumption | Final paint thread | `ConsumeGuestOutput` selects a mailbox or `UINT32_MAX` when inactive (`presenter.cpp:367-394`). |
| Final rect/effect choice | Presenter | `GetGuestOutputPaintFlow` sets `has_effect` only after valid properties and nonzero in-bounds output (`presenter.cpp:396-578`). |
| Swapchain acquire | Final paint thread | `vkAcquireNextImageKHR` is at `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:1037-1075`. |
| Swapchain clear ownership | Final paint thread | Render-pass `loadOp=CLEAR` is selected by `gpu.vulkan.render_pass_clear` (`vulkan_presenter.cpp:419-482`). If not using load clear, `vkCmdClearAttachments` is prepared at `:1081-1105` and issued at `:1378-1391`. |
| Final guest-output draw | Final paint thread | The active image is consumed at `:1109-1137`; the flow is chosen at `:1139-1160`; the final four-vertex draw is at `:1277-1337`; letterboxes are cleared at `:1339-1359`. |
| Final queue submit | Final paint thread | Render pass end, queue submit and failure return are at `:1403-1479`. |
| Present API | Final paint thread | `vkQueuePresentKHR` is at `:1482-1535`. `VK_SUBOPTIMAL_KHR` maps to `kPresentedSuboptimal`, not `VK_SUCCESS`. |
| Android composition and scanout | SurfaceFlinger/HWC | The application no longer owns pixel routing after present. No app-side marker in the current path proves which layer was selected or when it reached scanout. |
| Java layer stack | Android UI | SDL adds the SurfaceView first (`android-app/app/src/main/java/org/libsdl/app/SDLActivity.java:470-473`). Controls and scene overlays are added above it (`DeadSpaceIgnitionActivity.java:125-160`). The full-screen host movie `TextureView` is opaque and is also added above the SurfaceView (`HostMovieBridge.java:167-224`). |

## Where pixels can still be lost

1. **No active guest source yet.** `mailbox=UINT32_MAX`; the final target is
   intentionally cleared black. Present sequence growth is expected.
2. **Swap source unavailable.** `RequestSwapTexture` returns null. The current
   code now closes the submission, but the resulting guest frame is still
   unavailable.
3. **Guest refresh not submitted.** `BeginSubmission` or `EndSubmission` fails.
   Do not publish or consume stale memory as a valid frame.
4. **Mailbox active but final effect not selected.** `guest_output_image` may be
   non-null while `GetGuestOutputPaintFlow` returns `has_effect=0`; the presenter
   then clears the entire swapchain.
5. **Source image is black or sampled with the wrong view/layout/swizzle.**
   The final draw can execute successfully and still sample black pixels.
6. **Gamma/FXAA output is black or written to a different image/version.** The
   refresh submission may succeed while the selected destination image is not
   the one later consumed.
7. **Clear/draw ordering is wrong for a specific path.** The intended order is
   optional full clear before final draw, final guest draw, then letterbox
   clear. A full `vkCmdClearAttachments` after guest output would erase it.
   Probe this state explicitly instead of inferring it from draw counts.
8. **Final submit succeeds but present fails or never becomes visible.** Present
   result and SurfaceFlinger queue state must be separated.
9. **A Java layer covers the SurfaceView.** The opaque host-movie `TextureView`
   is a full-screen view above the surface. Black here can occur while guest
   presents continue normally.
10. **SurfaceFlinger/HWC does not select the intended layer.** This includes
    screen-off, activity not visible, stale layer, transform crop, or another
    opaque layer. Vulkan cannot diagnose this by itself.

## FrameStats semantics

`FrameStats` is a present-loop timing ring, not a screenshot or scanout verifier.

The runtime calls `RecordPresent` after `vkQueuePresentKHR`
(`C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_combo_20261118/src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:1497`):

- `sequence` increments on every call to `RecordPresent`
  (`src/gpu/xenos/host/frame_diagnostics.cpp:93-129`).
- `guest_output_valid` is only
  `guest_output_image != nullptr && guest_output_mailbox_index != UINT32_MAX`
  (`vulkan_presenter.cpp:1503-1507`).
- It does not encode `guest_output_flow.has_effect`, the refresh submission
  result, the guest image version, the final clear source, sampled pixel values,
  SurfaceFlinger layer state or screenshot time.
- `VK_SUBOPTIMAL_KHR` still becomes a sample. A growing sequence can therefore
  mean "the app queued another present", not "a correct visible frame exists".
- Java de-duplicates only by increasing native sequence
  (`android-app/app/src/main/java/com/hleig/xbox360/FrameStats.java:25-34`) and
  the overlay prints sequence, extent, mailbox state and present result
  (`DiagnosticOverlayView.java:81-124`).
- The 100 ms present loop can produce a nonzero sequence while the mailbox is
  inactive, so clear-only startup frames are included.

One additional semantic gap is important: a non-null `guest_output_image` can
still reach `RecordPresent` with `guest_output_valid=1` even if pipeline
creation later disables the final effect. The current FrameStats schema has no
`has_effect` field, so "guest ok" in the overlay is a mailbox state, not proof
that the final quad drew.

## Next minimal diagnostic patch

Use the existing default-off `debug.hleig.vulkan_black_frame=1` probe. Do not
add an always-on path and do not duplicate the current phase-trace timing
buckets. The current phase trace already covers PM4, transfer, resolve, swap
refresh, guest-output submit, present submit and present API timing.

The diagnostic patch should be one bounded stream keyed by a shared
`swap_id`, `mailbox` and `guest_image_version`:

### 1. Expose source identity without changing behavior

In `VulkanTextureCache::RequestSwapTexture`
(`src/gpu/xenos/vulkan/texture_cache.cpp:979-1037`), add optional debug outputs:

```text
VkImage source_image
VkFormat source_vk_format
VkImageLayout source_layout
u32 source_mip
u32 source_layer
```

When the probe is disabled, pass null outputs and keep the current path
unchanged. When enabled, conditionally include `TRANSFER_SRC` in the source
image usage so a one-shot readback is legal. Do not make this capability
increase permanent if the probe is off.

### 2. Close the guest-refresh evidence loop

At `VulkanCommandProcessor::IssueSwap`:

- log `guest_swap` immediately after `RequestSwapTexture` success with source
  view/image/format, packet size, scaled/unscaled size, guest output size,
  gamma/FXAA/RB-swap selection and `swap_id`;
- capture the bool returned by `presenter->RefreshGuestOutput`;
- log `guest_refresh_begin` with mailbox, image version,
  `ever_successfully_refreshed`, compute-vs-graphics gamma, FXAA and PWL;
- log `guest_refresh_end` with the `EndSubmission` result and any refresher
  error;
- log `guest_publish` with the returned publish state and the exact image
  version that entered the ready mailbox.

The existing probe already logs most of these fields at
`patches/rexglue-android-vulkan-black-frame-probe.patch:290-352`. Extend it
rather than adding another logging system.

### 3. Add finite fields at the final paint boundary

Inside `VulkanPresenter::DriverPaintAndPresent`, emit one event at each point:

| Event point | Required fields |
| --- | --- |
| After acquire (`vulkan_presenter.cpp:1037-1075`) | `acquire_result`, image index, extent, `swap_id` |
| After consume (`:1109-1137`) | mailbox, image version, active/inactive, frontbuffer size/aspect/8bpc |
| After `GetGuestOutputPaintFlow` (`:1139-1160`) | `has_effect`, effect, output rect, letterbox count |
| Before begin/draw (`:1277-1360`) | load-clear or attachment-clear, whether a full clear is still pending |
| Before final submit (`:1403-1479`) | command-buffer count, guest draw emitted, final full-clear-after-guest flag |
| After submit | exact `VkResult`; no present event on submit failure |
| After present (`:1482-1535`) | image index, exact result, API duration, and the same `swap_id` |

The decisive boolean is:

```text
full_clear_after_guest =
    guest_output_image != nullptr &&
    swapchain_image_clear_needed &&
    !guest_output_flow.has_effect
```

Log the actual condition at the point where the final full clear is issued.
Do not infer it from aggregate clear counts.

### 4. Add three one-shot pixel taps

The minimum content proof is not another screenshot classifier. It is a
bounded content sample:

```text
tap=source       raw RequestSwapTexture image
tap=guest_gamma  mailbox GuestOutputImage after refresh/gamma/FXAA
tap=swapchain    final acquired swapchain image after final draw, before present
```

Implementation constraints:

- enable only with `debug.hleig.vulkan_black_frame=1`;
- sample at most once per process for each tap, or a hard maximum of 3 active
  mailbox frames;
- copy an 8x8 region near the center of the actual final output rectangle,
  not the center of the SurfaceView or contact sheet;
- use a persistent host-visible readback buffer and a fence;
- do not call `vkDeviceWaitIdle` or a global queue wait;
- restore every image to its expected layout before submit/present;
- guest output already has `TRANSFER_SRC` at
  `vulkan_presenter.cpp:942-960`;
- the swapchain currently has only `COLOR_ATTACHMENT` usage at
  `vulkan_presenter.cpp:800-827`; add `TRANSFER_SRC` conditionally in the
  probe-enabled swapchain plan;
- the raw source currently has only `TRANSFER_DST | SAMPLED` at
  `texture_cache.cpp:1136-1164`; add `TRANSFER_SRC` conditionally for the probe;
- log `min`, `max`, `mean_rgb`, `non_black_pixels`, sample rect, format,
  swizzle, gamma path and `swap_id`.

If adding all three taps at once is too large, the only safe minimal fallback is
source plus swapchain. Do not claim gamma correctness from draw calls alone.

### 5. Keep the classifier fail closed

The current classifier's codes are useful
(`tools/android_vulkan_black_frame_matrix.py:258-287`), but add these explicit
outcomes:

```text
pre_guest_clear_only
guest_source_unavailable
guest_refresh_not_published
guest_image_black_before_gamma_probe_pending
gamma_copy_black
swapchain_clear_after_guest
swapchain_black_with_nonblack_guest
compositor_or_layer_loss
visible_guest_output
```

No suppression or output substitution is allowed in this probe.

## Implemented default-off content probe

The proposed content probe is implemented as an independent delta against
the current dirty ReXGlue Android work copy:

```text
patches/rexglue-android-black-frame-content-probe.patch
```

| Item | Value |
| --- | --- |
| Patch bytes | 74,493 |
| Patch SHA-256 | `05FEB8B748238CEDB2917E0D6F7449193EA63CFA5124AAD70B17101A0FB527B4` |
| Android property | `debug.hleig.vulkan_black_frame=1` |
| Delay property | `debug.hleig.vulkan_black_frame_sample_after_ms` |
| Log tag | `HLEIG-BFC` |
| Default | Off |
| One-shot correlation | `swap_id`, `mailbox`, `guest_image_version`, paint index |

The patch adds:

- one shared process-cached property switch and monotonic `swap_id`;
- one process-cached delayed sample target, defaulting to 0 ms and bounded to
  300000 ms;
- `guest_swap`, `guest_refresh_begin`, `guest_refresh_end` and
  `guest_publish` records;
- final `acquire`, `final_consume`, `flow`, clear-before-draw,
  clear-after-draw, final draw, submit and present records;
- exact `guest_output_flow.has_effect`, `full_clear_after_guest`,
  `VkResult submit_result` and `VkResult present_result` fields;
- one 8x8 source, one 8x8 guest-gamma and one 8x8 swapchain content sample;
- a submission-tracker `vkWaitForFences` wait, without
  `vkDeviceWaitIdle` or `vkQueueWaitIdle`;
- no content-probe usage expansion when the property is absent or not exactly
  `1`.

The delay anchor is the first successful guest-output refresh. The probe logs
`stage=content_probe_anchor` once, waits until
`debug.hleig.vulkan_black_frame_sample_after_ms` has elapsed, and performs the
three taps on the first due active guest paint. A 30, 60 or 90 second target
therefore means "30/60/90 seconds after the first active guest output", not
seconds after process creation.

The delay target is process-cached. To test multiple targets, run separate
processes:

```powershell
adb -s dc6ffe9 shell setprop debug.hleig.vulkan_black_frame_sample_after_ms 30000
# restart process, capture one target
adb -s dc6ffe9 shell setprop debug.hleig.vulkan_black_frame_sample_after_ms 60000
# restart process, capture one target
adb -s dc6ffe9 shell setprop debug.hleig.vulkan_black_frame_sample_after_ms 90000
# restart process, capture one target
```

Each process still emits at most one group of source, guest-gamma and swapchain
taps. The center-only 8x8 design is retained; adding quadrant regions is left as
a later option so this change does not alter the number or cost of taps.

The source sample is conditional on both the source image format and
`VK_FORMAT_FEATURE_TRANSFER_SRC_BIT`. If an already cached source image was
created without `TRANSFER_SRC`, the probe logs `tap=source result=skipped`
instead of issuing an invalid copy. Guest-gamma and swapchain samples remain
available in that case. This is intentional: an unsupported source tap must not
silently turn into a false gamma diagnosis.

The swapchain adds `VK_IMAGE_USAGE_TRANSFER_SRC_BIT` only when the property is
enabled and the surface reports support. Guest-output transfer-source usage was
already required by the existing implementation.

### Build verification

Build configuration:

```text
ReXGlue build: out-android-phase-trace-20261119
ABI: arm64-v8a
Platform: android-26
Build type: Release
```

Targets:

```powershell
cmake --build out-android-phase-trace-20261119 `
  --target rexgpu-xenos-null rexgpu-xenos-vulkan -j 16
```

Result: both targets built and linked successfully.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `librexgpu-xenos-null.so` | 4,855,000 | `AA8FDB876819F10CD29F2ECA120383323FDDF925B5E19981556AEA5D7F6F5279` |
| `librexgpu-xenos-vulkan.so` | 53,143,552 | `F89361A00BD2CB4B23BB78C519079944EFC70A83A58968A5C4629AA96D564ED5` |

Static checks:

```text
tools/check_android_present_phase_trace.ps1: passed
tools/check_android_black_frame_content_probe.ps1: passed on current work copy
tools/check_android_black_frame_content_probe.ps1: passed after applying the patch
git apply --check: passed on an independent copy of the pre-edit dirty files
```

The generated patch applied cleanly to the saved pre-edit baseline. After
normalizing CRLF/LF, all nine changed or new files matched the implementation
work copy exactly.

## ADB short-run matrix

No device run was performed for this audit. When device work is resumed, use
one bounded cold start, not an unattended long run.

### Run setup

Check power and thermal state first. Do not start below the existing 5% or
above 45 C threshold. Enable the probe before process start because the
property is cached:

```powershell
adb -s dc6ffe9 shell setprop debug.hleig.vulkan_black_frame 1
adb -s dc6ffe9 shell setprop debug.hleig.phase_trace 0
adb -s dc6ffe9 shell setprop debug.hleig.android_present_mode inline
adb -s dc6ffe9 logcat -c
adb -s dc6ffe9 shell am force-stop com.hleig.xbox360
adb -s dc6ffe9 shell am start -n com.hleig.xbox360/.LauncherActivity
```

Use `phase_trace=0` for this black-frame split to minimize observer load. Run
the existing phase trace separately for performance attribution.

### Capture boundary

The first swap is expected around 6.5-9 seconds in the historical evidence.
Capture at these logical points, not at arbitrary 20/60/100 second timestamps:

1. `guest_swap source_ok`
2. first `guest_publish published=1`
3. first `flow has_effect=1`
4. first `tap=guest_gamma`
5. first `tap=swapchain`
6. screenshot immediately after the tap pair

Also collect:

```powershell
adb -s dc6ffe9 shell dumpsys window windows
adb -s dc6ffe9 shell dumpsys power
adb -s dc6ffe9 shell dumpsys SurfaceFlinger --list
adb -s dc6ffe9 shell screencap -p /sdcard/android_bf_next.png
adb -s dc6ffe9 pull /sdcard/android_bf_next.png analysis/android_bf_next.png
adb -s dc6ffe9 logcat -d -v threadtime -s HLEIG-BF:I HLEIG-GUEST:I HLEIG-VK:I HLEIG-FRAMESTATS:I HLEIG-PHASE:I
```

If a candidate layer is listed, follow with
`dumpsys SurfaceFlinger --latency <layer>` to check whether that layer is
receiving and displaying buffers. Do not use a `SurfaceFlinger --latency`
number from a different layer as proof.

### Decision table

| Observation | Classification | Next action |
| --- | --- | --- |
| No `source_ok`, mailbox inactive, screenshot black, presents continue | `pre_guest_clear_only` or `guest_source_unavailable` | Fix guest swap source/startup, not swapchain clear. |
| `guest_refresh` exists but no publish, or submit result is failure | `guest_refresh_not_published` | Inspect `BeginSubmission`, `vkQueueSubmit`, fence and image lifetime. |
| Publish succeeds, flow has `has_effect=0`, final full clear is issued | `guest_output_not_painted` | Inspect properties, output dimensions, pipeline creation and format. |
| Source sample is black | Upstream guest rendered black or source selection is wrong | Compare source view/format/layout and guest draw identity. |
| Source sample is non-black, guest-gamma sample is black | `gamma_copy_black` | A/B compute and graphics gamma, check destination version/layout and FXAA/RB swap. |
| Guest-gamma sample is non-black, swapchain sample is black | `swapchain_black_with_nonblack_guest` | Inspect final clear ordering, final draw/pipeline, source binding and sampled layout. |
| Swapchain sample is non-black, screenshot is black | `compositor_or_layer_loss` | Check activity visibility, screen state, SurfaceView layer selection and opaque host-movie `TextureView`. |
| Screenshot and all three samples are non-black | `visible_guest_output` | Return to frame cadence and game performance work. |

The classifier must treat "no sample" as unknown. A missing sample is not a
black-pixel result.

### Cleanup

After the bounded run:

```powershell
adb -s dc6ffe9 shell am force-stop com.hleig.xbox360
adb -s dc6ffe9 shell setprop debug.hleig.vulkan_black_frame 0
adb -s dc6ffe9 shell setprop debug.hleig.phase_trace 0
adb -s dc6ffe9 shell input keyevent 223
```

Confirm the app is gone and the screen is off/asleep. Do not leave the process
rendering in the background.

## Acceptance order

1. Prove one current-build `guest_publish published=1` with
   `has_effect=1`.
2. Prove source, guest-gamma and swapchain sample values for that same
   `swap_id`.
3. Bind one screenshot to the same time window and classifier event.
4. Only then decide whether the defect is clear ownership, final draw, guest
   contents, gamma/copy or Android composition.
5. Evaluate repeated `VK_SUBOPTIMAL_KHR` recovery separately from black-frame
   correctness.

## Modified file and unverified items

This implementation changes only these repository artifacts:

```text
docs/ANDROID_BLACK_FRAME_CLEAR_PRESENT_NEXT_20261119.md
patches/rexglue-android-black-frame-content-probe.patch
```

The patch changes only:

```text
include/rex/gpu/android_black_frame_content_probe.h
src/gpu/xenos/CMakeLists.txt
src/gpu/xenos/host/android_black_frame_content_probe.cpp
src/gpu/xenos/host/vulkan/vulkan_presenter.cpp
src/gpu/xenos/host/vulkan/vulkan_presenter.h
src/gpu/xenos/vulkan/command_processor.cpp
src/gpu/xenos/vulkan/texture_cache.cpp
src/gpu/xenos/vulkan/texture_cache.h
tools/check_android_black_frame_content_probe.ps1
```

It does not modify `projects/ds_ignition`, `game/`, the existing phase trace
patch, D3D12, Android Java/Kotlin, or the existing historical black-frame probe
patch.

Unverified:

- current-build screenshot paired to a known active mailbox and effect frame;
- source, guest-gamma and swapchain pixel values;
- whether the current black interval is expected pre-guest output, slow/black
  intro content, gamma/copy loss, a clear ordering error, or layer/compositor
  loss;
- the current SurfaceFlinger layer latency and visibility for the target
  SurfaceView;
- the cause and correct bounded recovery for repeated `VK_SUBOPTIMAL_KHR`;
- runtime execution of the content probe on an Android device;
- 30, 60 and 90 second delayed captures in three fresh processes;
- whether the source tap will be available for the first observed swap source,
  or will report `skipped` because of a pre-existing source image or unsupported
  format;
- whether the swapchain driver actually accepts conditional
  `TRANSFER_SRC` usage on the target Adreno device;
- whether the one-shot fence wait changes the exact timing of the captured
  frame enough to affect cadence conclusions. It is a diagnostic-only run and
  must not be used as a performance baseline.
