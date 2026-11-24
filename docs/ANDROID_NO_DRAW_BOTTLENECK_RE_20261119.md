# Android no-draw bottleneck reverse engineering

Date: 2026-11-19 (Asia/Hong_Kong)

## Scope

This is a static source and evidence audit of the historical Android
"all guest draws disabled, still about 18.8 FPS / 53 ms" result.

Constraints followed:

- no PC foreground game process;
- no tablet interaction;
- no read or write of `game/`;
- no reset, revert, or checkout of unrelated work;
- source snapshot outside the project was read only.

The current checkout was not clean when this document was written because other
work was changing the virtual XInput and host-scene files concurrently. Those
changes were not touched by this audit.

## Short answer

The 53.3 ms result is **not an end-to-end guest frame time**. It is the median
duration of a diagnostic `vkQueueWaitIdle` on the guest graphics queue. It
therefore measures queued GPU/driver work reaching idle, not guest CPU tick time
or the complete guest render traversal.

The "skip all guest draws" switch is in
`VulkanCommandProcessor::IssueDraw`, at its `early` mode entry. This is the
Xenos command-processing / Vulkan translation boundary:

```text
guest writes PM4
  -> GPU Commands thread runs ExecutePrimaryBuffer
  -> ExecutePacketType3Draw parses the draw packet and writes registers
  -> VulkanCommandProcessor::IssueDraw
  -> [draw_ablation=early returns here]
  -> shader translation / primitive processing / texture requests
  -> RenderTargetCache::Update and ownership transfers / resolve clears
  -> pipeline configuration and deferred Vulkan draw encoding
  -> later IssueSwap and inline Android present
  -> vkQueueSubmit / vkQueuePresentKHR
  -> NotifySwap
```

Thus the suppression is neither guest command recording nor the final
`vkQueueSubmit` call. It is after PM4 parsing and register writes, but before
normal Vulkan draw translation, render-target transfer generation, command
recording, and submission.

## Evidence snapshot

Read-only ReXGlue source snapshot:

```text
C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118
```

SHA-256 of the inspected files:

| File | SHA-256 |
| --- | --- |
| `src/gpu/xenos/vulkan/command_processor.cpp` | `37AA7E0EE7320EF44B889B55D7D24AB0212BE83F2814B59537FF01342B38A383` |
| `src/gpu/xenos/command_processor.cpp` | `56CF5A6C964B2A775D0A169994FFE9FCF292F4FC4CA1425C0279B67E5DF21AC1` |
| `src/gpu/xenos/xenos_graphics_driver_base.cpp` | `09C3353F21BB273EB2BBB9BAA6C95E7AA31C52C8C4FA067EB892EC00539B0922` |
| `src/gpu/present_thread.cpp` | `3C8A45C4BB209A5306AD5EF8CD6D1FCDCC0C7A54A390C6C1E005B9A31D900722` |
| `src/gpu/xenos/host/presenter.cpp` | `5D22C55CE4A64C866A5804A735D6F61913F70715CA1E719B128CA0FCF244F9BE` |
| `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp` | `EDAC0D7D3B4DF1B3AD94582B53F4A468CEADFEF0A5BAF68226A2608C795EFC9F` |
| `src/gpu/xenos/vulkan/render_target_cache.cpp` | `E9F15037BACB6E107F2C70761095E43F02E7541A24DB1D9A350730763022CA32` |

Historical measurements:

- `analysis/android_gpu_shader_profile_20261117.json`
- `docs/ANDROID_GPU_SHADER_PROFILE_20261117.md`
- `analysis/android_draw_hotspot_20261117.json`
- `analysis/android_rt_transfer_probe_20261117.json`
- `analysis/android_packet_pure_baseline_20261118.report.txt`
- `analysis/android_packet_pure_baseline_20261118.children.txt`

## Exact suppression point

`VulkanCommandProcessor::IssueDraw` starts at
`src/gpu/xenos/vulkan/command_processor.cpp:3446`. At lines 3448-3451:

```cpp
const DrawAblationMode draw_ablation_mode = GetDrawAblationMode();
if (draw_ablation_mode == DrawAblationMode::kEarly) {
  return true;
}
```

The PM4 draw packet has already been parsed by
`CommandProcessor::ExecutePacketType3Draw` at
`src/gpu/xenos/command_processor.cpp:1246`:

- `VGT_DRAW_INITIATOR`, DMA base and DMA size are read and written to the
  register file;
- the remaining packet payload is consumed;
- `IssueDraw` is then called at line 1316;
- the command processor deliberately continues after a skipped draw.

The `early` return precedes all of these `IssueDraw` stages:

- `BeginSubmission` at about line 3562;
- `PrimitiveProcessor::Process` at about line 3566;
- shader translation at about line 3604;
- texture requests at about line 3664;
- `RenderTargetCache::Update` at about line 3679;
- pipeline configuration at about line 3740;
- `CmdVkDraw` / `CmdVkDrawIndexed` at about lines 3962 and 3996.

`VulkanRenderTargetCache::Update` at
`src/gpu/xenos/vulkan/render_target_cache.cpp:1323` generates the normal
render-target ownership transfers and resolve clears through
`PerformTransfersAndResolveClears` at line 1356. Because `early` returns before
`Update`, the historical all-draw ablation also removed the transfer/resolve
work attached to guest draw packets. It did not provide a separate
"draws skipped, transfers retained" measurement.

The `late` mode is materially different. It still performs primitive
processing, shader translation, texture requests, `RenderTargetCache::Update`,
transfers, resolves, and pipeline setup, and only suppresses the final
`CmdVkDraw` / `CmdVkDrawIndexed`. The 53.3 ms result must not be interpreted as
a late-draw result.

## What 53.3 ms does and does not include

The historical document explicitly calls the value a "queue-specific
`vkQueueWaitIdle` wait". Interpreting 53.3 ms as 1000 / 53.3 = 18.76 FPS is a
useful diagnostic lower bound, but not proof that every guest frame subsystem
can run at 18.8 Hz.

This value is historical, not the current reproducible floor. A later early
ablation capture recorded 985 frame records in 16.4 seconds, a 17 ms p50 frame
interval and a 492 us p50 present API. The current early path therefore reached
approximately 60 FPS while still reporting zero render-target updates,
transfers and resolves. It also had no valid game image. The current result
supersedes the implied 18.8 FPS queue-Hz comparison, but it does not make the
early ablation a playable or production-safe rendering mode.

| Component | Included in the 53.3 ms queue wait? | Reason |
| --- | --- | --- |
| Guest CPU tick / script VM | No | It is outside the Vulkan queue idle wait. |
| Guest PM4 recording | No | The guest records commands before the GPU Commands thread drains them. |
| PM4 ring parsing and register writes | No, as CPU work | They occur on the GPU Commands thread before queued GPU work is drained. A wait can overlap their downstream effects, but their CPU time is not queue time. |
| `IssueDraw` early-return CPU work | No, as CPU work | The early return happens before a draw submission is generated. |
| Shader translation / primitive conversion / texture requests | No | `early` returns before them. |
| Per-draw render-target transfers and resolve clears | No | They are generated by `RenderTargetCache::Update`, which `early` bypasses. |
| Swap-source resolution/copy/gamma work | Normally yes if already submitted to the measured queue | `IssueSwap` and the guest-output refresh path remain active. |
| `vkQueueSubmit` | GPU work yes; CPU API time only if the probe encloses it | The wait observes submitted queue work, not call duration by definition. |
| `vkQueuePresentKHR` | Distinguish CPU API wall time from queued GPU work | The API can block on surface/compositor backpressure. Queue idle can include presentation dependencies but not the API call stack itself. |
| Three-frame submission fence | Not inherently | `BeginSubmission` waits only for `closed_frame_submissions_[frame_current_ % 3]`, a frame three slots old, at `src/gpu/xenos/vulkan/command_processor.cpp:4912-4930`. |
| `NotifySwap` and `WaitForFrame` | No | `NotifySwap` only increments `swap_count_` and wakes the present thread at `src/gpu/xenos/xenos_graphics_driver_base.cpp:276-291`. |

Important limitation: the temporary source patch containing the historical
`vkQueueWaitIdle` measurement point is no longer present in the current SDK
snapshot. The architectural answer above is high-confidence, but whether that
probe was inserted before or after inline `vkQueuePresentKHR` cannot be proven
from the checked-in source alone. A new trace must record its exact position.

## The remaining 53 ms is not a single proven GPU pass

With `draw_ablation=early`, these paths still exist:

1. `ExecutePacketType3_XE_SWAP` calls `IssueSwap`, then `NotifySwap`
   (`src/gpu/xenos/command_processor.cpp:891-921`).
2. `IssueSwap` opens a submission, requests the swap texture, and calls
   `Presenter::RefreshGuestOutput`
   (`src/gpu/xenos/vulkan/command_processor.cpp:2175-2313`).
3. The refresh callback records the guest-output gamma/copy pass and ends the
   submission (`src/gpu/xenos/vulkan/command_processor.cpp:2314-2797`).
4. `Presenter::RefreshGuestOutput` invokes `DriverRefreshGuestOutput`, publishes
   the mailbox, and in Android guest-output-immediate mode calls
   `PaintAndPresent(false)` (`src/gpu/xenos/host/presenter.cpp:221-280`).
5. `VulkanPresenter::DriverPaintAndPresent` acquires a swapchain image,
   records the final output pass, submits it, and calls
   `vkQueuePresentKHR` (`src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:986-1503`).

Therefore the 53 ms floor can contain any combination of:

- GPU execution and driver scheduling for the guest-output copy/gamma pass;
- the triple-buffered presenter submission;
- swapchain acquire/compositor backpressure;
- a delayed three-frame fence tail;
- Adreno/driver processing that appears as wall-clock time without CPU samples.

It is not yet proven whether the dominant component is GPU copy cost,
`vkAcquireNextImageKHR`, queue submission serialization, or
`vkQueuePresentKHR` backpressure.

## Is the guest tick blocked by rendering?

There are two different answers:

1. **Direct API dependency:** no guest tick code calls the diagnostic
   `vkQueueWaitIdle`.
2. **Head-of-line dependency:** yes, it can be indirectly blocked. In the
   observed `kGuestOutputThreadImmediately` path, the `GPU Commands` thread
   synchronously executes
   `RefreshGuestOutput -> PaintAndPresent -> vkQueuePresentKHR`. While that
   thread is inside the present API, it is not consuming later PM4 packets. Ring
   read-pointer progress and graphics interrupts can therefore lag, extending
   the guest GPU-progress spin identified as `sub_8215AE58`.

Device evidence supports the head-of-line model:

- in the Packet Attack sample, the `GPU Commands` thread used about 3.2% CPU
  while one guest thread was at 96.7%;
- the same GPU Commands thread logged individual `vkQueuePresentKHR` calls of
  roughly 0.7-0.8 seconds;
- this is off-CPU/backpressure time, not 700-800 ms of CPU command translation.

However, the tick is not universally hard-blocked by present:

- Packet Attack script dispatch was repeatedly observed at about 28-32 Hz while
  guest presents were only about 0.7-0.9 seconds apart;
- `WaitForFrame` belongs to the host present loop and is not a guest tick wait;
- no same-window no-draw capture currently contains both script dispatch rate
  and queue-drain time.

So the defensible conclusion is:

```text
53 ms is not guest tick time.
53 ms is a GPU queue/present lower bound.
The same GPU Commands thread can block later PM4 progress while presenting.
Packet Attack proves guest logic can sometimes advance independently.
Whether the title/no-draw 18.8 FPS run was tick-limited is still unmeasured.
```

## Historical source caveat

`GetDrawAblationMode()` currently calls `__system_property_get` for every
`IssueDraw`. That is acceptable only for a diagnostic build, but it adds noise
to command-thread timing and should be cached once in any new probe. The
historical 53.3 ms is queue-idle time, so this property lookup is not included
as queue GPU time, but it can delay how quickly work reaches the queue.

## Next directly implementable patch

The next patch should not remove draws or fences globally. Add one default-off,
frame-scoped phase trace plus one presentation-thread decoupling mode.

### 1. `debug.hleig.phase_trace=1`

Cache the property once. Without per-draw logging, attach a monotonically
increasing frame/frame-id and emit one bounded line per frame containing:

```text
pm4_begin/end_us
draw_packets
draw_entry_us
draw_early_skips
draw_late_skips
rt_update_us
transfer_count
resolve_clear_count
submit_open_wait_us
guest_submit_api_us
swap_refresh_us
guest_output_submit_api_us
present_api_us
notify_swap_us
script_dispatches
```

Also add distinct ablation modes while touching this code:

```text
debug.hleig.draw_ablation=off|parse|early|late
```

`parse` should parse the PM4 draw packet and return before `IssueDraw`;
`early` remains the current `IssueDraw` entry return; `late` remains the final
pre-`CmdVkDraw` return. This separates PM4/register overhead from translated
draw/transfer overhead.

### 2. `debug.hleig.android_present_mode=inline|ui`

Default `inline`. In `ui` mode, after the guest output mailbox is published,
request a UI-thread paint instead of calling `PaintAndPresent` inline on the
GPU Commands thread. This uses the existing `kUIThreadOnRequest` path and its
submission tracker/mailbox rules.

This is a diagnostic decoupling, not yet the final presenter architecture:

- keep the guest-output copy/gamma submission active;
- keep all fences and mailbox ownership checks;
- move only the final swapchain paint/present consumer off the PM4 thread;
- keep an immediate fallback to `inline` on stale connection, submission
  failure, or image reuse;
- verify the UI loop cannot leave a ready frame unpublished indefinitely.

Acceptance for the A/B:

- `GPU Commands` CPU and off-CPU time are reported separately;
- PM4 read-pointer/tick cadence does not regress;
- script dispatch and present interval both remain visible in one sample;
- present API p50/p95 are attributed to the correct thread;
- image content and latency are unchanged except for bounded added latency;
- inline mode remains the default until all checks pass.

If moving present off the command thread does not increase PM4 progress or
script dispatch, then the 18.8 FPS limit is not primarily present
head-of-line blocking and the next target is the three-frame fence/queue
submission schedule.

## Static verification performed

A read-only PowerShell assertion parsed the current SDK source and verified:

```text
IssueDrawFound=True
EarlyBeforeBegin=True
EarlyBeforePrimitive=True
EarlyBeforeTranslate=True
EarlyBeforeTextures=True
EarlyBeforeRenderTargetUpdate=True
EarlyBeforePipeline=True
EarlyBeforeVkDraw=True
SwapBeforeNotify=True
RefreshInvokesDriverRefresh=True
InlineModeCallsPaint=True
PaintCallsQueuePresent=True
BeginSubmissionUsesDelayedFence=True
```

No file under `game/` was read or modified.

## Still unverified

- The exact insertion location of the removed `vkQueueWaitIdle` probe.
- Whether 53.3 ms was measured before or after inline
  `vkQueuePresentKHR`.
- A same-run trace containing guest script ticks, PM4 read-pointer progress,
  fence waits, swap copy submission, present API duration, and image present
  time.
- The split between `vkAcquireNextImageKHR`, guest-output copy/gamma, queue
  submission, and SurfaceFlinger backpressure in the 53 ms floor.
- Whether changing Android to UI-thread presentation preserves oldest/newest
  mailbox semantics and bounded input-to-photon latency.
- Whether the title/no-draw path and Packet Attack have different tick/present
  coupling.

Until those are measured, the 53.3 ms number should be cited only as:

```text
historical title-path queue-drain floor after bypassing IssueDraw,
with per-draw transfers/resolves also bypassed and swap/present retained
```

