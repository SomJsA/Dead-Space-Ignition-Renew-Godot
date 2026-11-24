# Android movie-open trace: 2026-11-17

This was a bounded ADB probe with the screen on only while tracing the first
Bink open. The game was then force-stopped and the screen returned to `Asleep`.

## Result

The title opened:

`/data/user/0/com.hleig.xbox360/files/x360rs_verified/58410A7B/Resource/Movies/EaHd.bik`

with access flags `2148532353`.

The captured recompiled call chain was:

```text
librexfilesystem.so
librexkernel.so
sub_821495F8   generic file-open helper
sub_824ED738   Bink handle/file initialization
sub_824E45B8   Bink movie-object setup
sub_824AE9B8   high-level movie start
sub_8243F1F8
sub_823F0E68
sub_823F30A0
sub_824A0088
sub_8243F548
```

The generated source locations are:

- `sub_824ED738`: `projects/ds_ignition/generated/default/ds_ignition_recomp.56.cpp`;
- `sub_824E45B8`: `projects/ds_ignition/generated/default/ds_ignition_recomp.36.cpp`;
- `sub_824AE9B8`: `projects/ds_ignition/generated/default/ds_ignition_recomp.17.cpp`;
- `sub_8243F1F8`: `projects/ds_ignition/generated/default/ds_ignition_recomp.25.cpp`;
- `sub_823F30A0`: `projects/ds_ignition/generated/default/ds_ignition_recomp.37.cpp`.

## Interpretation

`sub_824AE9B8` accepts the movie name and initializes playback state. It builds
the path, opens the file and calls the Bink-oriented setup path.

`sub_824ED738` initializes a 324-byte object, opens the file through the generic
host helper and stores the resulting handle at object offset `84`.

These are the first narrow candidates for a host movie backend:

- hook `sub_824AE9B8` to detect a requested movie and launch the host video;
- replace `sub_824ED738` only after the guest movie-state, skip and completion
  ABI are understood.

A blind replacement at the generic file helper is not safe because many
non-movie assets use the same path.

## Rejected profiler

`simpleperf record -p <pid>` was attempted during the movie window, but the
non-root device rejected `perf_event` with `Permission denied`. No sample was
created. The app was nevertheless stopped and the screen returned to sleep.

## Tooling

The dormant tracing patch is
[`rexglue-android-movie-open-trace.patch`](../patches/rexglue-android-movie-open-trace.patch).
Enable it with:

```powershell
adb -s dc6ffe9 shell setprop debug.hleig.movie_trace 1
adb -s dc6ffe9 logcat -s HLEIG-MOVIE:I
```

The property was reset to `0` after the probe. The full logcat was reduced to
the small machine-readable stack record
[`android_movie_open_trace_20261117.json`](../analysis/android_movie_open_trace_20261117.json).
