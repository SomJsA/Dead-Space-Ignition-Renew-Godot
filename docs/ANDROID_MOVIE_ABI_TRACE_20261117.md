# Android movie ABI trace: 2026-11-17

## Scope

The ROOT-enabled Xiaomi `2405CRPFDC` (`dc6ffe9`) was used for one bounded
startup probe. The screen was awake only while waiting for the first movie
request. The application was force-stopped immediately after the trace, and
the device returned to `Asleep`.

The probe adds passive `REX_DETOUR` bodies around:

- `sub_824AE9B8`, the high-level movie start;
- `sub_824E45B8`, the movie object setup;
- `sub_824ED738`, the Bink file/handle initialization.
- `sub_824EA660`, an IDCT/transform stage reached during movie decoding;
- `sub_824F12E8`, a Huffman stage reached during movie decoding.

Each detour calls the original guest function. No file data, playback state,
input, or rendering behavior is changed.

## Observed call

The post-install cold launch requested `EaHd.bik` about 44 seconds after the
Activity started.

```text
start begin guest=0xBBA3B6DC flags=0x00000000 name=EaHd.bik
open object=0x7017E7F8 flags=0x00000400 result=1 elapsed_us=51 path=game:\Resource\Movies\EaHd.bik
setup path_guest=0x7017EB40 flags=0x00000400 handle=0xBBA46B20 elapsed_us=3289 path=game:\Resource\Movies\EaHd.bik
start end result=1 elapsed_us=18774
```

The three guest stages all returned success. The setup result
`0xBBA46B20` is the first stable guest handle to carry into the host movie
backend. The measured setup and start costs are milliseconds, so the dominant
movie cost is in later decode, update, and upload work rather than opening.

## Decode duration

A second bounded run sampled the two decode stages after the movie start.
Over 64 approximately one-second windows, the hooks observed:

- 1,603 transform calls;
- 1,567,555 Huffman calls;
- a 76.5-second observation window while `EaHd.bik` was still active.

The clip's nominal duration is 13.75 seconds, so the current guest path is not
advancing it anywhere near real time on this device. The Huffman rate is bursty
and falls to zero for several seconds between groups, which rules out a simple
constant per-frame decode cost.

The speculative `sub_824ECDE8` probe never fired and is not the movie frame
clock. That detour has been removed. No rendering or playback behavior was
changed by either trace.

## Playback pump

Static follow-up identified `sub_824AE918` as the outer playback pump. It calls
`sub_824E5D08` to test the Bink time budget, returns early while a frame should
wait, and otherwise decodes, advances and draws. `sub_824AE7D0` exposes the
global active flag, while `sub_824AE830` is the cleanup path.

A third bounded run measured 27 one-second windows:

- 82 wait-query calls;
- 15 wait results and 67 ready results;
- 3.467 ms total time inside the wait-query function;
- active flag still true and no cleanup hit after about 30 seconds.

The wait loop is not the expensive part. Most pump calls report ready, after
which the guest performs the observed Huffman/IDCT work. This confirms that a
host video backend can remove substantial decode work, but it still must own
the playback clock, loop/end decision, skip and cleanup transition.

## Build and safety

- `libmain.so` SHA-256:
  `7DBFAEF4D753EA15C2FA108EC8A77ED6D8B534B86EF803171449FECC3366CC`
- APK SHA-256:
  `79F450CD7E612F9C3A57C8F4470C3E47EEA0C3A82FC8A9D258D010AB0E169755`
- battery after the run: 19%;
- battery temperature: 24.0 C;
- process stopped before the final power-state check;
- final `mWakefulness=Asleep`.

The small machine-readable record is
[`android_movie_detour_trace_20261117.json`](../analysis/android_movie_detour_trace_20261117.json).
The filtered logcat record is
[`android_movie_detour_trace_20261117.txt`](../analysis/android_movie_detour_trace_20261117.txt).
The decode trace is
[`android_movie_decode_trace_20261117.txt`](../analysis/android_movie_decode_trace_20261117.txt)
and
[`android_movie_decode_trace_20261117.json`](../analysis/android_movie_decode_trace_20261117.json).
The playback-pump trace is
[`android_movie_pump_trace_20261117.txt`](../analysis/android_movie_pump_trace_20261117.txt)
and
[`android_movie_pump_trace_20261117.json`](../analysis/android_movie_pump_trace_20261117.json).

The detours are compiled in but disabled by default. Enable them before
launching a bounded trace:

```powershell
adb -s dc6ffe9 shell setprop debug.hleig.movie_trace 1
adb -s dc6ffe9 logcat -s HLEIG-MOVIE:I
```

Reset the property to `0` after the run. With the property disabled, every
hook immediately calls the original function and emits no movie log.

The final gated build was validated for 55 seconds with the property at `0`.
`LaunchTitle` succeeded, the app remained alive, and logcat contained zero
`HLEIG-MOVIE` lines. The process was then stopped and the screen returned to
`Asleep`. The build and safety record is
[`android_movie_trace_gate_20261117.json`](../analysis/android_movie_trace_gate_20261117.json).

## Next gate

Use the captured handle to find the per-frame update/completion methods before
replacing any guest code. The host backend must prove all of the following in
order:

1. guest handle creation and movie metadata extraction;
2. per-frame frame counter and playback clock;
3. A-button skip;
4. natural completion and the caller's next state;
5. audio ownership and shutdown.

Only then should the runtime bypass Bink decode. A video overlay without that
state closure would leave the guest decoder running and would not meet the
performance or audio requirements.
