# Android visible-title draw and transfer classification: 2026-11-19

## Scope

This checkpoint adds a default-off classifier for Vulkan `IssueDraw` entry
paths and a default-off, single-mode ownership-transfer ablation.

The diagnostic changes:

- count `IssueDraw` calls that become EDRAM copies;
- count calls that exit because rasterization is not needed;
- count calls that are rejected by surface pitch or geometry checks;
- count calls that reach render-target update as raster draws;
- count draw failures;
- count final ownership-transfer draws by mode;
- optionally skip only the final draw of one selected transfer mode.

The transfer ablation does not skip render-target update, resolve/clear,
resolve/readback, guest-output submission, final raster draws or present.

## Build

Runtime source:

```text
C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118
```

Build output:

```text
out/android-arm64/librexgpu-xenos-vulkan.so
bytes: 53,186,160
SHA-256: DD271C71C6FF2AA4C1F4D3AB52ABCCD435CF7DF0224CF772D2D7F5F759D058CA
```

Debug APK:

```text
bytes: 17,725,705
SHA-256: 3378F9D48005A27887B7545BE303CAA0B612B22DEB4E20DD51B40D4080376104
```

The Android Xenos Vulkan target compiled successfully. Gradle
`testDebugUnitTest assembleDebug` passed. Static checks in
`tools/check_android_present_phase_trace.ps1` passed, including the new
classification and transfer-ablation assertions.

The reproducible incremental patch is:

```text
patches/rexglue-android-draw-transfer-classification.patch
```

## Visible-title classification

The device reached a visible title after the normal cold-start interval. A
15-second stable baseline recorded 40 frame lines:

The first visible-title confirmation is
`analysis/android_draw_class_probe_startup_20261119_small.jpg`; it shows the
complete title logo before any transfer ablation.

| Entry class | Count p50 |
| --- | ---: |
| `draw_entries` | 159 |
| Raster reached RT update | 141 |
| EDRAM copy | 16 |
| No rasterization output | 2 |
| Zero surface pitch | 0 |
| No geometry | 0 |
| Failure | 0 |

Transfer counts per frame:

| Transfer mode | Count p50 | Meaning |
| ---: | ---: | --- |
| 0 | 7 | Color to depth |
| 1 | 13 | Color to color |
| 2 | 17 | Depth to depth |
| 3 | 17 | Depth to color |
| 4 | 8 | Color to stencil bit |
| 5 | 22 | Depth to stencil bit |
| 6 | 1 | Color plus host depth to depth |
| 7 | 6 | Depth plus host depth to depth |
| 8 | 0 | Color plus host-depth-copy to depth |
| 9 | 2 | Depth plus host-depth-copy to depth |

Resolve calls were 16 per frame.

This corrects the earlier interpretation of the draw-identity log. The title
does execute roughly 141 raster draws per frame. The draw-identity probe logged
only four entries because it deduplicates by the identity tuple
`(VS, PS, primitive, index count, color mask)`; the 141 calls reuse four unique
tuples in the sampled window.

## Transfer-mode A/B

All runs requested UI-thread presentation, kept draw ablation off, and used the
same visible-title state.

| Run | FPS | Frame interval p50 / p95 | PM4 p50 | Present API p50 | Ablated transfers |
| --- | ---: | ---: | ---: | ---: | ---: |
| baseline | 2.591 | `383 / 484 ms` | 384.8 ms | 366.2 ms | 0 |
| mode 5 | 2.718 | `366 / 384 ms` | 362.1 ms | 347.8 ms | 17 |
| mode 2 | 2.924 | `334 / 368 ms` | 339.3 ms | 321.4 ms | 17 |

Mode 5 is depth-to-stencil-bit transfer. Mode 2 is depth-to-depth transfer.

The mode 2 screenshot lost the lower `IGNITION` title layer, and the mode 5
screenshot lost most of the title logo. Both modes therefore carry visible
content and are not valid production suppression targets.

Even the most favorable single-mode removal remains below 3 FPS and leaves more
than 320 ms in the submit/present completion path. Single transfer removal is
not a route to the 30 FPS target.

## Consequence

Generic title rendering remains dominated by work that participates in visible
content:

```text
roughly 141 raster draws
roughly 149 transfer draws
16 resolves
the associated GPU completion/present path
```

The next useful generic investigation is narrowly limited to proving whether
any of the 17 depth-to-depth transfers are redundant ping-pong ownership
changes. They must be coalesced or elided by state semantics, not removed by
mode number alone.

If that audit does not reveal a large safe reduction, further title-only generic
optimization cannot plausibly close the gap to 30 FPS. Host scene takeover or
whole-surface replacement remains required for target gameplay scenes.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_draw_class_probe_startup_20261119.png` | 1275563 | `F943ACCB4395FA523017C99306727E561ED30C6D2CE216399EBA1C26CD2A930C` |
| `analysis/android_draw_class_probe_startup_20261119_small.jpg` | 60345 | `0788D183428573B558C10D2068199136DA38427FA45E5ADC214357D3286DEA7C` |
| `analysis/android_draw_class_baseline_20261119.logcat.txt` | 39239 | `B7F80EC4A774488CF8C5A0F95F89AA0FC8C67AB783384E1E2000C461F113D2E0` |
| `analysis/android_draw_class_baseline_20261119.json` | 3042 | `88C6A245F8D2CC22964B017202FF26C2C81C113CA5677B6120E4B42969D61650` |
| `analysis/android_draw_class_baseline_20261119.png` | 1026889 | `4048A222CAB5FE34ABBA4A49604C364291E41FD8F0CF2F61A351AC75AA8933BA` |
| `analysis/android_draw_class_baseline_20261119_small.jpg` | 59918 | `0A6251393302BAE37CAA2A180C68E0BC64BBD19CB536B6FB7FBD8F21279503F6` |
| `analysis/android_transfer_mode5_ablation_20261119.logcat.txt` | 40214 | `FC6E0C960D39AA0306B24CBB724760E4009B8FF0E510289DC9F7D72EFE3C02AA` |
| `analysis/android_transfer_mode5_ablation_20261119.json` | 3047 | `B87C2A38EFE758B33B7D7CAF7C6F7A04052DAA35F8150684CEBBECCA79EEEB22` |
| `analysis/android_transfer_mode5_ablation_20261119.png` | 752899 | `2E3D3295F77038B1BF499F899434247CC3E7B29FC9FEB0E46C19D48DDEB92BAC` |
| `analysis/android_transfer_mode5_ablation_20261119_small.jpg` | 46415 | `56E460472A3297F26A05206F54782C9CE95DAD6A40FA6345D5920A173B800F9E` |
| `analysis/android_transfer_mode2_ablation_20261119.logcat.txt` | 44135 | `E723844DCD6948C4266FB4E567C9AC4F569A75CFBEB6B461911DA03AA1CFE2C1` |
| `analysis/android_transfer_mode2_ablation_20261119.json` | 3047 | `270CB05712F2E05A42684A6A15FA075C77654711A3783DF9644FCFE2367C6C75` |
| `analysis/android_transfer_mode2_ablation_20261119.png` | 1030226 | `E71D2A49EFA98C9F4E44A1A8ED6CF39C6FFF9C4CED2281AC959CFED141849E3F` |
| `analysis/android_transfer_mode2_ablation_20261119_small.jpg` | 53381 | `A278F2308D2515E67192419A665A919652604FCA55D549D3A9272C309A4B371D` |

The device was force-stopped after the A/B. Properties were restored to safe
defaults, and the screen returned to `mWakefulness=Asleep`. Battery was 100% and
temperature approximately 31.0 C.
