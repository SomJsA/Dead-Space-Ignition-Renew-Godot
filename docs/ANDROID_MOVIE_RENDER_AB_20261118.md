# Android movie rendering A/B: 2026-11-18

## Result

The pre-rendered movie path does not need another PC capture or a second
transcode. All 45 canonical Bink movies were already converted to H.264/AAC and
staged on the device outside `game/`. On the final `TextureView` path,
`EaHd.mp4` produced:

- 413 video frames over about 14.0 seconds at the declared 30 FPS;
- 5 dropped frames;
- natural MediaPlayer completion with audio present;
- the correct `EaHd` guest splash relay;
- guest cleanup after the native 31-tick splash exit, then `Blood.bik`.

The apparent green-screen stall after the host movie is therefore not a movie
decode failure. It is the guest splash gate's 31-tick exit running at the
current guest render rate, followed by the guest title background.

## A/B evidence

| Build | Presentation | Decoded frames | Dropped | Playing | Result |
| --- | --- | ---: | ---: | ---: | --- |
| 19:30 final baseline | `TextureView` | 413 | 5 | 14.008 s | smooth movie; title after splash cleanup |
| 19:06 baseline | `TextureView` | 413 | 5 | 14.249 s | same smooth playback |
| 19:11 experimental | opaque `SurfaceView` | 319 | 224 | 14.039 s | video layer starved |
| 19:13 experimental | opaque `SurfaceView` | 315 | 218 | 14.434 s | video layer starved |

The `SurfaceView` experiment was reverted. It did not solve the guest scene
stall and made MediaPlayer drop roughly one third of the presentation
opportunities.

The final APK measured 2.6 guest FPS after the movie. Its native overlay
reported a 382.1 ms latest frame, 448.7 ms p95, and 223.24 ms average guest
present API time. This is the same guest GPU/transfer bottleneck documented in
[`ANDROID_HOST_SCENE_PERFORMANCE_20261118.md`](ANDROID_HOST_SCENE_PERFORMANCE_20261118.md),
not a host movie codec problem.

## EaHd completion timeline

The final run established this sequence:

```text
19:30:51.248  MediaPlayer finished EaHd naturally
19:30:51.642  guest observed host wait state 2
19:30:51.642  native stop + F820/F800 splash relay
19:30:52..03  splash root +388 advanced 1 through 31
19:31:03.456  guest movie cleanup began
19:31:03.826  cleanup completed
19:31:03.850  Blood.bik requested
```

Only `EaHd.bik` is eligible for the splash truth relay. Comic, manual, and
other host movies return the guest "wait complete" value and must not fabricate
the splash-exit callback.

## Remaining title issue

The real title scene is reached, but the guest displays the recurring sign-in
change warning. The current relay temporarily forces the selected user state
to zero while the splash gate is active. Removing the warning requires the
profile/sign-in epoch fix already outlined in
[`REVERSE_SPLASH_SIGNIN_GATE_20261118.md`](REVERSE_SPLASH_SIGNIN_GATE_20261118.md);
the movie completion fix itself is working.

## Evidence

- [`android_movie_eahd_trace_after20_20261118.png`](../analysis/android_movie_eahd_trace_after20_20261118.png)
- [`android_movie_eahd_trace_after20_20261118_small.jpg`](../analysis/android_movie_eahd_trace_after20_20261118_small.jpg)
- [`android_movie_eahd_trace_excerpt_20261118.txt`](../analysis/android_movie_eahd_trace_excerpt_20261118.txt)
- [`android_movie_render_ab_20261118.json`](../analysis/android_movie_render_ab_20261118.json)
- [`android_media_metrics_eahd_20261118.txt`](../analysis/android_media_metrics_eahd_20261118.txt)

Final hashes:

```text
app-debug.apk
52B2B1587FDEE9C28F7EB2F0B6D9ECF03746E82219A19AECD55B5949A5747BA3
libmain.so
BFEAF1541D14CD9712F22E1658D0FE7D6201CB9781B2249DC692A7CDDC66BC7F
librexgpu-xenos-vulkan.so
F1B4E2E8CB383D943841D4688B96C16241A66935CDA584FC2B092822C341233A
```

