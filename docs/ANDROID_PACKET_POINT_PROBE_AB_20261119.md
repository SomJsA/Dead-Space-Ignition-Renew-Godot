# Packet Attack no-output point probe A/B (2026-11-19)

## Scope

This run tested the default-off experiment:

```text
debug.hleig.packet_no_output_points=0|1
```

It skipped only the audited one-point / no-output family after
`RenderTargetCache::Update`. It did not suppress transfers, resolves, swapchain
operations or present.

Both runs used the same ADB navigation, input timing, 90-second sampling window
and installed runtime:

| Item | Value |
| --- | --- |
| APK | `D306BCF1B66A9BD7B151FC9D210328D4027C28C6062EA59FA4A488A7A1EB9344` |
| `librexgpu-xenos-vulkan.so` | `5A98BBFFEC6C7EE7E5165D2BFECDBBA669D8BA674DA7DFE7B779AD037600741D` |
| Device | `2405CRPFDC`, serial `dc6ffe9` |
| Display | 1920x1200 |
| Baseline power | 99%, 25.5 C at start; 98%, 26.0 C at end |
| Probe power | 98%, 26.0 C at start; 98%, 26.4 C at end |

## Results

| Metric | Property 0 | Property 1 | Delta |
| --- | ---: | ---: | ---: |
| Present calls | 242 | 242 | 0% |
| Effective present Hz | 2.626 | 2.608 | -0.69% |
| Present API p50 | 361,424 us | 363,376 us | +0.54% slower |
| Present API p95 | 455,447 us | 451,238 us | -0.92% |
| Present interval p50 | 378 ms | 381 ms | +0.79% slower |
| Present interval p95 | 469 ms | 471 ms | +0.43% slower |
| Script rate p50 | 79.44 Hz | 78.33 Hz | -1.40% |
| Script rate p95 | 80.79 Hz | 84.03 Hz | +4.01% |

The required improvement was at least 5% in present API p50 or p95. Neither
gate passed. The small, mixed deltas are inside run noise and the probe is
slightly worse on the primary interval metrics.

The property-1 screenshot also regressed visually. It contained large areas of
static/noise outside the authored subtitle and HUD. The property-0 comparison
retained the Packet Attack board and trails.

## Decision

Rejected and disabled.

```text
debug.hleig.packet_no_output_points=0
debug.hleig.packet_shadow=0
```

The process was force-stopped and the display returned to `mWakefulness=Asleep`.
The result must not be used as a broad draw-dedup optimization. Any later draw
lease must retain this family unless a scene-complete host renderer proves that
another consumer is not relying on it.

## Evidence

- Baseline structured summary:
  `analysis/android_packet_point_probe_baseline_20261119.logcat.summary.json`
  - 1,061 bytes
  - SHA-256 `A70D2875CC2481782285F858DF65199494B45CEA53674911DD3F6AC8E3C97EEA`
- Probe log:
  `analysis/android_packet_point_probe_probe_20261119.logcat.txt`
  - 30,320 bytes
  - SHA-256 `3C1F3AB66E8D22E19E20E485C20BD2AFD2537B4E6D0092FCE3C534D060E1C82D`
- Probe summary:
  `analysis/android_packet_point_probe_probe_20261119.logcat.summary.json`
- Valid property-0 visual:
  `analysis/android_packet_point_probe_baseline_20261119_small.jpg`
  - SHA-256 `F440D70425E51AF8A84CE42A0DC6395F1424745E4BFAE995A92CAA8044F644DB`
- Rejected property-1 visual:
  `analysis/android_packet_point_probe_probe_20261119_small.jpg`
  - SHA-256 `96F569768804FA99067CF23C65E67CC1DEDB3C4AC12EF103FE3DAF0B79E9EE98`

The property-0 raw log and PNG from this replay were invalid because
PowerShell text redirection corrupted the binary stream and a later Stage A
run reused the same filename. The structured baseline summary and valid small
JPEG above came from the immediately preceding property-0 run on the same
board and runtime. The replay script now captures on-device and uses
`adb pull`.

The replay telemetry files are present:

```text
analysis/android_packet_point_probe_probe_20261119.telemetry.txt
```
