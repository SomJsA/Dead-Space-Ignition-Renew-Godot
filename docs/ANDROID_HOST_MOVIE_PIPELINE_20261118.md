# Android offline host-movie pipeline: 2026-11-18

## Result

The source-only offline pipeline is implemented in:

- `tools/host_movie_pipeline.py`
- `tools/test_host_movie_pipeline.py`

It audits the complete game media tree, selects one canonical source per movie,
transcodes Bink directly to H.264/AAC, verifies the result, resumes without
re-encoding valid outputs, and emits the ADB import commands needed by the
Android host player.

The implementation was run against the real game tree:

- 540 `.bik` files were found and SHA-256 hashed;
- the files collapse to 45 canonical movies with 12 byte-identical copies each;
- 17,097,209,520 source bytes were audited read-only;
- content conflicts across duplicate groups: 0;
- 45 of 45 canonical movies converted successfully;
- every output passed an additional full FFmpeg decode check;
- output media total: 1,447,675,535 bytes;
- output duration total: 2,785.33 seconds;
- PC capture required for canonical `.bik` sources: none.

No source under `game/` was written. Generated MP4 files remain under the
ignored `build/host_movies/` directory and are not committed.

## Why direct transcode works

The installed FFmpeg build contains:

- `binkvideo`
- `binkaudio_dct`
- `binkaudio_rdft`
- `libx264`
- `aac`

All 45 canonical files are genuine pre-rendered Bink movies. A source sample
confirmed that `Blood.bik` is only the animated title background, while the
interactive menu UI is guest-rendered over it. `Comic1_1.bik` is a complete
comic sequence with picture and audio already present in the Bink file.

Capturing those raw movies from a PC would only decode and encode the same
pixels again. It would add a capture dependency without improving source
detail.

## Conversion contract

The default settings deliberately preserve the source:

| Property | Contract |
| --- | --- |
| container | MP4 |
| video | H.264, `libx264` |
| resolution | source resolution, currently 1280x720 |
| frame rate | source timestamps, `-fps_mode passthrough` |
| quality | CRF 17, preset `slow`, `yuv420p` |
| audio | AAC, 192 kbit/s |
| sample rate | source sample rate, 44.1 or 48 kHz |
| channels | source channels, stereo |
| metadata | source metadata preserved plus source SHA-256 |
| startup | `+faststart`; `moov` before `mdat` |
| promotion | write `.partial.mp4`, validate, then atomic replace |

There is no scale filter, forced frame-rate conversion, or 1080p upscale.

## Resume and validation

An output is skipped only when all of these checks pass:

1. source SHA-256 still matches the manifest;
2. conversion-spec fingerprint still matches;
3. output file size and SHA-256 match;
4. video is H.264 with source width and height;
5. decoded frame rate matches the source within tolerance;
6. duration matches within tolerance;
7. AAC stream count, sample rate, and channel count match the source;
8. the MP4 is faststart;
9. optional `--decode-check` decodes the complete output.

A failed or interrupted run leaves no promoted partial output. The next run
discards the stale partial and repeats that movie. The output directory has an
exclusive lock so two conversion processes cannot race the same manifest.

The actual resume test ran the four focus movies a second time:

```text
Blood.bik      skipped_valid
Comic1_1.bik   skipped_valid
EaHd.bik       skipped_valid
TRMANUAL1.bik  skipped_valid
```

## Focus conversions

| Source | Output bytes | Output SHA-256 | Video | Audio | Duration |
| --- | ---: | --- | --- | --- | ---: |
| `Blood.bik` | 7,733,528 | `83a83e7aeb48308f2b2b657905e01c818cafe4cd08ca951259491a4cc0fceaf0` | H.264 1280x720 30 fps | AAC 44.1 kHz stereo | 40.011 s |
| `Comic1_1.bik` | 60,880,439 | `28e470ddecb963122555473ac51285be32a53881200db78b259b129744f6b79f` | H.264 1280x720 24 fps | AAC 48 kHz stereo | 124.400 s |
| `EaHd.bik` | 14,251,729 | `bb48a1cce15ce6c6ef2e7243931b6dab4837aaaf0efa515f03fabba311ffb43f` | H.264 1280x720 29.97 fps | AAC 48 kHz stereo | 13.760 s |
| `TRMANUAL1.bik` | 52,664,208 | `f076ada3ff907fec23c62e06b0195eeecb1dc56216cd0d003b9ea8269e00f0d2` | H.264 1280x720 23.976 fps | AAC 48 kHz stereo | 51.320 s |

Frame-aligned quality samples against the decoded Bink source:

| Output | SSIM all | PSNR average |
| --- | ---: | ---: |
| `EaHd.mp4` | 0.992956 | 47.49 dB |
| `Blood.mp4` | 0.993953 | 50.37 dB |
| `Comic1_1.mp4` | 0.992993 | 46.57 dB |
| `TRMANUAL1.mp4` | 0.989798 | 44.81 dB |

These are source-versus-encode metrics, not a claim that Bink source detail was
restored or enhanced.

The full per-file conversion list, source hashes, output hashes, frame rates,
durations, and audio fields are in
[`android_host_movie_pipeline_20261118.json`](../analysis/android_host_movie_pipeline_20261118.json).

## Mainline coverage batch

The main worktree already contained four generated MP4 files when the remaining
coverage work started:

- `Blood.mp4`
- `Comic1_1.mp4`
- `EaHd.mp4`
- `TRMANUAL1.mp4`

The user-reported device staging was `Comic1_1.mp4` and `TRMANUAL1.mp4`.
Independently of that report, the other two files were already present in the
main build directory and were also preserved byte-for-byte. This reduced the
remaining copy batch from 43 to 41 without re-encoding any of the four existing
mainline outputs.

The 41 missing files were copied from the isolated verified pipeline output
into `build/host_movies`, with a destination hash check after every copy:

- copied files: 41;
- copied bytes: 1,312,145,631;
- copy failures: 0;
- combined mainline movies: 45;
- combined output bytes: 1,406,076,304;
- full decode failures across all 45: 0;
- missing mainline movies after the batch: 0;
- disk free before copy: 114,771,017,728 bytes;
- disk free after verification: 113,456,500,736 bytes;
- disk consumed including generated evidence: 1,314,516,992 bytes.

All requested priority outputs are present:

```text
Comic1_2.mp4
Comic1_3.mp4
Comic1_4.mp4
HCMANUAL1.mp4
HCMANUAL2.mp4
HCMANUAL3.mp4
SOMANUAL1.mp4
SOMANUAL2.mp4
SOMANUAL3.mp4
TRMANUAL2.mp4
Comic4_1.mp4
Comic4_2.mp4
```

The main build now contains a combined ignored coverage manifest and a 41-command
ADB push list. The push list was generated but not executed in this branch:

- `build/host_movies/coverage_manifest_20261118.json`
- `build/host_movies/coverage_verify_20261118.csv`
- `build/host_movies/coverage_verify_20261118.json`
- `build/host_movies/coverage_pipeline_verify_20261118.json`
- `build/host_movies/adb_push_remaining_41_20261118.txt`

Machine-readable batch and disk evidence:
[`android_host_movie_batch_coverage_20261118.json`](../analysis/android_host_movie_batch_coverage_20261118.json).

The mixed mainline manifest can be checked directly without re-encoding:

```powershell
python tools/host_movie_pipeline.py verify `
  --game-root game `
  --output build/host_movies `
  --manifest build/host_movies/coverage_manifest_20261118.json `
  --all `
  --decode-check
```

## Runtime policy audit

The movie categories and intended presentation are:

| Family | Count | Presentation | Capture |
| --- | ---: | --- | --- |
| Comic | 35 | full-screen host overlay | no |
| Hardware Crack manual | 3 | full-screen host overlay | no |
| Packet Attack manual | 2 | full-screen host overlay | no |
| System Override manual | 3 | full-screen host overlay | no |
| Publisher splash | 1 | full-screen host overlay | no |
| Title background | 1 | host background underlay | no |

The pipeline contract marks guest Bink fallback as forbidden. Missing or invalid
media must be reported and fixed in staging rather than silently returning to
guest Bink decode.

There is one runtime integration blocker in the current Android app:
`HostMoviePolicy` still classifies `Blood.bik` as guest-composited. Removing
that branch without adding a host underlay would put the full-screen
`TextureView` above the guest title/menu UI.

The correct next step is a host video underlay below a transparent, composited
guest UI layer, or a renderer-level video texture behind the guest UI. This
pipeline does not pretend that an interactive UI should be baked into the
background movie.

## PC capture decision

No canonical `.bik` needs PC D3D12 capture. The only reasons to use PC capture
are:

- FFmpeg cannot decode a source; current audit has no such source;
- a needed movie contains live guest UI or compositing that is not in the Bink
  picture;
- a localized or platform-specific overlay must be evaluated as a rendered
  composite, not as a replacement for interactive UI.

When capture is unavoidable, use the normal-size PC D3D12 port, not a
320x180 diagnostic window:

1. run the scene at a stable known size, preferably the source 1280x720 logical
   region;
2. disable scaling, filters, subtitles, and debug overlays;
3. capture losslessly to FFV1/MKV at the source frame rate;
4. verify first and last frames and audio alignment;
5. encode to H.264/AAC only after capture;
6. keep the capture and final encode outside `game/`.

Do not capture an interactive menu into a loop video unless the UI remains a
separate live layer.

## Missing decoder installation

The current host has a full FFmpeg build with Bink decoders. If another machine
does not, use a full build and verify before running:

```powershell
ffmpeg -hide_banner -decoders | Select-String 'binkvideo|binkaudio'
ffmpeg -hide_banner -encoders | Select-String 'libx264|aac'
```

An equivalent source build needs at least:

```text
--enable-libx264
--enable-decoder=binkvideo
--enable-decoder=binkaudio_dct
--enable-decoder=binkaudio_rdft
--enable-encoder=libx264
--enable-encoder=aac
```

The proprietary RAD Bink SDK is not required while this FFmpeg path continues
to decode the audited files. If FFmpeg support regresses, a licensed Bink
decoder can emit lossless frames and PCM, after which the same H.264/AAC
contract can be applied.

## Commands

Audit every media copy:

```powershell
python tools/host_movie_pipeline.py audit `
  --game-root game `
  --output build/host_movies `
  --hash-all
```

Convert one or more focus movies:

```powershell
python tools/host_movie_pipeline.py convert `
  --game-root game `
  --output build/host_movies `
  --name EaHd.bik `
  --name Blood.bik `
  --name Comic1_1.bik `
  --name TRMANUAL1.bik `
  --decode-check
```

Convert the complete canonical set and resume valid outputs:

```powershell
python tools/host_movie_pipeline.py convert `
  --game-root game `
  --output build/host_movies `
  --all `
  --decode-check `
  --stop-on-error
```

Verify outputs later:

```powershell
python tools/host_movie_pipeline.py verify `
  --game-root game `
  --output build/host_movies `
  --all `
  --decode-check
```

Print the staging commands:

```powershell
python tools/host_movie_pipeline.py adb-commands `
  --manifest build/host_movies/manifest.json `
  --output build/host_movies
```

The resulting Android destination is:

```text
/sdcard/Android/data/com.hleig.xbox360/files/host_movies
```

Example direct push:

```powershell
adb push build\host_movies\EaHd.mp4 `
  /sdcard/Android/data/com.hleig.xbox360/files/host_movies/EaHd.mp4
```

## Evidence

- Test log:
  [`android_host_movie_pipeline_tests_20261118.txt`](../analysis/android_host_movie_pipeline_tests_20261118.txt)
- Frame-aligned quality log:
  [`android_host_movie_pipeline_quality_20261118.txt`](../analysis/android_host_movie_pipeline_quality_20261118.txt)
- Machine-readable result:
  [`android_host_movie_pipeline_20261118.json`](../analysis/android_host_movie_pipeline_20261118.json)
- Local ignored manifest:
  `build/host_movies/manifest.json`
- Local ignored full verification:
  `build/host_movies/verify_all.json`

## Device staging result

All 45 outputs were pushed to:

```text
/sdcard/Android/data/com.hleig.xbox360/files/host_movies
```

The device directory contains 45 MP4 files and about 1.3 GB of data. A
device-side `sha256sum` inventory matched every manifest hash:

```text
expected=45
seen=45
mismatches=0
all_match=true
```

Machine-readable result:
[`android_host_movie_device_stage_20261118.json`](../analysis/android_host_movie_device_stage_20261118.json).

This means the normal Android runtime lookup can now resolve every audited Bink
name rather than falling through to guest decode. It does not remove the
separate host-underlay work for `Blood.bik`.

## Device playback proof

The already-running landscape title was driven through:

```text
A (close sign-in warning)
Start
A (Ignition)
```

The guest request for `Comic1_1.bik` resolved to the host MP4:

```text
HLEIG-HOSTMOVIE: Staging .../host_movies/Comic1_1.mp4 token=2
HLEIG-HOSTMOVIE: async start name=Comic1_1.bik result=1
HLEIG-HOSTMOVIE: Playing token=2 duration=124421
```

The menu and host-rendered comic are both visible in the device capture. The
guest diagnostics still report only about 2.6 FPS, but the video no longer waits
on the guest Bink decode path. Hardware/codec present smoothness still needs a
frame-timing recording; Android `screenrecord` under the already saturated
guest path stopped after about 52 ms, so that recording is not accepted as
playback evidence.

- Menu plus host Comic1 capture:
  [`android_host_movie_comic1_contact_20261118.jpg`](../analysis/android_host_movie_comic1_contact_20261118.jpg)
  (SHA-256
  `DCF8FD9801C82ACCED4AC1ADB9820A1EE6340AA7A87281E309C67DA462828DB2`)
- Filtered host movie log:
  [`android_host_movie_comic1_20261118.txt`](../analysis/android_host_movie_comic1_20261118.txt)
  (SHA-256
  `43578274747156702C99E243AB62CDD300D76F51FE144F9470BB638F0EEDD542`)

No line reports `Host movie not staged` or a guest fallback for this transition.

## Residual risks

- The title background still needs a host-underlay/guest-alpha runtime path;
  the current policy's guest-composited branch is not pipeline-compliant.
- The host clock, A skip, natural completion, and truth relay remain runtime
  responsibilities and were not exercised on a device in this branch.
- H.264/AAC hardware decode capability varies by Android device profile.
- Subtitle localization remains a separate overlay track and is not burned into
  these movies.
- Direct transcoding preserves the 1280x720 source only. It does not recover
  detail absent from the Xbox Bink asset.
