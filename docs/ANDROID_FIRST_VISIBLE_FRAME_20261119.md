# Android first visible frame: 2026-11-19

## Result

The Android Vulkan source-to-present chain is working. After a long black
startup interval, the same content probe that sampled black at 0 and 30 seconds
after the first guest refresh sampled a non-black title frame at 60 seconds.

The paired screenshot (`analysis/android_bfc_delay60_20261119_small.png`)
shows the complete `DEAD SPACE IGNITION` title art, the virtual controller, and
the live diagnostic overlay.

This separates two defects that were previously conflated:

1. Android was black for a long time during startup, but the final Vulkan
   source/copy/swapchain/present chain can display correct non-black content.
2. The visible title is still only about 2.4 FPS and is not playable at the
   requested 30 FPS target.

## Delayed samples

All runs used the default-off content probe and sampled once per process:

```text
debug.hleig.vulkan_black_frame=1
debug.hleig.vulkan_black_frame_sample_after_ms=0|30000|60000
debug.hleig.phase_trace=0
debug.hleig.draw_ablation=off
debug.hleig.android_present_mode=inline
```

| Delay after first refresh | swap_id | source | guest gamma | swapchain | Result |
| --- | ---: | --- | --- | --- | --- |
| 0 ms | 1 | `0/64 non-black` | `0/64 non-black` | `0/64 non-black` | black |
| 30000 ms | 86 | `0/64 non-black` | `0/64 non-black` | `0/64 non-black` | black |
| 60000 ms | 166 | `64/64 non-black` | `64/64 non-black` | `64/64 non-black` | visible title |

The 60-second sample values were:

```text
source:        mean RGB  0,135,0
guest gamma:   mean RGB  0,133,0  gamma=compute fxaa=0
swapchain:     mean RGB  0,133,0  has_effect=1
```

In every sampled case:

```text
guest_publish result=published
guest_refresh result=submitted
final_consume refresh_ok=1
full_clear_after_guest=0
final draw executed
present result=VK_SUBOPTIMAL_KHR
```

The black samples therefore were not caused by a full clear after the guest
draw, a skipped final draw, or a permanently broken gamma/present path.

## Visible title performance

The visible-title screenshot reported:

```text
FPS          2.4
low          1.0
average      3.3
frame        418.0 ms
frame p95    892.8 ms
frame max   1015.3 ms
present avg  256.37 ms
present p95  434.70 ms
present max  828.49 ms
guest ok     1/1
present      0x3B9ACDEB
```

This is first-visibility evidence, not a 30 FPS acceptance result. The title
remains approximately 12 times slower than the 33.33 ms frame budget.

## Interpretation

The observed startup sequence is now:

```text
surface/swapchain ready
  -> mailbox inactive, clear-only presents
  -> first active guest output is still black
  -> black remains at +30 s
  -> non-black title content appears by +60 s
  -> screenshot confirms visible title
```

The next performance work should use the visible-title state and guest scene
cadence. The next render diagnostics should use the known visible
`swap_id=166` baseline instead of treating the first active mailbox as a
failure.

Do not optimize or suppress:

- the initial clear-only presents before the first guest mailbox;
- guest-output transfer/copy/gamma merely to make the startup faster without a
  measured phase;
- the final full clear, which was not responsible for this black interval;
- the present path as permanently broken, because it displayed the title.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_bfc_delay30_20261119.logcat.txt` | 357249 | `9841F9B0B376A05AEB0790767BDA975A8D4291A93A13DFB24935E0522ED9CB39` |
| `analysis/android_bfc_delay30_20261119.png` | 111295 | `60EA79856644171CC431ACEB185572992218289149F421264ED57E3CDB83EBBE` |
| `analysis/android_bfc_delay60_20261119.logcat.txt` | 509179 | `30B70EC5CAE2632C071B14F08DC229B8B00DE8314B2E3B0F2B8D0B00FE34F4A1` |
| `analysis/android_bfc_delay60_20261119.png` | 1473072 | `4D9F08B80FE335C01DFBE64BFA3704B87A6B5F97A6839E7FC9A240BBF5E70512` |
| `analysis/android_bfc_delay60_20261119_small.png` | 240158 | `373CFFEDACD439CD01FB92FA78B070A10E5C93241DE7739532FA81CB90EF5A17` |

APK:

```text
bytes: 15767902
SHA-256: 3A70AB979E1AF91FDDBCE4A900D392FC480D9D2BD7CE86F8E9A728F2F6BEEC3D
```

Final device state: app force-stopped, screen `mWakefulness=Asleep`, 100%
battery, about 24.7 C.
