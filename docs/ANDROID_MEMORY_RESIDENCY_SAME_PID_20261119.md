# Android memory residency: same-PID startup/title audit (2026-11-19)

## Result

The current Android runtime does not load the complete installed game tree or
all unused minigame content into resident process memory. The same PID was
sampled from `Init`/`LaunchTitle` through the visible title at 2.6 FPS, using
root access for `smaps_rollup`, `/proc/<pid>/io`, file descriptors and memory
pressure.

The result is strong enough to reject whole-tree residency as the primary cause
of the title frame rate. It is not enough to reject a leak or a resource retained
by one particular scene transition.

## Capacity, pressure and bandwidth are different questions

There is no evidence that every unused movie, minigame or story asset is loaded
into resident memory. The 1.6 GiB installation is mounted as a demand-read
filesystem, not copied into an application allocation. At the visible title,
cumulative `rchar` is about 90 MB, file-backed PSS is about 58 MB, and no game
payload is mapped as an application file mapping. The process therefore does not
contain a 1.6 GiB copy of the installed tree.

That does not make every memory-related explanation false. Three mechanisms must
be kept separate:

| Mechanism | Current evidence | Consequence |
| --- | --- | --- |
| Capacity exhausted | About 1.45 GiB `MemAvailable`, no memory pressure stall, and under 300 kB application `SwapPss` | Allocation failure and swapping do not explain the visible-title frame rate |
| Retained cross-scene resources | Guest TLSF, texture/render-target caches and pipeline maps can outlive a scene | A repeated scene-transition leak remains possible and still requires the three-entry experiment below |
| Memory bandwidth / GPU transfer latency | The title performs roughly 141 raster draws, 149 transfers and 16 resolves per frame; independent GPU samples show near-saturation | Free RAM does not prove that the render-target transfer/resolve and present chain is cheap |

The draw ablations make the distinction concrete. Late ablation, which still
generates render-target updates, transfers and resolves, remains at about
267 ms per frame. Early ablation, which bypasses that whole GPU materialization
chain, reaches about 17-18 ms per frame. This supports bandwidth and GPU work as
the title bottleneck rather than whole-game capacity residency. See
[`ANDROID_VISIBLE_TITLE_LATE_ABLATION_20261119.md`](ANDROID_VISIBLE_TITLE_LATE_ABLATION_20261119.md)
and
[`ANDROID_VISIBLE_TITLE_EARLY_ABLATION_AND_DRAW_ENTRY_20261119.md`](ANDROID_VISIBLE_TITLE_EARLY_ABLATION_AND_DRAW_ENTRY_20261119.md).

Conversely, a stable title does not prove that repeated title/minigame/movie
transitions cannot grow memory. The currently identified retained mechanisms and
the required same-PID transition test remain valid; eviction or forced unload is
not justified until that test shows a repeatable increment.

## Runtime timeline

All rows below are from PID `10076`; no PID changes are mixed into the memory
trend. `Host time` is UTC and the process started at `04:57:29`.

| Time | State | RSS | PSS | PSS file | rchar | read_bytes | MemAvailable |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 04:57:50 | after `LaunchTitle` | 828,116 kB | 667,236 kB | 56,231 kB | 30,581,116 B | 16,384 B | 1,522,236 kB |
| 04:58:05 | title/movie startup | 856,924 kB | 685,568 kB | 56,753 kB | 45,036,637 B | 16,384 B | 1,450,832 kB |
| 04:58:35 | movie startup | 888,972 kB | 696,737 kB | 58,028 kB | 50,429,410 B | 36,864 B | 1,466,464 kB |
| 04:59:20 | title/menu transition | 901,128 kB | 703,091 kB | 57,971 kB | 61,180,194 B | 6,377,472 B | 1,476,524 kB |
| 05:01:23 | visible title | 897,996 kB | 700,100 kB | 58,152 kB | 89,529,312 B | 7,675,904 B | 1,451,952 kB |
| 05:01:28 | visible title | 898,748 kB | 700,673 kB | 57,974 kB | 89,660,712 B | 7,794,688 B | 1,448,828 kB |

The installed game tree is `1,745,308,056` bytes. Even the final cumulative
`rchar` value, which counts reads that may be served from page cache, is only
about 89.7 MB. Actual `read_bytes` from storage is about 7.8 MB. This does not
support a policy that reads the complete 1.6 GB tree at startup.

## File residency

The root-visible file descriptor table contained two open game payloads at the
title sample:

```text
Resource/Audio.xpac
Resource/Movies/Blood.bik
```

It also contained the shader cache files under `cache/rexglue/shaders/shareable`.
There were 232 open descriptors in total. A filtered `/proc/10076/maps` sample
contained no game-file-backed mapping. Opening a file and indexing its name/stat
entry does not make its payload resident.

The host filesystem implementation is consistent with that observation:

- the Android title mount is a `kHostDirectory`, not an STFS/SVOD/GDFX
  container, so the container-wide `mmap` path does not describe this run;
- `HostNode::Populate()` recursively creates nodes for names, paths, sizes,
  timestamps, attributes and inode/device metadata;
- `HostList()` uses `opendir`/`readdir`/`stat` and never opens file contents;
- `HostNode::Open()` calls `HostFile::OpenExisting()`;
- POSIX `HostFile::Read()` uses `pread`;
- `HostStream::View()` creates a mapping only when the guest explicitly asks to
  view that requested file, and the mapping is released when the stream is
  destroyed.

The visible XEX loader does use a temporary whole-file `View()` while parsing,
then copies the decoded image into guest memory and destroys the local stream.
That is a bounded load-time mapping, not a permanent mapping of the 1.745 GB
installation tree. The recursive directory index can be large in object count,
but each entry costs metadata, not the payload size of the file it names.

## Memory pressure and composition

Across the same-PID run, PSS grew by about 36 MB between the first sample and the
title transition, then was effectively flat at the visible title. At the title:

- PSS was about 700 MB, not 1.6 GB;
- anonymous PSS was about 276 MB;
- file-backed PSS was about 58 MB;
- shared-memory PSS was about 365 MB;
- kernel memory pressure `some` and `full` remained `avg10=0.00`;
- `MemAvailable` stayed around 1.45 GB;
- application `SwapPss` was under 300 kB in the startup samples.

The guest's 4.5 GiB (`4,608 MiB`) address-space reservation is virtual, not a
4.5 GiB physical allocation. RSS/PSS, not `VmSize`, determine residency.

`MemFree` was low during the run, but `Cached` was about 2.5 GB and
`MemAvailable` remained around 1.45 GB. Low unallocated `MemFree` by itself is
normal Linux page-cache behavior and is not evidence of an application leak.

## What the title was doing

The screenshot taken after the title sample shows the diagnostic overlay at:

```text
FPS 2.6  low 1.9  avg 2.6
frames 400.9 ms  p95 428.9  max 533.4
present avg 366.27  p95 399.52  max 522.78 ms
resolution 1920x1200
```

This confirms that the sampled PID was on the visible title while memory was
stable and pressure was near zero. The measured bottleneck is therefore not
explained by whole-game residency. Earlier independent KGSL samples also showed
the GPU near saturation while the same title was presenting at roughly 375 ms.
The current five-second KGSL counters reset between reads and were not used for
a busy-ratio claim.

## Runtime caches that can retain unused content

The file loader is demand-based, but the renderer and guest allocator still have
state that can outlive the scene which first used it. These are plausible memory
growth sources after minigame and movie transitions even though they are not
evidence that the entire installed tree is resident.

| Mechanism | Current behavior | Consequence |
| --- | --- | --- |
| Guest TLSF heap | `Free()` returns the block to TLSF and does not decommit its pages | released guest blocks can remain in RSS until reused |
| Texture cache | soft limit 384 MiB, hard limit 768 MiB, 30-second soft lifetime | large cross-scene texture retention is bounded but possible |
| Render-target cache | entries keyed by EDRAM state; normal eviction only removes ownership ranges that are no longer used | cache can retain unique render-target images until explicit clear or shutdown |
| Shared-memory Vulkan buffer | logical size is 512 MiB; sparse binding is preferred, but the fallback is a full dedicated buffer | a driver/extension fallback can add a large device-local allocation |
| Shader/pipeline caches | shader and pipeline maps are retained until shutdown | previously visited scenes can leave compiled state resident |

Relevant read-only source locations in the external SDK:

- `src/kernel/guest_allocator.cpp:131` - `Free()` only calls `tlsf_free`;
- `src/gpu/xenos/xenos_settings.h:49` - texture soft/hard limits;
- `src/gpu/xenos/pipeline/render_target/cache.cpp:968` - per-key render-target creation;
- `src/gpu/xenos/shared_memory.h:35` - 512 MiB shared-memory logical size;
- `src/gpu/xenos/vulkan/shared_memory.cpp:94` - non-sparse full-buffer fallback;
- `src/gpu/xenos/vulkan/pipeline_cache.h:390` - retained shader map.

The tested title run does not show these caches producing unbounded growth, and
no captured log confirms the non-sparse 512 MiB fallback. They must be measured
at scene boundaries before changing eviction or unload behavior.

## Active-scene stable sampling

A second root-enabled sample followed the same package on the first scene entry
after the launcher. The PID remained `14199`; three samples were taken ten
seconds apart. This is not a cross-scene leak test, but it distinguishes active
graphics residency from the installed tree.

| Sample | RSS | PSS | PSS anon | PSS file | PSS shmem | MemAvailable | SwapPss |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 1,167,512 kB | 925,351 kB | 327,576 kB | 52,428 kB | 545,346 kB | 1,235,300 kB | 558 kB |
| 2 | 1,146,140 kB | 903,815 kB | 304,404 kB | 54,060 kB | 545,350 kB | 1,240,208 kB | 556 kB |
| 3 | 1,150,144 kB | 907,775 kB | 306,244 kB | 54,020 kB | 547,510 kB | 1,239,288 kB | 556 kB |

`rchar` advanced from `119,103,391` to `122,979,043` bytes while
`read_bytes` advanced from `13,770,752` to `15,835,136` bytes. The open
root-visible payload set remained only `Resource/Audio.xpac` plus shared shader
and FBO cache files. The filtered application mapping set was empty.

The active scene therefore uses about 1.15 GB of resident pages, but only about
54 MB is file-backed PSS. Roughly 545 MB is shared graphics/shmem PSS and about
306 MB is anonymous working memory. This is materially different from loading
the 1.6 GB installation tree into the process. It also means the active RSS is
large enough that host-render takeover should avoid creating a second full copy
of scene resources.

The same-PID memory pressure remained low enough that `MemAvailable` stayed
around 1.24 GB and `SwapPss` stayed below 600 kB. This sample does not support
swapping, allocation failure, or page-file thrashing as the active-scene frame
time cause. It also does not show whether texture, render-target, pipeline, and
TLSF caches return to a stationary level after leaving the scene.

The short navigation probe did not reach a valid Packet Attack snapshot and did
not trigger the Hardware Crack scene hook, so this run is not evidence of a
cross-scene leak. It must not be used to authorize asset eviction by filename.

Evidence:

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_memory_stream_residency_active_20261119.txt` | 4,393 | `AE5317A6D44579A9309BDFDA9996CC83006F1678CD32AC096421881FF03CF0DE` |
| `analysis/android_memory_scene_probe_20261119.hwc.logcat.txt` | 21,941 | `C48143C89CF014E4838ECFCCA9C4EA08A6901F040B005C6B2DE38A8EAA26B38A` |
| `analysis/android_memory_scene_probe_20261119.scene-failure.logcat.txt` | 133,363 | `4DDD67E5AA9C84A2C6DF01D7430C11F3CD895C5D38603E25E680420EEAE6340B` |

Preflight was 100 percent / 23.8 C. The highest observed temperature was 24.8 C.
The app was force-stopped, diagnostic properties were cleared, and completion
was verified with `mWakefulness=Asleep` and
`mHoldingDisplaySuspendBlocker=false`.

## Limits

The following remain open and require scene-boundary sampling:

- guest fixed-memory retention after a minigame or movie exits;
- texture/render-target cache growth;
- retained guest allocator capacity after scene teardown;
- shader/pipeline cache growth across distinct scenes;
- execution of the non-sparse 512 MiB shared-memory fallback;
- a one-shot mapping of a specific large file;
- resource leaks that occur only after repeated scene transitions;
- short load peaks hidden between the startup samples.

The correct discriminating test is three repeated entries into the same heavy
scene with all samples pinned to one PID, followed by a stationary control. Do
not add unload policy based only on filenames or the assumption that unused
minigame assets are safe to evict.

## Safety and device state

Preflight and completion were both at 100 percent battery and below 25.1 C. The
game process was force-stopped after sampling, the screen was returned to
`mWakefulness=Asleep`, and no debug properties were changed for this run.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_memory_single_pid_root_10076_20261119.txt` | 9,259 | `0ECDCDC78C113A1181A064FFFCFAFA6C5A20D9AF5A9341A8AB3C5A2B906868D3` |
| `analysis/android_memory_single_pid_root_10076_20261119.logcat.txt` | 1,395 | `E9C75A55AC7D82FB677CB76CE8B311D4D7DD6087CC6C3EADF0A4C2C33550C963` |
| `analysis/android_memory_single_pid_root_10076_20261119.fd.txt` | 20,090 | `F64DFB1098758F63631903B99813056070B2B3A52C0873E37B0A266E83E85333` |
| `analysis/android_memory_single_pid_root_10076_20261119.maps.txt` | 0 | `E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855` |
| `analysis/android_memory_single_pid_root_10076_gpu_20261119.txt` | 1,340 | `378A1755C2C1AE443ED8595CFE30C47309F044325911AE3C7B9826F854EB6671` |
| `analysis/android_memory_single_pid_root_10076_20261119.png` | 1,215,121 | `98DDE4C882757DFE8E585B56FD66A56B43F318E69DAC1E72C957D7F6276D340E` |
| `analysis/android_memory_single_pid_root_10076_20261119_small.jpg` | 87,996 | `2CC7635D5515FE44DB70ED6F5657D79298A18F98E61816957DE428F096A8C1D5` |
