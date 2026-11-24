# Android stable 30 FPS specialist dispatch: 2026-11-18

## Scope

This is a dedicated, read-only-device performance investigation. It must not
modify `game/`, operate the tablet through ADB, or modify the shared
`_tmp_rexglue_sdk_20261115` checkout.

## Workspace

- Source repository: `C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360`
- Base commit: `a9bef3f`
- Independent clone:
  `C:\Users\somjs\Documents\Codex\2026-11-18\android-30fps-hotpath-ready\HLEIG-Xbox360-android-30fps`
- Branch: `codex/android-30fps-hotpath`

The shared main worktree must not be used for branch switching or experimental
edits.

## Baseline evidence

- Guest presentation is approximately 2.5-2.7 FPS, with 380-400 ms frames.
- Vulkan present API p95 is approximately 350-400 ms.
- Guest paint/update is the dominant current limiter.
- Existing simpleperf data places guest synchronization, timing/syscall work,
  and SDL input polling near the top.

Primary evidence entry points:

- `docs/ANDROID_PERFORMANCE_20261116.md`
- `docs/ANDROID_MOVIE_SIMPLEPERF_20261117.md`
- `docs/ANDROID_HOST_SCENE_PERFORMANCE_20261118.md`
- `docs/ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md`
- `docs/ANDROID_FRAME_DIAGNOSTICS_BRIDGE_20261118.md`
- `docs/ANDROID_DIAGNOSTIC_OVERLAY_20261118.md`
- `analysis/android_movie_simpleperf_20261117.json`

## Required output

The specialist must identify the three to five largest concrete functions,
locks, or waits and separate present API blocking from guest CPU, render-thread,
and service-thread work. At least one rollbackable performance experiment and
one benchmark or test must accompany the analysis.

Required artifacts:

- `docs/ANDROID_30FPS_HOTPATH_20261118.md`
- compact machine-readable JSON evidence
- rollbackable patch
- microbenchmark or test
- SHA-256 for any build artifact
- smallest meaningful on-device A/B design

The result must not claim an on-device speedup without device measurement.
