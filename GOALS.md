# Release target

Godot owns the client lifecycle, presentation and interfaces. The original
gameplay runtime remains authoritative. Use the native build described below
as the visual and gameplay reference during integration. The Godot build must
meet the same Windows and Android performance targets. See the
[Godot client architecture](docs/GODOT_CLIENT_ARCHITECTURE.md).

This branch now has one product target: a playable native **Windows PC** build
and a playable native **Android** build of the Xbox 360/XBLA version of Dead
Space Ignition.

The declared PC target is stable 60 FPS. The declared Android tablet target is
stable 30 FPS without exceeding the 45 C safety limit or draining faster than
the device can sustain. 60 FPS on Android is an optional device-specific
stretch target. Performance is measured after functionality is complete; it is
not inferred from menus, loading screens or a black surface.

## Android distribution and GPU compatibility

The same Android release APK must run on supported Qualcomm Snapdragon
(Adreno) and MediaTek Dimensity devices using Android's system Vulkan loader and
the device manufacturer's Vulkan driver. Keep third-party Vulkan drivers and
their loaders confined to archived experiments.

Keep the shared Vulkan rendering path usable on both device families.
Qualcomm-specific optimizations may take priority. Enable each fast path only
when its required extensions, features, formats and sample counts are available
on the actual device. When a condition fails, use the shared path and preserve
rendering and gameplay behavior.

Read the saved local graphics preferences at each cold game launch. Default
each optimization to **Auto**. Give independently supported optimizations
separate **Auto**, **Off** and **On when supported** controls in the Android
launcher's graphics settings. Apply changes on the next cold game launch.

Evaluate Vulkan and scene requirements before activating any fast path, including
one manually enabled in the launcher. Off always selects the shared path for
that optimization. Missing or invalid preferences use Auto. When an enabled
optimization falls back, show its effective state and the reason in the
launcher or diagnostics.

Before release, verify the same signed candidate on at least one representative
Snapdragon device and one representative Dimensity device, each with its stock
driver. Run the functional gate on both, including the three minigames, movie
and subtitle playback, save and load, and suspend and resume. Verify the
default Auto behavior, the shared path with Qualcomm-only optimizations
disabled, and a manual enable request when the required capabilities are
absent. Verify that preferences survive a cold relaunch. Record the device,
SoC, GPU, Android version, Vulkan driver and effective rendering options. The
declared Adreno 610 tablet remains the 30 FPS performance target. Record
Dimensity compatibility and measured performance separately.

### Quality presets and online preflight

Keep a local graphics choice on Windows and Android. Provide an optimized
original-appearance mode and a stock fallback. Keep the installed original
assets, camera, transforms, materials, lighting, blending, HUD layout, animation
and transitions. Keep input, simulation, networking, scoring and saves on the
same original game code. Either room seat can use either graphics mode.

Expose a host-owned scene state for each original simulation update, with current
world-space geometry, game state and lifecycle identity. Keep the rendering
backend replaceable so the same scene data can drive a narrow native renderer or
an engine evaluated with the same physical workload. Qualify takeover by a
committed host frame and close the covered original draw and transfer paths.
Use the system media path for fixed cinematics and timed subtitles; retain the
original start, skip, and completion events for scene handoff.

Start with Hardware Crack Act 13 on the Adreno 610 stock driver. Reuse original
rendered layers or original geometry and materials, eliminate verified redundant
draws, transfers, resolves and submissions, and preserve live lighting, effects
and animation. The original scene must retain both emitters, full beam paths and
their direction, mirror rotation, receiver feedback, cursor, tool inventory,
power and result transitions. Flat board probes remain in the diagnostics.

Compare lossless output at the same resolution, game state and animation instant.
Record the reference and candidate pipeline, frame identity and pixel differences.
Check color, depth and stencil at shared attachment boundaries when the optimization
affects them. Verify unchanged simulation and the complete input, completion and
save route, then measure displayed intervals and game-step throughput in a
separate timing run. Qualify Android for steady 30 FPS, Windows for improved 1×
cadence, and both for mixed graphics modes in network rooms. Apply the same
criteria to System Override and Trace Route. Guard each replacement by the
observed scene and required renderer capabilities. Preserve the stock path during
transitions and on unsupported devices. Qualify against stock Qualcomm and
MediaTek drivers.

Offer a local representative gameplay check before creating or joining a room.
Measure after warm-up using a repeatable active route, real displayed frame
intervals, and actual game-step progress. Report loading separately. Recommend
the highest tested preset that meets the frame budget and show a very poor
experience warning when every available tested preset falls short severely.
Keep the choice with each player and let them continue with the warning.
Measure room connectivity and jitter separately. Cache a result only for the
same active scene, build, driver and effective graphics configuration. A short
screening result still requires full performance qualification.

During online play, each device should keep presenting its own scene and room
overlay while it awaits paired input. Keep game steps synchronized, including
pause and countdown release. Report actual display cadence, newly delivered
game frames, and the shared rate of completed game steps separately. A repeated
game state counts toward display cadence only. Pair Windows display timestamps
with native submissions and record window focus so display losses can be
investigated separately from delays in the shared simulation.

[Workload and early warning calibration](out/performance-reset-20261121/acceptance-routes.md#联机前短测与最低画质)

## Xbox 360 dual-platform decision (2026-11-20)

Use the Xbox 360 title, assets and runtime as the shared basis for Windows and
Android. Preserve the PS3 runs as comparative evidence. The Windows acceptance
run uses 1x internal resolution and targets stable 60 FPS in all three minigames,
including Trace Route impacts and active System Override battles. Qualify 4K separately. On the Adreno 610
tablet, prioritize a closed-loop Hardware Crack host renderer with live guest
input, completion, retry, save progression and scene-local fallback. Measure
actual interactive frame cadence against 33.3 ms before expanding coverage.
The current estimate is 2–3 engineering weeks for that Android gate and 10–16
weeks for the complete dual-platform optimization, subject to measured results.

### Android movie scheduling trial (2026-11-22)

An isolated same-APK comparison on the Adreno 610 replayed the full subtitled
`Comic1_2.mp4`. Waiting for each guest GPU submission to retire and yielding for
32 ms while the movie owns the display raised actual movie-layer cadence from
10.888 to 22.202 FPS and reduced display p99 from 813.051 to 189.325 ms. Decoder
drops fell from 259 to zero and subtitle delay p95 from 500 to 90 ms. Both arms
reached native movie cleanup and resumed guest Vulkan output. Gameplay cadence,
movie transitions across the campaign, and sustained dual-platform acceptance
remain open. [Physical comparison](docs/ANDROID_MOVIE_GPU_SCHEDULING_20261122.md)

On a subsequent same-signed-APK cold comparison, 32 and 64 ms post-fence
idle delivered 22.419 and 22.627 movie-layer FPS. The 64 ms arm improved
p95 from 122.502 to 100.214 ms and increased p99 from 178.224 to 200.485 ms.
Both completed native handoff and displayed all 25 subtitle cues. Keep
32 ms as the reference for tail improvements. The original test APK,
the saved profiles and screen-off state were verified after the trial.
[32/64 ms device comparison](docs/ANDROID_MOVIE_GPU_SCHEDULING_20261122.md#同签名包复测-32-和-64-ms)

The subtitle stripe persisted at two held movie frames with caption elevation
changed to zero during playback and with caption alpha zero. A new
cold-start build left elevation at zero from creation. Both matching
movie frames retained their captions and lost the stripe. Stock-driver
readbacks located the black rows in the Activity window buffer, outside
the new hardware composition crop. The app source removes the elevation
and retains the caption background and front ordering. The isolated
one-line signed build confirmed the same visual correction in two
uninterrupted playback samples, with all 25 cues and natural movie handoff.
Movie-layer display was 22.311 FPS with a 178.223 ms p99.
[Cold-start and uninterrupted comparison](docs/ANDROID_MOVIE_GPU_SCHEDULING_20261122.md#从创建时取消字幕高度)

The launcher now passes a saved movie GPU policy to the supporting native
runtime at cold start. On the qualified stock Adreno 610, Auto and Off in two
processes of the same signed test APK measured 22.138 and 11.875 displayed FPS,
with p99 intervals of 189.340 and 779.614 ms. Decoder drops were 0 and 133.
Both runs showed all 25 captions and completed the original Vulkan handoff.
The package, local settings and six save hashes were verified after restoration.
[Cold launcher comparison](out/performance-reset-20261121/android-movie-launcher-policy/comparison.json)

The earlier flat-caption APK reached a real System Override battle after natural movie
completion, with touch-driven virus movement and 73 actual displayed frames
over a 42.246-second active window. Adreno 610 delivered 1.704 FPS with a
935.568 ms p99. Reported buffer-ready-to-display p95 was 16.683 ms, so the
primary delay in this sample precedes buffer readiness. The short battle
sample leaves the 30 FPS and sustained-acceptance gates open.
The timed repeat recorded eight complete Vulkan GPU frames with a 609.741 ms
median, including a 239.380 ms combined attachment ownership median. The
per-frame remainder after those two ownership categories had a 370.222 ms
median, so reaching 33.33 ms requires a broader change to guest frame production.

On the same signed APK and isolated checkpoint, System Override accepted both
native 2× and aliased 4× direct resolves after all 16 strip comparisons matched
the original pixel data. The short battle's split color resolve p50 fell from
54.232 to 8.782 ms and whole GPU p50 fell from 609.741 to 569.491 ms. Displayed
cadence was 1.846 FPS with a 790.767 ms p99, compared with 1.743 FPS and a
634.865 ms p99 on the preceding control. Keep the candidate opt-in pending
repeatable frame-tail and gameplay coverage. [Android evidence](docs/ANDROID_MOVIE_GPU_SCHEDULING_20261122.md#system-override-直接-resolve-真机试验)

A subsequent off/on/off comparison in one touch-driven System Override battle
measured split color resolve p50 of 55.263, 8.559 and 54.893 ms. Whole GPU p50
was 608.142, 552.192 and 600.563 ms, with six complete timestamped frames per
window. The enabled window displayed 1.891 FPS. A separately built Mesa Turnip
driver loaded on the same tablet and created a Vulkan device with stencil
export enabled in an isolated diagnostic. The gameplay, power and sustained
release gates remain open.

An isolated signed gameplay build selected Turnip and enabled stencil export
on the tablet. Its title background failed the rendering gate. Same-APK
startup readback localized the black central sample to the guest swap texture
before gamma correction and final presentation. Stock produced visible title
content in the same route. The Turnip experiment is closed and archived.
[Driver comparison](docs/ANDROID_TURNIP_GAMEPLAY_20261122.md)

### Windows Act 13 save and cold Continue (2026-11-22)

The D3D12 1× audio-observer build completed the original `Hack_1_3.crack` using
its native scripted controller and an isolated checkpoint. The title unlocked
achievement `0000000B`, wrote a new 2,048-byte `vt3_save.bin`, reopened it, and
advanced to `Comic1_4.bik`. A fresh process used the exact saved profile and
reached `Hack_1_5.crack` through Continue. Both processes exited cleanly and
preserved the seed profiles. [Save and cold Continue evidence](out/performance-reset-20261121/windows-act13-scripted-route/windows-act13-save-cold-proof.json)

A separate observation followed `Comic1_3.bik` through `HCManual1.bik` into
the original playable board. Across 290 audio samples, the underrun counter
increment was zero. The display trace had incomplete Present coverage, and
audio/video synchronization and the full campaign remain open.
[Movie and board recording](out/performance-reset-20261121/windows-act13-save-and-reload-live-v2/campaign-report.json)

Independent Windows process audio and foreground window capture measured the
original 80.208-second `Comic1_3.bik`. Continue opened `HCManual1.bik` after
80.201 seconds. Nineteen soundtrack anchors and decoded image content
aligned over 4.625–76.000 seconds of the film. Five distinct composited
scene cuts led the software audio capture clock by a bounded 22–95 ms.
The title's audio underrun count remained unchanged across the matched span.
Physical-output timing and the rest of the Bink sequence remain open.
[Windows Bink A/V capture](out/performance-reset-20261121/windows-bink-av-sync/act13-finer-capture/av-sync.json)

The same Windows runtime tested the existing four-frame audio queue setting
against its eight-frame default. The audio observer's median queue latency
fell from 42.362 to 21.024 ms. The median signed video-sample-minus-audio
offset changed from −31.918 to +2.859 ms. Five shared scene-cut brackets
also moved closer to the corresponding audio clock, with zero additional
underruns in both aligned movie spans. Keep four frames as an isolated
candidate pending sustained gameplay and full-sequence audio verification.
[Windows APU queue comparison](out/performance-reset-20261121/windows-bink-av-sync/queue-comparison.json)

The four-frame queue was then used in three foreground gameplay replays.
Trace Route (21.30 s), System Override (21.33 s), and Hardware Crack
(18.24 s) each had zero observed underruns and zero process-audio
discontinuities. The game wrote a new 2,048-byte save in Hardware Crack. Its
exact SHA-256 matched the save in an independent cold process that advanced
through `Comic1_4.bik` to `Hack_1_5.crack`. These replays have incomplete
display correlation. The four-frame option remains an isolated candidate for
sustained gameplay and full-sequence audio verification.
[Cold Continue proof](out/performance-reset-20261121/windows-apu-gameplay/queue4-save-continue.json)

### Windows Trace Route queue and producer (2026-11-22)

An isolated Trace Route replay compared the original DXGI queue with maximum
frame latency one at the same 160 Hz output. At 91–100 seconds, native
submission fell to 40.444 and 47.667 calls/s. The respective P99 submission
gaps were 34.457 and 34.303 ms. Display coverage was complete for the
control and missed one of 429 submissions with maximum frame latency one.
Keep the original queue while addressing the upstream production stalls.
[Trace Route queue comparison](out/performance-reset-20261121/windows-d3d12-candidates/guest-producer/dxgi-queue-depth/trace-route-dxgi-depth-comparison.json)

A fresh control replay with callback timing produced 495 game-frame
publications and 495 native Presents from 91 to 100 seconds. Publication
P99 was 33.881 ms. In the 29 consecutive-publication gaps over 33 ms, the
publisher's ring-parse intervals occupied 33.390 ms at the median. The
recorded submission-fence intervals had zero overlap. This probe includes
work and internal waits in the ring-parse stage. The per-command PM4
timing stream requires the separate instrumented runtime.
[Producer cadence](out/performance-reset-20261121/windows-d3d12-candidates/guest-producer/dxgi-queue-depth/trace-route-producer-diagnostic.json)

On the same Windows host, restricting the game to one L3 domain reduced
native Present throughput in both shared foreground Trace Route windows.
At 76–81.8 seconds, default / one L3 / default repeated measured
59.483 / 53.448 / 58.793 calls per second. At 100.02–106 seconds the rates
were 42.809 / 37.124 / 43.645. Live readbacks bracketed both windows after
the affinity change. Display matching was incomplete for several arms, so
this decision uses the native DXGI Present records.
Keep normal Windows CPU scheduling. [CPU-locality comparison](out/performance-reset-20261121/windows-trace-cpu-locality/comparison.json)

### Hardware Crack continuation (2026-11-20)

The Act 13 tile planner now has an isolated CPU optimization candidate that
preserves the reference draw matches, ordered rectangles and full-strip
fallback. On the Adreno 610 tablet, replaying three recorded draw-stream pairs
reduced the planning median from 1.79–1.85 to 1.22 ms for two idle cases and
from 0.799 to 0.017 ms for a full-strip fallback. Native color, depth and
stencil readbacks found changes in 1,145 of 1,840 tiles during a real D-pad
move. Changed draws with verified projected bounds already covered 1,311
tiles. Reducing the GPU work for gameplay remains the priority.
[Planner timings](out/performance-reset-20261121/android-board-segment2-fast-plan/tablet-planner-timing.json)
· [Native attachment changes](out/performance-reset-20261121/android-board-segment2-fast-plan/motion-footprint.json)

The signed diagnostic used the stock Adreno driver and verified 16 retired
samples across a D-pad move down and back. Every sampled color, depth and
stencil position matched the original. The 15 paired CPU observations reduced
the median from 5.577 to 1.896 ms for local plans and from 4.131 to 0.228 ms for
full-strip fallback. The diagnostic times both planners on the same input
within one process. Full-frame cadence still requires its own trial.
[Live CPU and GPU verification](out/performance-reset-20261121/android-act13-seg2-fast-plan-live/verified-fast-plan.json)

The stock Adreno 610 ran six interleaved lower-strip depth-prepass and
ordinary replays on the same 115 opaque Act 13 draws in frame 570. All
942,080 native color, depth and stencil positions matched. The depth
prepass increased median GPU time from 11.939 to 12.547 ms. Each of the
three paired comparisons was slower by 0.605–1.119 ms. Retain ordinary
rendering for this lower group. The upper-strip suffix and whole-frame
gameplay cadence require separate measurements.
[Same-input GPU timing](out/performance-reset-20261121/android-act13-board-depth-prime-local-v4-live/lower-prime-gpu-cost.json)

The upper-strip shadow test tightened the scissors on 51 high-cost
draws per full replay. Sixteen native captures across two real D-pad moves
matched their original color, depth and stencil. Nine full replays showed
a median paired GPU increase of 0.525 ms, so the ordinary scissors remain.
Separately, a conservative sample-box prototype on prepacked real input
removed 45.0–48.8% of the measured family's triangles in 2.50–2.80 ms
median CPU time on the tablet. It retained every triangle kept by the
double-precision offline oracle. Live admission, index uploads, GPU cost
and exact attachments need a same-input replay before enabling it.
[Upper-strip comparison](out/performance-reset-20261121/android-act13-seg2-tight-scissor-live/verified-tight-scissor.json)
· [ARM64 triangle benchmark](out/performance-reset-20261121/android-board-segment2-tight-scissor/triangle-tablet-timing.json)

Live Group A compaction ran on standard 2× samples with stock Adreno Vulkan.
Sixteen retired captures across two D-pad moves matched 942,080 color,
depth and stencil positions per sample. In the 11 full replays it removed
a median 62,681 triangles across 80 changed draws. The paired GPU change
was −0.419 ms at the median. Decode, projection, mapped index copy and
flush added 9.718 ms CPU at the median. All 11 serial estimates increased,
with a median increase of 9.709 ms. Keep the original index buffers for
this path.
[Live index comparison](out/performance-reset-20261121/android-act13-seg2-index-compaction-live/verified-index-compaction.json)

The Act 13 attachment-clear A/B/A actually moved two stencil clears per
frame into the attachment load operation. The same input plan measured
15.042, 15.110 and 15.125 ms for the target depth-transfer family. Display
cadence was 1.578, 1.461 and 1.459 FPS. Keep explicit clearing for this
family. The timed process's driver-path log aged out before collection.
Five ordered historical frames also show every one of the 2,048 depth
tiles being read after each of the two initializations. The first
consumer only marks the start of that coverage. Eliminating an
initialization needs proof of which 4× samples the intervening
depth/stencil rectangle actually overwrites.
[Stencil clear A/B/A](out/performance-reset-20261121/android-act13-generic-stencil-load-aba/generic-stencil-load-aba.json)
· [Ordered depth consumers](out/performance-reset-20261121/android-generic-ownership-batch-probe/depth-full-copy-consumers.json)

The corrected stride-seven diagnostic captured eight original rectangles
on stock Adreno Vulkan and verified complete ordered frames. The two
`00304000` draws export a 320×176-pixel rectangle on a 320×2,048 target.
Even allowing two pixels of projection padding, the rectangle can
intersect only 184 of 2,048 tiles. The `00302000` rectangle can intersect
only 48 tiles on its own target. Keep the full source copies pending a
physical sample proof for any proposed partial omission. The recorded
coordinates exclude a whole-copy omission based on the rectangle.
[Native rectangle footprint](out/performance-reset-20261121/android-act13-generic-depth-rectangles-v2/depth-rectangle-envelope.json)

The stock Adreno 610 exposes core multiview with six views and no
independent per-view viewport/scissor path. In one complete native frame,
all 346 upper/lower draw pairs retained the same pipeline, bound index
ranges and texture generations. All 346 used different viewports and
scissors. An exact paired replay that shares fixed-function raster state
does not qualify on this device. Across 152 complete board frames, the
GPU spent 678–691 ms per frame at the window medians. Uncovered time
between submissions was about 0.067 ms. The measured GPU work outside
board color and paired ownership alone was approximately 250 ms.
[Stock capabilities, draw pairs and GPU accounting](out/performance-reset-20261121/android-board-submit-budget/verified-render-budget.json)

A signed observer on the original driver joined 27 complete live board
frames, frames 566–592, to all their per-resource render-pass closure
records. The frame median was 33 barrier closures, 26 with only guest
shared-memory buffers. In those frames, 692 barriers ordered previous
shared-memory reads before transfer writes and covered the whole VkBuffer.
No closure used only read-access buffer barriers. Prioritize moving
CPU-owned page uploads before the repeatedly interrupted graphics spans,
with normal page invalidation, shadow sample parity, and fallback intact.
[Per-resource attribution](out/performance-reset-20261121/android-board-submit-budget/verified-barrier-attribution.json)

The automation Android build and cold-run harness now verify the real save,
Act 13 frame gate, live D-pad movement, save hashes, APK restoration and
screen-off cleanup. Direct board ownership and the raw XInput path are linked
to the live scene. Run 98 established the action path: A places and rotates a
mirror, X places a projector, B removes a placed element and Y destroys a fixed
component under state constraints. D-pad moves the cursor. The two observed
receivers are `(3,3)` type 4 and `(1,7)` type 5 and were still inactive after
the first placement probes.

Power initialization briefly crosses negative values, then settles near
`599.983` and falls during play. `active44=0` is not an action gate, event `26`
does not prove success, and the raw `cell_active89` byte is not a success flag.
The next device work is a hint-guided solve requiring receiver activation, a
separate natural failure/retry run, and a real success/progression capture.
Every run must continue through the game frame gate and finish with the screen
off.

A local private leaderboard service now persists stats and local achievements
and strictly parses the observed XAM read/write/flush ABI. The title has been
observed reaching both ByRank and ByXuid stats enumerators. A test-only
candidate response was consumed and rendered as rank 1 with a local gamertag
and a non-empty Time column, while `wire_valid` remains false because the
production provider still needs the correct view/column mapping. The service
is not Xbox LIVE compatible. See
[private leaderboard service](docs/PRIVATE_SERVER_LEADERBOARD_20261120.md),
[XAM adapter](docs/PRIVATE_SERVER_XAM_ADAPTER_20261120.md), and
[candidate device result](docs/PRIVATE_SERVER_LEADERBOARD_CANDIDATE_20261121.md).

Freeze the current Xbox build as a Simplified Chinese machine-translation
preview. Extract source text again from the Xbox resources and retain its
resource and record identities. Deliver a Windows launcher with the repacked
Xbox data, and one standalone Android APK with the data bundled. Enable
Simplified Chinese subtitles by default on both platforms, with subtitle and
language controls in each launcher. Use the requested `mstiffhei-title.ttf`
and `SweiShearSansCJKsc-Regular-story.ttf` aliases for title and story text.
Provide the full-content route and the validated checkpoint without
overwriting player saves. Record which translated text renders in the preview
and preserve it as a functional and performance comparison build.

For performance iterations, build only the runtime or app needed for the
specific test. Save the build hash and measurements with the experiment.
Prepare dual-platform packages when a distribution milestone needs them.

The Adreno 610 depth/stencil ablation returned 937 ms, 1,105 ms, 699 ms and
944 ms GPU p50 across baseline, depth off, depth and stencil off, and restored
windows. Both ablations visibly damaged the board. Preserve the depth/stencil
semantics and prioritize the redundant attachment transfers and board color
work. See [device comparison](docs/ANDROID_DEPTH_STENCIL_ABLATION_20261120.md).

An opt-in SPIRV-Tools pass for two dominant Hardware Crack shader pairs
reduced Adreno 610 same-process GPU p50 from 843.0–844.0 ms to 801.7 ms.
Board color p50 fell from about 375.7 ms to 330.7 ms, with 1.234 FPS
presented. The layout correction is separate. The optimizer remains
opt-in pending interactive and attachment parity checks. The measured
GPU work outside board color was about 465 ms per frame. The host
replacement budget must cover the dependent ownership and output path
as well as board drawing. See [shader and ordering measurements](docs/ANDROID_HWC_SPIRV_OPT_20261120.md).


The same-process output-stack test combined verified direct resolve and the
host compositor. GPU p50 fell from 847–852 ms to 761 ms and presentation
rose from 1.166 to 1.308 FPS. Three combined-path captures, including after
both D-pad moves, matched each capture's CPU reference to within one channel
value. Board color and ownership still dominate. Win 1x ETW analysis places
the pursuit frame-time tail outside the DXGI Present call. See
[output-chain measurements](docs/ANDROID_HWC_OUTPUT_STACK_20261120.md).


The aliased 4x source path validated 1,843,200 texels against the
original resolve. On the same Android board it reduced split resolve
p50 from 20.09 to 8.58 ms over native 2x direct resolve and reduced GPU
p50 from 823.20 to 811.48 ms. Both D-pad moves succeeded with the
additional path on. Windows 1x 60 / uncapped / 60 pacing controls
reached about 60 submissions per second with similar long-frame
statistics and sync interval 1. See [cross-platform measurements](docs/XBOX360_RENDER_PATH_AB_20261120.md).


The 960x540 guest video mode returned through both Xbox video APIs, while
the Act 13 board and the presented texture remained 1280 pixels wide.
The probe was archived and the native SDK restored. On Windows, deferring
primary-buffer-end submissions reduced render packets by about 80%, but
the pursuit 1% low moved from 29.93 to 24.11 FPS in this comparison.
Keep the baseline submissions setting. See
[video mode and submission measurements](docs/XBOX360_VIDEO_MODE_AND_SUBMISSION_AB_20261120.md).


Adreno 610 primary-buffer batching reduced Vulkan submissions from nine
to one per frame, with only 7.8–12.1 ms lower GPU p50 and a slower
present p95. The test hook was archived. Twenty recorded board frames
showed zero exact pre-input layer matches after verified input, even
with no cache capacity limit. The geometry and materials remained
reusable for some groups once motion-dependent constants were isolated.
See [submission and cache coverage](docs/ANDROID_HWC_BATCH_AND_CACHE_COVERAGE_20261120.md).


The Act 13 fragment RGB ablation preserved alpha, depth/stencil and draw
counts in the two dominant translated shaders. It reduced GPU p50 by
103–113 ms against the normally optimized shaders while changing colors.
The board still needed 234 ms and the rest of the GPU work about 465 ms.
The ablation was archived and removed from the SDK. See
[fragment RGB measurements](docs/ANDROID_HWC_FRAGMENT_RGB_ABLATION_20261120.md).


The Adreno 610 unsigned-texture specialization qualified 312 board draws
per frame and reduced the static sample branches in the two targeted
fragment modules, but delivered no repeatable GPU or presentation gain.
Windows 1x VSync on / off / on at a 60 FPS limit produced matching
approximately 20 ms DXGI p95 intervals. Preserve both defaults. See the
[Android result](docs/ANDROID_HWC_UNSIGNED_TEXTURE_SHADER_20261120.md)
and [Windows result](docs/XBOX360_VIDEO_MODE_AND_SUBMISSION_AB_20261120.md).


On Adreno 610 Act 13, direct 2x/4x resolve, host final composition,
optimized SPIR-V and independent zero-transfer clears together reduced
GPU p50 from 886.87–890.63 ms to 713.27 ms and raised presentation from
1.107–1.124 to 1.380 FPS. The run verified renderer fallback, D-pad,
pause and resume. Failure, retry and level progression remain open.
Board color still accounts for about 360 ms. See
[combined measurements](docs/ANDROID_HWC_COMBINED_LIFECYCLE_20261120.md).

On the same board, pairing the proven 4x color/depth clears reduced
six clear calls per frame to three. The GPU p50 improved by 4–6 ms
with less than 1% difference in presentation rate. Keep the
independent clears for this fallback path.

Optimizing the Vulkan ownership-transfer shaders exercised 48 pipelines
and 110 transfer batches per frame on Adreno 610 Act 13. The ownership
median fell by about 2.5 ms but full GPU p50 stayed at 840 ms.
Historical traces show that stencil conversion covers about 40% of
recorded transfer tile ranges, with little same-format same-sample scope
for a native copy. The optimization probe was removed. See
[transfer-shader measurements](docs/ANDROID_HWC_TRANSFER_SHADER_20261120.md).

The frozen Windows preview loaded the same Act 13 checkpoint at 1x.
The 42.5-second verified board window had 59.88 DXGI presents per second,
20.40 ms p95 and 30.50 FPS 1% low. Stable 60 FPS and functional
transition coverage remain open. See
[Windows board capture](docs/XBOX360_VIDEO_MODE_AND_SUBMISSION_AB_20261120.md).

The Act 13 resolve-lifetime audit found four full-layout guest outputs that
were rewritten before any recorded texture draw read them. The copies span
submission boundaries and include clear and alias side effects, so they are
only a bounded elision candidate. The combined path's entire split-resolve
stage is 8.69 ms, limiting the possible gain.

The Act 13 rectangle audit recorded 11-12 matching rectangle draws in each of
102 steady frames. Six of the payloads repeat exactly per frame, but texture
bindings and constants are not all covered. This family is a small fraction of
the roughly 1,300 raster entries. Rectangle dispatch batching ranks below board
fragment work, attachment movement and host replacement.

The current continuation summary and priority order are in
[the 2026-11-20 handoff](docs/HANDOFF_20261120.md).

## Android continuation after the 2026-11-19 handoff

The Android profiling references, tested device capabilities, and experiment
priorities are in the [Android Vulkan optimization reference](docs/ANDROID_VULKAN_OPTIMIZATION_REFERENCES_20261120.md).

The Android launcher restores the local unlock marker from the same user root
as the staged PC checkpoint. The save bridge now queues real overlapped
content mounts. A cold Android process enumerated `SaveGame`, opened
`savedrive:\vt3_save.bin`, offered Continue and selected
`HardwareCrack\Hack_1_3.crack`. The first Hardware Crack SHADOW gate now
accepts the level path through the same callback argument as the level identity
trace. The visible Act 13 guest board delivered 1.17 FPS, with p50/p95 frame
intervals of 846.5/902.2 ms over 28.98 seconds. Its level publication and scene
link bypass the presumed shared container. A follow-up cold run verified the
direct campaign loader, the input scene and the board update owner, then
published a live 10x8 SHADOW snapshot with increasing epochs. The next
milestone is measured draw-family coverage and fallback for that scene.

See [Android save flow and cold-start A/B](docs/ANDROID_SAVEFLOW_OPCODE22_20261119.md).
Three same-process Act 13 comparisons found no throughput gain from narrowing
transfer render areas, using attachment load clears or narrowing EDRAM
ownership by scissor rows. The variants were removed. The ordered Act 13
capture includes a frame with 1,168 matched draw candidates, 132 transfer
groups and 30 resolve events. Hardware timestamps across 15 complete frames
measure 839.4 ms p50 for the union of guest command-buffer intervals and
337.0 ms p50 for the closing guest submission alone. A later run measured
496.9 ms p50 in the remaining draw path, 249.7 ms in draw-path ownership
transfers, 84.7 ms in resolves, and 3.4 ms in refresh work. See
[Android Vulkan timing and Act 13 A/B](docs/ANDROID_PRESENT_253MS_AUDIT_20261119.md).
Separating the draw paths identified the 2x-MSAA color pass at 393.2 ms p50.
The measured frame emitted the same 285 ordered draw tuples for the upper
and lower strips. The guest-only render-area A/B found no throughput gain and
was removed.
The next ordered capture matched CPU-visible vertex/index data and referenced
constants, but all 273 upper/lower pairs had different viewport/window
register digests and an intervening copy resolve. Coalescing the strips
requires validation of transforms and resolve order. The Hardware Crack
snapshot now reads the occupied range of the column-major pointer table once
when it is contiguous, with per-cell pointer fallback and epoch validation.
Two subsequent complete captures verified the two strips replay the same
physical PM4 draw packets. The loaded board owner recurs in `0x82480E38`.
The dominant replay buffer matches 225/226 and 229/230 packet shapes at
fixed offsets from the same observed writer site. The primary ring now
links every Act 13 board color draw in three complete frames to an earlier
dispatch. The corrected descriptor probe also matched all 724 board color
draws in frame 505. Run 32 linked all 1,402 board color draws in two
complete frames from inline recorder `0x82113C78` to owner scope,
submission and GPU consumption. The same owner scope covered hundreds of
other draws. The Android Vulkan per-draw SHADOW classifier matched all
1,446 board color draws in run 34's two complete frames and selected none
of the other 1,427 draws. The next replacement gate is a host image
comparison and real gameplay revocation with transfer and resolve order
preserved.
A same-process 30-second-window point-filter trial changed a median of 604
draws per frame. The three SurfaceFlinger results were 1.190, 1.135 and
1.163 FPS. The original sampling path was restored.
Run 35 fused five single-sample color resolves per board frame. It saved
about 5 ms of GPU resolve time and produced 1.146, 1.104 and 1.104 FPS
across the three timed windows. The experiment was removed from the
baseline build. The main two-sample board color and ownership paths
still accounted for about 440 and 250 ms per frame in the enabled window.
Run 39 verified native scissor bounds on the five dominant vertex
programs. All 586 checked draws agreed with the interpreter and 247
fell outside their active scissor in the complete frame. Estimation
cost 18.6 ms compared with 707.6 ms for the same interpreter work.
Run 40 skipped a median of 248 verified off-scissor board draws per
frame. SurfaceFlinger measured 1.200, 1.289 and 1.165 FPS in the off,
on and repeat off windows. The frame-interval median improved from
846.5 to 835.3 ms with the experiment enabled. The same board and
60 ms D-pad steps remained visible. The patch is default-off.
Even after subtracting the measured board color and ownership phases
per frame, about 212 ms of median GPU work remains. Measure the
remaining guest dependencies and host replacement path against the
33.3 ms frame budget. Run 41 measured 112.3 ms p50 for ownership batches
touching the board attachment pair and 53.7 ms p50 for the split color
resolves. The rest of the GPU timeline after these and board color
shading measured 295.7 ms p50. Three complete ordered frames each showed
four depth-to-stencil transfer groups with a fully cleared source span.
Run 42 reproduced the proof live and skipped 32 Vulkan draws per
frame. End-to-end frame time showed no gain, so the baseline was
restored. The guest update counter advanced about 4.4 times per second.
Prioritize host board rendering with a precise lease and observed
guest fallback, then measure both visible frame time and guest update
cadence.
The direct loader publishes through the normal SHADOW ticket lifecycle.
Runs 46–47 accepted delayed Android frame receipts against their exact
offers. Run 48 linked the split color resolve output to a full-window
composition draw outside the board SHADOW scope. Run 49 fixed a stale
Android window crash, recreated the Vulkan surface in the same game
process and accepted a generation-4 board frame after focus revocation.
Its pre-pause guest window measured 1.220 FPS. Host replacement must
preserve the composition inputs and prove sustained cadence and gameplay
transitions.
Run 50 mapped the two final copies to disjoint rows covering all
921,600 texels of the compositor's board input. The compositor samples
that texture at both the original and a displaced UV. The trace also
found 4x owners behind two same-shaped 2x guest requests in each complete
frame. A direct copy guard must check the actual attachment sample count
and ownership span.
Run 51b fused six native 2x copies per board frame after checking
5,529,600 texels against the original tiled output on the device.
Split resolve p50 fell from 53.46 to 20.22 ms and returned to 53.43 ms.
The corresponding SurfaceFlinger results were 1.188, 1.208 and 1.160 FPS.
Board color and ownership transfers still took 385.5 and 110.7 ms p50
in the enabled window. The fused path stays opt-in.
Run 52c captured the compositor inputs and output during the opening
cover transition and on the open board. The complete host replay
matched more than 99.98% of pixels exactly, with a maximum channel
delta of 1 in both frames. The four-sample prototype also matched to
within one channel value under the captured zero-distortion and color
constants. Run 52c used the guest compositor for the device captures.
Run 53 adds an opt-in live host compositor for the verified draw.
The host and guest GPU captures matched their own independent replay
within one channel value across the full image. The final compositor
GPU interval measured 56.82, 2.86 and 56.65 ms p50 across the
guest, host and guest windows. The visible frame rates were 1.153,
1.182 and 1.118 FPS. The 2x board color pass still took 422.2 ms
p50 with the host compositor. Returning to the guest path in the
same process preserved 60 ms D-pad input.
Run 54 verified the same input while the live host compositor was
active. Four steady-board captures reproduced dense composition with
80% pixel reuse between idle frames and about 37% after each direction
change at 16×16 tile granularity. The comparison reads completed guest
textures. A separate run 39 trace audit matched the full-frame Y bounds
of 331 repeated strip packet pairs after compensating the 352-pixel
origin shift. The major color-pass replacement still needs exact input,
depth, stencil and resolve coverage.
Run 55 tried the same conservative scissor proof before graphics
pipeline and descriptor preparation. It saved a median of 256 draw
preparations per frame, while the steady presentation stayed around
1.2 FPS and the board color pass remained around 380 ms GPU p50.
Both early and late culling remain opt-in.
Run 58 replaced a median of six proven cleared-source 2x-to-4x
board transfers with native clears. On Adreno 610, board ownership
GPU p50 was 112.5, 95.5 and 113.1 ms across the observe, enable and
observe windows. The board color pass remained about 406 ms and
overall throughput about 1.14 FPS. The replacement stays opt-in.
The Android touch D-pad now reaches the guest through XInput. Real left
and up touches moved the Act 13 cursor by one grid cell each with both
analog axes neutral. The new release policy held short touches for guest
readback with a deadline. A cold run validated nominal 60 ms touches on
the same board, at 1.195 FPS and 857.6 ms p50 over 29.28 seconds.
[Android touch controls](docs/ANDROID_LANDSCAPE_XINPUT_LAYOUT_20261118.md).

## Status snapshot: 2026-11-18

Completed:

- Packet Attack real-game SHADOW verification on Android, including bounded
  guest reads, scene class validation, JNI class-loader repair and a live
  non-interactive overlay;
- Android Packet Attack atlas identity: guest physical `0x0C8C7000`, 128x128
  DXT5 packed mips, base page byte-identical to the PC `0x0BAB8000` atlas;
- Packet Attack draw/transfer/resolve identity freeze and the measured
  approximately 30 Hz guest logic versus 1.3 FPS presentation split;
- a non-interactive Packet Attack Canvas SHADOW presenter and a default-off,
  state-preserving zero-output point experiment;
- Android launcher, bilingual UI, independent subtitle language/enable state,
  persistent settings and 5%/45 C launch gates;
- landscape-native virtual XInput with two independent sticks and multi-touch
  buttons, confirmed visually on the tablet;
- asynchronous host playback for `EaHd.bik`, including A/skip reporting,
  natural EOS, F820/F800 relay, sign-in gate handoff, guest cleanup and title
  scene establishment;
- movie-family completion routing now fabricates the splash relay only for
  `EaHd.bik`; Comic and manual movies return the guest completion value;
- the final `TextureView` path decodes 413 frames over 14 seconds with 5 drops,
  and the experimental opaque `SurfaceView` path was reverted after dropping
  218-224 frames;
- read-only Bink transcoding to H.264/AAC, including native-720p `Blood.mp4`;
- consecutive host-owned `EaHd -> Blood -> Blood` transitions with the menu
  background loop and no SIGSEGV or sign-in warning;
- offline XAM profile/storage policy prototype and Hardware Crack `.crack`
  scene/lease prototype;
- Android Vulkan submission lifecycle fixes and a device smoke run through
  guest paint and successful present;
- a real 1200 ms virtual-input pulse path that dismisses the guest sign-in
  warning and enters the title menu, with the title input consumer chain
  reverse-engineered;
- opt-in diagnostic overlays on Android and PC, including Android guest-present
  FPS/minimum/p95/max, present API timing, resolution, mailbox and power state;
- reverse-engineered save-package and minigame input/scene-state contracts;
- a leaderboard/XAM stats/private-service boundary audit, including the
  `XSessionWriteStats` 24-byte ABI bug and an offline fixture;
- a transactional Android saved-game host bridge with staging/atomic rename,
  strict owner/title/device policy, full-payload sync and host contract tests;
- exact PC Packet Attack node-atlas identity:
  `0x0BAB8000`, 128x128 DXT5, packed eight-level mip chain, with whole-page
  replacement explicitly rejected;
- a default-off Android host-scene snapshot probe for the first minigame,
  compiled and packaged without changing guest rendering;
- independent Xbox 360 STZ inventory, byte-identical round-trip and
  capacity-preserving text write tooling.

Still required:

- replace the remaining 2.6 FPS guest title/minigame presentation with leased
  host scenes; movie playback itself is no longer the 30 FPS blocker;
- a save-producing guest flow with profile/saved-game files verified by hash;
- full host movie inventory/subtitle packaging for all remaining videos;
- an in-process local leaderboard/stats provider and the corrected stats ABI;
- the exact Packet Attack node VS/PS UV corners and a local BC3 block patch;
- Hardware Crack host-owned scene renderer, then Packet Attack and System
  Override, with immediate guest-render fallback;
- 30 FPS sustained gameplay measurement and thermal/power acceptance;
- Android guest-text localization with font/layout binding;
- final APK packaging, reproducible builds and end-to-end playthrough.

Immediate order:

1. finish save creation/cold-reload validation and long-flow sign-in regression;
2. make the guest save load path observable;
3. implement the in-process leaderboard provider and repair the stats ABI;
4. build the Packet Attack SHADOW host presenter against the verified snapshot;
5. add a precise lease and suppress only audited guest draws, retaining transfer,
   resolve/readback, swap and present fallback;
6. repeat the same boundary for Hardware Crack and System Override;
7. optimize to the 30 FPS gate while preserving functional correctness.

## Status snapshot: 2026-11-19

Completed in the current checkpoint:

- corrected the Android virtual XInput ABXY diamond to the standard Xbox
  `Y / X-B / A` landscape arrangement, with device screenshot evidence;
- corrected Packet Attack identity: the shared trail actor class no longer
  authorizes a level lease without matching script/cache paths, the
  manager/container cycle and a persistent level object;
- proved the Hardware Crack authority chain through
  `824C1E58 -> 824C19C8 -> 824AA050 -> 82481618 -> 8247F4A8`, including the
  `0x08` action-byte bit and completion event `26`;
- replaced the incorrect Hardware Crack `sub_82481288` owner-as-scene probe
  with a default-off `82481618`/`8247F4A8` read-only SHADOW probe;
- added the reusable present phase-trace patch, requested/effective paint-mode
  fields, `off|parse|early|late` draw ablation and diagnostic
  `inline|ui|guest` present modes;
- built and installed a merged Android APK with both Xenos backends, then
  measured phase trace on the physical device;
- proved that Android final present is already on an SDL UI thread under the
  default heuristic, and that forced guest present does not improve the current
  approximately 350 ms floor;
- proved the Hardware Crack probe is silent when disabled and remained silent
  when enabled for 25 seconds because the current startup/black-screen state did
  not reach a Hardware Crack path callback;
- documented that historical no-draw 53.3 ms is a queue-drain floor, not an
  end-to-end frame upper bound;
- defined the next black-frame probe as same-`swap_id` content sampling at the
  swap source, guest gamma output and final swapchain image.
- captured the same-`swap_id` samples at 0/30/60 seconds after the first guest
  refresh: black at 0 and 30 seconds, then `64/64` non-black pixels at 60
  seconds;
- produced the first current-build visible Android title screenshot, proving the
  source, compute gamma, swapchain draw and present path can display correct
  content;
- measured that visible title at approximately 2.4 FPS, separate from the
  preceding startup black interval.
- measured the visible-title GPU as approximately 97.8% busy over a 15-second
  steady window, with FIFO and MAILBOX both producing roughly 375 ms present
  calls;
- excluded sustained memory pressure as the primary steady-state cause: PSS was
  stable, major faults increased by only 13 over 15 seconds and the memory
  pressure total increased by only about 3 ms;
- proved the installed 1.745 GB game tree is not resident as a whole: the host
  provider recursively indexes only names/stat metadata, game payload reads use
  `pread`, game-file-backed mappings were zero in the sampled process, and the
  4.5 GiB guest reservation had only about 378 MiB RSS / 303 MiB PSS;
- confirmed the Android title mount is a `kHostDirectory`: `HostList()` uses
  `opendir`/`readdir`/`stat` without opening payloads, and the XEX loader's
  whole-file `View()` is a temporary load-time mapping rather than a permanent
  copy of the installation tree;
- ran a second 15-second memory A/B during an active game process: only two
  major faults and about 1.3 ms of global memory-pressure growth occurred;
- followed one Android PID from `LaunchTitle` through the visible 2.6 FPS title:
  cumulative `rchar` rose from about 30.6 MB to 89.7 MB, PSS stayed near 700 MB,
  only `Audio.xpac` and `Blood.bik` were open from the game tree, no game-file
  mapping was present, and memory pressure remained effectively zero;
- audited retained-memory mechanisms that are distinct from whole-tree loading:
  guest TLSF does not decommit freed pages, texture cache soft/hard limits are
  384/768 MiB, render-target cache has no automatic byte-size LRU, a non-sparse
  shared-memory fallback is one 512 MiB buffer, and shader/pipeline maps survive
  until shutdown;
- separated capacity residency, reclaim pressure and memory bandwidth: the
  steady title has ample reclaimable memory and no pressure stall, while the
  roughly 141 draws, 149 transfers and 16 resolves per frame still keep the GPU
  near saturation; repeated scene-transition retention remains an open test;
- hardened the Hardware Crack ticket boundary to ABI/schema 2: ticket
  publication now returns an explicit receipt, lifecycle proof commits only
  after that receipt, activation requires both the current sequence and lease
  instance, and the publisher keeps independent lease, publication-time and
  completion-epoch high-water marks across revokes;
- added a default-off SaveManager trace, proved the captured Android route did
  not enter content inventory, corrected the script opcode `0x22` dispatch from
  source `case 33` rather than `case 22`, and isolated the next probe at the
  native-call boundary;
- added and device-tested a default-off true-opcode `0x22` native-call probe;
  the primary save candidate was present on device, but the tested launcher to
  Ignition route produced no structurally valid callback and entered
  `SoftwareHack\Hack_1_1.hack` instead of a saved-game path;
- verified the save backup used for that run matched
  `vt3_save.bin 5ECE30F...D66C8C76` and
  `SaveGame.header 5DB241A...6B6C2B07A`; this rules out a missing-file
  explanation for the captured route without proving the guest saw that file;
- captured an early draw ablation at approximately 60 FPS, where `IssueDraw`
  returned before RT update/transfer/resolve and present p50 fell to 492 us;
- added frame-scoped draw-entry classification and single-mode transfer
  ablation with both features default off;
- corrected the visible-title classification to roughly 141 raster draws, 16
  EDRAM copies, 149 transfer calls and 16 resolves per frame; the draw identity
  probe's four records are four unique tuples, not four total raster draws;
- measured mode 2 depth-to-depth ablation at 2.924 FPS and mode 5
  depth-to-stencil ablation at 2.718 FPS versus a 2.591 FPS baseline, while both
  modes visibly removed title content, proving the transfers are necessary and
  cannot close the 30 FPS gap alone.
- audited the remaining approximately 253 ms after late draw ablation:
  `vkQueueSubmit` and `vkQueuePresentKHR` both block for about 252-253 ms while
  the three-frame fence wait is only about 28 us p50, so the next probe must
  separate retained transfer/resolve GPU work, final-paint fence completion,
  acquire/backpressure and persistent `VK_SUBOPTIMAL_KHR` rather than removing
  fences globally;
- added a default-off per-paint present attribution patch and verified it on the
  device: normal, late and early modes had acquire p50 of about 56-62 us and
  final-submit p50 of about 57-86 us, while present p50 was 370.5 ms, 252.0 ms
  and 0.527 ms respectively; this isolates retained GPU draw/transfer/resolve
  work as the dominant present wait rather than acquire or final-submit API
  latency;
- proved forced guest present still overlaps with the SDL/UI painter: the
  guest-thread paints completed in about 391 us p50 while 306 SDL/UI paints
  remained at about 352 ms p50, so the existing guest/UI A/B is not a clean
  single-path experiment;
- added an opt-in transfer identity trace and captured 29,339 merged transfer
  groups over 326 title frames; the median frame had 93 groups and repeated
  depth/stencil source-destination cycles were visible, but current evidence
  does not prove they are unobserved pure ping-pong, so no transfer mode is
  removed;

Current blockers:

- cold startup remains black for roughly one minute even though the final
  present chain works; the first visible title was observed after about
  85 seconds total, but the exact guest/content transition remains untraced;
- native `HLEIG-PHASE` records advance while Java frame metrics can still report
  unavailable, and a present sequence does not prove non-black pixels;
- Hardware Crack H1-H3 runtime equality has not been reached on device because
  the startup/black path does not yet hit its level callback;
- the tested title-menu route entered `SoftwareHack\Hack_1_1.hack`; no
  `HardwareCrack\Hack_*.crack` identity has yet authorized HWC runtime work;
- the SaveManager boundary observed by `sub_8243CA48` did not enter inventory,
  and no valid true-opcode `0x22` native call was observed on that route;
- Hardware Crack and Packet Attack ACTIVE presentation remains prohibited;
- visible title cadence is only about 2.4 FPS; the Adreno GPU is nearly
  saturated, so guest presentation remains far below the 30 FPS target even
  after first visibility is proven.
- single-mode transfer removal leaves more than 320 ms in submit/present
  completion and visibly damages title content; no safe generic transfer-only
  path to 30 FPS has been demonstrated.

Revised immediate order:

1. trace the savedata branch around `sub_8243CA48`, including
   `sub_8249DEF0`, `sub_8243C7C0`, the `sub_8249E3C0` manager pump and the
   caller that chooses Continue versus a new campaign; do not fabricate the
   save state or replace the payload;
2. once a real `HardwareCrack\Hack_*.crack` identity is reached, complete H1-H3
   runtime equality and the SHADOW board comparison;
3. audit the 17 depth-to-depth ownership transfers per title frame for provably
   redundant ping-pong state changes, coalescing or eliding them only when
   content and fallback semantics remain valid;
4. treat generic title-only speed as exhausted for the 30 FPS gate unless that
   audit yields a large safe reduction, and prioritize the Hardware Crack host
   scene takeover path;
5. prove the owner-to-level relation, restart and next-level invalidation, then
   complete the Hardware Crack SHADOW board comparison with an exact,
   reversible draw lease with transfer/resolve/present fallback intact;
6. repeat the same boundary for Packet Attack and System Override;
7. only then run sustained 30 FPS, thermal, touch latency and save-integrated
   acceptance.

## Functional completion gate

Both platforms must:

- boot from the local game data and reach the title screen;
- accept keyboard/gamepad or touch/controller input as appropriate;
- play Hardware Crack, the Trace Route race, and the System Override virus battle;
- play the Bink movie sequence with synchronized audio;
- switch subtitles independently from launcher language and game-text language;
- load and save progress without corrupting or silently resetting the profile;
- preserve the localized resource path and leave room for the Chinese text/video work already developed on the PS3 branch;
- survive repeated cold launches, suspend/resume where Android allows it, and a complete end-to-end playthrough.

The Android release also has to pass the
[stock-driver compatibility gate on both device families](#android-distribution-and-gpu-compatibility).

Assign scene evidence by the in-game tutorial and active gameplay. Preserve the
original resource paths in provenance. Older notes use `Packet Attack` and other
internal names. [Published game descriptions](https://news.xbox.com/en-us/2010/10/13/arcade-dead-space-ignition/)

## Performance gate

For a declared test configuration on each platform, record:

- resolution and graphics backend;
- build and runtime hashes;
- frame-time samples during active gameplay, not just menus;
- 1% low and 99th-percentile frame time;
- audio underruns, GPU/CPU stalls, and memory growth;
- at least 30 minutes of continuous gameplay or a complete playthrough, whichever is longer.

Use both repeatable, seeded high-input sequences and verified completion routes.
Mix sustained steering or board actions with reversals and brief neutral periods.
Replay the same consumed inputs and starting state for each before/after comparison.
Record active play, recovery after a collision or rapid board change, and result
transitions separately. For multiplayer stress runs, use independent input
sequences for each player, archive the accepted input pairs, and verify both
rendered views, shared pause and countdown, and synchronized outcomes.
[Workload and reference routes](out/performance-reset-20261121/acceptance-routes.md#实战操作覆盖2026-11-23)

The PC target is 60 FPS with a 16.67 ms frame budget. The Android target is
30 FPS with a 33.33 ms frame budget, sustained through the three minigames and
movie transitions. If a device cannot meet its target, keep the
device-specific result separate from the platform's best supported
configuration.

## Milestones

1. Container and XEX analysis.
2. PC ReXGlue scaffold and first visible frame.
3. PC title screen, input, movies, audio, saves, and all minigames.
4. PC 60 FPS optimization and stability pass.
5. Android native build, lifecycle, input, audio, and rendering.
6. Android gameplay and save validation.
7. Android 30 FPS optimization on the declared tablet.
8. Reproducible release packages and final evidence.
