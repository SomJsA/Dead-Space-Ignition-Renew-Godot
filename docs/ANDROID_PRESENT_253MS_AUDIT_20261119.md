# Android remaining present floor audit (2026-11-19)

## Result

The approximately 253 ms that remains after `late` draw ablation is not
explained by the three-frame submission fence. The same frame shows both a
blocking `vkQueueSubmit` and a blocking `vkQueuePresentKHR`, which is consistent
with a queue that is already saturated by retained GPU work before present.

The most likely retained work is render-target ownership transfer, resolve
clear and the final full-screen composition pass. Live attribution now shows
that acquire and final-submit API calls are not the bottleneck and that the
floor collapses when early ablation removes guest draw, render-target update,
transfer and resolve work. SurfaceFlinger backpressure remains a separate
possible contributor.

## Runtime evidence

The late draw-ablation sample retains PM4 parsing, primitive processing, shader
translation, texture requests, render-target update, transfer, resolve and
present, while skipping the final guest `CmdVkDraw`.

| Field | p50 | p95 |
| --- | ---: | ---: |
| `submit_us` | 251,729 us | 261,655 us |
| `present_api_us` | 252,939 us | 263,398 us |
| `present_submit_us` | 53 us | 203 us |
| `submit_wait_us` | 28 us | 52 us |
| `guest_output_submit_us` | 1,473 us | 3,646 us |

The mailbox comparison has the same shape:

```text
submit_us p50/p95      = 374174 / 400056 us
present_api_us p50/p95 = 374761 / 400857 us
submit_wait_us         = 29 / 37 us
```

`submit_wait_us` is therefore too small to explain the floor. The final present
submit API is also small. The long interval is inside the queue submission and
the present call, after earlier GPU work has filled the queue.

## Verified call chain

```text
ExecutePacketType3_XE_SWAP
  -> VulkanCommandProcessor::IssueSwap
     -> Presenter::RefreshGuestOutput
        -> UI paint request or guest-thread immediate paint
  -> GraphicsSystem::NotifySwap
  -> PresentLoop
     -> WaitForFrame
     -> BeginPresent / EndPresent
        -> XenosPresentation::Present
           -> Presenter::PaintFromUIThread(true)
              -> DriverPaintAndPresent
                 -> vkAcquireNextImageKHR
                 -> final vkQueueSubmit
                 -> vkQueuePresentKHR
```

Relevant read-only source locations in the external SDK:

- `src/gpu/xenos/command_processor.cpp:893` - swap packet, `IssueSwap` and
  `NotifySwap`;
- `src/gpu/xenos/vulkan/command_processor.cpp:2161` - `IssueSwap`;
- `src/gpu/xenos/vulkan/command_processor.cpp:2326` - guest-output refresh;
- `src/gpu/xenos/host/presenter.cpp:223` - refresh and paint-mode selection;
- `src/gpu/present_thread.cpp:38` - present loop;
- `src/gpu/xenos/xenos_graphics_driver_base.cpp:101` - present begin/end;
- `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:1404` -
  `DriverPaintAndPresent`;
- `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:1472` - image acquire;
- `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:2041` - final submit;
- `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp:2165` - present;
- `src/gpu/xenos/vulkan/command_processor.cpp:4990` - frame-slot wait;
- `src/gpu/xenos/vulkan/command_processor.cpp:5258` - queue submit and closed
  frame submissions;
- `src/gpu/xenos/host/vulkan/vulkan_submission_tracker.cpp:74` - non-blocking
  fence query;
- `src/gpu/xenos/vulkan/render_target_cache.cpp:1325` - transfer/resolve update;
- `src/gpu/xenos/vulkan/render_target_cache.cpp:4745` - transfer draw encoding;
- `src/gpu/xenos/vulkan/command_processor.cpp:4021` - late draw skip.

## Present-mode confounders

The current `XenosPresentation` unconditionally registers an overlay layer.
The presenter's `GetDesiredPaintModeFromUIThread` selects UI paint when an
overlay or implicit vsync exists. Consequently, Android captures with
`requested_present_mode=inline` can still report:

```text
effective_present_mode=ui
```

FIFO and MAILBOX selection is applied to the swapchain, but final paint still
runs on the SDL/UI present thread in those captures. The existing A/B therefore
does not prove that MAILBOX itself is ineffective; both arms used UI paint.

Another unresolved signal is that late and mailbox samples returned
`VK_SUBOPTIMAL_KHR` on every observed present. The current presenter converts a
persistent suboptimal result to connection-outdated only after a previous
optimal present. A bounded, cooldown-protected swapchain rebuild may be needed,
but the current evidence does not prove it is the 253 ms root cause.

## Runtime attribution result

The default-off present attribution patch was built into the APK and run on
device `dc6ffe9`. It records one bounded `event=paint` line when
`debug.hleig.phase_trace=1`, including acquire, final submit, fence status,
present result and consecutive suboptimal presents.

Artifact hashes:

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `patches/rexglue-android-present-attribution.patch` | 23,117 | `F1EB6D057D2E569C82757717E640CB5959741E1CE65B39723695484FA73A4131` |
| present-attribution APK | 15,658,099 | `7FA98758DCF0633468282CD73A05A8B002EB9771B7F8B4D8F37EAB5CAB6ACCD2` |
| present-attribution runtime | 53,219,336 | `78C5F36EAC0078108A67AEE9EA6DEE9FC2ECFC42E94365DB362012CAC999C874` |
| transfer-trace APK | 15,659,263 | `80DC64A9780EB6229C6BBFF43F132227518C3E445F64B976A6A93FA8AF8BB689` |
| transfer-trace runtime | 53,227,128 | `067863017993E6FB8F9888C37F2C1DAA8FBCBC3795DE820DF4C1192C41388C01` |

Steady-state results:

| Mode | Records | Acquire p50 | Final-submit p50 | Present p50 | Fence signaled |
| --- | ---: | ---: | ---: | ---: | ---: |
| normal | 126 | 55.5 us | 57 us | 370,549.5 us | 0 / 126 |
| late | 57 | 62 us | 60 us | 252,009 us | 0 / 57 |
| early | 1,506 | 58 us | 86 us | 527 us | 0 / 1,506 |

In steady normal and late records the current final-paint submission was two
entries behind the completed submission. In early mode it was one behind in
1,505 of 1,506 records and two behind once.

The fence flag alone is not sufficient proof that present waits for the current
submission because it is also zero in early mode. The decisive comparison is
that present takes hundreds of milliseconds in normal and late modes while
acquire and final-submit API calls remain tens of microseconds, then collapses
to about half a millisecond when early mode removes guest draws, render-target
updates, transfers and resolves.

Forced guest present mode still produced overlapping paths. The request reported
`effective_present_mode=guest`, but 397 paints came from the guest thread with a
391 us p50 and 306 paints came from the SDL/UI thread with a 352 ms p50. This is
not a clean MAILBOX-versus-UI experiment.

The runtime result therefore rejects acquire latency, final-submit API latency
and the three-frame fence wait as the primary explanation of the remaining
floor. The next target is the GPU work retained by normal and late rendering,
especially render-target ownership transfer, resolve and final composition.
Persistent `VK_SUBOPTIMAL_KHR` remains a separate risk.

## Transfer identity follow-up

The same patch adds an opt-in `debug.hleig.transfer_identity_trace=1` record for
short captures. A visible-title run with PID 24372 recorded 29,339 transfer
groups over 326 frames, with 93 final transfer groups in the median frame.

The mode vector is a count by mode, not an execution sequence. It also counts
only the final merged groups and is recorded before dead-stencil and diagnostic
ablation decisions. It therefore cannot be compared one-for-one with
`transfer_calls`.

A representative frame contains alternating full-range depth/stencil transfers
between keys `00606B40` and `00706B40`; the trace found 1,408 adjacent reverse
source/destination combinations in the sampled process. Adjacency is not enough
to prove a pure metadata ping-pong because real draws and resolves can occur
between ownership changes.

Deleting mode 2 or mode 5 outright already loses title content. The next safe
optimization must be ownership-layer work: track the exact tile range, aspect,
access epoch and coverage, materialize a pending transfer before any unknown
read/resolve/save/present, and treat old content as dead only after complete
coverage is proved. A clear-only `CLEAR`/`DONT_CARE` render-pass experiment is a
lower-risk companion to that ledger work.

## Act 13 transfer render area A/B

A cold boot into the existing save reached `HardwareCrack\Hack_1_3.crack`.
PID 6305 tested the same stationary 10×8 board and 1920×1200 surface through
three consecutive windows. SHADOW and timing instrumentation were enabled
throughout. The switch applied the union of the recorded transfer and clear
rectangles as the render area of isolated transfer passes. All guest draws,
transfers and clears still ran.

| Mode | SurfaceFlinger intervals | FPS | p50 | p95 |
| --- | ---: | ---: | ---: | ---: |
| Off | 19 | 1.169 | 846.5 ms | 891.0 ms |
| On | 19 | 1.145 | 857.6 ms | 1124.9 ms |
| Off again | 18 | 1.163 | 846.5 ms | 1113.8 ms |

A representative one-second enabled sample affected 116 passes. Their
combined render area was 57,256,960 pixels versus 179,645,440 for their
full-framebuffer rectangles, or 31.87%. The optimization gave no measured
throughput improvement in this stationary board window and was removed from
the runtime. Pixel parity and active gameplay were outside this experiment.

Local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-10-transfer-area-ab`.
The same evidence root retains `rexglue-vulkan-transfer-render-area-rejected.patch`.
The run ended at 100% battery and 25.4°C with the game stopped and the screen off.

## Act 13 attachment load clear A/B

PID 8477 followed the same cold save route and used the same stationary
board, instrumentation and surface extent. The variant changed
clear-only resolve passes to `VK_ATTACHMENT_LOAD_OP_CLEAR` on the exact
clear rectangle. Each pass kept the original clear value, attachment
aspects and store operation. Resolves with any ownership transfer kept
the existing path.

| Mode | SurfaceFlinger intervals | FPS | p50 | p95 |
| --- | ---: | ---: | ---: | ---: |
| Off | 21 | 1.213 | 846.5 ms | 1124.9 ms |
| On | 20 | 1.172 | 846.5 ms | 1102.6 ms |
| Off again | 19 | 1.160 | 857.6 ms | 1124.9 ms |

Both tables use nearest-rank percentiles. The enabled path normally converted
18 color and 8 depth/stencil clears per report. Its throughput fell within
the two off windows, so the variant was removed. The side regions outside
the SHADOW overlay remained visually consistent in three JPEG samples,
with differences comparable to the two disabled samples. This is a
stationary-scene check. The median frame interval still exceeded 846 ms.

The board draw trace shows that the most frequent depth/stencil copies have
different source and destination guest sample counts. A direct image copy
does not implement that mapping. The next transfer investigation needs to
account for coverage and sample conversion in the actual ownership history.

Local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-11-resolve-load-clear-ab`.
The experiment diff is `rexglue-vulkan-resolve-load-clear-rejected.patch` in
the same evidence root. The save payload and header SHA-256 hashes matched
the baseline. The run ended at 100% battery and 25.6°C with the game stopped
and the screen off.

## Act 13 scissor-bounded EDRAM ownership A/B

Frame 492 of the ordered draw capture showed three runs of lower-window
draws preceded by transfers covering earlier EDRAM rows. In cold PID 11602,
a default-off variant moved the first ownership tile down to the first
row intersecting the actual Vulkan scissor. It used the renderer's
window-offset calculation and kept the normal upper bound, MSAA tile
geometry and overlap clamp. Earlier rows stayed with their existing
owners and remained available for later consumers.

All three windows used the same Act 13 board, a 1920×1200 surface and
the original guest scene visible without the SHADOW overlay.

| Mode | SurfaceFlinger intervals | FPS | p50 | p95 |
| --- | ---: | ---: | ---: | ---: |
| Off | 18 | 1.137 | 868.8 ms | 1147.2 ms |
| On | 18 | 1.139 | 879.9 ms | 935.6 ms |
| Off again | 18 | 1.124 | 868.8 ms | 1826.6 ms |

The enabled path left 32 tiles of each affected ownership request with
their previous owners. The counter measures excluded request tiles.
Frame throughput and p50 showed no gain. With 18 intervals per window,
nearest-rank p95 is the longest interval. The variant was removed.
The disabled and enabled screenshots both showed the original board
and animated status elements. Active input and game outcomes were outside
this stationary test.

The local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-13-scissor-ownership-ab`.
The experiment diff is `rexglue-scissor-render-target-ownership-rejected.patch`
in the same evidence root. The save payload and header SHA-256 hashes matched
the baseline. The run ended at 100% battery and 25.9°C with the game stopped
and the screen off.

## Act 13 guest GPU timestamps, 2026-11-20

Cold PID 16202 reached the same board with the original guest scene visible.
The Vulkan graphics queue reported 48 valid timestamp bits and a
52.083332 ns period. The default-off probe records timestamps at the first
and last pipeline stages of guest command buffers and reads them after the
existing submission fences complete. It adds no waits. The UI present
command buffer has its own path outside this probe.
[Vulkan query specification](https://docs.vulkan.org/spec/latest/chapters/queries.html)

| Measurement | Result |
| --- | ---: |
| Complete frames | 15 |
| Guest submissions per complete frame | 9 or 10 |
| Guest command intervals, union p50 | 839.4 ms |
| First to last guest GPU timestamp, p50 | 841.8 ms |
| Closing guest submission, p50 | 337.0 ms |
| Present API p50 for the same guest frame IDs | 788.4 ms |
| SurfaceFlinger window | 18 intervals, 1.170 FPS |
| SurfaceFlinger interval p50 / p95 | 852.0 / 1124.9 ms |

The union counts overlapping submission intervals once. It measures the
span of the guest command buffers, including stalls between their start and
end timestamps. The spans account for almost the full observed frame period.
The closing guest submission alone spans about ten times the 33.3 ms
frame budget. It contains remaining guest rendering and output refresh work.
The next attribution should split those commands within that submission.

Enable capture after reaching the board with
`debug.hleig.gpu_timestamps=1`. The runtime source is reproducible through
[`rexglue-android-gpu-timestamps.patch`](../patches/rexglue-android-gpu-timestamps.patch).
`tools/summarize_android_phase_trace.py` reports complete consecutive
submission groups and handles timestamp wraparound and overlap.
The local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-14-gpu-timestamps`.
Log SHA-256 is `2AD9C514929299D373759FFBD22C26B933967919E3D1D932AE0C30F16186EB9F`.

## Act 13 closing submission phases

Cold PID 17323 profiled the same board with the guest view visible. Mode 2
marks the start and end of each guest resolve and the start of swap texture
and output refresh work in the deferred Vulkan stream. It reads boundaries
from the existing submission fence. The guest draw interval includes
render-target ownership work issued outside the resolve path.

| Interval | Closing submission p50 | Per-frame sum p50 |
| --- | ---: | ---: |
| Guest draws and ownership transfers | 326.6 ms | 761.7 ms |
| Resolve path | 15.2 ms | 85.8 ms |
| Output refresh | 3.3 ms | 3.3 ms |

All 271 timestamped submissions returned valid phase boundaries, including
30 closing submissions and 29 frames whose submissions all had boundaries.
The measured SurfaceFlinger p50 was 857.6 ms in both mode 1 windows and
868.7 ms in the mode 2 window. Mode 2 was 11.1 ms higher in this short
comparison. Pipeline work can overlap across timestamps, so these
intervals measure the instrumented schedule.

The local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-15-split-gpu-timestamps`.
Log SHA-256 is `02EC63A32F06F24121698D9D0B14B8DA8ACB9C61890FE487363E339FC367ABDB`.

## Act 13 ownership transfers inside the draw path

Cold PID 20459 compared mode 2 against mode 3, which adds boundaries around
nonempty render-target ownership transfers in the draw path. The resolve
interval still includes transfers triggered by resolves. Time charged to
ownership can include closing the preceding render pass and its barriers.

| Interval | Closing submission p50 | Per-frame sum p50 |
| --- | ---: | ---: |
| Remaining guest draw path | 244.6 ms | 496.9 ms |
| Draw-path ownership transfers | 70.7 ms | 249.7 ms |
| Resolve path | 15.0 ms | 84.7 ms |
| Output refresh | 3.4 ms | 3.4 ms |

Mode 3 returned 28 valid closing submissions with 49 boundaries each. The
per-frame medians use 26 complete mode 3 frames between the switch edges.
The three SurfaceFlinger p50 values were 835.3, 846.5 and 846.5 ms in mode
2, mode 3 and mode 2 respectively. Throughput was 1.175, 1.181 and 1.182 FPS.
The largest remaining interval is the draw path after ownership transfers
are accounted for. This directs further profiling to guest draw batches
and their render-pass transitions.

`debug.hleig.gpu_timestamps` accepts `1` for a submission envelope, `2` for
resolve and refresh boundaries, and `3` for additional draw-path ownership
boundaries. The updated timestamp patch applies after the draw frame capture
patch. Both diagnostics are off by default.

The local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-17-ownership-and-cursor`.
Log SHA-256 is `30B07E1305A815BB44B6BB6F132C852AE9449BDB19951EFE46F3483BC37BDDBF`.

## Act 13 draw pass attribution

Mode 4 adds timestamps around three render-pass and attachment tuples taken
from the ordered Act 13 frame. The timestamps measure command stream
intervals. Pass transitions, texture requests and pipeline work can land
on either side of a boundary. Frame medians below use 25 complete frames
of the same board in cold PID 22759.

| Render pass | Frame 492 draws | Mode 4 GPU interval p50 per frame |
| --- | ---: | ---: |
| `0x8D`, depth `00688300`, 2x color `00088000` | 570 | 393.2 ms |
| `0x84`, depth `00606B40` | 237 | 1.6 ms |
| `0x0C`, depth `002082E0`, color `00008000` | 228 | 19.0 ms |
| Other guest draws | 133 | 103.3 ms |
| Draw-path ownership transfers | — | 249.9 ms |
| Resolve path | — | 85.0 ms |
| Output refresh | — | 3.4 ms |

The two mode 3 windows measured 1.196 and 1.166 FPS. The mode 4 window
measured 1.148 FPS. The two most frequent shader pairs in the 2x color
pass used pixel shaders `9C0E10E9D9B88F8B` and `4B4FB2519FB3D058`,
with 176 and 118 draws in the captured frame. Their local shader-cache
records contained 186 and 207 guest dwords respectively. XXH3 validation
matched both records to the captured shader identities.

The 570 draws comprise 285 ordered tuples repeated across two scissor
strips, `y=[0,368)` and `y=[368,720)`. The tuples match by shaders,
primitive, index count, color mask, depth/stencil state and stencil
registers. The strips have interleaved ownership transfers and resolves
to different guest addresses. A tuple match alone cannot establish
matching vertex data, constants, sampled textures, or safe resolve order.

The local evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-19-board-pass-timing`.
Log SHA-256 is `D8A82669D9A7D44BB2D1B6C278DD4B0439C346B261887D84A45249CBD48ADCD7`.
The run ended at 100% battery and 26.3°C with the game stopped and the display off.

## Act 13 guest draw render area A/B

Cold PID 24137 tested an Android-only variant that recorded the union of the
Vulkan scissors in each eligible guest-only render pass. The variant used
this union as the render area at replay. Passes with unbounded scissors
and passes shared with transfers or attachment clears kept the full area.
Draw commands, ownership, resolves and load/store operations were preserved.

| Window | SurfaceFlinger intervals | FPS | p50 | p95 / p99 | 1% low |
| --- | ---: | ---: | ---: | ---: | ---: |
| Off | 19 | 1.096 | 913.3 ms | 1113.8 ms | 0.898 FPS |
| On | 19 | 1.095 | 902.2 ms | 1191.8 ms | 0.839 FPS |
| Off again | 19 | 1.105 | 902.2 ms | 1169.5 ms | 0.855 FPS |

Each 1% low value comes from a single interval in this short test. The
enabled variant narrowed a median of 117 passes per frame and reduced
the sum of their render areas by a median of 171,237,568 pixels per frame.
That reports a change in requested rectangles. The measured median time
for the 2x color pass was 437.1, 438.1 and 435.2 ms in the three diagnostic
windows. The variant gave no throughput improvement and was removed.

The original board was visible in both modes. After returning to the
baseline setting, the touch D-pad moved the guest cursor left and up by one
cell each. The evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-20-guest-draw-area`.
Log SHA-256 is `19366F970AEF018092C1D126F9E28341CC11436B1D6C94C3561F0F115436FC3E`.
The experiment patch and APK are in the same local artifact root.
The rebuilt diagnostic APK with the experiment removed matched the run 19
APK SHA-256. ADB installed it with the display off and confirmed both save
hashes matched their pre-run values.

## Act 13 draw strip dependencies

Run 21 cold-started the same saved board with the touch and game renderers
active and the Hardware Crack snapshot overlay hidden. Probe mode 3 collected
one complete 1,096-draw frame, index 484, with 273 ordered upper/lower pairs
in the 2x-MSAA color pass. Frame 485 had 92 missing draw records and was
excluded.

| Check across 273 pairs | Result |
| --- | ---: |
| Matching CPU-visible vertex fetches, index data, referenced shader constants and texture descriptors | 273 |
| Differing raw index DMA register value | 1 |
| Differing viewport/window register digest | 273 |
| At least one intervening copy resolve | 273 |
| Intervening copy resolve overlapping a logged lower-strip texture base or mip page | 0 |

Merging these strips requires validation beyond the ordered draw tuples.
The viewport/window digest covers raw registers. Identifying the changed
bits and comparing effective viewport transforms requires decoding the
registers. The texture overlap test covers the listed base and mip pages.
Full texture footprints, GPU-written vertex or index data, and attachment
ownership across resolves need separate validation.

With all fields in the current Vulkan draw lease key, those 546 draws
span 69 exact keys. The 16 most frequent keys cover 334 draws. The
earlier complete frame spans 71 keys, with 396 of 570 draws covered by
its 16 most frequent keys. A 16-key exact allowlist covers only a subset
of either frame. These counts measure coverage without classifying
which draw families belong to the Hardware Crack renderer.

Reproduce the comparison with `tools/summarize_android_draw_identity.py
board-frames.logcat.txt board-dependencies.json --board-dependencies route.logcat.txt`.
The probe implementation is `patches/rexglue-android-board-draw-dependencies.patch`,
applied after the frame capture and GPU timestamp patches. It is disabled
unless explicitly enabled via `debug.hleig.draw_identity=3`.

The evidence directory is
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-21-board-dependencies`.
The draw capture SHA-256 is
`86D4480076D7CD84C5FA2CD779A7BD308FD2842CFFA8AC3210B25212F3AA6173`.
The game stopped at 100% battery and 26.3°C with the display off and both
save hashes verified.

## Act 13 PM4 replay provenance

Run 24 sampled the same save and 10x8 board. The instrumented guest
recorded 34 calls to `0x82480E38` from `0x824A7450`, all with the
loaded board owner. The scoped probe sampled 7,594 draw packet writes from
ten eligible writer functions while the board was active. The observed
writes were outside the two instrumented callback scopes.

| Complete frame | Raster draws | Aligned top/bottom pairs in the 2x color pass | Pairs at the same physical PM4 address |
| --- | ---: | ---: | ---: |
| 508 | 1,350 | 356 | 356 |
| 509 | 1,311 | 347 | 347 |

Four indirect buffers supplied each frame's 2x-MSAA color draws. The
two largest account for 704 of 712 draws in frame 508 and 686 of 694
draws in frame 509. Each strip replays the same packet addresses in
the same order. The earlier dependency trace found differing raw
viewport/window state and an intervening copy resolve on every pair.

An exact address/header/initiator join between logged writes and raster
execution found zero matches. A relative-address search against preceding
writer records found the patterns below. Counts use unique packet
addresses in the upper strip.

| Frame | GPU buffer | Matches at best fixed offset |
| --- | --- | ---: |
| 508 | `1A7AAC00` | 225 / 226 |
| 508 | `1A7F71E0` | 46 / 126 |
| 509 | `1A8BFD00` | 229 / 230 |
| 509 | `1A90D6E0` | 102 / 113 |

All four best offsets point to writer `0x8211BD80` returning to
`0x824C710C` inside `0x824C6F80`. Repeated layouts can yield multiple
offsets with nearly equal scores. The next coverage boundary is the
producer-to-consumer buffer handoff with allocation identity, when each
indirect buffer is assembled and submitted.

To reproduce the comparison, enable guest-side logging with
`debug.hleig.hwc_pm4=1` on the active board and arm the two-frame GPU
capture using `debug.hleig.draw_identity=4` after a few seconds. Stream
both `HLEIG-HWC-PM4` and `HLEIG-DRAWID` with microsecond timestamps.
Run `tools/summarize_android_draw_identity.py board-frames.logcat.txt
pm4-provenance.json --packet-sources route.logcat.txt`. The SDK patch
`patches/rexglue-android-draw-packet-origin.patch` applies after the
board dependency probe.

Evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-24-pm4-provenance`.
The capture SHA-256 is
`FBF2C836FCFFFB26BF25A595671E895C5464FA3E68C39D483BE64BC9D51A11B4`.
The diagnostic APK passed Android unit tests. The run ended at 100%
battery and 26.0°C. The observer verified no resident game process,
screen off, and both save hashes equal to the prior runs.

## Act 13 indirect buffer boundaries

Run 25 captured the primary packet, root indirect buffer and leaf buffer
for each raster command. Frame 499 is complete and has 343 matched
upper/lower pairs in the 2x-MSAA color pass. Each of those replay buffers
is called directly by the primary ring. The two dominant buffers account
for 678 of the 686 candidate draws in that frame.

| Frame 499 root buffer | Board color draws | Other raster draws |
| --- | ---: | ---: |
| `1A406820` | 462 | 2 in pass `0x8E` |
| `1A4546E0` | 216 | 0 |
| `1A3A5980` | 6 | 2 in `0x8E`, 2 in `0x06` |
| `1A3A9E80` | 2 | 2 in `0x8E` |

A buffer address can carry draws for multiple passes. An authorized
replacement must match the individual draw and preserve copy, resolve
and transfer semantics.

The guest queue candidate at `0x8211361C` emitted zero records during
the board window. The probe around `0x82126180` recorded 396 indirect
packets. None matched the primary packet and target tuple of the board
draws. This led to observation at the actual hardware write-pointer
publication. The GPU-side hierarchy is implemented by
`patches/rexglue-android-draw-packet-handoff.patch`, applied after the
packet origin probe.

### Primary ring publication

Run 26 recorded 1,024 publications and 1,024 indirect dispatch packets
from the primary ring before the worker was notified. A dispatch
record includes its physical packet address, indirect target and
word count. The analyzer joins it to a later draw only if its leaf is
the recorded root and all three values match.

| Complete frame | All raster draws | Board color draws | Board draws matched to an earlier publication |
| --- | ---: | ---: | ---: |
| 497 | 1,277 | 694 | 694 |
| 498 | 1,238 | 676 | 676 |

Each frame used two primary packets for each of its four board color
buffers. The packet addresses differ by strip while the paired
indirect target and word count agree. The eight sampled write-pointer
stacks all reached `0x82113438` through `0x8215E9B8`,
`0x8215ED00`, and `0x8215EFC0` on the deferred render worker.
The earlier guest-side probe read a local through the temporary stack
pointer set by the hook trampoline. The corrected hook takes the
decoded length from `r10` after the guest load.

The SDK patch is `patches/rexglue-android-primary-ring-publication.patch`,
applied after the handoff patch. It records the bounded window only
with `debug.hleig.hwc_pm4=1`. Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-26-pm4-publish`.
The draw capture SHA-256 is
`1445D1F3F7C4BAEEB912060D1A98430BA8C55380ECAAB09CF501594C131ACADD`.

### Submission descriptors

With the corrected hook, run 27 collected 1,192 descriptors. All 1,192
retained their target address and word count through submission. Complete
frame 505 had 1,391 raster draws and 724 board color draws. All 724
matched both a preceding descriptor and a preceding primary publication.
Frame 506 had a partial raster capture and was excluded from the
whole-frame comparison.

The observed descriptor boundary preserves the already-assembled
indirect buffer.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-27-pm4-descriptor-register`.
The capture SHA-256 is
`66647B6373FFDB4740D8ECCA1F3C79B59EB29ED473E37085CA4EE00E20C5147F`.
The APK passed 61 Android unit tests. Both Windows translation units that
define and call the mid-instruction hook compiled. The installed Windows
SDK package was missing the CMake support files for a fresh full build.
The Android run ended at 100% battery and 26.1°C with the game stopped,
the display off, and verified save hashes.

### Board owner and deferred queue recording

Run 30 found 34 scopes that entered the live board owner callback
`0x82480E38`. Its initial probe required the descriptor-copy mode inside
`0x8215C818` and recorded no buffers. Both complete frames matched all
692 and 674 board color draws to the primary ring.

Run 31 widened the recording probe and confirmed 35 live owner callbacks
inside `0x824A7F08` for lease generation 3, scene epoch 1, and owner
`0xBB74A1A0`. `0x8215C818` logged 836 buffers with a live ticket,
including 766 after the owner callback on the same producer thread.
One descriptor reached the render worker and primary ring with the identical
`0x1A622A20` address and 15,669 dwords. The alternate callee
`0x8215F158` logged zero buffers.

Complete frame 508 matched all 716 board color draws to primary ring
publications. The recorder hooks did not observe the four root
descriptors supplying those draws. The two dominant roots supplied 708
of the 716. The larger root also contained two raster draws from
pass `0x8E`. The recorder matched 522 other direct raster draws in the
same frame to a scope that had entered the owner callback. Drawing
within that scope alone is insufficient evidence for replacement.

Two branches of `0x82113B80` construct the address/count pair and advance
the queue cursor inline, bypassing its call to `0x8215C818`. The
follow-up adds read-only probes after the two cursor writes
(`0x82113C14` and `0x82113C78`). Matching requires the same recorded
physical address and dword count at submission and the exact primary
packet address at consumption.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-30-board-recorder`
and `device-cold-run-31-board-record-queue`. The second draw capture
SHA-256 is
`7C7808973E3B4BCBF36B2249C242273BB072359E1191B65263DEB8BAABBF082E`.
The run ended at 100% battery and 26.4°C with the game stopped and display
off. The canonical save and header hashes matched.

Run 32 linked two complete frames back to the inline command-list writer
`0x82113C78`. All 1,402 observed board color draws matched a prior
descriptor from the live board owner scope, the deferred submission and
the exact primary-ring packet that the GPU consumed. All 166 inline
descriptors came from this branch. The worker-list branch at
`0x82113C14` logged zero.

| Frame | Raster draws | Board color draws | Board draws linked to owner | Other direct raster draws linked to owner |
| --- | ---: | ---: | ---: | ---: |
| 503 | 1,346 | 710 | 710 | 521 |
| 504 | 1,307 | 692 | 692 | 500 |

Frame 503 used owner scope 12 and ticket 329. Frame 504 used scope 13 and
ticket 333. Both had scene epoch 1, lease generation 3, and owner
`0xBB74A1A0`. The larger root again included two other raster draws
from pass `0x8E`. The smaller support roots also had mixed coverage.
These captures establish recording origin for the two frames; the scopes
also contain other work and the physical addresses move each frame.

The full shader/primitive/count/color/depth/pass/attachment key had 81 and
78 distinct board signatures. The 16 most frequent keys covered 430 of
710 and 426 of 692 draws, respectively. No other recorded raster draw
in those two frames shared a board key. The 83 exact keys collected in
runs 26, 27 and 31 found 708/710 and 690/692 board draws on this held-out
run with zero other draws matched. All four misses used the same shader
pair and a new index count of 116. A GPU-side SHADOW classifier should
continue to record the full state and account for dynamic counts.
Transfer and resolve dependencies remain part of the visual comparison.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-32-board-inline-record`.
Draw capture SHA-256
`39D1858C9D107C71D68A2402874341C2F8553F60EB99C23DA08EF431BA00A40D`.
APK SHA-256
`93525888D0755C8DD531B30ECE8D51FE3CED098BF17235C79781169D322ABC86`.
The observer stopped the process and turned off the display. The post-run
ADB check reported 100% battery, 26.3°C, and matching save hashes.

### Vulkan per-draw SHADOW

The Android app registers a read-only Vulkan observer when the Act 13
recording diagnostics enter the verified board owner. The app tracks
`0x82113C78` descriptors by physical address, word count and a write
sequence. The Vulkan primary-ring writer binds the submitted descriptor
to the actual primary packet address before waking the GPU command thread.
The observer checks that the GPU is reading the same root and direct
buffer, that the write sequence is current and that the live ticket still
has the recorded scene, owner and completion epoch. Revocation clears the
recorded, submitted and published descriptor tables.

The Act 13 classifier requires the measured color/depth attachments,
pitch, two scissor windows, stencil state and one of the 37 observed
shader/primitive/color/depth families. It records a candidate bit. All
raster draws, transfers, resolves and presents execute through the
original Vulkan path. The current SDK delta is
[`rexglue-android-hwc-draw-shadow.patch`](../patches/rexglue-android-hwc-draw-shadow.patch),
applied after the primary-ring publication patch.

Run 33 confirmed observer registration and evaluated all 2,665 raster
draws in frames 498 and 499. Requiring the still-live publication to have
the same ticket instance rejected every draw. The guest producer renews
the ticket while previous GPU work is queued. Frame 499 had all 702 board
draws attributed by the offline recorder proof. The corrected observer
accepts a fresh receipt at or after the recorded ticket instance, with
the recorded generation, scene epoch and completion epoch.

Run 33 evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-33-board-draw-shadow`.
Draw capture SHA-256
`5D98D0268BA978CD1E1AD0ADB9339895402F5290A5807BC045C08D05BBB0E4CC`.

Run 34 verified the corrected observer with the same cold Continue route.
The raw draw count matched the renderer's independent frame counters for
both frames.

| Frame | Raster draws | Board draws | Online SHADOW board candidates | Other draws attributed to the same recorder | Other SHADOW candidates |
| --- | ---: | ---: | ---: | ---: | ---: |
| 496 | 1,446 | 728 | 728 | 10 | 0 |
| 497 | 1,427 | 718 | 718 | 10 | 0 |

All 1,446 board candidates matched the offline recording-owner proof.
Each of the 20 other draws from the same inline recorder had a valid
origin bit and no candidate bit. The verifier observed zero candidates
without a live attributed origin. This checks classification of the
two measured frames. A visible host output comparison, sustained
gameplay coverage and revocation at a real board completion are separate
remaining checks. SHADOW did not skip any guest rendering.

Evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-34-board-draw-shadow-renewal`.
Draw capture SHA-256
`F9E83A0EBB2980A770D8FAEF632F86476D804532698E0458745EB659612587D5`.
APK SHA-256
`243B56F87BFF8C834DCCF1DCD75B4C866012598D23468CFB1365354DD31F8D56`.
The 61 Android unit tests and the portable Hardware Crack tests passed.
The run finished with the game stopped and the screen off, at 100% battery
and 26.2°C. The canonical save and header hashes matched.

## Act 13 texture sampling A/B

Run 28 measured the same board in one Android process with three
SurfaceFlinger windows. The experimental property selected point min,
mag and mip sampling for pixel shader bindings in the measured two
2x-MSAA color strips. Texture formats, mip limits, render targets,
and guest logic were preserved.

| Window | Frame intervals | FPS | p50 | p95 | p99 | 1% low |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Normal before | 41 | 1.190 | 857.6 ms | 1124.9 ms | 1147.1 ms | 0.872 FPS |
| Point sampling | 37 | 1.135 | 868.8 ms | 1158.3 ms | 1180.6 ms | 0.847 FPS |
| Normal after | 36 | 1.163 | 857.6 ms | 1102.7 ms | 1737.5 ms | 0.576 FPS |

The 1% low uses one interval in each short window. The experiment
changed a median of 604 draws and 1,258 sampler bindings per frame.
In the contiguous complete GPU frames around the comparison, median
board color time was 389.4 ms before, 397.3 ms during point sampling
and 384.6 ms after. Captured images showed the board pieces, grid and
active traces. With the variant re-enabled after the timed windows,
60 ms D-pad left and up each advanced the guest cursor one cell.

The normal sampler source was restored byte-for-byte after the A/B.
The experimental patch, sample screenshots and metrics are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-28-board-point-filter`.
The route capture SHA-256 is
`2C3CF65D683A91881C3271AD115450E1DC599978777C70E4317F836DC9584820`.

## Act 13 direct RGBA8 resolve A/B

Run 35 tested a fused Vulkan compute resolve on the same cold Continue
route and in the same PID for all three windows. The experiment read a
single-sample RGBA8 host attachment and wrote the packed pixels directly
to the existing guest tiled destination. It required the entire source
rectangle to be owned by one format- and pitch-matched attachment. The
fallback handled every other resolve, including the two-sample board color
resolves. Both paths used the normal destination tracking and clear order.

The direct path processed five copies per board frame, including two
1280×720 copies and the 640×360, 320×184 and 160×96 copies. SPIR-V
validation passed. A CPU cross-check matched 942,080 tiled offsets against
the existing untile implementation and checked all 256 channel values
and all eight enabled swizzle/endian combinations.

| Window | SurfaceFlinger intervals | FPS | p50 | p95 | p99 | 1% low |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Off first | 37 | 1.146 | 891.0 ms | 1603.8 ms | 1648.4 ms | 0.607 FPS |
| On | 37 | 1.104 | 913.3 ms | 1124.9 ms | 1169.5 ms | 0.855 FPS |
| Off again | 36 | 1.104 | 902.2 ms | 969.0 ms | 1013.6 ms | 0.987 FPS |

Each 1% low uses a single interval. The GPU resolve median fell from
84.7 ms to 79.8 ms and returned to 84.7 ms. The main board color pass
was 435.4, 439.9 and 438.5 ms. Draw-path ownership was 250.0, 250.3
and 250.8 ms. The matching GPU time windows included 32, 33 and 32
complete frames with two seconds trimmed at each window boundary.

The board, panels and lasers were visible with the path enabled. After
the measurement, it was re-enabled and 60 ms touch D-pad left and up
moved the guest cursor from (5,4) through (4,4) to (4,3). Screenshots
and input checks do not establish bitwise equality of the resolved buffers.

The narrower resolve stage improved by about 5 ms. It did not improve
end-to-end throughput in this comparison. The experimental SDK source
was restored to its pre-test hashes and the baseline APK was rebuilt and
reinstalled with the display off. The rebuilt package retained Vulkan
SHADOW and excluded the direct-resolve probe. Its APK SHA-256 is
`FBEEC432D487AA14EC49D33299882CDEC854535EE47975D68AB70FA965E7926A`.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-35-board-direct-resolve`.
The recorded experiment is `rexglue-vulkan-direct-rgba8-resolve-experiment.patch`
in the parent evidence directory, applied after the Vulkan SHADOW patch.
The route log SHA-256 is
`33AB9FB0F6F67C6D0332DB3AF7E9F459E62FAF2D6E831B092E2FB211B1BB2AB4`.
The game was stopped with the display off at 100% battery and 25.8°C.
The canonical save and header hashes matched.

## Act 13 board scissor coverage

Run 36 interpreted the indexed-triangle vertex programs for attributed
board color draws and projected Y through the same Vulkan viewport and
scissor used by the guest draw. The probe required finite positions and
positive bounded W and left a two-pixel margin. It emitted one observation
per primary packet and draw address, while all Vulkan draws executed.

Complete frame 496 contained 1,321 raster draws, including 704 board
color draws with SHADOW attribution. The bounds probe estimated 672
draws. It classified 84 upper-strip draws below the scissor and 197
lower-strip draws above it. The 281 outside draws accounted for
519,549 of the 1,226,862 submitted indices in estimated draws. The
interpreter processed 391,642 vertices and took 809.0 ms in aggregate.
Frame 495 was also raster-complete, but SHADOW covered only 347 of its
686 board draws, so it is excluded from the full-frame coverage result.

The five vertex programs contributing most outside draws accounted for
238 of the 281. Disassembly from the device's per-title shader cache
found the same homogeneous position transform in those five programs.
They fetch three float32 position components from one binding with
strides of 5, 6 or 7 dwords, and write position as
`x*c0 + (y*c1 + (z*c2 + c3))`. A CPU cross-check matched 10,000
packed float32 results from the observed swizzle and multiply-add order.
The diagnostic now has a specialized native evaluator for these five
position programs and records its agreement and timing separately from
the interpreter.

Two follow-up cold routes reproduced the fraction of out-of-strip draws.
The full board frames had 279/696 and 274/684 outside draws. In run 38
all 572 draws using the five audited programs declined the native
evaluator at its vertex type check. The disassembler prints
`95 - storage_index`, so the displayed `vf0` refers to hardware slot 95.
The native evaluator now uses the binding index decoded by the shader
translator and checks its stride before reading it.

Run 39 verified the corrected binding in complete frame 504. All 694
board color draws had SHADOW attribution. The native path handled 586
draws, agreed with the reference classification on all 586, and showed
zero difference in the screen Y extrema at six decimal places.
It marked 247 draws outside their active scissor, including 72 upper
and 175 lower. Those draws accounted for 400,263 submitted indices.

| Same 586 draws | CPU time |
| --- | ---: |
| Vertex interpreter | 707.6 ms |
| Native position evaluator | 18.6 ms |

The integrated variant is an opt-in diagnostic. To reproduce it, apply
[`rexglue-android-hwc-board-scissor.patch`](../patches/rexglue-android-hwc-board-scissor.patch)
after the Vulkan per-draw SHADOW patch. With PM4 capture armed, use
`debug.hleig.hwc_clip_probe=1` for the interpreter or `2` to compare
both implementations. This run recorded the `above` and `below`
classifications while executing every draw. A controlled GPU A/B must
measure the end-to-end effect of omitting those draws and compare the
resulting board output.

Run 36 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-36-board-clip-estimate`.
Draw capture SHA-256
`F904AC93A68DA37821BF4B39225E49756503512F2EE79E33ECE612108CF15902`.

Run 39 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-39-board-affine-buffer-slot`.
Draw capture SHA-256
`C4692E376579CEBB0403C74C5B152AD7F4A80830A11655B01F031AEAA96EFBD7`.
APK SHA-256
`0657D0C43BA0A859AA889D11B6C3B68B54F7B6EDBFFC2468DD0C8B62144B220D`.
The 61 Android unit tests and the portable Hardware Crack tests passed.
The game stopped with the display off. Post-run ADB showed 100% battery,
25.9°C and matching save hashes.

## Act 13 live board scissor trial

Run 40 used the same cold game process (PID 24166) for three timed windows
on the real Continue route to the Act 13 Hardware Crack board. The host
overlay was hidden. GPU timestamp mode 4 and board packet attribution
stayed enabled across all three windows.

| Setting | Presented frame intervals | FPS | p50 ms | p95 ms | p99 ms | 1% low FPS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Off, first | 42 | 1.200 | 846.477 | 1124.922 | 1147.212 | 0.872 |
| On | 40 | 1.289 | 835.341 | 868.786 | 1102.659 | 0.907 |
| Off, repeat | 37 | 1.165 | 846.469 | 1124.946 | 1681.837 | 0.595 |

The SurfaceFlinger 1% low and p99 each represent one interval per
window. The off samples agreed at p50 and p95.

| Setting | Complete GPU frames | GPU interval union p50 ms | Board color p50 ms | Ownership p50 ms | Resolve p50 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| Off, first | 35 | 844.188 | 378.049 | 253.693 | 84.687 |
| On | 33 | 828.218 | 363.990 | 251.812 | 84.644 |
| Off, repeat | 33 | 839.920 | 377.544 | 252.092 | 84.655 |

With culling on, the median frame had 708 candidates, of which 32 declined
the primitive and pipeline state checks. There were zero shared-memory
fallbacks at the median, 676 native evaluator calls and 248 draws skipped.
The evaluator and CPU-data checks cost 23.226 ms per frame at the median.
The repeat off sample had zero skips. Across the two off windows,
subtracting the measured board color interval from each frame leaves
464.2–464.8 ms at the median. Subtracting the measured ownership interval
as well leaves 211.6–212.4 ms. These are attributions from the same
samples. Any replacement requires a new end-to-end measurement.

The complete ordered frame 504 from run 39 also identifies work outside
the board color attachment pair. Only 44 of 132 ownership transfer groups
named either board attachment as a source, destination or host depth
source. Among the 646 draws outside the SHADOW candidate, the single-sample
depth pass accounted for 291 and the single-sample color composite for 222.
Run 40 measured about 2 ms and 19 ms per frame in those two phases.
The remaining guest draw interval was about 102 ms per frame, and the
resolve interval was about 85 ms. This narrows the next attribution to
the other draw families and their resolve and ownership dependencies.

Apply [`rexglue-android-hwc-scissor-cull.patch`](../patches/rexglue-android-hwc-scissor-cull.patch)
after the native scissor probe. The default-off trial requires board
packet attribution (`debug.hleig.hwc_pm4=1`) and
`debug.hleig.hwc_scissor_cull=1`. The draw must match the live Act 13
SHADOW board classification. Memory-export shaders, active guest
occlusion queries, unsupported draw or shader state, and invalid or
GPU-written index and vertex pages fall back to the Vulkan draw.
The skip occurs after render-target ownership, texture setup and
barriers, with the transfers, resolves and final present preserved.

The enabled capture showed the board, pieces, cursor and cabinet. The
lower cabinet crop matched pixel for pixel in all three captures. The
playfield crop differed by 1.3–1.7% of pixels at a maximum channel delta
above 16 across the three pairs, including 1.3% between the two off
captures. The JPGs come from different animation times. With culling
enabled, 60 ms touches on the actual guest XInput D-pad produced
`(5,4) → (4,4) → (4,3)`, with analog axes neutral.

The Android build and its 61 unit tests passed, along with the portable
Hardware Crack tests. The game stopped and the display was confirmed
off. Post-run ADB showed 100% battery, 25.9°C, the culling property
restored and both save hashes matching.

Run 40 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-40-board-scissor-cull`.
The filtered timing log SHA-256 is
`0B1B6A5B9C2B5C93BF25FF4D8D66F86AAF9123F1F03C65A6CC5563D637829962`.
APK SHA-256
`E9710FB830829E194FB2AF2E61DAC28504D6B59222F2EDB09BC7DB6314D4146E`.

## Act 13 dependency timings and stencil candidates

Run 41 sampled the visible Act 13 board after a cold Continue from the
canonical save. The guest renderer ran throughout with the host overlay
hidden. The same PID 25555 recorded three 30-second windows, mode 4,
mode 5 and mode 4 again.

| Timing mode | Presented intervals | FPS | Frame p50 ms | p95 ms | p99 ms | 1% low FPS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 4, first | 38 | 1.192 | 846.486 | 1158.365 | 1202.896 | 0.831 |
| 5 | 38 | 1.164 | 879.863 | 1147.189 | 1392.212 | 0.718 |
| 4, repeat | 37 | 1.135 | 879.877 | 1169.461 | 1180.600 | 0.847 |

The 1% low and p99 each represent one interval per window. Each GPU
sample includes 31 complete frames with valid timestamp boundaries.

| Per-frame GPU p50 | Mode 4, first | Mode 5 | Mode 4, repeat |
| --- | ---: | ---: | ---: |
| Command-buffer interval union | 850.0 ms | 872.7 ms | 874.2 ms |
| Board color draws | 383.3 ms | 406.1 ms | 408.5 ms |
| Draw-path ownership, all batches | 249.1 ms | 250.1 ms | 248.3 ms |
| Ownership batches touching the board color/depth pair | — | 112.3 ms | — |
| Other draw-path ownership batches | — | 137.6 ms | — |
| Resolves, all types | 84.6 ms | 85.0 ms | 84.9 ms |
| Split 2x color resolves | — | 53.7 ms | — |
| Depth-atlas resolves | — | 12.5 ms | — |
| Other resolves | — | 18.7 ms | — |
| Auxiliary 4x draw pass | — | 6.3 ms | — |

Mode 5 classifies an ownership batch by any exact match of the board
attachment pair among its destinations, sources and host-depth sources.
A matching batch can also include work for other attachments. The resolve
buckets match the recorded EDRAM span and copy type. They include the
dump, copy and clear work inside that resolve. The board color phase,
matching ownership batches and split color resolves sum to 570.1 ms p50
per frame. Subtracting all three from the same frames leaves 295.7 ms p50.
This arithmetic measures attribution under the original renderer.

The Adreno stencil transfer path clears the destination and uses eight
bit draws for a depth-to-stencil transfer group. Ordered frames 496 and
497 from run 34 and frame 504 from run 39 each contain 36 such groups
before production skips. An offline per-tile replay starting from
unknown contents found four groups per frame from `00688300` to
`00708300` whose entire source span was still zero after an explicit
clear. It invalidated destination tile knowledge on transfers and treated
draws that could set a nonzero bit as invalidating the affected proof.
A second model propagated zero information through stencil copies and
found 14 groups per frame. The four direct-clear groups are the narrower
runtime validation target. Retain the destination stencil clear and
compare output and frame times before allowing an enabled path. Static
replay counts represent candidates ahead of the existing skip and
sample-rate logic. The live GPU probe skips zero draws.

Apply [`rexglue-android-hwc-dependency-timing.patch`](../patches/rexglue-android-hwc-dependency-timing.patch)
after the board scissor-cull patch. Set `debug.hleig.gpu_timestamps=5`
for split dependency timing. The earlier modes still support aggregate
attribution. The evidence includes the window analyzer and the offline
stencil analysis.

Run 41 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-41-gpu-dependency-timing`.
The filtered timing log SHA-256 is
`656751B879B6E9B5F36DB755DFD3E5FB6280E581ADA4091CAB1E31B7B00E9FDA`.
APK SHA-256
`42403EDCFBA841ED80F58BCCB8129A1CC6DEC7399CFF45B67EC5C5B1820C0ED0`.
The Android build, cached Android tests and portable Hardware Crack
tests passed. The game stopped with the screen off, at 100% battery
and 25.8°C. Post-run save payload and header hashes matched.

## Act 13 zero-stencil transfer trial

Run 42 compared observation, skipping and observation in the same Android
process (PID 26855) on the 10x8 Act 13 board reached from the canonical
Continue checkpoint. Each window used timing mode 5 and hid the host
overlay. The baseline windows ran the same stencil tracking as the skip
window.

| Trial setting | Presented intervals | FPS | Frame p50 ms | p95 ms | p99 ms | 1% low FPS | Guest updates/s |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Observe, first | 38 | 1.169 | 879.900 | 1258.576 | 1904.588 | 0.525 | 4.407 |
| Skip | 36 | 1.076 | 924.490 | 1214.030 | 1225.048 | 0.816 | 4.344 |
| Observe, repeat | 36 | 1.096 | 913.303 | 1202.853 | 1202.887 | 0.831 | 4.387 |

The SurfaceFlinger p99 and 1% low each represent a single interval.
Guest updates/s uses the first and last sampled guest epoch within the
same board generation inside each window.

| Per-frame GPU p50 | Observe, first | Skip | Observe, repeat |
| --- | ---: | ---: | ---: |
| Complete GPU frames | 31 | 30 | 31 |
| Command-buffer interval union | 902.025 ms | 912.329 ms | 906.764 ms |
| Ownership batches touching the board pair | 113.018 ms | 109.366 ms | 110.556 ms |
| All draw-path ownership batches | 252.360 ms | 248.519 ms | 248.734 ms |
| All resolves | 85.074 ms | 85.285 ms | 85.236 ms |

The runtime found a median of four provably zero source spans among
six matching depth-to-stencil groups per frame. The mode-2 window
omitted 32 Vulkan draw commands per median frame and kept the existing
destination stencil clear. Mode 1 submitted all of them. The proof
used full tiles from an explicit zero resolve clear, starting from
unknown contents each frame. Incoming transfers invalidated affected
tiles, and a guest stencil operation that could write a nonzero bit
invalidated the source proof. Every source tile in every merged span
had to be known zero. The skip operated only on
`00688300` to `00708300` with the bit-draw fallback active.

The visible skip capture showed the cabinet, board, pieces, cursor and
beam. In the playfield crop, 1.4–3.0% of pixels differed by more than 16
in any channel across the skip/baseline pairs. The two baseline captures
differed by 2.4% on the same measure. Animation times differed. In the
skip mode, 60 ms D-pad left and up touches moved the guest cursor from
`(5,4)` through `(4,4)` to `(4,3)`, with analog axes neutral.

The ownership phase improved by 1.2–3.7 ms versus the two observation
windows. Presented frame time and guest update throughput showed no
gain. The two modified SDK files were restored byte for byte, and the
rebuilt, reinstalled baseline APK has the same SHA-256 as run 41.
A host-rendered 30 Hz view also needs attention to the guest update
cadence. The measured board update counter advanced approximately
4.4 times per second during this trial.

Run 42 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-42-zero-stencil-transfer`.
The trial patch, timing analyzer and screen captures are preserved there.
The filtered timing log SHA-256 is
`8CAC0D96A042652C82BEDDD494C0D9A2CCF09313C1E26F0F849CE2FD0CD62EF2`.
Trial APK SHA-256
`18E41E8BCBD00697CCE23889F7629D1D15192CE69CBEC8478A837F767BF1BAE1`.
The Android build, cached Android tests and portable Hardware Crack
tests passed. Cleanup stopped the game with the display off, and ADB
reported 100% battery and 25.9°C. The save payload and header hashes
matched after the trial.

## Act 13 resolve writes and texture readers

Run 48 captured two complete ordered Vulkan frames with the SHADOW
observer and draw identity mode 5. Independent renderer counters agreed
with all 1,333 and 1,314 recorded raster draws in frames 500 and 501.
Both frames had zero draw failures and 20 completed resolve writes.

Eight writes per frame matched the Act 13 split 2x color resolve shape.
Four SHADOW board draws per frame had texture bindings overlapping the
first strip pair at `08713000` and `088CB000`. One additional draw
per frame had slot 0 bound across the last writes to `07913000` and
`07ACB000`. This draw used vertex shader `B4ED697CB92C1759` and
pixel shader `06AB763AD54C9970`, with a three-index rectangle in
render pass `0x08` and the full `1280×720` window scissor. It wrote
color target `00008000`, bound four additional texture slots and
had no SHADOW ownership. This puts a full-window composition draw
downstream of the narrow board lease. Vulkan binding overlap establishes
possible consumption and leaves the shader's per-pixel sampling unverified.

Replaying the earlier frame 504 geometry records yielded 245 strict
Y intersections under local scissor `[0,368)`, with a union covering
the full 368 rows. The second scissor `[16,368)` had 141 intersections
and a union ending at 307.167. Another 32 board draws had unsupported
geometry mode in that estimator. These are render-target coordinates.
The display composition and resolve mapping determine the visible area.

Apply [`rexglue-android-hwc-resolve-coverage.patch`](../patches/rexglue-android-hwc-resolve-coverage.patch)
after the dependency timing and board cull work. Draw identity mode 5
adds current texture base and mip ranges plus successful resolve-write
records. The [coverage analyzer](../tools/summarize_android_resolve_coverage.py)
tracks preceding resolve writers and partially overwritten ranges.
The overlap report covers recorded resolve writes and shader bindings.

Run 48 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-48-board-resolve-coverage`.
The draw trace SHA-256 is
`E3A79A7CD5E78652D1B784C3C7145CEF96AA53B6278221ABE87DB5DAB2C53D06`.
The APK SHA-256 is
`A23A9741B8D6CBF1EEEA7390446BA800326DF9A0BFDB0EEDC0E22D8B1322A523`.
The test ended with the display off and the game stopped.

## Act 13 final composition

The run 36 shader cache contains the two programs used by the full-window
draw in run 48. ReXGlue's Xenos disassembler identified the following
inputs to pixel shader `06AB763AD54C9970`.

- Slot 0 provides the board color and alpha at the incoming UV and at a
  second UV displaced by the RGB result of the first slot 1 lookup.
- Slot 1 alpha at the displaced UV is squared and used to interpolate
  between the two slot 0 samples.
- Slots 2, 3 and 4 are sampled at the original UV with a half-texel fetch
  offset. The shader combines their RGB channels with constants and the
  interpolated board color.

The vertex shader passes through the rectangle's positions and UVs. A
producer that replaces the board texture must cover both slot 0 sampling
positions wherever the composer uses them. The geometry bounds from the
board draw classifier alone cannot establish that texture footprint.
The other compositor inputs remain required. The disassembly is in
`board-final-composition/composite-shaders.txt` under the evidence root.

## Act 13 resolve recipe and board texture footprint

Run 50 returned to the same board from the canonical Continue save. The
capture recorded all 1,243 and 1,286 Vulkan raster draws in frames 500
and 501, matching the separate phase counters. Each frame had zero draw
failures and 20 successful resolve writes.

The final slot 0 writers in each frame average guest samples 0 and 1
from a native 2x RGBA8 attachment at EDRAM tile 0. The 32-bit tiled
destination uses pitch 1280 and has `RB_COPY_DEST_INFO=01000302`.
The destination includes channel swap and endian mode 2. The upper
copy includes color and depth clears, while the lower copy issues
neither clear.

| Copy | Source rows in attachment | Destination rows in slot 0 | Adjusted base | Local destination Y |
| --- | --- | --- | --- | ---: |
| Upper | `[0,368)` | `[0,368)` | `07913000` | 0 |
| Lower | `[16,368)` | `[368,720)` | `07ACB000` | 16 |

Enumerating the actual tiled stores for writes 12/14 and 32/34
found exactly one write to each of the 921,600 texels in the
`1280×720` slot 0 extent, with zero holes or repeated texels. The
conservative byte extents overlap and the allocation has padded rows.
The two copy rectangles map to disjoint texels across the full image.

Each frame contained eight copies with this split 2x guest recipe.
Six had one native 2x owner across the full source rectangle. Two had
one 4x owner despite the same guest copy layout. The trace found no
recorded texture binding overlapping the two 4x writes before the
affected ranges were overwritten. That observation covers only the
logged texture readers. A fused path needs to verify the actual
attachment sample count and span before bypassing the dump.

`board-final-composition/resolve_board_native_2x.comp` is a Vulkan
compute prototype for the six native 2x copies. It fetches both
samples and writes the existing tiled destination layout. Its SPIR-V
validated for Vulkan 1.1. A scalar cross-check matched the reference
RGBA8 conversion and rounding for all 65,536 channel-value pairs with
separate and contracted multiply-add operations. The prototype is
outside the APK. Device byte parity and timing remain open.

Apply [the resolve recipe patch](../patches/rexglue-android-hwc-resolve-recipe.patch)
after the resolve coverage patch. It adds decoded copy geometry, raw
control words and source ownership to draw identity mode 5. The
existing coverage analyzer produces byte-identical reports for run 48
and adds the new fields for run 50. The landed patch forwards the
already sampled capture flag to the dump operation. Run 50 used an
equivalent probe that queried the capture mode again in that operation.
The landed revision passed an Android native build and all 64 Android
unit tests.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-50-board-resolve-recipe`.
`composition-footprint.jsonl` records the two footprint checks.
The draw trace SHA-256 is
`66F001BEB5D7FABA137F087C594F0EBA0BBB7E897ACA8255D01D16E646EC0A4C`.
The on-device trace APK SHA-256 is
`5C10D0A49395066D34DED494BB914CAB21356B34D5FDD9118325164DDF6EA527`.
The game exited with the display off at 100% battery and 26.1°C.
Both canonical save hashes match.

## Act 13 fused native 2x resolve

The Vulkan experiment replaces the EDRAM dump and copy dispatch with
a compute shader sampling the original native 2x RGBA8 attachment.
It retains the tiled destination, guest memory tracking and clear order.
The guard checks the resolve format, sample selection, source and
destination geometry, and the exact owning attachment. The two 4x
owners continue through the guest resolve path.

The GPU comparison runs after the original copy and before its clears.
It reads the same attachment with the fused kernel and compares every
result against the original tiled destination. Only the result counts
are read back. Mode 1 can select the fused path after all 12 mode 2
checks complete in the same process. Run 51b verified 5,529,600 texels
across all six eligible copies of each of frames 488 and 489, with
zero differing 32-bit words.

During setup, the Android shared-memory resolve usage identified compute
writes with a shader-read access mask. The comparison APK uses
`VK_ACCESS_SHADER_WRITE_BIT` for that usage in all three timing windows.
This makes the original storage writes visible to the verifier and
subsequent consumers through the existing usage barriers.
[Vulkan synchronization and access scopes](https://docs.vulkan.org/spec/latest/chapters/synchronization.html).

| Window | Present intervals | FPS | Frame p50 | Frame p95 | Frame p99 | 1% low | Split resolve GPU p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Off first | 42 | 1.188 | 846.5 ms | 1147.2 ms | 1525.9 ms | 0.655 FPS | 53.46 ms |
| On | 44 | 1.208 | 824.2 ms | 1091.5 ms | 1113.7 ms | 0.898 FPS | 20.22 ms |
| Off again | 45 | 1.160 | 857.6 ms | 1136.1 ms | 1158.3 ms | 0.863 FPS | 53.43 ms |

The three windows used one process and one board without cursor input
during measurement. Each 1% low uses one frame interval. The GPU phase
statistics cover 36, 39 and 40 complete frames after excluding two
seconds from each window boundary. The union of GPU submissions measured
853.2, 814.2 and 848.6 ms p50. In the enabled window, board color still
took 385.5 ms p50 and transfers touching the board pair took 110.7 ms.
The split resolve improvement reverted when switched off. With the
fast path enabled again, the board, panels and lasers were visible.
Two ADB D-pad holds moved the cursor from (5,4) through (4,4) to (4,3).

Apply [the native 2x experiment patch](../patches/rexglue-android-hwc-board-native-2x-resolve.patch)
after the resolve recipe patch. The Android path is opt-in through
`debug.hleig.hwc_resolve_direct`. Value 2 collects the comparison,
value 1 permits the fast path after that process passes the comparison,
and value 0 uses the original resolve. The Android barrier correction
also applies with value 0. Both SPIR-V variants, 64 Android unit tests
and the portable host scene test passed.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-51b-board-native-2x-fused`.
`comparison-summary.json` joins SurfaceFlinger intervals and complete
GPU phase records using Android monotonic timestamps.
The APK SHA-256 is
`5070F07E988BA3511A2B700F590C1919178C5A35990E8F083D87688596DEA007`.
The monotonic trace SHA-256 is
`52133587F703B73B8D56D6E935B6AD7FBF1A844D1E1AB868E13FC350D53AF99C`.
The game stopped with the screen off at 100% battery and 25.7°C.
Both canonical save hashes matched.

## Act 13 host compositor replay

Run 52c captured the five texture bases, live fetch constants, the
fullscreen rectangle's positions and UVs, and the referenced pixel
constants before the guest compositor drew. It captured the same
frame's color resolve to use as the reference image. Run 52b observed
the final resolve alternating between `07003000` and `0739B000`.
The capture accepts both output addresses with the observed extent
and format. Each capture contains 9,809,968 bytes of GPU data, and
the downloaded files matched the device hashes.

| Frame | Scene | Full host replay exact pixels | Four-sample replay exact pixels | Max channel delta |
| --- | --- | ---: | ---: | ---: |
| 492 | Opening cover, cursor (5,4) | 99.9809% | 99.9810% | 1 |
| 508 | Open board, cursor (4,3) | 99.9831% | 99.9832% | 1 |

Both replays use actual texture tiling, swizzles, vertex UVs and
shader constants. The distortion texture has zero alpha across both
captured images. With the observed color constants, the four-sample
shader reduces to a board lookup and the three half-texel-offset
glow lookups. The reduced evaluation differed from the full host
evaluation by one pixel in each frame. Both Vulkan SPIR-V variants
validated. The GPU capture path does not install either shader
into the live draw path.

The opening cover moved between captures as the left and up 60 ms
D-pad touches advanced the guest cursor. In the main color texture,
46.36% of texels changed by more than 16 in at least one channel, over
the half-open rectangle `[112,1096) × [0,662)`. The final output
showed the same bounds. The distortion texture matched exactly.
This pair establishes compositor coverage across the cover transition
and the open board. The narrower stable-gameplay footprint still
needs matched captures with the cover fully open in both frames.

Apply [the composition capture patch](../patches/rexglue-android-hwc-composition-capture.patch)
after the native 2x resolve patch. The Android property
`debug.hleig.hwc_composition_capture` arms capture 1 or 2, and an
unset value keeps capture off. [The replay tool](../tools/replay_android_hwc_composition.py)
produces the two images and a numerical comparison for each capture
with NumPy and Pillow.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-52c-composition-inputs`.
It includes `composition-replay-summary.json`, `reference-pair.jpg`
and both fragment shader variants. The APK SHA-256 is
`12627661D3A275AEEB1D712469104AC808341230E224F0DC80D814CD27A49856`.
The 64 Android unit tests and the portable host-scene test passed.
The game stopped with the display off at 100% battery and 25.8°C.
Both canonical save hashes matched.

## Act 13 live host compositor

The Android Vulkan path can draw the final compositor directly into
the original 1280×720 guest color attachment. It uses the five live
guest texture views and their actual Vulkan samplers, and passes
through the referenced guest constants. Its viewport covers the
same rectangle as the verified guest vertices. The guest continues
to run the simulation, produce the five inputs, resolve the output
and present it. The host path is gated on the recorded shaders,
attachment, raster state, vertex data, texture layouts and sampler
bindings. The same draw call resumes the guest path whenever a guard
fails or `debug.hleig.hwc_host_composition` is unset.

Run 53 used the real Act 13 Continue route in PID 18301. The guest
and host captures in frames 481 and 534 include the same-frame
inputs and resolved output. The independent CPU replay matched
99.9812% of the guest pixels and 99.9786% of the host pixels exactly.
Both GPU captures had a maximum per-channel error of one relative
to their own replay. The captured input images were at different
points in the opening animation and gameplay.

| Window | SurfaceFlinger intervals | FPS | Frame p50 | Frame p95 | Frame p99 | 1% low | Compositor GPU p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Guest first | 43 | 1.153 | 879.9 ms | 1158.3 ms | 1759.8 ms | 0.568 FPS | 56.82 ms |
| Host | 45 | 1.182 | 846.5 ms | 924.4 ms | 1069.2 ms | 0.935 FPS | 2.86 ms |
| Guest again | 42 | 1.118 | 879.9 ms | 1180.6 ms | 1180.6 ms | 0.847 FPS | 56.65 ms |

The GPU phase tracks the final 0x08 compositor command interval
and includes work between its boundaries. It is distinct from the
0x0C BoardComposite phase. Each 1% low uses one interval. The GPU
analysis covers 37, 40 and 37 complete frames after a two-second
trim at both ends. The GPU interval union p50 was 874.2, 833.3 and
896.4 ms. In the host window, the 2x board color pass still took
422.2 ms p50 and transfers touching its attachment pair took
113.6 ms p50.

The host first drew on frame 534. The trace recorded at least
48 host submissions and the guest switch on frame 591 in the same
PID. After the switch, the original board remained visible and
60 ms D-pad touches moved the guest cursor through
`(5,4) → (4,4) → (4,3)`.

The live path uses the full compositor. The ordered trace associates
distortion slot 1 with a clear and a draw using pixel shader
`A4A965C189287B99`. Disassembly shows that the pixel shader forwards
its interpolated RGBA and the vertex shader reads that RGBA from
vertex memory. The shader identities alone therefore cannot establish
the all-zero alpha required to take the four-sample path.

Apply [the live host compositor patch](../patches/rexglue-android-hwc-live-composition.patch)
after the composition capture patch. It is opt-in on Android. The ARM64
native build, both SPIR-V validators, 64 Android unit tests and the portable
host scene test passed. Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-53-live-composition`.
The APK SHA-256 is
`DFF10133514D149C4B83E78165E76B7E144B0E53223711E235762E1DF57A43A5`.
The device stopped with the display off at 100% battery and
25.5°C. Both canonical save hashes matched.

## Act 13 steady board pixel reuse and strip projection

Run 54 waited 30 seconds after observing the real Hardware Crack
board and captured four open-board states in one game process.
The 1280×720 host compositor was active in all four captures.
Frames 557 and 564 had the same cursor at (5,4) without input
between the captures. The following 60 ms D-pad touches moved
left and up, yielding the post-input captures on frames 575 and 586.

The [reuse analyzer](../tools/analyze_android_hwc_reuse.py) compares
the decoded source textures and propagates changes through the actual
geometry and sampler footprints. It expands the result to 16×16 tiles
and replays only those tiles over the preceding host image. Each update
matched a complete replay exactly. Its maximum per-channel difference
from the captured device output was one for each pair.

| Frames | Guest input between captures | Updated tiles out of 3,600 | Reused pixels | Output pixels changing over 16 |
| --- | --- | ---: | ---: | ---: |
| 557 to 564 | None | 720 | 80.000% | 2.1959% |
| 564 to 575 | Left | 2,282 | 36.611% | 13.5750% |
| 575 to 586 | Up | 2,278 | 36.722% | 16.9998% |

The substantial changes after the cursor updates extended across the
playfield and cabinet. An exact cache needs a source of damage beyond
the old and new cursor cells. The comparison derives its source masks
from completed guest textures. The main guest draw path still generates
those textures and its GPU cost is excluded from any reuse claim.

The ordered run 39 trace provides a second boundary for a wide board
target. Frame 504 logged 347 repeated PM4 packets with one projection
in each strip. Of those, 331 had valid interpreted Y bounds in both
strips. All 331 bounds matched after adding 352 to the lower projection,
which agrees with the lower resolve mapping from local Y 16 to output
Y 368. The intervals matched to within 0.002 pixel of the printed
trace values. They account for 169,811 repeated indices. In full-frame
coordinates, 190 of the checked bounds touched only the upper strip,
85 touched only the lower strip, and 56 touched both, using the existing
two-pixel margin. The remaining 16 packet pairs use geometries outside
the interpreter coverage. Full-strip fusion still needs the matching
X projection, depth, stencil and intermediate resolve dependencies.

The three most frequent pixel shaders in the two complete run 50
2x board color passes accounted for 780 of 1,330 draws. Their
disassembly contains two, four and one texture fetches respectively.
This count identifies candidate shader families and does not attribute
GPU time within the pass.

Apply [the steady capture patch](../patches/rexglue-android-hwc-steady-composition-capture.patch)
after the live host compositor patch to expose capture slots 1 through 4.
Run 54 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-54-steady-board-footprint`.
The reference images, device hashes and per-tile results are included.
The APK SHA-256 is
`B8D5D6ED7AA11FFB490ADD8A555E8D567ABCC9AF04930851C0BED89A7B3FADC1`.
Device cleanup verified the game exited, the display was off,
and both canonical save hashes matched.

## Early board scissor and strip dependencies

Run 55 cold-loaded the same Act 13 save on the Adreno 610 phone. In one
foreground game process it compared the existing late board scissor
against the early version in three 35-second windows. The early mode
keeps the original render-target ownership updates, then checks the
same conservative index and vertex bounds before pipeline, raster and
descriptor preparation. The existing late mode remains selectable.
The property is off by default.

| Scissor | Presented intervals | Surface p50/p95/p99, ms | 1% low | Complete GPU frames | GPU interval p50 | Board color p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Late | 54 | 824.2 / 1102.6 / 1147.2 | 0.872 FPS | 38 | 851.2 ms | 380.2 ms |
| Early | 49 | 857.6 / 1125.0 / 1459.1 | 0.685 FPS | 40 | 853.1 ms | 384.7 ms |
| Late repeat | 42 | 857.6 / 1125.0 / 1202.9 | 0.831 FPS | 36 | 854.8 ms | 380.0 ms |

The early path skipped a median of 256 draw preparations per frame.
The late path skipped 257 submissions per frame, and the early path
reported three CPU-residency fallbacks. The measured GPU interval
stayed within 3.6 ms of the two late windows. The test supplies no
reason to enable the early path by default. Each 1% low is based on
one interval. The native XInput trace confirmed two nominal 60 ms
touches at the on-screen D-pad. Left and up produced bits 0004 and
0001 with both analog axes at zero, and the cursor moved from
(5,4) to (4,4) to (4,3).

The initial strip trace captured 220 and 218 packet pairs with equal
logged CPU-visible inputs and X/Y/Z viewport projection after the
+352 Y compensation. Every observed pair crossed a board clear and
an ownership transfer. Android clipped 264 verbose draw lines, and
neither frame met the independent raster count. The subsequent
instrumentation puts the frame key first and limits the texture-range
payload. It records when the texture-range evidence exceeds the
diagnostic line budget.

Run 55 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-55-early-board-cull`.
The game exited, the display was off, battery was at 100% and 25.6 C,
and both canonical save hashes matched.
Run 56 repeated the strip capture with the bounded records. Frame
515 had 1,335 draw records, matching the independent raster count.
All 351 packet pairs matched the logged shader and render state,
CPU-visible inputs, and X/Y/Z projection after the +352 Y
compensation. Both endpoints had complete logged texture ranges. No
intervening resolve write overlapped those ranges. Frame 514 had an
incomplete raster count and was excluded from the complete-frame findings.

The main two groups contain 347 draws each. Between them the guest
resolves color and depth, clears the 1280x368 attachments, transfers
color, depth and stencil to 4x attachments, runs a three-index draw
on those attachments, and transfers ownership back to the 2x pair.
The intervening draw uses vertex shader 1E6883FCCDE1F688 and pixel
shader A4A965C189287B99. A shared render pass for the two strips has
to reproduce the attachment contents that this draw and the
resolve/clear sequence leave for the lower strip.

Run 56 evidence and the tested APK are under
HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-56-board-strip-dependencies.
The ARM64 build, 64 Android unit tests and portable host scene test
passed. The game exited, the display was off, and both canonical save
hashes matched. The APK SHA-256 is
8472379A6A6215BB2BC950E6C1341EC634E064CA593F3AE97FD25C26E388397B.
[Early scissor and strip audit patch](../patches/rexglue-android-hwc-early-scissor-and-strip-audit.patch).
[Strip dependency analyzer](../tools/summarize_android_hwc_strip_merge.py).

## System Override wall warning on the PJZ110

A foreground wireless diagnostic run reached the original first System
Override level through Ignition with a temporary user root. The title
logged SoftwareHack/Hack_1_1.hack. The test captured a retry, a normal
chase with occasional obstacle sparks, vertical steering and a wall
collision with visible warnings. The device was a OnePlus PJZ110,
SM8750 with Adreno 830, Android 15, and a 2376x1080 physical surface
in landscape.

| Observed window | Presented intervals | FPS | Surface p50/p95/p99, ms | 1% low | Sampled raster calls p50 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Normal chase | 132 | 30.23 | 33.21 / 33.22 / 49.82 | 20.07 FPS | 1,199 |
| Steering up | 158 | 28.40 | 33.21 / 49.82 / 49.82 | 17.20 FPS | 1,275 |
| Sparks and warnings | 119 | 23.57 | 49.81 / 49.82 / 66.42 | 15.06 FPS | 1,927 |
| Wall and warnings | 113 | 22.84 | 49.82 / 49.83 / 66.43 | 13.38 FPS | 2,593 |

The 69-second retry/chase sample had 1,991 presented intervals at
28.87 FPS. Its longest interval was 83.0 ms. The reported roughly
7 FPS event was not reproduced in these windows. Scene geometry and
warning activity both changed between the windows. The wall window
had sampled CPU draw entry p50 of 14.27 ms versus 7.35 ms in the
normal window, and render-target update p50 of 8.87 ms versus
4.17 ms. Sampled present API time stayed around 0.2 ms. The wireless
record lost many individual Vulkan submission lines. The wall window
had no complete GPU frame, so the expensive GPU stage is unverified.

The capture ended at 98% battery and 42.5 C. The original user root
was restored with all three files matching their original SHA-256
digests. The wireless transport disconnected with the screen state
left alone. Evidence is under
HLEIG/artifacts/hleig-xbox360-save-trace-20261119/pjz110-system-override-wall-perf.

A separate USB transport was detected for a Xiaomi M2012K11AC
(alioth). It reports SM8250, Adreno 650, Android 13 and a 1080x2400
physical display. The new device had 10% battery and was not used
for gameplay in this run.

## System Override USB burst timing and guest transition

Run 57 installed and verified the Android APK and all 333 title files
on the long-term alioth USB device. A debuggable-only launcher action
shares the normal resource and power checks with Start Game. The
app's existing debuggable virtual XInput receiver supplied menu input.
Android rejected system-wide input from the current shell.

GPU timestamp mode 6 records three consecutive frames out of each
sixteen. The first sampled frame supplies the preceding submission
boundary for the next two. All 966 recorded frame IDs were inside
the selected windows, and 643 had independently complete GPU
submission coverage under the normal consecutive-submission check.
The test reached SoftwareHack/Hack_1_1.hack selection. This host
cinematic attempt stayed on the background after Comic1_1 reported
normal completion, including after a later A press. Its timing
samples describe startup, menus and the transition.

The test stopped at 11% battery and 36.5 C. The app exited and the
alioth display stayed on as requested. The patch is
[rexglue-android-gpu-timing-burst.patch](../patches/rexglue-android-gpu-timing-burst.patch).
Run 57 evidence is under
HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-57-alioth-system-override.

Run 57b followed the same opening with guest cinematics. Two short
A presses skipped each video. The route reached a visible interactive
System Override field, a trace warning and collisions with orange
sparks. Start opened the pause menu and A resumed the field. Autosave
was disabled for this fresh test profile.

| Window | Presents | FPS | Frame p50/p95/p99, ms | 1% low FPS | Complete GPU frames | GPU p50, ms |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Trace warning | 61 | 8.645 | 115.670 / 115.716 / 115.874 | 8.630 | 8 | 113.963 |
| Obstacle collision | 46 | 7.668 | 132.206 / 148.741 / 148.780 | 6.721 | 6 | 129.745 |
| Later pursuit | 39 | 7.515 | 132.212 / 148.728 / 148.740 | 6.723 | 4 | 130.121 |
| Full captured pursuit | 831 | 7.949 | 132.168 / 148.752 / 148.808 | 6.637 | 102 | 127.188 |

The complete obstacle window had a median 32.117 ms in the board
color stage and 49.377 ms in all draw-path ownership work. The
corresponding trace-warning numbers were 25.579 and 44.727 ms.
All 740 recorded frame IDs were in mode 6 windows. The independent
coverage check accepted 493. Later pursuit still had nearly the same
GPU cost as the collision window. This makes the repeated board and
ownership work a target across the scene, while the changing geometry
and effects require a matched route to attribute the added cost.

Four ordered draw lists matched the independent raster counts.
The two lists sampled at the collision-sparks marker included 1,271 and
1,309 draws. In each of the four lists the largest shader family used
vertex shader 3291EB6B17552818 and pixel shader 5FFE2B7BA8E3093F,
with 227–228 calls in each of the two 2x scissor strips. That matches
the Hardware Crack attachment pair. This class count establishes the
common render targets and strips. Proving repeated inputs and safe
reuse requires a packet and dependency trace for this shader family.

The run's verified shader cache yielded the four dominant shader
disassemblies. Vertex shader 3291EB6B17552818 fetches float XYZ with
a five-word stride and computes position from constants c0–c3. Its
other instructions generate interpolators. Pixel shader
5FFE2B7BA8E3093F has one 2D texture fetch and color scaling.
These are bounded inputs for verifying exact geometry coverage.
The shader alone does not establish that the vertex pages, indices,
constants or texture contents are equal across the two strips.

The game exited at 9% battery and 39.5 C, with the display still on.
The original Adreno 610 title save and header matched their canonical
hashes. Android built successfully and passed 64 unit tests. The
portable host scene test passed. Run 57b evidence is under
HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-57b-alioth-guest-movies.

## Act 13 zero-color and depth ownership transfer

Run 58 used the canonical Act 13 Continue route on the Adreno 610
device. Its opt-in Vulkan path watches an actual zero resolve clear
of the board attachments. The next draw can use that proof to
initialize the exact matching 4x destination instead of reading
the 2x source. It checks source pointer, full 1280x368 clear coverage,
destination key and framebuffer extent. It consumes the proof on
the next draw, drops it at a new resolve or cache clear, declines
scaled draws and host-depth aliases, and declines a batch that can
overwrite either source. Source barriers and the guest draws remain
in the original sequence.

Historical Hardware Crack and System Override traces show four
candidate pairs in each of six captured frames. For the runtime A/B,
there were three proven color destinations and three depth/stencil
destinations per median frame. Each destination rectangle was
640x368 at 4x MSAA. The enabled window applied all six replacements.
Observer mode reported six candidates and executed the original
transfers in both control windows.

| Mode | Presents | FPS | Surface p50/p95/p99, ms | 1% low FPS |
| --- | ---: | ---: | ---: | ---: |
| Observer first | 31 | 1.145 | 913.3 / 1191.7 / 1247.4 | 0.802 |
| Clear destination | 28 | 1.143 | 868.7 / 1136.1 / 1158.3 | 0.863 |
| Observer repeat | 28 | 1.113 | 891.0 / 1158.3 / 1581.6 | 0.632 |

| Mode | Complete GPU frames | GPU union p50, ms | Board attachment ownership p50, ms | All draw-path ownership p50, ms |
| --- | ---: | ---: | ---: | ---: |
| Observer first | 25 | 875.638 | 112.547 | 250.666 |
| Clear destination | 23 | 856.314 | 95.541 | 232.879 |
| Observer repeat | 23 | 886.250 | 113.146 | 250.705 |

The board attachment ownership interval fell 17.0–17.6 ms against
the two control medians. The board color pass still took 405.8 ms
p50 in the enabled window. Sustained throughput stayed about 1.14
FPS. Each short window's 1% low is based on one interval.

The enabled frame showed the board, beams, pieces and cursor. The
three JPEGs had matching pixels in the lower cabinet crop. The two
enabled/control playfield comparisons differed above 16 channel
values at 1.20% and 1.64% of pixels, among different animation
times. The two controls differed at 1.88% on the same measure.
This is a visual sanity check. With clear replacement enabled,
nominal 60 ms left and up touches yielded XInput bits 0004 and 0001
and moved the guest cursor one cell each from (5,4) to (4,4) to (4,3).

The patch stays default-off. Set debug.hleig.zero_transfer=1 to
observe candidates or 2 to run the proven clears.
[Board zero transfer patch](../patches/rexglue-android-board-zero-transfer.patch).
Run 58 evidence, the tested APK hash and both analysis reports are
under HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-58-board-zero-transfer.
The original save payload and header matched their canonical digests.
The device stopped with the display off at 100% battery and 24.8 C.

## Act 13 board render pass lifetime

The Vulkan feature dumps for the Adreno 610 and Adreno 650 both expose
native 2× color, depth and stencil attachment and sampled image support.
Run 51's board resolve comparison already confirmed a native 2× owner on
the Adreno 610. The run 56 frame 515 capture has 702 main-board color
draws and 513 pixel shader changes across them. The three most frequent
pixel shaders account for 408 of those draws. Inserting a timestamp at
every shader change would exceed the 192-boundary probe and alter the
measured command stream.

The [render pass lifetime probe](../patches/rexglue-android-hwc-render-pass-probe.patch)
counts actual recorded board draws, Vulkan render pass instances and the
longest uninterrupted run. It counts endings due to barriers or
attachment changes. Within the barrier count, buffer, image and compute
destination counts can overlap. Regular pass endings, such as submission
closure, can be derived from the remaining instances. It writes one
record per submission containing board draws in dependency-timestamp
modes 5 and 6. It adds no GPU commands or synchronization.

Run 59 replayed the canonical Act 13 save on the Adreno 610. The
off/on/off windows toggle the run 58 zero-transfer replacement. The
pass probe stays enabled throughout. The statistics include 18, 18 and
17 complete gameplay frames respectively.

| Window | Board color draws / render passes, p50 | Buffer / image / compute barrier endings, p50 | Board color interval p50 | Frame p50 / p95 / p99 | 1% low |
| --- | ---: | ---: | ---: | ---: | ---: |
| Off | 677 / 31 | 31 / 6 / 7 | 394.373 ms | 868.769 / 1136.037 / 1759.770 ms | 0.568 FPS |
| On | 700 / 33 | 33 / 6 / 7 | 390.585 ms | 846.489 / 1113.778 / 1113.791 ms | 0.898 FPS |
| Off again | 700 / 33 | 33 / 6 / 7 | 390.291 ms | 857.602 / 1147.106 / 1147.186 ms | 0.872 FPS |

Every measured instance ended when the command buffer submitted
Vulkan barriers, and each termination included a buffer barrier.
The GPU phase reports the interval between markers and can include
adjacent work. In the final control, the two largest board-bearing
submissions each recorded a median 346 draws. The earlier submission
used 28 passes and recorded 175.112 ms in the board color phase. The
frame-closing submission used one continuous pass and recorded
161.186 ms. The two submissions have different clipping and adjacent
commands, so their time difference cannot isolate the cost of a pass
break. The single-pass result establishes that repeated pass endings
cannot explain the full color cost.

Frame 515 from run 56 carried 1,071,476 guest indices in these two
board color strips. Two vertex/pixel shader pairs account for 868,920
of them (81.09%). The larger pair is
`0098C512876ECECD/9C0E10E9D9B88F8B` with 663,720 indices.
The second is `5A0221CF9CEC23AF/4B4FB2519FB3D058` with 205,200.
Index counts measure submitted work. They do not report shaded
vertices or fragments. Both vertex shaders are covered by the
audited affine position estimator, so individually clipped triangles
can be evaluated using the same vertex inputs and clip state.

Run 59 independently reproduced the zero-transfer ownership interval
reduction (112.976 / 95.531 / 110.769 ms). Overall throughput in this
short sample was 1.207 / 1.172 / 1.136 FPS, so it establishes no
consistent improvement in full-frame throughput. The D-pad again
moved the saved-game cursor one cell per 60 ms input. Android native,
64 Android unit tests and the portable host scene test passed. Both
canonical save hashes match. The Adreno 610 game stopped with its
screen off at 100% and 25.3°C. The Adreno 650 remains connected and
awake under the user's keep-awake setting, at 16% and 29.0°C, with the
game stopped. Its stock ADB shell reported UID 2000 and no `su` on
its path during the passive check.

The APK, scripts, configurations, timings and save verification are in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-59-board-render-pass-lifetime`.

## Act 13 board triangle compaction

The [triangle compaction patch](../patches/rexglue-android-hwc-triangle-compaction.patch)
scans the two indexed shader pairs above. It runs after the original
guest index and vertex uploads have been recorded and before the draw.
This ties the scan to the inputs of the recorded draw. It keeps the source
index bytes and triangle order and stages surviving indices in the
same frame-owned Vulkan upload pool used for converted indices. A
triangle is eligible for removal when all its projected vertices are
on the same outside edge of the scissor, with two pixels of clearance.
The projection requires positive W, bounded magnitudes and the
audited affine shader, vertex binding and static transform layout.
CPU validity is checked under the shared memory watch lock. Draws with
memexport, an active query, restart, unsupported topology, incompatible
index layout or unavailable inputs use the original command.

`debug.hleig.hwc_scissor_cull=3` reports the eligible and outside index
counts. Mode 4 uploads the retained indices and reports the amount
removed. The test compares 0/4/0 in one saved-game session with the
zero-transfer path held at mode 2.

The first route was stopped at the menu after a review found the early
scan could run before the guest vertex upload. The tested revision uses
the late scan above. A CPU range invalidated before the scan fails the
existing CPU/GPU coherence check. Invalidation after the scan applies to
later recorded draws.

Run 60b used the canonical save on the Adreno 610. The draw lease
requires `debug.hleig.hwc_pm4=1`. It was initially unset and was
enabled after the active sample started. The parser excludes the
transition and requires a successful removal on every active GPU frame.
The final control kept lease tracking enabled and supplies the closest
comparison. The replay script enables it for all three windows.

| Measurement | First control | Compaction | Final control |
| --- | ---: | ---: | ---: |
| Complete GPU frames | 24 | 16 | 27 |
| GPU interval p50 | 843.226 ms | 835.273 ms | 846.919 ms |
| Board color interval p50 | 394.594 ms | 384.946 ms | 391.553 ms |
| Guest frame cadence | 1.169 FPS | 1.245 FPS | 1.166 FPS |
| Guest frame p50 / p95 / p99 | 848.116 / 898.366 / 1645.526 ms | 612.933 / 1637.052 / 1637.052 ms | 852.153 / 884.087 / 950.050 ms |
| Guest frame 1% low | 0.608 FPS | 0.611 FPS | 1.053 FPS |

The active window retained 444,660 of 868,920 indices each frame.
It removed 424,260 indices (48.8%) in 173 draws, of which 130 became
empty and 43 remained partial. The CPU scan took 29.558 ms p50. The
main board gained 6.607 ms against the final control, with uneven
guest frame intervals. The result does not justify enabling the
experiment by default. SurfaceFlinger and guest frame cadence are
recorded separately in the evidence.

The active screenshot retains the board, hazards and cursor. In the
animated screenshot comparison, 1.12% and 1.10% of playfield pixels
changed by more than 16 channel values against the two controls.
The controls differed by 1.45% on the same measure. The cabinet
crop showed no such difference. These images were captured at
different animation times. The active D-pad check moved the cursor
from (5,4) to (4,4) to (4,3), one cell per 60 ms pulse. Both canonical
save hashes matched and the Adreno 610 stopped with its display off
at 100% and 26.0°C. The Adreno 650 remains awake under the user's
keep-awake setting, with the game stopped.

The run 56 comparison of frames 514 and 515 found 298 ordered
draw matches with identical recorded inputs in each strip, accounting
for 517,083 of the 535,738 submitted indices per strip in frame 515.
Frame 514 is incomplete. These digests cover CPU vertex and index
bytes, shader constants, texture descriptors and the projection.
They provide a candidate set for reuse. The GPU texture and EDRAM
dependencies still require separate validation across frames.

The tested APK, both timing reports, projection check, screenshot
comparison and replay script are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-60b-board-triangle-compaction`.

## Act 13 cross-frame texture dependencies

The [texture generation probe](../patches/rexglue-android-hwc-texture-generations.patch)
adds draw identity mode 7 with five attempted consecutive frames.
Successful Vulkan uploads assign a unique content generation to each
resident texture image. Subsequent partial uploads also renew the
generation. A missing, outdated, failed or 3D texture binding is
inconclusive for this probe. The board record includes both signed
and unsigned image generations alongside the raster and shader
state digest. The file capture takes its destination from
`debug.hleig.draw_capture_path` and writes a completion record at the
end of the window. The probe inserts no GPU commands.

The [temporal analyzer](../tools/summarize_android_hwc_temporal_reuse.py)
requires that the draw count match the independent frame counter
and that each board draw have its generation record. It aligns the
two strips separately. It verifies the recorded draw, index, vertex,
constant and texture inputs, then checks for overlapping guest
resolve writes between matching draws across the frame boundary.
It reports contiguous runs split at other draws or attachment
operations. Matching sampled inputs do not establish matching
incoming color, depth or stencil contents.

The first capture used Android logcat. The independent counters
detected missing draws on all five frames. The file capture replaces
that transport for mode 7. The first run remains useful for checking
the pipeline state cache. Its 168 pipeline records all passed their
stored hashes. On render pass 0x8D, each of the two largest shader
pairs had one variant with depth write, GREATER_OR_EQUAL, stencil
compare ALWAYS and replace on depth pass, full RGBA writes and
blending disabled.

For an uninterrupted run of this state with stencil reference zero,
the static layer can retain the last fragment of greatest depth for
each covered sample. Reapplied in the original position of the draw
order, that sample replaces the destination only if it passes the
same depth test. A scratch stencil clear to 255 records empty
coverage. The fragment prototype fetches color, depth and coverage
from the matching native MSAA sample. It validated as Vulkan 1.1
SPIR-V. The independent scalar test matched 16,380 cases, including
empty coverage and depth ties. Capture and bit-exact attachment
comparison on device are still required before this shader can
replace guest drawing.

Run 61b matched independent draw counters on all five file-captured
frames, 505 through 509. Both strips produced the same results in
each comparison below. All of the matching recorded texture
generations had no intervening resolve range overlap.

| Frame pair | Draws with matching inputs and generations per strip | Indices | Opaque depth-state candidates | Candidate indices |
| --- | ---: | ---: | ---: | ---: |
| 505–506 | 300 | 553,080 | 201 | 527,343 |
| 506–507 | 312 | 580,326 | 211 | 554,511 |
| 507–508 | 301 | 560,304 | 203 | 534,639 |
| 508–509 | 313 | 565,554 | 204 | 539,823 |

The intersection across all five frames yields 186 draws and
494,367 indices per strip among the 14 shader pairs whose cached
pipeline variants all match the opaque depth state. In each strip
the candidates occupy 51 uninterrupted runs. The largest run has
13 draws and 30,363 indices. Adjacency was checked in all five
frames and includes other draws, ownership transfers and resolves.
The fragments of separate runs cannot simply be merged out of
order. Their affected regions need to be bounded so that the
replacement work can be measured against the draws it would save.

Android builds, all 64 Android unit tests, the portable scene test
and targeted analyzer checks passed. Both canonical save hashes
match. The original test device ended stopped with its screen off
at 100% battery and 26.7°C. The other USB device remained awake at
22% and 27.5°C with the game stopped. The lossless stream, reports,
pipeline snapshot, APK and shader prototype are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-61b-board-texture-reuse-file`.

## Native MSAA layer merge and guest replay bounds

Run 62 checked the merge fragment shader on native 2× RGBA8 and
D32_SFLOAT_S8_UINT Vulkan attachments. Six deterministic reference
draws exercised greater-or-equal depth, depth ties, independently
covered samples, stencil replacement, empty coverage and varying
incoming depth. The expected and merged attachments were compared
by compute using the bit representation of each sampled color,
depth and stencil value. At 1280×368 the checker compared 942,080
samples, including 231,796 pixels with different stencil coverage
between their two samples. Both devices returned zero mismatches
for all three sizes.

| Attachment size | Adreno 610 merge p50 | Adreno 650 merge p50 |
| --- | ---: | ---: |
| 1280×368 | 1.579 ms | 0.977 ms |
| 320×160 | 0.576 ms | 0.079 ms |
| 160×80 | 0.132 ms | 0.036 ms |

The timestamps bracket the load-and-store merge pass. The layer is
already populated. These figures establish the cost of the merge
kernel under the fixture's coverage. The fixture generates samples
with a test shader, so the figures do not measure saved Hardware Crack
drawing or frame throughput. With the full 1280×368 attachments
and a 320×160 render area starting at (477,103), the Adreno 650
still matched all samples, including outside the render area, and
the merge p50 was 0.112 ms.

The [guest layer bounds probe](../patches/rexglue-android-hwc-layer-bounds.patch)
measures the audited 6,768 and 11,712 index pair on the saved-game
route. It runs after the original vertex and index uploads are
recorded and checks CPU/GPU coherence under the shared-memory watch
lock. It bounds both projected coordinates using the existing affine
position calculation, then intersects the expanded rectangle with
the guest scissor. Each record also identifies the original Vulkan
submission, render pass and draw ordinal. The output is a
conservative rectangle for scheduling a replay. Fragment coverage
and attachment parity for the real guest draw pair still need
device validation.

The native test harness, all compiled shaders and device results
are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-62-board-layer-native-samples`.

Run 63 measured the two original indexed draws through five complete
saved-game frames, 505–509. All 70 observed pairs had valid geometry
bounds and consecutive draw ordinals within the same Vulkan render pass
and submission. There were 14 locations with identical recorded inputs,
texture generations and bounds across every frame. Seven have a
nonempty conservative rectangle of 1,968 to 2,303 pixels. Seven
have zero extent after intersection with the strip scissor.

The smallest nonempty pair uses the audited vertex and pixel shader
combination 0098C512876ECECD/9C0E10E9D9B88F8B and submits 18,480 indices.
Its rectangle is x=659, y=246, width=41, height=48 on the upper
1280×368 attachment. The pair's packet positions, shader and input
digests, texture generations and Vulkan pass ordinals are in
`guest-layer-bounds.json`. The scope and observed draw order identify
a candidate for replay. They do not establish color, depth or stencil
equality when replaying those game draws.

The native fixture then used this exact render area inside full
1280×368 attachments. Both devices again matched all 942,080 samples,
including samples outside the rectangle. The Adreno 610's four
eight-iteration sessions measured merge p50 between 0.421 and
0.482 ms. The Adreno 650 session measured 0.021 ms. These are
merge-only fixture timings with an already populated layer. They
include the cost of the separate attachment pass, which remained
significant even at this small scope on the Adreno 610.

The APK with the bounds probe built successfully and all 64 Android
unit tests and the portable scene test passed. Both canonical save
hashes matched. The Adreno 610 ended asleep at 100% and 28.4°C.
The Adreno 650 remained awake at 27% and 27.5°C under the user's
device setting. Both game and fixture processes had exited. The
bounds trace, selector, APK and device state are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-63-guest-layer-bounds`.

## Real guest draw layer replay

The [real layer replay patch](../patches/rexglue-android-hwc-real-layer-replay.patch)
adds an opt-in Android diagnostic for the adjacent 6,768- and
11,712-index upper-strip draws. It checks the original render target
formats, native sampling,
shader IDs, index counts, opaque depth/stencil state, shared-memory
coherence, measured bounds, and adjacent ordinals in one Vulkan
render pass and submission. The original draws are recorded as
normal. The probe closes the pass and records its comparison before
later guest work can update the captured texture or buffer resources.
It uses the guest Vulkan pipelines, descriptor sets, dynamic state
and index buffers. The offscreen attachments have the same format
and samples as the guest attachments.

The Android debug module replays the pair directly into a full-strip
reference attachment and into a separate scratch layer. It merges
that layer inside the measured rectangle over another attachment
with the same deterministic incoming values as the reference.
A compute comparison examines the full output, including outside
the rectangle. Native timestamps cover eight direct and merge
passes. They exclude layer population, incoming attachment setup
and the comparison dispatch. This test uses real guest draw inputs
and controlled incoming depth. In-game replacement, cache
invalidation and actual frame throughput require separate checks.

Run 64 initially required the exact rectangle seen in run 63.
The same save entered a different layout on that cold start.
Five complete frames showed 12 repeatable adjacent pairs at other
positions, so the fixed rectangle did not trigger a replay. Run
64b computes the union from the two current bounds. It keeps the
same format, state, draw-order and resource guards.

Run 64b replayed the original 6,768- and 11,712-index guest draws
on Adreno 610 in frame 497. The original pair occupied ordinals
78 and 79 in pass 5 of submission 3,687. The measured union was
48×16 at (879,352), clipped at the bottom of the upper strip.
The comparison covered 942,080 native MSAA samples. All color,
depth and stencil values matched. The pair changed 125 seeded
samples. The other 941,955 retained their incoming stencil, and
125 pixels had different coverage between their two samples.

Eight isolated passes measured 0.484 ms p50 for direct rendering
with the full 1280×368 render area. The matching scoped merge was
0.150 ms p50 after building the layer, a difference of 0.334 ms.
Both passes include attachment load and store. The original game
pass can amortize this cost over neighboring draws. The comparison
reports no full-frame savings and does not establish the cost of
revalidating or refreshing a live cache.

The Android build and all 64 Android unit tests passed. The
portable host scene test passed. Both original-save hashes
matched. The game stopped and the Adreno 610 display was off at
100% battery and 31.3°C. The second USB test device remained awake
as requested at 31% and 27.5°C. The APK, source, trace, parity
report and individual timings are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-64b-real-guest-layer-replay-live-bounds`.

## Live Hardware Crack layer cache

The [live layer patch](../patches/rexglue-android-hwc-live-layer-cache.patch)
retains one upper-strip layer only after the real draw parity check
has covered the full attachment with no mismatches. The probe frees
the reference, comparison and query resources after their fence
completes. The sampled layer and its merge pipeline stay live.
The experimental property `debug.hleig.board_layer_replay=2` allows
replacement. Mode 3 builds and checks the same cache, then deliberately
uses the normal pair. With the property off the guest draw path is used.

The live key compares the bound render pass and graphics pipeline,
Vulkan viewport and scissor, captured dynamic depth/stencil state,
shader constants, guest texture descriptors, sampler parameters and
the actual uploaded texture generations. It checks CPU/GPU coherence
for the vertex and index spans and compares those bytes under the
memory watch lock. A pair can replace its two original indexed
commands only when both keys match in the same pass and submission
and the deferred command interval contains only graphics state
commands or timestamps. All other intervals retain the guest commands.
On a hit the layer is merged in the existing pass. Subsequent guest
draws rebind their pipeline, descriptors and dynamic state.

The saved-game A/B route requires a completed parity check and a
forced guest fallback before timing. It then measures off/on/off
windows in one process, followed by two 60 ms D-pad inputs with the
cache enabled. The zero-transfer render setting stays constant.

Run 65 built the layer after the original Act 13 save reached its
interactive board. The measured region was 43×49 at (816,145).
The full 942,080-sample check logged zero color, depth and stencil
mismatches and 483 covered samples. The eight isolated setup
comparisons measured 1.460 ms direct and 0.171 ms merge p50.
Four frames explicitly forced the original draws after a
matching cache lookup before the timing windows started.

| Setting | Complete GPU frames with hit | Guest FPS | Guest p50 / p95 / p99 | Guest 1% low | Board GPU p50 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Off first | 0 / 22 | 1.062 | 933.4 / 1477.5 / 1857.8 ms | 0.538 FPS | 478.111 ms |
| Live cache | 22 / 22 | 1.064 | 933.8 / 984.0 / 984.3 ms | 1.016 FPS | 476.346 ms |
| Off again | 0 / 22 | 1.050 | 964.5 / 996.0 / 1016.6 ms | 0.984 FPS | 489.853 ms |

Each complete active frame recorded one replacement and three
key mismatches. The scan copied 326,912 bytes per frame and used
0.192 ms p50 on the render thread. The three whole-frame windows
have similar throughput. The first control's late outlier heavily
affects its 1% low. The sample shows that the pair can be replaced
in the live pass, with no consistent whole-frame speedup.

With mode 2 restored after the final window, the guest D-pad moved
from (5,4) to (4,4) to (4,3) on the two pulses. The cache recorded
its last hit on frame 603 and continued with zero hits and four
key mismatches per frame through frame 613. The cabinet crops
matched across the three captures. The playfield frames were
captured at different animation times and provide a visual check.

The Android build, 64 Android unit tests and portable scene test
passed. Both original-save hashes matched. Adreno 610 ended
stopped with the display off at 100% and 30.4°C. The added USB
device remained stopped and awake as requested at 35% and 27.5°C.
The source, debug APK, armed route, timing, visuals and save checks
are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-65-live-layer-cache`.

## Multiple live Hardware Crack layers

The [multi-layer patch](../patches/rexglue-android-hwc-multi-layer-cache.patch)
extends the same indexed-draw pairs to both board strips. It keeps up
to six individually validated layers and runs one validation at a
time to bound the scratch allocation. A failed parity check discards
the candidate and records its first-draw state so it cannot repeatedly
interrupt the same session. Live mode only uses primed entries.
The priming and forced fallback mode can build new entries.

Draw state and texture generations are compared before taking the
shared-memory watch lock. A state match triggers a direct byte
comparison against the saved vertex and index ranges. Steady lookup
uses no geometry copy. Every hit still requires both inputs and
adjacent recorded draw commands with only graphics state changes
between them. The merge stays inside the source's active Vulkan pass.

The A/B script waits for multiple validated entries and forced
fallbacks, with no pending validation, before opening the timing
windows. It records the actual retained Vulkan image allocations
as well as the CPU lookup time, geometry bytes checked, guest
frame cadence and GPU intervals.

Run 66 used the original Act 13 save on Adreno 610 and held the
zero-transfer setting constant. It primed two upper-strip layers at
(763,145) with extent 43×49 and (920,145) with extent 47×49. Each
matched the reference at all 942,080 native samples for color, depth
and stencil. The layers covered 476 and 497 samples and retained
8,519,680 image-allocation bytes each. The single priming-pass timing
for each layer was 1.548/0.234 ms and 2.263/0.172 ms for direct/merge,
respectively. Stable matches explicitly forced both guest pairs before
the timing windows.

| Setting | Complete GPU frames with hit | Guest FPS | Guest p50 / p95 / p99 | Guest 1% low | Board color GPU p50 | GPU union p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Off first | 0 / 23 | 1.144 | 865.1 / 917.6 / 950.0 ms | 1.053 FPS | 412.287 ms | 858.282 ms |
| Live cache | 27 / 27 | 1.151 | 866.7 / 915.6 / 917.7 ms | 1.090 FPS | 411.238 ms | 864.393 ms |
| Off again | 0 / 27 | 1.150 | 866.5 / 917.2 / 948.4 ms | 1.054 FPS | 405.617 ms | 860.989 ms |

Every complete active frame replaced two pairs and logged zero unsafe
intervals. Key checks used 0.155 ms p50 and compared 275,184 geometry
bytes in place per frame. Run 65 copied 326,912 bytes and used 0.192 ms
p50 for one pair on a separate cold run. SurfaceFlinger reported
1.148, 1.148 and 1.147 effective FPS across the three windows. The
local replay savings did not yield a repeatable full-frame gain.
The entire frame still takes about 860 ms on the test device. This
limits the value of priming more small pairs in the current design.

With replacement re-enabled, guest D-pad inputs moved the cursor
from (5,4) to (4,4) to (4,3). Frame 632 was the last match. Frames
633–643 recorded zero replacements, zero geometry bytes compared
and four key misses per frame. The cabinet crop matched across all
three windows. The animated playfield was captured at different times,
so the native sample check provides the content parity evidence.

The largest measured phase remains board color. Run 61b's 51 stable
opaque draw runs provide a starting list for finding which intervals
account for that time. The temporal analyzer's optional
`--include-run-boundaries` report now lists each run's strip-local
draw ordinals and ordered shader, primitive, index-count and PM4
signatures. The longest run by index count spans draw ordinals 46–58
and 30,363 indices in both strips of captured frame 509. These
ordinals describe the captured stream. Match the ordered signatures
before attributing GPU time in a new live capture.

Android ARM64 and debug builds, 64 Android unit tests and the portable
host scene test passed. Both original save hashes matched. Adreno 610
ended stopped with the display off at 100% and 30.9°C. The second
USB device, M2012K11AC with Adreno 650, remained awake as requested
at 39% and 27.5°C with the game stopped. Its ADB shell can read
`kgsl-3d0/gpubusy`, and reads of the listed GPU clock nodes returned
permission denied. The raw traces, phase and fallback report, source,
APK, `stable-board-run-boundaries.json` and post-run checks are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-66-multi-layer-cache`.

## Hardware Crack color draw timing

The [board draw timing patch](../patches/rexglue-android-hwc-board-draw-timing.patch)
adds an optional timestamp mode 7 on top of the existing phase timing in mode 5.
The two board attachment keys and the upper or lower guest window select the
draws. Each slice starts at a phase boundary or the next 16-draw group in
that strip. Submission boundaries close slices. The probe emits strip-local
ordinals, guest index counts and ordered draw shape signatures with the measured
GPU time. The signatures use shader hashes, primitive, index count and
VGT_DRAW_INITIATOR, so relocated PM4 addresses do not affect their comparison.
The validator checks interval and draw totals against the phase and render
pass probes. A matching signature can associate a slice with the older
stable-draw capture. Changes to uniforms, geometry and textures still require
the exact cache validation before a matching draw can be replaced.

The three-window comparison runs on an interactive saved-game board and
switches modes 5, 7 and 5 in one process. Zero-transfer mode stays at 2
and the live layer cache stays off. A slice measures the GPU interval between
its markers, which can include nearby buffer or render pass commands.

Run 67 used the original Act 13 Continue route on Adreno 610. Each
setting occupied a 42-second window. The analyzer excludes the window
edges and incomplete submissions.

| Timestamp mode | Complete GPU frames | Guest FPS | Guest p50 / p95 / p99 | Guest 1% low | Board color GPU p50 | GPU union p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Phases first | 45 | 1.179 | 849.8 / 882.0 / 1665.5 ms | 0.600 FPS | 384.011 ms | 833.760 ms |
| 16-draw slices | 42 | 1.147 | 868.8 / 901.1 / 915.3 ms | 1.093 FPS | 411.077 ms | 862.575 ms |
| Phases again | 44 | 1.174 | 849.9 / 883.0 / 913.0 ms | 1.095 FPS | 385.202 ms | 836.608 ms |

The 50 slices per measured frame accounted for all 716 or 720 board
draws and 100% of the board color phase. The sliced mode raised the
GPU union p50 by 3.1–3.5% and the board color p50 by 6.7–7.0%
relative to the controls. The first control has a late frame that
dominates its 1% low. SurfaceFlinger effective FPS was 1.207, 1.147
and 1.182 respectively.

The same ordered shape signature and 13,599 guest indices at
strip-local draws 5–16 read 151.022 ms p50 in the upper strip and
1.878 ms in the lower strip. The next 240 upper-strip draws accounted
for only 17.346 microseconds p50 across 15 intervals. The pattern
recurred in all 42 complete sliced frames. The same-shape group at
draws 241–256 read 1.094 microseconds in the upper strip and 36.476 ms
in the lower strip. These signatures describe draw shape and order.
Projection and other draw inputs can differ by strip. The first large
number therefore identifies a coarse region of GPU work and does
not establish a 151 ms cost for draws 5–16.

The [Qualcomm elapsed timer proposal](https://docs.vulkan.org/features/latest/features/proposals/VK_QCOM_elapsed_timer_query.html)
describes why in-pass timestamp differences on tile-based GPUs can
collapse to near zero. The saved Vulkan profiles for both USB devices
do not list that extension. Use the boundaries outside existing
Vulkan render pass instances to measure the large region before
choosing a replay target. Use isolated draw replays or a replacement
that preserves the native attachment output to confirm within-pass
savings against a phase-only control. The current timeline cannot
rank the individual opaque runs reliably.

Android ARM64 and debug builds, all 64 Android unit tests and the
portable host scene test passed. Both original save hashes matched.
The Adreno 610 game exited with its display off at 100% and 29.6°C.
The connected Xiaomi test device stayed awake with the game stopped
at 44% and 27.7°C. The APK, timing streams, traces and paired-shape
report are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-67-board-draw-timing`.

## Hardware Crack physical render pass timing

The [physical pass timing patch](../patches/rexglue-android-hwc-physical-pass-timing.patch)
adds timestamp mode 8. The board attachment tuple and actual framebuffer
select the existing Vulkan pass to measure. Mode 8 emits two markers
per selected pass, directly before its begin command and directly after
its end command. Ordinary phase and draw-slice markers are absent in
this mode. The render pass contents and dependency commands use the
same guest path.

Each pass records actual board raster draws, guest indices, strip and
strip-local first draw. The report checks each submission's draw and
pass counts against the existing render pass lifetime probe. It also
checks monotonic query ordering, timestamp duration and coverage of the
two measured strips. The elapsed time includes attachment load/store
and the pass's GPU work. Between-pass gaps include only consecutive
passes of the same strip in a single submission. Other later rendering,
ownership and resolves still contribute to the frame GPU time.

Run 68 compared modes 5, 8 and 5 in one 42-second-per-window saved-game
session on Adreno 610. All three windows fixed zero-transfer at mode 2
and turned the live layer cache off. The board column uses phase
intervals in mode 5 and the sum of physical render pass intervals in
mode 8, so those values have different boundaries.

| Timing window | Complete GPU frames | Guest FPS | Guest p50 / p95 / p99 | Guest 1% low | Board timing p50 | GPU union p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Phases first | 45 | 1.152 | 866.8 / 899.8 / 1675.6 ms | 0.597 FPS | 406.403 ms | 856.956 ms |
| Physical passes | 43 | 1.160 | 851.1 / 915.7 / 917.7 ms | 1.090 FPS | 392.372 ms | 845.707 ms |
| Phases again | 43 | 1.152 | 866.2 / 915.5 / 917.1 ms | 1.090 FPS | 402.321 ms | 852.662 ms |

Every measured physical interval fit its submission and matched the
independent draw and pass counters. No empty pass intervals appeared.
The physical mode had similar full-frame times to the controls.
SurfaceFlinger reported 1.170, 1.162 and 1.150 effective FPS. One
late frame accounts for the low 1% value in the first window.

| Strip | All draws / passes p50 | Longest pass first draw / draw count | Longest pass p50 | Other passes p50 | Same-strip gaps within submission p50 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Upper | 351 / 30 | 6 / 247 | 144.807 ms | 61.073 ms | 4.318 ms |
| Lower | 351 / 3 | 5 / 347 | 159.313 ms | 26.494 ms | 0.000 ms |

The two longest passes combined account for 305.863 ms p50 and
36.3% p50 of measured whole-frame GPU time. Their median index
counts are 548,244 and 558,232. Upper draw 6 and its 247-draw
extent held across all 43 complete mode 8 frames. The interval
agrees with Run 67's approximately 151 ms at the first group and
near-zero timing across later markers. The new measurement assigns
that cost to the entire physical pass. It includes attachment work.
The 4.318 ms figure excludes same-strip gaps between different
submissions, and the lower longest pass occupies its submission's
only board pass.

Rapidly closing render passes accounts for some of the remaining
work. It does not explain the approximately 306 ms spent in two
uninterrupted passes. The next replay capture should cover the
ordered inputs for these full pass ranges. Use fixed render target
state to compare representative runs and attachment operations
inside those passes against a phase-only whole-frame control.
Run 60b removed 48.8% of eligible indices with a much smaller
board-phase gain, so an index count by itself is a weak estimate
of the expected savings.

Android ARM64 and debug builds, 64 Android unit tests and the portable
host scene test passed. Both original save hashes matched. Adreno 610
stopped with its display off at 100% and 28.8°C. The connected Xiaomi
remained awake with the game stopped at 47% and 27.7°C. The APK,
pass report, raw trace and reproducible route are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-68-board-physical-pass-timing`.

## Ordered inputs of the longest board passes

The hardware route can export a five-frame temporal draw file before
and after two verified D-pad inputs on the same board. Timestamp mode
8 records the actual Vulkan pass ranges in both windows. The analyzer
joins each complete ordered draw trace to these pass ranges, verifying
draw counts and guest index totals against every pass. It checks the
entire submission sequence and uses the independent phase and
render-pass lifetime counters.

Candidate runs stay inside the longest physical pass and must have
matching recorded geometry hashes, constants, projections, fixed
state, texture descriptors and texture generations. Any observed
overlapping resolve rejects the match. The pipeline cache must show
the audited depth, stencil and opaque color state. Contiguity is
checked against the ordered trace for every captured frame. Before
and after the cursor change, the report compares the observed
snapshots. It cannot account for transitions through the unobserved
frames, which still need exact validation on a live hit.

Run 69 used the installed Run 68 APK after comparing the device APK
hash with the archived build. It captured frames 487–491 at cursor
(5,4). Two 60 ms virtual D-pad pulses reached (4,4) and then (4,3).
The second capture contains frames 510–514 at that position.
The frame-closing timestamps bracket the four guest button events
between the two captures. All recorded passes matched their ordered
draw counts and index totals on all ten frames. The current title
pipeline cache contained 168 hash-verified records, including 14
opaque shader pairs.

| Capture | Strip | Longest pass GPU p50 | Five-frame matching opaque draws | Matching indices / pass indices | Contiguous runs |
| --- | --- | ---: | ---: | ---: | ---: |
| Before | Upper | 134.08 ms | 186 | 481,212 / 574,521 | 47 |
| Before | Lower | 164.54 ms | 186 | 481,212 / 580,253 | 47 |
| After | Upper | 141.66 ms | 0 | 0 / 574,665 | 0 |
| After | Lower | 160.69 ms | 0 | 0 / 584,577 | 0 |

Index denominators are from the last frame of each capture.
Before the move, the largest fully matching run in either strip
contains eight draws and 36,534 indices at strip ordinals 37–44.
The full ten-frame intersection was empty. The pass times came from
the capture run and include the effect of recording draw inputs.

Each of the four consecutive after-capture comparisons aligned all
255 draws in the longest upper pass. For each aligned draw, the
vertex and fragment shader constant hashes changed while the other
recorded fields matched. In both strips, each comparison had 224
opaque draws and 557,265 indices whose only recorded differences
were shader constants. This represents 97.0% of the upper pass's
submitted indices and about 95.3% of the lower pass's. The two
largest contributing shader pairs account for 340,584 and 94,392
of those indices per strip. The scene also advanced between the
captures, so the comparison alone cannot establish why the constants
changed.

The candidate lists contain matching input fingerprints. A standalone
replay still needs the actual bound resources. The cached guest
microcode for the four dominant vertex and fragment shaders was
hash-verified and decoded with the SDK analyzer. The shader file
contained 173 complete records and a final header without its
payload. Every selected shader was in the verified prefix. Neither
pair uses dynamically addressed float constants, boolean constants
or loop constants. Both vertex shaders read c0–c10 and c255.
Each fragment shader reads 20 float registers,
whose indices are recorded in `shader-constants.txt`. This limits
the next probe to the relevant registers and leaves the float4 lanes
available for direct comparison. A later idle capture can establish
whether the same changes happen without new input. Live reuse still
requires real resources and native color, depth and stencil parity.
Both original save hashes matched. Adreno 610 stopped and its screen
was off at 100% and 28.5°C. The Xiaomi test phone stayed awake and
stopped at 49% and 27.7°C. The captured streams, candidate lists,
pass timings and scripts are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-69-board-pass-inputs`.

## Referenced shader constants before and after D-pad input

The [constant capture patch](../patches/rexglue-android-hwc-board-constant-lanes.patch)
records the actual float4 words for the two largest audited shader
pairs. The additional property is only used during a temporal file
capture. The analyzer reconstructs each prior XXH3 digest from the
recorded words and the verified static register map. It classifies
vertex c0–c3 as position inputs based on the guest disassembly.
Swizzle references provide a conservative lane classification.

Run 70 joined 20 complete frames to mode 8 pass counts and timings
and hash-verified 12,160 shader constant blocks. The first two
five-frame windows were at (5,4), without guest input between them.
The latter two were at (4,3), after verified left and up pulses.
In the eight consecutive comparisons across the first two windows,
152 targeted long-pass draws per strip matched their other inputs.
147 of those held every constant word. Five changed referenced
position inputs. The two no-input windows also matched 147 draws
across their gap.

In each of the four immediate post-input comparisons, all 152
matched draws changed referenced position and fragment inputs. The
fragment c9.xyz and c10.xyz transitions were shared across all 152.
All 152 also changed referenced position words on the comparison
to the later no-input window. Position inputs still differed
across all 152 in three of four consecutive comparisons in that
later window. In its final pair 147 matched again. No compared draw
changed only lanes absent from the disassembly's references.
The long-pass layer cannot retain the post-input output by
ignoring padding or unused lanes. The shared inputs provide a
specific target for a renderer that updates transform and shading
against the guest state.

The ARM64 build, 64 Android unit tests and portable host scene test
passed. Both original save hashes matched. Adreno 610 exited and
stopped with its screen off at 100% and 27.2°C. The Xiaomi device
was awake with the game stopped at 54% and 27.7°C before its next
separate test. The run, report, APK and patch are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-70-board-constant-lanes`.

### Shared position and fragment inputs across the cursor change

The Run 72 offline analysis used Run 70's raw constant words and
long-pass boundaries. Both audited vertex shaders form clip position
from c0–c3. The source set contains 147 long-pass draws per strip
whose exact inputs matched in the final two idle frames. Those
draws cover 479,790 guest indices per strip. The analyzer matched
them across all ten post-input and later-settled frames, checking
the geometry hashes, fixed state and texture versions.

For each frame and strip, it fit one 4×4 left transform on alternating
draws and checked it on the other draws, then swapped the training
and held-out sets. All 147 held-out draws in each comparison were
within a maximum scaled coefficient error of \(10^{-6}\). The
largest observed error was \(9.22\times10^{-7}\). All observed
vertex differences were in c0–c3. Fragment differences were confined
to c9.xyz and c10.xyz. Each changing fragment lane had one shared
value transition across the 147 draws in that comparison.

After excluding those common fragment inputs, the selected set
contained 18 distinct shader, texture and material-state keys,
with up to 51 draws sharing one key. This supports separating
static geometry and material inputs from current projection and
shading inputs. Group counts do not establish safe draw reordering.
The fit is offline and numerical. A live renderer needs to retain
guest precision and order and pass attachment parity before use.
The script and `board-clip-transform.json` are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-72-alioth-restart-ab`.

## System Override zero-transfer switches on Adreno 650

Run 71 installed the verified Run 70 APK on USB Xiaomi alioth
after the Adreno 610 game was stopped. The title followed the
unsaved Act 11 route with guest movies and reached the same
`SoftwareHack\Hack_1_1.hack` level with a verified manager.
The route used debug XInput broadcasts and left autosave disabled.
It held graphics settings fixed and switched zero-transfer
observer/clear/observer for three approximately 17-second windows
in one pursuit. Mode 5 collected GPU timestamps continuously.

| Setting | Complete GPU frames | Presents / FPS | Present p50 / p95 / p99 | 1% low | Draw-path ownership p50 | Resolve p50 | GPU union p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Observer first | 148 | 147 / 8.644 | 115.683 / 132.128 / 132.241 ms | 7.559 FPS | 44.485 ms | 14.303 ms | 115.132 ms |
| Clear proven destinations | 142 | 140 / 8.288 | 115.712 / 132.233 / 132.270 ms | 7.117 FPS | 42.080 ms | 14.328 ms | 119.814 ms |
| Observer repeat | 143 | 142 / 8.357 | 115.712 / 132.266 / 132.292 ms | 7.559 FPS | 44.539 ms | 14.336 ms | 119.646 ms |

Every complete enabled frame replaced its six proven 640×368
ownership copies, three color and three depth/stencil. The
board-pair ownership median fell from 15.261 and 15.274 ms
to 12.702 ms. The whole-frame GPU time did not show a repeatable
decrease. The windows cover different obstacle positions in the
same pursuit. The enabled capture includes visible collision sparks.
These timings verify activation and a lower ownership median during
the selected interval. Equal encounter coverage needs a second test.

The game reached the actual Hack Failed dialog. With the clear
path enabled, choosing Restart emitted a new verified manager
event and returned to the pursuit. Start opened the pause menu
and A resumed the scene, with clear replacements still logged.
The failure dialog provides a repeatable guest restart boundary.
The next matched comparison can run an entire pursuit after each
Restart and compare normal pursuit, first and repeated hits and
recovery at the same route position. Pause and resume have
separate visual evidence. The run contains no native attachment
readback comparison for this level.

The Xiaomi game stopped with the display awake as requested at
51% and 38.7°C. The switched property was restored. Timing logs,
window screenshots, input and the restart evidence are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-71-alioth-so-zero-transfer`.

### Same-route restart comparison on USB Xiaomi

Run 72 retained the same installed APK and disabled autosave. After
one warm-up failure, it selected Restart three times with
zero-transfer modes 1, 2 and 1. Each attempt produced a verified
level manager event and ended at the same Hack Failed dialog. The
device trace confirmed no buttons during the timed pursuit windows.
Failure was observed after 168.26, 164.36 and 168.54 seconds. The
application screenshot sampling interval contributes to those times.

The main comparison covers seconds 18–148 after each level manager
event. The stage comparison uses seconds 20–30, 33–42, 45–54 and
60–67. The paired screenshots show the same normal pursuit section,
the first observed contact, a subsequent contact and recovery in
all three attempts. The stills sample the collision effects and the
analysis uses the common elapsed windows from the device log.

| Pursuit setting | Complete GPU frames | Presents / FPS | Present p50 / p95 / p99 | 1% low | Draw ownership p50 | Resolve p50 | GPU union p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Observer first | 995 | 1012 / 7.790 | 132.148 / 148.667 / 148.726 ms | 6.655 FPS | 49.243 ms | 15.852 ms | 128.187 ms |
| Clear proven destinations | 1017 | 1028 / 7.922 | 132.138 / 132.282 / 148.699 ms | 6.724 FPS | 46.440 ms | 15.849 ms | 125.590 ms |
| Observer repeat | 995 | 1001 / 7.701 | 132.167 / 148.689 / 148.764 ms | 6.721 FPS | 49.236 ms | 15.853 ms | 128.493 ms |

| Observed stage | Draw ownership p50, off / on / off | GPU union p50, off / on / off | Complete GPU frames, off / on / off |
| --- | ---: | ---: | ---: |
| Normal | 49.068 / 46.309 / 49.070 ms | 125.134 / 122.473 / 125.195 ms | 79 / 81 / 80 |
| First contact | 49.406 / 46.615 / 49.412 ms | 126.440 / 123.723 / 126.374 ms | 70 / 72 / 71 |
| Subsequent contact | 49.123 / 46.307 / 49.129 ms | 126.575 / 123.684 / 126.501 ms | 71 / 73 / 71 |
| Recovery | 49.141 / 46.368 / 49.131 ms | 127.713 / 126.398 / 128.246 ms | 55 / 56 / 55 |

All selected GPU frames agreed with their commanded transfer mode.
The active median was six replacements per frame. Ownership fell
about 2.8 ms in the pursuit comparison and across every stage.
Whole-frame GPU p50 fell 2.6–2.9 ms across the pursuit against the
two controls. Mode 2 still presented at about 7.9 FPS. This run
covers one unsaved Act 11 route. Native attachment parity and a
longer performance acceptance run remain separate work.

The Run 57b ordered draw records also yielded 4 complete transfer
inventories, with 152–155 records per frame. The same 65 transfer
recipes appeared throughout. One frequent pair performs
color-to-depth and color-to-stencil-bit transfers
from `00006800` to `00306800`, logged eight times each per frame
over the full recorded 0–2048 tile span. These counts establish
recurrence. Profiling the actual commands and checking source
provenance are required to assign their cost and choose a safe
replacement.

The first samples after Restart were 49% and 40.5°C for the first
observer attempt, 48% and 41.2°C for the clear attempt,
and 48% and 41.7°C for the second observer attempt. The final
sample was 47% and 42.0°C. The Xiaomi game stopped with the
display awake as requested and properties restored. Adreno 610
remained stopped and asleep. Both original save hashes matched.
The paired screenshots, frame and transfer reports, captured
timeline and reproducer are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-72-alioth-restart-ab`.

## Eight-draw Hardware Crack layer

The [eight-draw layer patch](../patches/rexglue-android-hwc-eight-draw-layer.patch)
extends the native replay API to accept an ordered draw range.
Run 73 tried the 36,534-index recipe recorded in both strips of
Run 69. The requested eight-draw sequence did not recur during
the new cold start. It accepted partial input ranges without
building or substituting a layer. Five complete diagnostic frames
showed that the first three signatures recur, followed by different
geometry. The two dominant audited shader families still supplied
24 possible eight-draw ranges per strip in each recorded frame,
including a 37,416-index range. The first attempt's trace and
candidate diagnosis are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-73-board-eight-draw-layer`.

The revision discovers eight consecutive eligible draws from those
two shader pairs. It checks the existing opaque depth/stencil
rules and native 2× attachment formats. It combines the conservative
vertex coverage estimates and uses the original Vulkan scissor for
any draw without an estimate. The full native attachment comparison
still gates a live cache entry. The first draw's pipeline and index
count prefilter the lookup before comparing exact state and inputs.

Every draw must remain in the same physical pass and submission.
The deferred stream verifier accepts the selected indexed draws and
the existing intervening state and timestamp commands. It checks
the entire interval before allowing any suppression. The layer cache
compares every draw's exact live state, geometry and texture
generation before replacing the range with one merge.
The prior two-draw recipe remains available in modes 1–3. Modes
4–6 select the eight-draw recipe with isolated timing, live merge
and warm-up with forced guest draws respectively.

Run 73b primed five eight-draw layers on Adreno 610 using the
canonical Act 13 Continue route. The source ranges contained
20,304–36,825 indices. Each independently matched the reference
at all 942,080 native 2× samples for color, depth and stencil.
The isolated direct timings were 0.773–4.610 ms, and the merge
timings were 0.163–0.200 ms. Each layer was sampled once in this
experiment. The five scopes cover 39,250 pixels in total. Their
retained full-size native images allocated 42,598,400 bytes.
Three complete matched groups forced the original commands in
warm-up before the live comparison.

| Setting | Complete GPU frames / frames with hit | Guest FPS | Guest p50 / p95 / p99 | Guest 1% low | Board color GPU p50 | GPU union p50 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Off first | 27 / 0 | 1.175 | 850.0 / 873.0 / 883.4 ms | 1.132 FPS | 392.561 ms | 842.609 ms |
| Live cache | 26 / 26 | 1.196 | 833.8 / 864.5 / 867.8 ms | 1.152 FPS | 375.031 ms | 822.972 ms |
| Off again | 27 / 0 | 1.176 | 850.1 / 867.4 / 886.0 ms | 1.129 FPS | 392.970 ms | 842.243 ms |

Zero-transfer mode 2 stayed fixed across windows. The enabled
path replaced 24 indexed draws in each complete frame, in three
validated ranges. Lookups compared 948,472 geometry bytes and
used 1.295 ms p50 per frame. Neither control logged a replacement.
Board color saved 17.5–17.9 ms relative to the controls, and the
whole-frame GPU median fell 19.3–19.6 ms. SurfaceFlinger cadence
was 1.174, 1.200 and 1.177 FPS. The stills showed matching cabinet
crops. Playfield images reflect different animation times.

After the timing, the 60 ms D-pad pulses moved the cursor from
(5,4) to (4,4) to (4,3). Frame 640 was the last live replacement.
Frames 641–649 restored all guest draws, logged 112 key misses
per frame and compared zero geometry bytes. This proves fallback
on the captured state change. The cache used exact original
projection and fragment constants in its matched windows.
Scaling coverage will require smaller retained images and a
renderer that can consume the changing scene inputs verified
in Run 72. The active result remains about 1.20 FPS.

The native build, 64 Android unit tests and portable scene test
passed. Both original save hashes matched. The Adreno 610 game
stopped with its display off at 100% and 25.9°C. The Xiaomi USB
device remained awake as requested with its game stopped at
50% and 30.2°C. The APK, exact SDK patch, route, parity and
timing evidence are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-73b-discovered-eight-draw-layer`.

## Cropped native Hardware Crack layers

Run 74 recorded the guest draw stream into a full-size 1280×368 native
2× scratch target. It copied color, depth and stencil into a sampled image
pair sized to the conservative draw bounds. The merge uses the rectangle
origin to read the cropped samples at the original framebuffer coordinates.
The scratch target is released after the capture fence. [Vulkan image copy](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdCopyImage.html)

Four layers passed the full 942,080-sample color, depth and stencil
comparison with zero mismatches. The matched full-size images would have
retained 34,078,720 bytes. The cropped images retained 1,306,624 bytes,
a 96.17% reduction. The once-per-layer copy took 0.012–0.119 ms. The isolated
native merge took 0.194–0.297 ms across the four layers.

| Same-process window | Complete GPU frames | GPU p50 / p95 | Board color p50 | Guest FPS | Guest frame p50 / p95 / p99 | Guest 1% low |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Off first | 27 | 904.138 / 950.060 ms | 446.367 ms | 1.109 | 885.531 / 952.110 / 964.928 ms | 1.036 FPS |
| On | 21 | 883.869 / 944.210 ms | 431.447 ms | 1.107 | 899.765 / 967.055 / 1002.372 ms | 0.998 FPS |
| Off repeat | 22 | 903.948 / 969.361 ms | 457.296 ms | 1.091 | 917.675 / 1016.778 / 1706.460 ms | 0.586 FPS |

The enabled window replaced eight draws at the median and matched at least
once in all 21 measured frames. The control windows matched zero times.
The test establishes smaller retained allocations and roughly 20 ms lower
median GPU frame time with the cache active. The three windows delivered
approximately 1.1 FPS. Run 73b had a higher live hit count on a different
cold launch, so its frame timing is a separate comparison.

The 60 ms left and up D-pad presses moved the guest cursor from (5,4) to
(4,4) to (4,3). Frame 640 was the last matching frame. Frames 641–650 used
the original draw stream. The native build, 64 Android unit tests and scene
CTest passed. Both original save hashes matched. Adreno 610 stopped with
the display off at 100% and 26.1°C.

[Run 74 data and fallback report](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-74-cropped-board-layer/cropped-board-layer.json) · [Incremental SDK patch](../patches/rexglue-android-hwc-cropped-layer.patch)

## Implemented instrumentation

The additional attribution is implemented by:

```text
patches/rexglue-android-present-attribution.patch
```

It is an incremental patch to apply after
`rexglue-android-present-phase-trace.patch`. It adds at most one bounded
`event=paint` record per paint while phase tracing is enabled, with these fields:

```text
paint_index
swapchain_generation / selected_vk_present_mode
swapchain_is_fifo
swapchain_extent / actual_image_count / acquired_image
acquire_result / acquire_us
paint_submission / completed_submission_before_present
present_fence_signaled_before_present
final_submit_us / final_submit_result
present_result / present_us
consecutive_suboptimal_count
```

The three highest-value fields are:

1. steady-state `vkAcquireNextImageKHR` result, duration and image index;
2. final-paint fence status immediately before present;
3. consecutive `VK_SUBOPTIMAL_KHR` count with swapchain and surface extents.

The existing `stage=present_wait` log remains rate-limited; the new
`event=paint` line is the authoritative per-paint attribution for short
diagnostic captures.

## Fix decision tree

- If the paint fence is signaled, acquire is short and present remains over
  roughly 100 ms, try a default-off, bounded swapchain rebuild after several
  consecutive suboptimal presents. Never rebuild every frame.
- If the paint fence is not signaled and submit/present rise together, optimize
  one audited transfer mode or duplicate ownership transfer. Do not globally
  remove transfer, resolve or depth/stencil work.
- If acquire is the long interval, investigate swapchain image ownership and
  SurfaceFlinger instead of guest draw translation.
- Keep the three-frame fence. Its measured wait is about 28 us p50 and is not
  the current floor.

## Acceptance

- Use the same scene, resolution, swapchain mode and cold-start PID for at
  least three runs.
- Every frame must attribute time to acquire, final submit, present and fence
  status with no missing fields.
- Trace overhead must remain below about 2% and must not change image content,
  present count or guest tick cadence.
- A GPU-queue fix must reduce `submit_us` and `present_api_us` p50 by at least
  20% without breaking image, input, save or guest logic.
- A compositor fix must eliminate persistent suboptimal presents or keep any
  rebuild bounded and non-looping.
- The playable gate remains frame interval p50 at or below 33.3 ms with p95,
  GPU busy, present API, memory pressure, swapchain generation and temperature
  recorded.

Device preflight was 100 percent / 21.8 C. Completion was verified at 100
percent / 23.6 C, `mWakefulness=Asleep`, `mStayOn=false`, no held display
suspend blocker, no game process, and diagnostic properties restored to
`phase_trace=0`, `draw_ablation=off`, `android_present_mode=inline`.

The initial audit was read-only. The subsequent incremental diagnostics patch
changed only the external SDK presenter and phase-trace files. No `game/` data
was modified.
