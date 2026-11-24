# Android movie simpleperf: 2026-11-17

## Setup

The Xiaomi `2405CRPFDC` is rooted (`su` reports `uid=0`) and
`/proc/sys/kernel/perf_event_paranoid` is `-1`, so the non-root simpleperf
failure was superseded by a root-only profiler run.

The probe used:

- screen awake only during the bounded run;
- 90-second startup delay to reach the first movie window;
- 10-second `simpleperf record -f 100 --call-graph dwarf` sample;
- immediate force-stop and `KEYCODE_SLEEP` after collection.

## Sample

- 2,652 samples;
- 0 samples lost;
- 10-second window;
- report: [`android_movie_simpleperf_20261117.txt`](../analysis/android_movie_simpleperf_20261117.txt).

Top self-cost symbols included:

| Symbol | Overhead |
| --- | ---: |
| `sub_8215AE58` | 21.05% |
| `sub_82111830` | 8.32% |
| `el0_svc_common` | 7.72% |
| `sub_82390DC8` | 6.10% |
| `@plt` | 5.68% |
| `__kernel_clock_gettime` | 5.63% |
| `sub_8211F2B8` | 1.68% |

The callgraph also attributes significant inclusive time to
`SDL_UpdateJoysticks`, `SDL_GetPerformanceCounter`, `clock_gettime`, and
`rex::app::TitleApp::OnRun`.

## Interpretation

This sample does not show Bink decode functions as the top self-time stack.
The dominant cost is still guest synchronization, clock/timing calls, SDL input
polling and the title run loop. A host video backend remains useful for the 45
pre-rendered movies because it removes guest Bink decode, frame upload and
presentation work. It is not a complete 30 FPS fix by itself.

The reusable root probe is
[`android-root-movie-perf.ps1`](../scripts/android-root-movie-perf.ps1).
It checks battery every 30 seconds and aborts at 7% before reaching the 5%
application cutoff.

The binary `perf.data` is not committed; the report and capture settings are
the retained evidence because symbols are resolved from the generated title
and runtime libraries.
