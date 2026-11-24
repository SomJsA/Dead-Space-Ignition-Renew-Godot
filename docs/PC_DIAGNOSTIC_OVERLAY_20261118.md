# PC Diagnostic Overlay

Status: implemented on branch `codex/pc-diagnostic-overlay`, based on
`35aa238fe36b66bab8683eb3b8e985630435025a`.

The overlay is disabled by default. It does not change the game-data tree, the
default 4K/60 startup profile, the Android app, or the shared
`_tmp_rexglue_sdk_20261115` checkout.

## Runtime Architecture

The PC title now registers a small `pc.diagnostics` setting owner in
`DsIgnitionApp::OnConfigure`. ReXGlue applies the config file, `REX_*`
environment variables and command-line settings after that registration, so
the startup gate can be selected without rebuilding.

The overlay is installed only when `pc.diagnostics.enabled=true`:

- command line: `--pc.diagnostics.enabled=true`
- environment: `REX_PC_DIAGNOSTICS_ENABLED=1`
- optional history size: `--pc.diagnostics.sample_frames=600` (60 to 6000)
- hotkey after startup: `F10`

The HUD is a ReXGlue `IDialog`, registered through `IUISystem::AddOverlays`
and `IUISystem::ShowOverlay`. It uses the existing D3D12/ImGui host overlay
renderer and does not create another device, swapchain or window.

Relevant upstream locations inspected read-only for this work:

- `include/rex/gpu/graphics_system.h`: `FrameStats`, FPS and frame count.
- `src/gpu/graphics_system.cpp`: one-second frame statistics window.
- `src/gpu/present_thread.cpp`: title-frame wait, driver present and overlay
  hook ordering.
- `src/gpu/xenos/host/d3d12/d3d12_presenter.cpp`:
  `D3D12Presenter::DriverPaintAndPresent`, command submission and the final
  `IDXGISwapChain::Present`.
- `src/ui/overlay/debug_overlay.cpp`: existing optional `debug` overlay.
- `src/ui/overlay/overlay_registry.cpp`: overlay registration and toggle flow.

## Statistics Contract

| Field | Source | Availability |
| --- | --- | --- |
| FPS | ReXGlue one-second guest frame stats and the overlay interval window | Always |
| Frame interval min/avg/p95/max | Steady-clock observations gated by `FrameStats::frame_count` | Always |
| Frame count | `IGraphicsSystem::GetFrameStats()` | Always |
| Title resolution and refresh | `IUISystem::GetVideoMode()` | Always |
| Draw resolution | Title video mode multiplied by `gpu.resolution_scale_x/y` | Always |
| Window client resolution | Win32 `GetClientRect` on the ReXGlue native window | Always |
| Present CPU | Optional perf counter `present_cpu_us` | `N/A` in the current packaged runtime |
| Present GPU | Optional perf counter `present_gpu_us` | Not exposed by the current D3D12 runtime |
| Draw calls and vertices | Existing `draw_calls` and `vertices_processed` perf counters | Non-Release ReXGlue builds |
| Process memory | Win32 working set and private bytes | Always |
| Local GPU memory | DXGI high-performance adapter local usage and budget | Usually; `N/A` on query failure |

Percentiles use nearest rank. The default interval history is 600 title
frames. If presentation skips several title frames between observations, the
elapsed time is divided across the observed frame count; this keeps the
average correct but treats a multi-frame observation as equal samples rather
than inventing unavailable per-frame timestamps.

The contract deliberately keeps Present CPU/GPU optional. The public ReXGlue
interfaces do not expose the duration of `IDXGISwapChain::Present`; the D3D12
presenter calls it directly. A future isolated runtime patch can publish
`present_cpu_us` with a timer around that call. GPU present/composition timing
would require timestamp queries or an external GPU profiler and must not be
represented by frame time.

An isolated, reviewable runtime patch is included at
`patches/rexglue-pc-present-cpu.patch`. It changes only:

- registration of the `present_cpu_us` perf counter; and
- a `steady_clock` measurement immediately around
  `IDXGISwapChain::Present`.

The patch applied cleanly in an isolated SDK source copy and the patched
`d3d12_presenter.cpp` passed Windows-target `clang++ -fsyntax-only`. It has not
been copied over the active runtime DLL, because the current production D3D12
runtime carries unrelated texture-capture changes. Apply and build it only as
part of the next deliberate external runtime rebuild.

## Startup

Build a profiling-capable configuration when draw counters are required:

```powershell
$env:REXGLUE_SDK_PREFIX = '<isolated ReXGlue win-amd64 SDK>'
.\scripts\build-pc.ps1 -Configuration RelWithDebInfo
.\scripts\run-pc.ps1 -Configuration RelWithDebInfo -Diagnostics
```

The launcher keeps its normal `4k60` defaults: a 3840x2160 window and a
3840x2160 draw resolution for the title's 1280x720 video mode. The diagnostic
switch does not create or request a small window.

Release builds can use the same switch, but ReXGlue compiles out perf counters
in `Release`; draw/vertex and optional present fields therefore show `N/A`.

To use the environment switch:

```powershell
$env:REX_PC_DIAGNOSTICS_ENABLED = '1'
.\scripts\run-pc.ps1 -Configuration RelWithDebInfo
```

Omit the switch to return to the default-off path. `F10` toggles the overlay
after it has been enabled for the process.

## Verification

The pure frame-window test covers empty state, rolling eviction, minimum,
average, nearest-rank p95, maximum, invalid intervals and reset:

```powershell
.\scripts\test-pc-diagnostic-overlay.ps1
```

Observed result:

```text
pc_frame_timeline tests passed
PC diagnostic overlay verification passed.
```

Windows-target `clang++ -fsyntax-only` checks passed for
`pc_diagnostic_overlay.cpp` and `main.cpp` against the packaged ReXGlue SDK.
CMake configuration also passed with explicit `rexglue_DIR` and `SDL3_DIR`.
The Present CPU SDK patch also applied cleanly in an isolated mini-tree and its
patched `d3d12_presenter.cpp` passed the same Windows syntax check.

The merged mainline then completed a real `RelWithDebInfo` ReXGlue build with
CMake 3.31.6:

```text
ds_ignition.exe
  bytes: 18030080
  sha256: E6FB4472BE000A96A2E24DC2589738B30BB53F987C9A92368DF87211F5A02C53
```

`ds_ignition_pc_frame_timeline_tests.exe` also ran successfully. The initial
build exposed a launcher-script bug: only C++ received the
`x86_64-pc-windows-msvc` target, so the C host sources were emitted as x86 and
the x64 linker rejected them. `scripts/build-pc.ps1` now sets the same target
for `CMAKE_C_COMPILER` and `CMAKE_C_FLAGS`.

The isolated worktree intentionally has no local `game/unpacked/default.xex`,
so invoking the CMake test target still enters the generated-title dependency
and stops at code generation. The direct unit test above is independent of
game data and passed. No Android device was contacted.

Evidence is recorded in
`analysis/pc_diagnostic_overlay_20261118.json`.

## Rollback And Risks

The change is one self-contained branch. Reverting its commit removes the
overlay, setting, test target and launcher switches. The default path remains
untouched when the switch is absent.

Residual risks:

- Present CPU/GPU show `N/A` until the runtime publishes a timing counter.
- The included Present CPU runtime patch is not installed in the current D3D12
  DLL; it must be folded into the next isolated runtime rebuild.
- Draw and vertex counts are unavailable in `Release` because ReXGlue removes
  perf-counter instrumentation there.
- VRAM information targets the high-performance DXGI adapter. A forced
  `gpu.d3d12.adapter` matching another adapter can make this field
  approximate.
- The interval graph uses observation time at the host overlay hook, not
  in-engine GPU timestamps.
- No foreground 4K visual capture was taken in this pass; verification is
  compile/static/unit-test based to avoid disturbing the shared PC runtime.
