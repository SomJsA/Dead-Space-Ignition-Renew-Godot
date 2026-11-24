# Android stable 30 FPS hotpath: 2026-11-18

## Scope and status

This checkpoint is source and evidence analysis only. It did not run ADB, use
the tablet, write `game/`, enter the main checkout, or modify the shared
`_tmp_rexglue_sdk_20261115` tree. The worktree is the independent clone at
`C:\Users\somjs\Documents\Codex\2026-11-18\android-30fps-hotpath-ready\HLEIG-Xbox360-android-30fps`,
branch `codex/android-30fps-hotpath`, based on `a9bef3f8`.

The 2.5-2.7 FPS / 380-400 ms measurements are title, menu, or movie-window
evidence. No gameplay-specific simpleperf capture exists in this repository,
so they are not being presented as gameplay FPS. The Hardware Crack experiment
is also a minigame gate, not general gameplay.

## Evidence index

| Evidence | What it establishes | Limit |
| --- | --- | --- |
| [`ANDROID_PERFORMANCE_20261116.md`](ANDROID_PERFORMANCE_20261116.md) | Guest CPU/synchronization is the early limiter; yield, affinity, VSync, and shader-cache experiments were negative. | Initial 1.8 FPS window, before later transfer work. |
| [`ANDROID_MOVIE_SIMPLEPERF_20261117.md`](ANDROID_MOVIE_SIMPLEPERF_20261117.md) and [`android_movie_simpleperf_20261117.txt`](../analysis/android_movie_simpleperf_20261117.txt) | 2,652 samples, 0 lost, 10 seconds, 100 Hz, DWARF call graphs. Guest spin, clock/syscall, SDL input, and title loop dominate CPU self time. | Movie/title window; flat report does not resolve the top guest symbols to source functions. |
| [`ANDROID_DRAW_HOTSPOT_20261117.md`](ANDROID_DRAW_HOTSPOT_20261117.md) | A `PM4_DRAW_INDX_2` / `PM4_INDIRECT_BUFFER` path consumes roughly 0.54 s in the sampled title frame; command encoding is much smaller. | Later transfer work partially supersedes the exact attribution. |
| [`ANDROID_RT_TRANSFER_PROBE_20261117.md`](ANDROID_RT_TRANSFER_PROBE_20261117.md) | Disabling all render-target transfers changes median present from 542.1 ms to 156.4 ms and raises presents from 22 to 70 in 12 seconds. | Global skip is diagnostic only; gameplay correctness is unproven. |
| [`ANDROID_HOST_SCENE_PERFORMANCE_20261118.md`](ANDROID_HOST_SCENE_PERFORMANCE_20261118.md) | Hardware Crack: normal 353.8 ms, no transfers 156.4 ms, no guest draws about 53.3 ms. | Minigame-specific; does not establish the whole-game solution. |
| [`ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md`](ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md) | Maps the window, command-processor, mailbox, present, acquire, submit, and present call chain; acquire/clear/present alone are not the black-frame cause. | No gameplay timing claim. |
| [`ANDROID_FRAME_DIAGNOSTICS_BRIDGE_20261118.md`](ANDROID_FRAME_DIAGNOSTICS_BRIDGE_20261118.md) and [`ANDROID_DIAGNOSTIC_OVERLAY_20261118.md`](ANDROID_DIAGNOSTIC_OVERLAY_20261118.md) | Native 300-frame ring separates present interval from `vkQueuePresentKHR` API duration. Device sample: frame 365.4 ms, p95 366.0; present API avg 65.58 ms, p95 348.80 ms, max 434.01 ms. | A slow API call is wall time and can be off-CPU; it is not a CPU sample by itself. |
| [`android_frame_stats_device_20261118.txt`](../analysis/android_frame_stats_device_20261118.txt) | Individual steady presents are mostly 332-437 ms; paint records and present records are visible with mailbox and surface dimensions. | Short, scene-specific capture. |

The external source snapshot used only for read-only call-chain inspection has
these SHA-256 values:

| File | SHA-256 |
| --- | --- |
| `src/app/title_app.cpp` | `F679732F17DC483108AE35E9AF5AD7F6A7F757047CAD0EF1D6C861796FD17ED8` |
| `src/ui/ui_event.cpp` | `7233F4E2A078E01CF5E49F2B5A3BCB77D890D19972C8AC75A2182BFA0BFE2666` |
| `src/gpu/present_thread.cpp` | `3C8A45C4BB209A5306AD5EF8CD6D1FCDCC0C7A54A390C6C1E005B9A31D900722` |
| `src/gpu/xenos/xenos_graphics_driver_base.cpp` | `09C3353F21BB273EB2BBB9BAA6C95E7AA31C52C8C4FA067EB892EC00539B0922` |
| `src/gpu/xenos/command_processor.cpp` | `56CF5A6C964B2A775D0A169994FFE9FCF292F4FC4CA1425C0279B67E5DF21AC1` |
| `src/gpu/xenos/vulkan/command_processor.cpp` | `DA9A1C1429D8AD62C5CD312CD443919B341D9CEDC6B1BC9D647DB129097FB331` |
| `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp` | `40A6C23D6CBE49D16C84BCB988AFBD25D458E8C97A6550025155BFB12270E0C4` |
| `src/hid/sdl3/sdl3_input_driver.cpp` | `6A4CC6B84040A5438DC1B266D069EE2CF84A428A820CFF330E9A0C758C0CBFA0` |
| `src/base/threading_posix.cpp` | `950BCD44FCBE3D4141B8C5AC233D4FBF42FFFF9E5603AC8F3C3F5F072337742F` |

## Hotspot table

The percentages below are self-time from the 10-second, 2,652-sample report.
They are CPU samples, not frame-time shares and not additive proof of a single
root cause.

| Rank | Concrete symbol / wait | Evidence | Execution domain | Assessment |
| ---: | --- | --- | --- | --- |
| 1 | Guest `sub_8215AE58` (`0x8215AE58`) | 21.05% self; prior analysis identifies a synchronization/spin loop | Guest `Main XThread` | Highest-confidence guest CPU hotspot. Exact guest function name and caller are not present in the clone. |
| 2 | Guest `sub_82111830` (`0x82111830`) | 8.32% self | Guest code | Concrete address, unresolved semantics. It must be symbolized before changing behavior. |
| 3 | Clock/syscall family: `el0_svc_common` 7.72%, `__kernel_clock_gettime` 5.63%, `arch_counter_read` 2.41%, `__arm64_sys_clock_gettime` 1.19%, `ktime_get_ts64` 1.06%, `syscall_trace_exit` 1.05% | Repeated timing/syscall samples; `SDL_GetPerformanceCounter` and `clock_gettime` are in the call graph | Guest/service/kernel boundary | Strongly suggests high-frequency guest timing. Do not replace with a coarse clock until callers and tolerance are measured. |
| 4 | Guest `sub_82390DC8` (`0x82390DC8`) | 6.10% self | Guest code | Concrete address, unresolved semantics; a candidate caller must come from the DWARF call graph. |
| 5 | `vkQueuePresentKHR` inside `VulkanPresenter::DriverPaintAndPresent` | Present API p95 348.80 ms, max 434.01 ms; source call at `vulkan_presenter.cpp:1481` | Present thread | Real wall-clock blocking/backpressure, but mostly off-CPU. It is downstream evidence, not a CPU-busy hotspot. |

Secondary CPU evidence:

- `SDL_UpdateJoysticks` is 0.70% self and `SDL_hid_device_change_count` 0.42%;
  together with the input path they are material but smaller than the top
  guest and clock families.
- `SDL_GetPerformanceCounter` is 0.71% self, while its kernel clock descendants
  are much larger. Attribute the whole family, not just the SDL wrapper.
- Mutex and semaphore symbols are individually below 1%; the available flat
  report does not justify naming one lock as the 380-400 ms root cause.

## Thread and call-chain separation

### Host UI/main loop

```text
TitleApp::OnRun
  -> App::RunFrame
     -> UISystem::RunFrame(16 ms)
        -> SDL WaitEvents
        -> ExecutePosts
```

This loop is event driven and normally sleeps in `WaitEvents`; it is not the
source of the 21% guest spin. `TitleApp::OnRun` is at
`src/app/title_app.cpp:103`; `UISystem::RunFrame` is at `src/ui/ui_event.cpp:224`
in the read-only SDK snapshot.

### Guest thread and timing/input

```text
FunctionDispatcher::Run/Execute
  -> recompiled guest code
     -> sub_8215AE58 (spin/sync; caller unresolved)
     -> sub_82111830 (unresolved)
     -> sub_82390DC8 (unresolved)

XamInputGetState
  -> InputSystem::GetState
     -> SDL3InputDriver::GetDeviceState
        -> State::QueuePump
           -> SDL_PumpEvents / SDL_UpdateJoysticks
```

`SDL3InputDriver::GetDeviceState` is at
`src/hid/sdl3/sdl3_input_driver.cpp:530`. Its queue-pump/lock path is a
measurement candidate, not a proven 30 FPS fix.

### GPU command processor

```text
CommandProcessor::ExecutePrimaryBuffer
  -> PM4_INDIRECT_BUFFER
     -> draw / render-target transfer packets
        -> IssueSwap
           -> Presenter::RefreshGuestOutput
           -> GraphicsSystem::NotifySwap
```

`VulkanCommandProcessor::IssueSwap` is at
`src/gpu/xenos/vulkan/command_processor.cpp:2134`. `NotifySwap` increments
`swap_count_` under `frame_mutex_` and wakes the present thread. The command
processor is not a top CPU sampler, but it can enqueue expensive GPU work.

### Present thread

```text
GraphicsSystem::State::PresentLoop
  -> WaitForFrame(100 ms, condition variable)
  -> BeginPresent / EndPresent
     -> VulkanPresenter::DriverPaintAndPresent
        -> vkAcquireNextImageKHR
        -> guest-output draw or clear
        -> vkQueueSubmit
        -> vkQueuePresentKHR
```

`PresentLoop` is at `src/gpu/present_thread.cpp:38`;
`WaitForFrame`/`NotifySwap` are at
`src/gpu/xenos/xenos_graphics_driver_base.cpp:276-291`;
`DriverPaintAndPresent` is at `vulkan_presenter.cpp:981`, acquire at `:1027`,
and present at `:1481`.

The present thread's condition-variable wait is not a busy loop. A long
`vkQueuePresentKHR` duration is therefore an off-CPU wait or driver
backpressure measurement. It must not be added to the guest spin percentages
as if both were CPU time.

### Vsync/service thread

```text
GPU VSync host thread
  -> DeliverVblanks
     -> MarkVblank
        -> IncrementCounter
        -> RaiseGraphicsInterrupt
  -> bounded SleepFor
```

The vsync path already sleeps in bounded intervals and is not the dominant
self-time symbol. It remains relevant when correlating guest waits with
interrupt delivery.

## Next measurement plan

1. Capture a new, fixed 15-second **gameplay** sample only after reaching a
   named gameplay scene. Use 200 Hz and DWARF call graphs, and retain both
   flat and call-graph reports:

   ```powershell
   adb shell su 0 simpleperf record -p (adb shell pidof com.hleig.xbox360) `
     -f 200 --call-graph dwarf --duration 15 `
     -o /data/local/tmp/hleig_30fps_gameplay.perf.data
   adb shell su 0 simpleperf report -i /data/local/tmp/hleig_30fps_gameplay.perf.data `
     --sort comm,dso,symbol --children
   adb shell su 0 simpleperf report -i /data/local/tmp/hleig_30fps_gameplay.perf.data -g
   ```

   Force-stop the app and send `KEYCODE_SLEEP` immediately after the bounded
   capture. Record battery percentage and temperature at start and end.

2. Run the same interval with Perfetto scheduling and fence/graphics tracks.
   The target split is: guest thread running, guest thread runnable but not
   running, present thread off-CPU in `vkQueuePresentKHR`, command processor
   running, and GPU queue/fence activity.

3. Symbolize `sub_8215AE58`, `sub_82111830`, `sub_82390DC8`, and
   `sub_8211F2B8` from the exact APK/libraries used for the capture. Record
   return addresses and source/generated-file line numbers. Until then, do not
   assign semantic names to these guest functions.

4. Correlate every present record with the preceding `IssueSwap`, mailbox
   publication, queue submission, and `vkQueuePresentKHR` API interval.
   Preserve the existing frame-diagnostics ABI rather than adding a second
   timing source.

5. Run the smallest A/B on the same scene and device:
   - A: current baseline;
   - B: one change only, selected by the benchmark and call graph, such as a
     bounded input-poll cache or a guest-wait backoff change;
   - 120 seconds each, three alternating runs, same resolution, same scene,
     same battery/thermal window;
   - compare p50/p95 frame interval, present API p95, guest runnable time, and
     screenshot/state parity.

Checkpoint 2 will add the isolated wait-strategy experiment, its self-test and
microbenchmark, build hashes, and a precise rollback command.

## Checkpoint 2: wait-strategy experiment

Checkpoint 2 adds a default-off ReXGlue probe and an independent host
microbenchmark:

```text
patches/rexglue-android-wait-backoff-probe.patch
tools/android_hotpath_wait_bench/WaitStrategyBench.java
scripts/run-android-hotpath-wait-bench.ps1
```

The SDK probe is exposed only through
`debug.hleig.wait_backoff=<microseconds>`. Absence, `0`, or an invalid value
leaves `MaybeYield()` byte-for-byte equivalent in behavior. A nonzero value
keeps the existing `sched_yield()` and memory barrier, then after 256 calls
inserts a bounded `nanosleep`. The property is read once, so changing it
requires restarting the process.

The patch passes both the source-context apply check and an Android NDK
`aarch64-none-linux-android26` C++23 `-Wall -Wextra -Wshadow -Werror`
syntax check. It has not been linked into the Android runtime or executed on
the tablet.

### Host microbenchmark

The benchmark compares four wait strategies with four waiter threads, 1 ms
publish spacing, 3 rounds and 1,000 signals per round. It measures
signal-to-observe latency and process CPU time. It is a host-only scheduling
experiment, not an Android FPS result.

| Strategy | p50 us | p95 us | p99 us | max us | Process CPU | Observed / expected waiter wakes |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| SPIN | 0.4 | 2.3 | 13.6 | 238.4 | 494.7% | 12,000 / 12,000 |
| YIELD | 0.7 | 2.1 | 14.2 | 210.5 | 494.9% | 12,000 / 12,000 |
| BOUNDED_BACKOFF | 483.7 | 970.8 | 1,077.8 | 9,350.5 | 99.2% | 802 / 12,000 |
| CONDITION | 40.4 | 76.3 | 110.8 | 264.3 | 95.5% | 12,000 / 12,000 |

The expected waiter wake count is four threads times 3,000 measured signals.
The producer is part of process CPU and accounts for roughly one core.

Interpretation:

- Explicit condition-variable wake was the only tested strategy that combined
  complete notification delivery with about one core of total process CPU.
- Pure spin and yield delivered the lowest latency but consumed about five
  cores in this test.
- The tested nanosleep backoff reduced CPU use but missed about 93% of the
  tightly spaced notifications and raised p95 latency to roughly one
  millisecond. It must not be enabled by default.
- A guest spin can require a different balance from this synthetic Java test.
  The SDK probe is therefore evidence-gated and default-off, not a claimed
  30 FPS fix.

### Device A/B gate

On the same named gameplay scene, build an isolated runtime with the probe and
alternate three 120-second runs:

```text
A: debug.hleig.wait_backoff=0
B: debug.hleig.wait_backoff=50
B2: debug.hleig.wait_backoff=250
```

Accept B only if all of the following hold:

- guest p50/p95 frame interval improves by at least 10%;
- `sub_8215AE58` CPU samples or thread runnable time drops materially;
- input/movie/scene parity is unchanged;
- added p95 notification or input latency stays below one 33.3 ms frame;
- battery temperature and power remain inside the existing safety gates.

If any condition fails, keep the property at `0` and revert the patch. The
next experiment should then target one of the unresolved guest functions or
the render-target transfer path rather than generic yielding.

### Artifacts

```text
patch sha256:
B72B5FDC0EDAD00EEFDC3401CDD23D5EB7A6E99A3A5C540973FF3CA6E6EF5D63

benchmark JAR:
build/android-hotpath-wait-bench/wait-strategy-bench.jar
bytes: 13296
sha256: 0B8744544145CBDA1B95A0E5232F469A5FC8508FBA8C17D8C9FA2F20153D7E43
```

Machine-readable benchmark:
[`android_30fps_wait_bench_20261118.json`](../analysis/android_30fps_wait_bench_20261118.json).
Patch and syntax evidence:
[`android_30fps_patch_check_20261118.txt`](../analysis/android_30fps_patch_check_20261118.txt).

Rollback:

```powershell
adb shell setprop debug.hleig.wait_backoff 0
git apply --reverse patches/rexglue-android-wait-backoff-probe.patch
```

Disabling the property is sufficient at runtime; reversing the patch is the
source-level rollback.

