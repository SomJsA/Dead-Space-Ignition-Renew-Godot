# Android host movie POC: 2026-11-17

## Status

An Android host playback path is implemented for pre-rendered Bink movies
converted to MP4. It is a development POC and is disabled by default because
the guest script continuation after movie completion is not yet correct.

When enabled, the current async path:

- initializes the guest movie object and global state;
- starts Android `MediaPlayer` without blocking the guest script thread;
- presents into an app-owned `TextureView` with an independent subtitle layer;
- skips the complete guest Bink decode/upload path;
- observes natural completion or A/tap skip in the outer guest update loop;
- falls back to the original guest Bink path when the MP4 is missing or the
  media backend fails.

## Feature flags

All experimental paths are off by default:

```text
debug.hleig.host_movie=1   enable the async host movie path
debug.hleig.movie_trace=1  enable Bink decode/pump/timeline traces
debug.hleig.movie_fast=1   fast-forward diagnostic for the guest Bink pump
```

The normal release configuration must leave all three at `0`.

## EaHd test media

`EaHd.bik` was read only and transcoded outside `game/`:

- source SHA-256:
  `9522C7FE06FDF2D9E7DE38FBE1FD232FF42C3E5DCF4012CCF268AF0999B2AD0C`
- source size: 12,754,276 bytes;
- output: `build/host_movies/EaHd.mp4`;
- output SHA-256:
  `4E0ECDC6EF6B1955C978DA2CEADB031EB34B992AC9110ADAF9172323DCC00EAF`;
- output size: 10,742,284 bytes;
- H.264 1280x720 plus AAC 48 kHz stereo;
- duration: 13.76 seconds;
- neither the Bink source nor the MP4 was promoted into `game/`.

The MP4 was staged at:

```text
/sdcard/Android/data/com.hleig.xbox360/files/host_movies/EaHd.mp4
```

## Successful checks

1. Missing MP4 falls back without a crash. Java reports
   `Host movie not staged: EaHd.mp4`, the native bridge returns false, and the
   guest Bink pump continues.
2. The EA logo is visibly rendered by the host `TextureView`.
3. Native logs confirm that guest movie object initialization still runs, while
   Bink decode and frame upload are suppressed after the async host handoff.
4. Natural playback completes in 13.78 seconds, matching the 13.76-second
   media duration.
5. `KEYCODE_SPACE` maps to A/tap skip and finishes the host video early.
6. With all experimental properties at `0`, a 55-second cold launch reached
   `LaunchTitle`, kept the guest path alive, emitted zero `HLEIG-HOSTMOVIE` and
   zero `HLEIG-MOVIE` lines, stopped the process and returned the screen to
   `Asleep`.

Visible host frame:
[`android_host_movie_playing_20261117.jpg`](../analysis/android_host_movie_playing_20261117.jpg)

## Blocking result

After host completion or skip, the guest continues presenting frames but the
script remains on a black screen with only the virtual controller overlay.
The following variants all produced the same result:

- guest start followed by manual `sub_824AE830` cleanup;
- synchronous host playback with cleanup after completion;
- complete bypass of `sub_824AE9B8`, returning success without creating any
  guest movie object;
- replaying A after cleanup;
- sending Start;
- waiting 12 seconds and 60 seconds after completion;
- a temporary guest Bink fast-forward diagnostic with wait overridden to ready.
- the async bridge with `sub_824AE768` stop followed by cleanup;
- the async bridge with `sub_8243D9D0`/`sub_8243DE28` completion ordering;
- the async bridge with the `sub_8243EC40` skip-like callback.

The 60-second black-screen record is
[`android_host_movie_after_skip_black_20261117.png`](../analysis/android_host_movie_after_skip_black_20261117.png).
The POC trace is
[`android_host_movie_bypass_trace_20261117.txt`](../analysis/android_host_movie_bypass_trace_20261117.txt).

This proves the remaining issue is not decode speed, Surface presentation,
audio clock, A routing or a short transition. The script/task continuation
that normally receives Bink completion is still missing.

The 2026-11-18 follow-up resolves the guest-endian pointer, identifies state 2
as a movie replay branch, and shows that guest initialization plus host
playback can restore visible frames only by letting the expensive guest Bink
decode resume. See
[`ANDROID_MOVIE_STATE_MACHINE_20261118.md`](ANDROID_MOVIE_STATE_MACHINE_20261118.md).

## Build

- `libmain.so` SHA-256:
  `5BC589887B06C07745FD8520F5C68ADB51D30BE5CD34896A6108149F30FAAFCD`
- APK SHA-256:
  `8009D3CA314B82ED93CBC723EEDCAC1A42C348A81031BFCD657D10D1041F4970`

## Next gate

Map the movie operation in the `sub_823F0E68` script interpreter and identify
the continuation token or callback that consumes Bink completion. The host
backend should signal that exact continuation while still suppressing guest
Bink decode. Do not enable `debug.hleig.host_movie` by default until the next
movie/scene advances after both natural completion and A skip.
