# Android memory-residency audit: 2026-11-19

## Question

Could the low Android frame rate be caused by loading the whole game, including
all three minigame families and all movies, into memory even when the current
scene does not need them?

## Answer

That is not what the current runtime does, and this run does not support memory
load as the primary cause of the roughly 400 ms title frame. The new live
mapping sample was taken during the startup/movie phase rather than after the
title was independently identified; the prior visible-title audit supplies the
steady-title evidence.

The complete installed game tree is 1,745,308,056 bytes across 333 files and 14
directories. It is not resident as a whole:

- `/proc/947/smaps` contained no game-file-backed mappings;
- only `Resource/Audio.xpac` and `Resource/Movies/Blood.bik` were open as game
  payload files in the captured state;
- the 4.5 GiB guest-memory reservation had only about 377.8 MiB RSS and
  302.5 MiB PSS;
- the process had about 873.1 MiB RSS and 679.4 MiB PSS in the categorized
  mapping snapshot;
- `/proc/pressure/memory` remained at `0.00` for both `some` and `full` over a
  15-second sample.

An open file descriptor also does not mean the complete file is resident. Reads
use `pread`, and only explicit `View()` calls create a read-only host mapping.

## Resource-loader behavior

The current ReXGlue host-filesystem provider recursively builds a node tree at
mount time. That tree stores names, sizes, timestamps, attributes and host paths
for all 347 entries. It does not read the file payloads.

The relevant behavior is:

```text
HostProvider::Create()
  -> root->Populate()
     -> recursive directory/stat walk
HostNode::Open()
  -> open requested file
HostStream::Read()
  -> pread requested range
HostStream::View()
  -> map only the requested file
```

The game tree is therefore fully indexed, but its contents are demand-loaded.
The node tree itself is hundreds of entries, not a 1.6 GB allocation.

## Runtime mapping snapshot

`dumpsys meminfo 947` reported:

| Category | PSS |
| --- | ---: |
| Native Heap | 250,598 kB |
| Ashmem | 309,862 kB |
| Graphics | 73,896 kB |
| Code | 46,072 kB |
| Total | 775,117 kB |

The categorized `/proc/947/smaps` snapshot reported:

| Mapping group | Virtual | RSS | PSS |
| --- | ---: | ---: | ---: |
| Guest ASharedMemory | 4,608.0 MiB | 377.8 MiB | 302.5 MiB |
| `anon:libc_malloc` | 389.0 MiB | 245.6 MiB | 244.6 MiB |
| KGSL graphics allocations | 916.2 MiB | 53.3 MiB | 53.3 MiB |
| Game files | 0 MiB | 0 MiB | 0 MiB |

The large 4.5 GiB (`4,608 MiB`) number is virtual address-space reservation. It
is not resident physical memory and cannot be used as a memory-pressure
measurement.

## 15-second pressure sample

Two samples were taken 15 seconds apart while the game process was active:

| Metric | Delta |
| --- | ---: |
| `/proc/pressure/memory` some | +1,343 us |
| `/proc/pressure/memory` full | +1,267 us |
| Minor faults | +13,696 |
| Major faults | +2 |
| RSS | +2,660 kB |
| PSS | +2,892 kB |

The device had about 3.17 GiB `MemAvailable` and 2.72 GiB free swap at the
snapshot. This is not evidence of a sustained paging or reclaim bottleneck.

## What can still be true

Inactive resources may still be retained inside the guest allocation. The guest
is an Xbox 360 title with a fixed unified-memory model, and scene transitions
can legitimately leave textures, movies or minigame resources resident. Proving
that requires a scene-by-scene audit, not inferring from the installed tree
size.

The useful follow-up is:

- sample guest Ashmem PSS and file descriptors at title, each minigame and each
  movie boundary;
- track Vulkan texture-cache growth separately from the host node tree;
- identify large content pages that remain resident after a scene is known to
  be gone;
- only then consider an unload policy with guest-memory and cache-generation
  safety checks.

Do not unload game files based on their filenames or on the assumption that an
unused minigame is "not needed"; guest resource addresses and cache identity
must remain valid.

## Ranking

For the current title result:

1. Adreno GPU execution and the copy/transfer/resolve/present completion path;
2. actual raster draws and their render-target side effects;
3. scene-transition or cache-growth memory spikes;
4. steady-state host-filesystem residency.

The prior visible-title GPU sample was approximately 97.8% busy while this
memory sample showed effectively no sustained reclaim pressure. That is
consistent with a GPU workload bottleneck, not an over-eager game-file loader.

## Follow-up attribution and limits

The 873.1 MiB RSS / 679.4 MiB PSS categorized `smaps` snapshot and the separate
visible-title `dumpsys meminfo` snapshot came from different process IDs. Their
totals therefore identify the scale and the dominant classes, but must not be
added mapping by mapping as if they were one instant:

- guest `ASharedMemory` is the largest resident source in the categorized
  snapshot, at about 377.8 MiB RSS / 302.5 MiB PSS;
- `anon:libc_malloc` contributes about 245.6 MiB RSS / 244.6 MiB PSS, but the
  current evidence cannot divide it into runtime structures, driver state and
  translation/cache allocations;
- KGSL is about 916.2 MiB virtual but only about 53.3 MiB resident;
- the visible-title meminfo snapshot reports about 73.7 MiB Graphics PSS and
  49.8 MiB file-backed PSS;
- game-file-backed mappings remain zero.

This still excludes the installed tree as a whole from being resident. It does
not exclude a large one-shot `View()`, a scene-load spike, guest fixed-memory
retention, texture-cache growth, or a render-target/ASHMEM leak.

A same-PID root sample now follows one process from `LaunchTitle` through the
visible 2.6 FPS title. It records about 30.6 MB cumulative `rchar` shortly after
launch and about 89.7 MB at the visible title, while PSS remains around 700 MB
and memory pressure remains effectively zero. Only `Audio.xpac` and
`Blood.bik` are open from the game tree at that point. See
`docs/ANDROID_MEMORY_RESIDENCY_SAME_PID_20261119.md` for the timeline, exact
limits and evidence hashes. This strengthens the conclusion that steady-state
whole-tree residency is not the title bottleneck, while leaving scene-boundary
leaks and cache growth as open questions.

The next memory experiment should use one process and three repeated entries
into the same already-reachable scene. Sample before entry, at 1/5/15/60 seconds
after entry, and 60 seconds after exit. A second control stays in the heaviest
scene without transitioning for five minutes.

| Growth fingerprint | Most likely class |
| --- | --- |
| first entry grows, later entries plateau | warm-up/shared cache, not an unbounded leak |
| every identical entry/exit leaves a fixed increment | per-transition resource or cache retention |
| memory grows while remaining in place | time-based render-target, ASHMEM or native leak |
| only a short load peak, then returns to baseline | loading spike rather than steady pressure |

Each sample should capture the same PID, scene identity and resolution:
`dumpsys meminfo`, `/proc/<pid>/smaps_rollup`, categorized `/proc/<pid>/smaps`,
`maps`, `fdinfo`, `/proc/pressure/memory`, `/proc/meminfo`, `/proc/vmstat`, and
the available GPU/KGSL or DMA-BUF counters. A PID, scene or resolution change
invalidates that row of the comparison.

Stop and preserve evidence if battery reaches 5 percent, temperature reaches
45 C, `MemAvailable` falls below 512 MiB, or swap is rapidly exhausted. Do not
turn a three-sample trend into an unload policy without guest allocation and
cache-generation safety checks.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_memory_residency_20261119.txt` | 1976 | `813FC33A741F13BBA3C4775A62CA53B0E7E0AB328BBA2C000DB0C69A5B3C6A1F` |
| `analysis/android_visible_title_meminfo_a_20261119.txt` | 3226 | `7095C26A7AC2B830327986E19BA94C9A8A4C3D8BE6BB0DF4AE62F27913386E99` |
| `analysis/android_visible_title_meminfo_b_20261119.txt` | 3226 | `C6E9899B48EC6A97AFE2B9FB088449D16511A1878479E2A0158404539E43CDCD` |
| `analysis/android_visible_title_smaps_rollup_20261119.txt` | 663 | `D6C947821782A17B6EEA4706127038A8C40F4775938AA7944126937BF0B8798E` |

The app was force-stopped after the run, the screen was returned to asleep, and
the device was at 100% battery and 29.0 C.

At the later follow-up check on 2026-11-19, the game process was absent,
`mWakefulness=Asleep`, battery was 100 percent and battery temperature was
23.8 C.
