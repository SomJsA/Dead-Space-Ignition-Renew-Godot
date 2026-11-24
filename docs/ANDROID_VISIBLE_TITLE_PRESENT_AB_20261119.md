# Android visible-title present A/B: 2026-11-19

## Result

At the visible Android title state, moving final presentation from the
guest-output path (`requested=guest`) to the UI path (`requested=ui`) does not
improve frame cadence.

Both runs used:

```text
debug.hleig.phase_trace=1
debug.hleig.draw_ablation=off
debug.hleig.vulkan_black_frame=0
debug.hleig.hardware_crack_probe=0
```

Each process was warmed for 92 seconds, then 15 seconds of phase records were
captured. Both screenshots showed the same visible title scene and the standard
virtual XInput layout.

## Statistics

| Field | forced guest | forced UI |
| --- | ---: | ---: |
| Phase records | 42 frames | 44 frames |
| Frame interval p50 / p95 | `400 / 421 ms` | `399 / 466 ms` |
| PM4 p50 / p95 | `397083 / 422512 us` | `392597 / 474742 us` |
| Draw entry p50 / p95 | `3326 / 5446 us` | `3431 / 5320 us` |
| Render-target update | `1609 / 2641 us` | `1696 / 3108 us` |
| Transfer | `323 / 1020 us` | `325 / 796 us` |
| Resolve | `447 / 695 us` | `446 / 612 us` |
| Submit p50 / p95 | `103 / 219 us` | `73 / 338 us` |
| Present API p50 / p95 | `385275 / 404180 us` | `375814 / 453230 us` |
| Present calls | `2 / 2` | `1 / 1` |

The guest mode often issued two presents per phase bucket because the UI paint
path and the forced guest-output path overlapped. The UI mode issued one present
per bucket.

## Interpretation

The 350-385 ms cost is in the submit/present boundary, not in guest draw
translation. `vkQueueSubmit` CPU time is only 73-103 us in this clean warm
window. Present API is several hundred milliseconds.

This rules out the hypothesis that simply moving final present off the GPU
Commands thread is sufficient. The next diagnostic must determine:

1. the actual `VkPresentModeKHR` selected for the swapchain;
2. whether `vkQueuePresentKHR` is waiting on GPU completion through the present
   semaphore;
3. whether Android/SurfaceFlinger is throttling an image that is permanently
   `VK_SUBOPTIMAL_KHR`;
4. whether the 4-image swapchain/recreation policy or queue selection is
   forcing serialization.

Do not change the default present path until these are measured. The current
guest and UI paths both preserve correct visible content, but neither reaches
30 FPS.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_visible_title_guest_ab_20261119.logcat.txt` | 44932 | `68D2F6AE409CE628AFAC5A4CE82420C7ED82C9DDC305163F2CAFA88CFFF315AD` |
| `analysis/android_visible_title_guest_ab_threads_20261119.txt` | 5751 | `7A9925F394086FE8F521C75F0E2B92511464B950F79357FABBA7C543F7472D39` |
| `analysis/android_visible_title_guest_ab_20261119_small.png` | 181115 | `FF255CE89E32D1E91986B2DFD518FA1483A3D2526D7B174305A384F6B16F30ED` |
| `analysis/android_visible_title_ui_ab_20261119.logcat.txt` | 35906 | `A262E843B1255E74076638808B010DF7914589A8AC1ED854F5E1FA1A31D6FAA6` |
| `analysis/android_visible_title_ui_ab_threads_20261119.txt` | 5931 | `0358D4E2C8C321B4009A9C077C4940C75936C981782AFAA8EAF100149906F341` |
| `analysis/android_visible_title_ui_ab_20261119_small.png` | 180615 | `827197DA3782CC8E5D631756CD2EBC546237C6CEAAC20AE178224E945C1A0BB6` |

After each process, the app was force-stopped and the properties were reset.
The device returned to `mWakefulness=Asleep`. It was at 100% battery and
approximately 25.5 C after the paired run.
