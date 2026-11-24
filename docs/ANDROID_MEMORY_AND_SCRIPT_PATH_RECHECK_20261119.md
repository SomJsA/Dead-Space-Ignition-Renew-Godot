# Android memory and script-path recheck (2026-11-19)

## Result

The hypothesis that the complete installed game or every unused campaign and
minigame asset is resident in process memory is not supported.

The current process still has a large active working set, but the measured
pages are primarily current graphics allocations and anonymous runtime memory,
not a copy of the entire installed tree. Capacity pressure, swapping, and
whole-tree loading therefore do not explain the 2.4-2.6 FPS title path.

This run also established a navigation fact that changes the Hardware Crack
probe interpretation: selecting Ignition from the title menu reaches
`SoftwareHack\Hack_1_1.hack`, not Packet Attack or Hardware Crack.

## Current process sample

The installed debug APK was the artifact built for checkpoint `08a8739`.
`dumpsys meminfo` for PID `16201` reported:

| Measurement | Value |
| --- | ---: |
| Total PSS | 812,326 kB |
| Total RSS | 1,009,380 kB |
| Native Heap PSS | 252,712 kB |
| Ashmem PSS | 309,889 kB |
| EGL mtrack PSS | 97,720 kB |
| `.so` mmap PSS | 45,901 kB |
| Swap PSS | 185 kB |

The larger same-PID samples from the earlier audit reached about 1.15 GB RSS
with roughly 545 MB of graphics/shmem PSS and 306-328 MB of anonymous PSS.
See
[`ANDROID_MEMORY_RESIDENCY_SAME_PID_20261119.md`](ANDROID_MEMORY_RESIDENCY_SAME_PID_20261119.md).

Those numbers are materially different from loading the approximately 1.6 GiB
installation into the application. The earlier audit measured only about
119-123 MB cumulative `rchar` at the active scene, about 14-16 MB physical
`read_bytes`, and no game-payload file mapping beyond the open audio/shader/FBO
handles.

## Script-path evidence

The run used a single cold process and completed only these ADB interactions:

```text
warning screen: hold virtual A
title screen:   hold virtual A
title menu:     hold virtual A on Ignition
```

The resulting level identity was unambiguous:

```text
HLEIG-LEVELID: script path machine=830809DC context=7017F5A0
arguments=BB4584AC path_ptr=BBA38078 campaign_packet=0
path=SoftwareHack\Hack_1_1.hack
```

The Hardware Crack path probe in the same window emitted
`Script path staged=0 path=<garbage>`. That is a probe parsing failure, not
evidence that Hardware Crack was entered. The independent level-identity record
shows that the real script was the first Software Hack.

Do not use the invalid Packet object or the Hardware Crack path-stage failure
as lifecycle evidence. The next Hardware Crack runtime attempt must first
advance the save/story state until `HLEIG-LEVELID` reports a
`HardwareCrack\Hack_*.crack` path.

## Performance implication

The active process is memory-heavy enough that a host presenter must reuse
existing resources and avoid a second full scene copy. The evidence does not
support filename-based eviction or forced unloading of campaign/minigame
assets. Cross-scene cache growth remains a separate question that requires
repeated entries into the same heavy scene on one PID.

The measured title overlays in this run reported about 2.5-2.6 FPS, p95 frame
time around 400-469 ms, and maximum frame time around 520-780 ms. That matches
the existing active graphics/transfer bottleneck, not a low-memory failure.

## Artifacts

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_script_path_and_memory_current_20261119.logcat.txt` | 619 | `257FF203FFD7ACD442F36D6F639D64E2A188F58A8FFF14FE5DAB3F910BE3CA75` |
| `analysis/android_script_path_and_memory_current_20261119.meminfo.txt` | 3,226 | `A9CF848F7693215A0B96AAEE2DF54CF1FE199DBE84FC80E4270D06728FAAE519` |

Installed APK:

```text
15,671,527 bytes
4A11A63C5B437F96982D842B1214767E8E8679195DA83F614CDDB17AEC99901D
```

## Safety

Preflight was 100 percent, 23.4 C, screen asleep, no game process, and all
debug properties `0`. The highest observed temperature was 25.8 C. The game was
force-stopped afterward, all four debug properties were cleared, and completion
was verified at 100 percent, 25.8 C, `mWakefulness=Asleep`, with
`mHoldingDisplaySuspendBlocker=false` and no game process.

`game/` was not modified.
