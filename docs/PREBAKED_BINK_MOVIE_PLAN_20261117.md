# Pre-baked Bink movie plan: 2026-11-17

## Answer

Yes. The game's cinema material is already standalone pre-rendered media, so it
can be transcoded and played with Android's hardware video decoder instead of
being decoded and uploaded through the emulated guest path.

This does not apply to real-time gameplay or interactive minigame rendering.
Those still need the emulator.

## Inventory

`Resource/Movies` contains 45 Bink files:

- all 45 are 1280x720;
- 43 are 24 FPS;
- one is 30 FPS;
- one is approximately 29.97 FPS;
- total duration is about 46 minutes 24 seconds;
- total Bink source size is about 1.42 GB;
- median duration is about 51.7 seconds;
- longest movie is `Comic1_5.bik` at about 206.8 seconds.

Examples:

- `EaHd.bik`: 1280x720, approximately 29.97 FPS, 13.75 seconds;
- `Comic1_1.bik`: 1280x720, 24 FPS, 124.38 seconds;
- all probed files carry 48 kHz stereo `binkaudio_dct`.

The machine-readable inventory is
[`bink_movie_inventory_20261117.json`](../analysis/bink_movie_inventory_20261117.json).

## Important limitation

The source is 720p. Re-encoding as 1080p can improve playback and scaling, but
it cannot restore detail that was never present in the Bink source. Upscaling
must be labelled as an enhancement, not a true 1080p remaster.

## Why simply putting MP4 files in the APK is not enough

The guest code currently opens and decodes Bink data itself. Adding MP4 files
or drawing a video on top does not stop that guest work unless the movie
playback path is intercepted.

The required runtime shape is:

1. detect which `.bik` movie the title requested;
2. pause or bypass guest Bink decode/render;
3. play the matching H.264/HEVC/AV1 file through Android MediaCodec/ExoPlayer;
4. preserve the game's movie clock, skip/A action and completion callback;
5. resume normal guest rendering after playback.

## Rollout

The safest first target is `EaHd.bik`, followed by the long Comic movies.
Tutorial movie families can follow after the movie-state hook is proven.

Derived files must stay outside `game/` and should not be committed to Git.
They can live in app-specific files or be distributed as an optional offline
media pack.

The helper
[`transcode_bink_movie.py`](../tools/transcode_bink_movie.py) emits standalone
H.264, HEVC or AV1 files with fast-start metadata and converted stereo AAC.
It never writes the source Bink file or promotes an asset into the game tree.

The shortest clip, `Comic2A_5b.bik`, was transcoded to a temporary H.264/AAC
file as a tool smoke test. `ffprobe` confirmed 1280x720 H.264 plus AAC, an
8.36-second duration and an 838,408-byte output. The temporary file was
deleted after validation.

## Next technical gate

Identify the title's Bink open/decode/present path. The XEX has no obvious
exported Bink symbol strings, so the practical route is:

- trace guest file opens for `Resource/Movies/*.bik`;
- correlate the caller with movie-state updates and skip handling;
- hook the narrow movie playback module or generated guest function;
- verify skip, audio sync and end-of-movie callback over ADB.

The first `.bik` open trace is complete. `EaHd.bik` opened through
`sub_824AE9B8` -> `sub_824E45B8` -> `sub_824ED738` -> `sub_821495F8`.
The high-level movie start and Bink handle initialization are now identified as
the primary hook candidates. See
[`ANDROID_MOVIE_OPEN_TRACE_20261117.md`](ANDROID_MOVIE_OPEN_TRACE_20261117.md).

The first ABI-level detour run confirms that the start, setup and open stages
all return success and exposes guest handle `0xBBA46B20` for `EaHd.bik`.
Setup/open take only milliseconds, so host integration must intercept the
later decode/update path rather than merely replacing file loading. See
[`ANDROID_MOVIE_ABI_TRACE_20261117.md`](ANDROID_MOVIE_ABI_TRACE_20261117.md).

A second trace observed the later Huffman and transform stages directly.
`EaHd.bik` was still active after 76.5 seconds despite its 13.75-second source
duration. Hardware video playback therefore also needs an explicit host clock
and completion bridge; matching the guest's current frame cadence would not
restore real-time playback.

The root simpleperf sample is recorded in
[`ANDROID_MOVIE_SIMPLEPERF_20261117.md`](ANDROID_MOVIE_SIMPLEPERF_20261117.md).
It confirms that movie work is not the only problem: timing, SDL input polling
and guest synchronization remain large independent costs. Host video playback
must therefore be one layer of the port, not the sole performance claim.
