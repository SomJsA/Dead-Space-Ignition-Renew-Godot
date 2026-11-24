# Android visible-title memory audit: 2026-11-19

## Answer

Memory pressure is plausible enough to measure, but this run does not support it
as the primary cause of the stable roughly 400 ms visible-title frame interval.

The process has a large footprint, but it is not holding the complete extracted
game tree as private application memory. Most of the reported RSS is shared or
file-backed memory, with guest/native and Ashmem allocations forming the largest
resident groups.

## Snapshot

Device total RAM:

```text
MemTotal       5833372 kB
MemAvailable   1657868 kB
SwapTotal      4194300 kB
SwapFree       2714612 kB
```

Application:

```text
PSS total       768847 kB
RSS total       957116 kB
Private Dirty   635932 kB
Private Clean    50044 kB
SwapPss            191 kB
Native Heap     256468 kB PSS
Ashmem          309867 kB PSS
Graphics         73720 kB
Code             37668 kB PSS
```

`smaps_rollup` for the process reported:

```text
Rss         881692 kB
Pss         692209 kB
Pss_Anon    278735 kB
Pss_File     49750 kB
Pss_Shmem   363723 kB
Swap         13420 kB
```

The RSS/PSS difference is consistent with substantial shared mappings and
Android/GPU buffers. The diagnostic cannot infer that every extracted game file
is resident.

## Memory-pressure interval

Two samples were taken 15 seconds apart at the visible-title state.

`/proc/pressure/memory`:

```text
some total delta: 3078 us / 15 s
full total delta: 2970 us / 15 s
avg10 / avg60 / avg300: 0.00 / 0.00 / 0.00
```

`/proc/<pid>/stat`:

```text
minor faults: 156609 -> 172461   (+15852 in 15 s)
major faults:  74155 ->  74168   (+13 in 15 s)
```

`dumpsys meminfo`:

```text
PSS total: 759034 -> 759386 kB  (+352 kB)
SwapPss:      191 ->    106 kB  (-85 kB)
```

The application was not continuously faulting file pages from storage or
increasing its swap footprint during the measurement window. The 13 major
faults and 3 ms memory-pressure increment are too small to explain a steady
350-400 ms present call on their own.

## What can still matter

The footprint is still high enough to justify bounded follow-up:

- inspect guest-memory reservation and commit behavior;
- inspect the 310 MB Ashmem usage and whether it is primarily guest memory,
  graphics buffers or shared media surfaces;
- identify duplicate texture/resource mappings retained by the texture cache;
- measure `Pss_Shmem` and graphics-memory growth through Packet Attack,
  Hardware Crack and movie transitions;
- verify whether the system's 1.48 GB used swap affects cold transitions even
  when visible-title memory pressure is flat.

Do not introduce an asset-unload policy from this evidence alone. It could
break guest resource addresses, texture identity or movie/scene transitions.

## Ranking

Current evidence ranking for the visible-title 2.4 FPS result:

1. Vulkan submit/present and GPU/compositor completion path;
2. guest draw GPU execution, which the `late` ablation shows contributes
   roughly 120-150 ms;
3. resource/memory behavior, plausible for spikes or transition stalls but not
   demonstrated as the steady-state cause;
4. CPU draw translation, render-target transfer and resolve, each only a few ms
   at p50.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_visible_title_meminfo_20261119.txt` | 3226 | `BE22E18AA6DF451468E7818124A9E588A6DBA0BA98A32A0D5963D9F175232150` |
| `analysis/android_visible_title_meminfo_a_20261119.txt` | 3226 | `7095C26A7AC2B830327986E19BA94C9A8A4C3D8BE6BB0DF4AE62F27913386E99` |
| `analysis/android_visible_title_meminfo_b_20261119.txt` | 3226 | `C6E9899B48EC6A97AFE2B9FB088449D16511A1878479E2A0158404539E43CDCD` |
| `analysis/android_visible_title_proc_meminfo_20261119.txt` | 1278 | `176384065FADEA033C463F84272A67228B60E6829DE2A3E238D6E7889E0750CA` |
| `analysis/android_visible_title_proc_status_20261119.txt` | 1111 | `C20954F37C7F10B7947A831125F2DB6F6E99518C425A0B491477EB2CCA85EC82` |
| `analysis/android_visible_title_smaps_rollup_20261119.txt` | 663 | `D6C947821782A17B6EEA4706127038A8C40F4775938AA7944126937BF0B8798E` |
| `analysis/android_visible_title_proc_stat_20261119.txt` | 321 | `D6A714A714176AFFECE341B989DF20334FC3ECE9DC02B8F08B8AC3C657E02B9D` |
| `analysis/android_visible_title_stat_a_20261119.txt` | 321 | `7E16A1389064F2CB8146D64AC2DF7D92A6074F4CA07265B379F76FD34BBD7F70` |
| `analysis/android_visible_title_stat_b_20261119.txt` | 321 | `B885B9E06FEC98350D7ADEB4D24DB1CE6B0A96C2EFC967EE88B52229C57FAAE1` |
| `analysis/android_visible_title_pressure_a_20261119.txt` | 110 | `6AC5998CC5A621DF9CED52BFDBFA2EE2A0406BA90951F0439558AA066DC1BF0C` |
| `analysis/android_visible_title_pressure_b_20261119.txt` | 110 | `8B7EFF9DC14BC2B5ED5DCF0DC011FBD309963A5F4643A38FE571FFB82A9696E8` |
| `analysis/android_visible_title_gfxinfo_20261119.txt` | 3294 | `BC5B2FBCC3E4E8788EE99B8E26975C263AA4DB50DA3E1E2DFBFB7643FF86F0DA` |

The device was force-stopped and returned to `mWakefulness=Asleep`. Battery was
100% and temperature approximately 26.0 C.
