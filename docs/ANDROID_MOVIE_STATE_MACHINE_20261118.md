# Android movie state machine probe: 2026-11-18

## Status

The host movie backend remains an experimental, default-off POC. This probe
did not produce a playable continuation after `EaHd.bik`; it proved that the
script VM is still running, then narrowed the remaining gap to the guest
scene/render state established after the splash-exit transition.

The normal build is unchanged: `debug.hleig.host_movie=0` and
`debug.hleig.movie_trace=0`.

## Confirmed call shape

`sub_8243F1F8` is entered from the movie operation at `0x823F1A2C` with:

```text
machine = 0x830809DC
context = 0x7017EEA0
context+12 = 0xBB458248
movie name = EaHd.bik
```

The first probe read `context+12` with a host-endian `u32` and printed
`0x488245BB`. Re-reading it through `rex::be_u32` produced `0xBB458248`, which
matches the surrounding guest pointers. Diagnostics must use guest byte order.

The movie operation writes `machine+36 = 4` before the callback. On return the
context holds `state24 = 2`, while `machine+36` remains `4`.

## Results

1. Complete bypass of `sub_824AE9B8`: the host MP4 completes visibly, then the
   guest presents a black surface. Waiting, A, Start and cleanup variants did
   not produce a later script operation.
2. Forcing `machine+36 = 2` after the callback: the script re-entered the same
   movie operation and staged the MP4 repeatedly. State 2 is a loop-back path,
   not completion.
3. Forcing `machine+36 = 3` after the callback: no replay, but the screen still
   stayed black and no later script operation was logged.
4. Guest Bink baseline with the host switch off: the guest continued to present
   a visible animated blue scene. This proves the post-movie black result is
   specific to the host bypass state, not an unconditional guest clear/present
   failure.
5. Initializing the guest movie object, playing the host MP4, and skipping the
   cleanup delivered visible guest movie frames after completion, but guest Bink
   decode resumed. That is not a shippable host backend because it restores the
   expensive decode path.
6. Default-property regression: 55 seconds after launch reached `LaunchTitle`,
   emitted zero `HLEIG-MOVIE`/`HLEIG-HOSTMOVIE` lines, and ended with no app
   process and `mWakefulness=Asleep`.

## Async host bridge

The second iteration removed the architectural mistake in the first POC: the
MediaPlayer no longer blocks inside `sub_824AE9B8`.

1. The guest movie object and global state are initialized.
2. Android MediaPlayer starts asynchronously.
3. The script callback returns immediately.
4. The guest pump receives `BinkWait = 1` while the host owns the movie.
5. Natural completion or A skip is observed by the outer update loop.

The async path was verified on-device:

- `async start` returned immediately;
- the script callback exited with `machine36=4`, `state20=0`, `state24=2`;
- A/Space skip changed the Android player to
  `Finished state=2 reason=key skip`;
- the native side observed the finished state through `sub_824E5D08`;
- the pump stayed in the wait branch instead of decoding Bink.

The remaining failure is the exact end/skip event consumed by the script.
`sub_824AE768` alone produced a visible green clear, but the pump remained
active. Adding cleanup returned to black. Completion marker `sub_8243D9D0`
with `sub_8243DE28`, and the skip-like `sub_8243EC40`, also failed to produce a
later script operation.

A separate guest-path input check used two 1.6-second virtual-A holds at the
computed A-button center `(1841,1018)`, spaced three seconds apart. Bink decode
continued and no movie callback appeared. This points to skip input not
reaching the guest state machine, rather than merely a missing completion
callback.

The late host-skip check then waited about ten seconds into EaHd. The host
surface reported `Finished reason=touch skip`, and the subsequent A holds
produced `button down index=0` / `button up index=0` logs after cleanup. There
was still no guest movie callback or next script operation. Overlay delivery is
therefore proven; the guest skip/confirmation consumer remains unresolved.

The keyboard path was checked independently: two late `KEYCODE_SPACE` presses on
the guest Bink path also produced no skip callback, and the decode windows
continued. This rules out both virtual XInput A and ADB Space as the missing
injection mechanism.

The guest input manager hook then closed the remaining delivery question. During
guest EaHd playback, `sub_824C19C8` observed:

```text
title input A changed buttons=0x1000
title input A changed buttons=0x0000
```

The Bink decode window continued before and after both edges. Virtual A reaches
the title input manager; the movie remains active because the guest movie
state/confirmation logic does not consume that A edge.

The adjacent `sub_824C1E58` state at the A edge was `mode460=1`, `mode462=0`.
An experimental, default-off gate clear changed `mode460` to `0` on A down, but
the game restored it to `1` and still produced no skip callback. The mutation
was removed; only the read-only input/mode trace remains.

The normal pump calls `sub_824AE890` when its pump query reports completion;
`sub_824AE830` is cleanup. Calling `sub_824AE890` directly from the host start
hook is not equivalent to a pump completion. The next implementation must
suppress the guest pump until the object can be finalized through its native
outer update order, or reproduce that order exactly.

## Pump, notify and script-context follow-up

The next passive probe added snapshots for the movie object, the script
operation context, and the two completion/skip latch bytes. It left all
behavioral flags unchanged.

The host-skip trace established:

1. `sub_8243EC40` is not a movie-object completion operation. The snapshot
   immediately before and after the call was identical:
   `object=0xBBA46B20`, `+8=412`, `+12=1`, `+700=0`, `+828=0`.
2. `sub_824AE830` did null the movie object and cleared the active flag, but
   no later `sub_8243F1F8` movie operation appeared.
3. `sub_824AE890` fired repeatedly during playback. Its snapshots advanced
   `+12`, `+416/+420`, `+700` and related buffer state; it is a pump/notify
   stage, not the missing completion callback.

A 105-second guest fast-forward run produced the same negative result without
host presentation:

- one initial movie script operation;
- 57 one-second notify samples;
- no completion callback, skip callback, cleanup, or later movie operation;
- `+700` advanced to 2022 while `+12` repeatedly cycled through the 412-entry
  range and `+828` remained 1.

This means the movie metadata duration cannot be used as the guest completion
signal. The guest player remained internally active beyond the clip duration
under the diagnostic pump. The real transition is gated by the movie/skip
contract or a consumer of the active/notify globals, not by a simple timer.

The script operation itself exits with `machine+36=4`, `context+20=0`, and
`context+24=2`. The interpreter at `0x823F1A2C` therefore advances, so host
cleanup must not invent a second script completion; it must produce the state
that the surrounding game systems expect after the movie window.

## Script VM and splash-exit handoff

The next read-only hooks wrapped `sub_823F0E68` plus the script operand
helpers. They leave guest memory and control flow unchanged.

- `sub_8211E700` pops script VM operands. It is not a movie wait function.
- `sub_823EC8B8` pushes three script values and `sub_823EC930` pushes two.
- The first post-cleanup operand window pushed
  `1, 0, 1, 0x1BB, 0x0B, 0`, then popped six values.
- Later polling stabilized on `1, 0, 1, 0x1B3, 0x0B, 0`, again popping six
  values per round.
- The VM stack continued to be pushed and popped after cleanup. There was no
  frozen waiter at the helper boundary.

The previous `next=0xBBA3B878` label was a diagnostic misinterpretation.
Reading the field after cleanup as guest text exposes a source filename:

```text
Z:\DSIgnition\code\Source...
```

It is not the next VM operand pointer. A later PC byte window also contains
the ASCII string `-->Exited splashes`, tying the `0x1BB` to `0x1B3` state flow
to the splash-exit path rather than an isolated script deadlock.

The finalize-order matrix separated object cleanup from scene handoff:

| Variant | Result |
| --- | --- |
| `sub_824AE768` stop only | green clear |
| stop then `sub_824AE830` cleanup | black |
| close Bink and clear the active flag manually | black |
| defer cleanup by several frames | black |
| cleanup then Start input | black |
| notify after cleanup | black |

The close-only, deferred-cleanup, notify-after-cleanup, and cleanup-then-Start
frames are byte-identical black screenshots. A post-cleanup `uiautomator` dump
contains zero `TextureView` and zero `SurfaceView` nodes, so the black result is
not a remaining Java host-player overlay.

The evidence therefore rejects both the earlier VM-wait theory and the Java
overlay theory. Cleanup completes, but the guest does not establish the next
scene and its first render state. The next implementation must compare the
guest-baseline splash exit with the host-cleanup path around the next scene
load, first clear and first draw, then reproduce the native movie/splash
completion order without guest memory writes.

## Native completion-order follow-up

Generated-code review located the missing ordering. `sub_824AE830` is
destructive teardown, not a scene transition. Native completion is owned by
the surrounding `sub_824C03E0` transition, which conditionally calls cleanup
and then immediately runs the post-cleanup state/render bootstrap:

```text
sub_824AE830
sub_824A1280
sub_824A0C10
sub_824A8458
sub_82484080
sub_824A0E70(3)
sub_82430B28
```

The host wrapper called cleanup directly and therefore bypassed
`sub_824A0E70(3)` and the rest of that sequence.

The Bink wrapper itself has no EOS transition:

- `sub_824AE768` calls `sub_824E5EC0(object, 1)`, setting `object+236=1` and
  pausing the tracks. It is stop/pause, not completion.
- `sub_824E5D08` returns `1` for both "not due" and "paused"; there is no
  native EOS return in this function.
- Returning `BinkWait=0` means "decode now", so it restarts guest decode work.
- `sub_824E6480` advances next-frame metadata and wraps past the final frame
  back to frame `1`.

A read-only `sub_824C03E0` hook then recorded the live splash object during
guest playback:

```text
object=0x7017FAB0
+24=0 +25=0 +384=0 +388=0 +395=1
```

The guest baseline logged 249 splash ticks and one movie script operation.
Calling native stop and returning `BinkWait=0` once produced one notify, but
the next original `BinkWait` returned `1` with `movie_active=1`. Adding
`movie_fast` forced 87 decode windows through the 1..412 guest frame counter,
wrapped the counter, increased `+700`, and returned to the EA intro image.
Cleanup still did not run and active never cleared.

The smaller metadata-tail experiment called the native wait branch, then one
`sub_824E6480` without `sub_824E6478` decode. The tail fired once, cleanup
remained zero, and the next `BinkWait` still returned `1`. The visible result
stayed at the stop-only green clear instead of returning to black.

This rejects "return zero until the clip drains" and proves that the missing
completion event is outside the Bink wrapper, most likely in the splash/scene
manager. Cleanup must wait until that manager establishes the replacement
scene and its first render state.

## Splash-root completion callbacks

Generated-code tracing identifies the script-facing splash transitions:

- `sub_8243F820` reads the first argument from the script call frame and writes
  the splash root's `+24` enter flag;
- `sub_8243F800` uses the same input shape and writes the root's `+25` exit
  flag;
- the root object is stored at `0x8267CD38`, uses vtable `0x82000E60`, and
  owns the child engine at `root+20`;
- the sign-in/profile manager pointer is `0x8267CA5C`; its four dwords are the
  cached `XamUserGetSigninState(i)` values, not UI controls.

`sub_824C03E0` consumes `+24/+25`. When the root is in exit state, it reads the
selected user index from `engine+2400`, masks its low byte, and looks up that
user's sign-in state. A nonzero state keeps resetting `root+388`. Only when the
selected user's state is zero does `+388` count through 31 ticks and authorize
the full teardown/scene bootstrap sequence.

This explains why replaying only `root+25` was insufficient. The next passive
probe wraps `sub_8243F820`, `sub_8243F800` and `sub_824C03E0`, logging:

- caller LR and script call frame;
- root/vtable ownership;
- `+24/+25/+384/+385/+388` and the four `+395` slot bytes;
- child engine, selected user and all four sign-in-state values;
- movie active/notify state.

The trace must prove the native enter/exit ordering before host EOS relays
those callbacks. Direct writes to `root+24/+25` and manual calls to
`sub_824A1280`, `sub_824A0C10` or `sub_824A0E70(3)` remain disallowed.

### Splash-root runtime baseline

The first passive device baseline captured both native callbacks:

- `sub_8243F820`: caller `0x823F1A2C`, frame `0x7017F620`, `arg0=0`;
- `sub_8243F800`: caller `0x823F1A2C`, frame `0x7017F210`, `arg0=0`;
- root `0x7017FAB0`, vtable `0x82000E60`, engine `0xBAE2B620`;
- manager `0xBAE140C0`, selected user `0`, states `1,0,0,0`;
- both callbacks left `root+24/+25/+388` at zero.

This proves the expected argument shape is
`arg0 = *(*(call_frame+12))`, and false calls do not publish the splash flags.
`XamUserGetSigninState(0)` is hardcoded to `1` by the current ReXGlue XAM
implementation, so the selected user state also blocked the `+388` countdown
even after `root+25` was set.

The generated guest code loads `engine+2400` as a big-endian 32-bit word and
uses its low byte. A diagnostic that reads only the first byte at
`engine+2400` misses the selector; this caused one failed bypass iteration.

### Splash context relay negative result

The follow-up host EOS experiment scanned the live script-context
neighborhood, found a nonzero argument, and relayed it through
`sub_8243F820` and `sub_8243F800`:

```text
movie context:  0x7017EEA0
truth context:  0x70177244
truth arg0:     0x40040000
root +24:       1
root +25:       1
root +388:      0
selector:       0
slots:          1,0,0,0
```

The root remained in this state for 286 splash ticks. Cleanup never ran,
`+388` never advanced, and the captured frame was the same solid green clear
as the stop-only experiment. The virtual-control overlay remained visible.

This closes the relay-only hypothesis. A nonzero F820/F800 argument is
sufficient to publish the enter/exit flags, but the selected user's sign-in
state must also read as zero before `sub_824C03E0` can count the 31-tick exit
and establish the next scene.

### Successful host-movie continuation

The final implementation keeps user 0 selected and temporarily replaces only
that user's cached sign-in state with zero for the duration of one
`sub_824C03E0` call, then restores the exact original state before returning.
This avoids the out-of-bounds `root+395+user` access caused by the earlier
out-of-range selector experiment and does not change persistent
`XamUserGetSigninState(0)`.

Runtime sequence:

```text
host movie finished
sub_824AE768 native stop
F820/F800 relay with nonzero script context
root +24 = 1, +25 = 1
root +388: 0 -> 30 over 31 guest ticks
cleanup begin
cleanup end elapsed_us=358963
root +24 = 0, +25 = 0, +384 = 1, +388 = 0
guest requests Blood.bik
```

The visible result is the real Dead Space Ignition title screen rather than a
green clear or black frame. The normal host path (`host_movie=1`,
`movie_trace=0`, `movie_stack_trace=0`) reaches the same transition and then
falls back to guest Bink for an unstaged movie. After staging the converted
`Blood.mp4`, the device completed `EaHd -> Blood -> Blood` with two clean
cleanup transitions and no sign-in-status warning.

See
[`ANDROID_HOST_MOVIE_CONTINUATION_20261118.md`](ANDROID_HOST_MOVIE_CONTINUATION_20261118.md).

## Evidence

- Guest baseline continues to animate:
  [`android_guest_movie_after_probe_20261118_small.jpg`](../analysis/android_guest_movie_after_probe_20261118_small.jpg)
  (SHA-256
  `02D61944254546A561D956C44F29C6CB1BF5ACE49452A44EEEE7245BA7106955`)
- Guest object initialized, host MP4 finished, cleanup skipped:
  [`android_host_movie_no_cleanup_probe_20261118_small.jpg`](../analysis/android_host_movie_no_cleanup_probe_20261118_small.jpg)
  (SHA-256
  `077B539E261AEEE215B32D5A3FD40EEE5D028B0392EC1A4822FF32CC6A548ED0`)
- Machine-readable summary:
  [`android_movie_state_machine_20261118.json`](../analysis/android_movie_state_machine_20261118.json)
- Default-property regression log:
  [`android_input_mode_default_regression_20261118.txt`](../analysis/android_input_mode_default_regression_20261118.txt)
- Async host log:
  [`android_host_movie_async_probe_20261118.txt`](../analysis/android_host_movie_async_probe_20261118.txt)
  (SHA-256
  `81F60668FC138295F39B647A9977ED011F3AEE2404969362F3B879E2573D3A50`)
- A skip log:
  [`android_host_movie_skip_continue_probe_20261118.txt`](../analysis/android_host_movie_skip_continue_probe_20261118.txt)
  (SHA-256
  `90F794E6484C4F1DCF20DE249ECAD26BE746FF1B14C7279F668C8DEE283BD350`)
- Stop-only green clear:
  [`android_host_movie_stop_path_probe_20261118.png`](../analysis/android_host_movie_stop_path_probe_20261118.png)
  (SHA-256
  `8C58B897FE8767762577A968A23B1E6741640344957878E307C9DA94AE33183F`)
- Two A-hold guest trace:
  [`android_guest_movie_double_a_trace_20261118.txt`](../analysis/android_guest_movie_double_a_trace_20261118.txt)
- Host skip followed by guest A trace:
  [`android_host_movie_forwarded_a_20261118.txt`](../analysis/android_host_movie_forwarded_a_20261118.txt)
- Late keyboard Space trace:
  [`android_guest_movie_late_space_trace_20261118.txt`](../analysis/android_guest_movie_late_space_trace_20261118.txt)
- Guest input-manager A trace:
  [`android_guest_movie_title_input_a_20261118.txt`](../analysis/android_guest_movie_title_input_a_20261118.txt)
- Mode gate / skip-unlock negative result:
  [`android_movie_skip_unlock_probe_20261118.txt`](../analysis/android_movie_skip_unlock_probe_20261118.txt)
- Host skip object/notify snapshots:
  [`android_movie_pump_notify_probe_20261118.txt`](../analysis/android_movie_pump_notify_probe_20261118.txt)
- Guest fast-forward completion probe:
  [`android_guest_fast_completion_probe_20261118.txt`](../analysis/android_guest_fast_completion_probe_20261118.txt)
- Compact probe summary:
  [`android_movie_script_context_20261118.json`](../analysis/android_movie_script_context_20261118.json)
- Earlier script VM context trace:
  [`android_movie_vm_context_probe_20261118.txt`](../analysis/android_movie_vm_context_probe_20261118.txt)
- Negative notify-clear trace:
  [`android_movie_notify_clear_probe_20261118.txt`](../analysis/android_movie_notify_clear_probe_20261118.txt)
- Negative notify-clear frame:
  [`android_movie_notify_clear_20261118.png`](../analysis/android_movie_notify_clear_20261118.png)
- VM/default regression summary:
  [`android_movie_vm_wait_20261118.json`](../analysis/android_movie_vm_wait_20261118.json)
- Final default regression:
  [`android_vm_default_regression_20261118.txt`](../analysis/android_vm_default_regression_20261118.txt)
- Script push/pop and source-name probe:
  [`android_movie_post_cleanup_stack_probe_20261118.txt`](../analysis/android_movie_post_cleanup_stack_probe_20261118.txt)
  (SHA-256
  `F291C4E18124BEC3EFE6D9CB3CE1B862D7A6157B18F34EB5BCA99E677B2047A9`)
- Compact stack probe:
  [`android_movie_script_stack_probe_20261118.txt`](../analysis/android_movie_script_stack_probe_20261118.txt)
  (SHA-256
  `B23A5A4C202955D7FC81CBF8EE172E441D391899A0D61D91FB1FEB5787BE0C77`)
- Stop-only green clear:
  [`android_movie_stop_without_cleanup_20261118.png`](../analysis/android_movie_stop_without_cleanup_20261118.png)
  (SHA-256
  `8C58B897FE8767762577A968A23B1E6741640344957878E307C9DA94AE33183F`)
- Cleanup black frame, shared by all tested cleanup variants:
  [`android_movie_notify_after_cleanup_20261118.png`](../analysis/android_movie_notify_after_cleanup_20261118.png)
  (SHA-256
  `3DF7BD08192FC959F93B9827E632B984F7C962E8E1D4BE0CC0018BBA14EEBCF2`)
- Post-cleanup UI tree with no host video views:
  [`android_movie_post_cleanup_ui_20261118.xml`](../analysis/android_movie_post_cleanup_ui_20261118.xml)
  (SHA-256
  `A0805D4244F0DFF0F8A9AF1D02215A1E4CD0482B60D51F0DED199C70A602992E`)
- Compact finalize matrix:
  [`android_movie_finalize_matrix_20261118.json`](../analysis/android_movie_finalize_matrix_20261118.json)
  (SHA-256
  `B7BBC91A5BB7AA68B96F5402E4A5668A67BB9154FD374E625F5251B57C084B78`)
- Final 55-second default regression:
  [`android_movie_final_default_regression_20261118.txt`](../analysis/android_movie_final_default_regression_20261118.txt)
  (SHA-256
  `E227E340421C8EE81BC681ECBC5EE895FA39C37D8659CCD9B4266645EEBA6E9D`)
- Guest splash-state baseline:
  [`android_splash_tick_baseline_20261118.txt`](../analysis/android_splash_tick_baseline_20261118.txt)
  (SHA-256
  `8B8107B3D5F6DE25A52FAF487562EB950D3A78FBDECF92DC37DFB62D1B0732D8`)
- Native stop followed by original wait:
  [`android_movie_native_stop_20261118.txt`](../analysis/android_movie_native_stop_20261118.txt)
  (SHA-256
  `1DD6DB5C59FF09426DA623AFB2C3EB8F913DDFE58691BB1343DC776D4E3C31B6`)
- Native stop plus fast-drain negative result:
  [`android_movie_native_stop_fast_20261118.txt`](../analysis/android_movie_native_stop_fast_20261118.txt)
  (SHA-256
  `DEFD24992F8F7E5A0EC03EA2E1664E5D2F0EDB54FD75B9F0C29FA0EAEFFC9526`)
- Fast-drain screenshot:
  [`android_movie_native_stop_fast_20261118_small.jpg`](../analysis/android_movie_native_stop_fast_20261118_small.jpg)
  (SHA-256
  `D50C1344A3B4482A2ECE4F0C361DE6DCA927DFFE68405A8C0FB21D7C5E785F9C`)
- Native stop plus one-shot metadata tail:
  [`android_movie_native_metadata_tail_20261118.txt`](../analysis/android_movie_native_metadata_tail_20261118.txt)
  (SHA-256
  `7A43CDD794BA6850A0E57CE79C371DA4EA90F9B484C91A68F5D6B87BE7391E14`)
- Metadata-tail green clear:
  [`android_movie_native_metadata_tail_20261118.png`](../analysis/android_movie_native_metadata_tail_20261118.png)
  (SHA-256
  `8C58B897FE8767762577A968A23B1E6741640344957878E307C9DA94AE33183F`)
- Splash-root passive baseline:
  [`android_splash_root_baseline_20261118.txt`](../analysis/android_splash_root_baseline_20261118.txt)
  (SHA-256
  `7CC9BD1583861AAAA0072D26973B6CF60D210A4B0ED2A79CF567A582B5B965A1`)
- Compact splash-root callback record:
  [`android_splash_root_baseline_20261118.json`](../analysis/android_splash_root_baseline_20261118.json)
  (SHA-256
  `9FFFC7A0D8021F429D0E2F2ACE81F79A2AE4385F2D4F8A24B06DCC33504C3A93`)
- Splash context relay scan:
  [`android_movie_splash_context_scan_20261118.txt`](../analysis/android_movie_splash_context_scan_20261118.txt)
  (SHA-256
  `D19F744552E627DD2392B7344CCB0DA77E5FEAD517A6FB9A3F2103CA0113A096`)
- Splash context relay green clear:
  [`android_movie_splash_context_scan_20261118.png`](../analysis/android_movie_splash_context_scan_20261118.png)
  (SHA-256
  `8C58B897FE8767762577A968A23B1E6741640344957878E307C9DA94AE33183F`)
- Compact splash context relay summary:
  [`android_movie_splash_context_scan_20261118.json`](../analysis/android_movie_splash_context_scan_20261118.json)
- Successful sign-in gate bypass diagnostic log:
  [`android_movie_signin_gate_be32_20261118.txt`](../analysis/android_movie_signin_gate_be32_20261118.txt)
  (SHA-256
  `5B02B46F4CB5548B49AC4AE9B28707947FC700BA8395D90238063622048318D4`)
- Successful title-screen frame:
  [`android_movie_signin_gate_be32_20261118.png`](../analysis/android_movie_signin_gate_be32_20261118.png)
  (SHA-256
  `08AB0556732A4AF9FA8B510A357B016B2FF4006124924AEE8B96F86664A1AA03`)
- Normal host-movie continuation log:
  [`android_host_movie_normal_mode_20261118.txt`](../analysis/android_host_movie_normal_mode_20261118.txt)
  (SHA-256
  `F0E65A81E65E8F3715A7785B68B4786700899509EB501934884087D1E1F0877E`)
- Normal host-movie title-screen frame:
  [`android_host_movie_normal_mode_20261118.png`](../analysis/android_host_movie_normal_mode_20261118.png)
  (SHA-256
  `5A6DB5076D59FED4E3D04B9018A45DA47BCE7E1BDF1A44149C6932D38F808FD0`)
- Native-stop compact matrix:
  [`android_movie_native_stop_matrix_20261118.json`](../analysis/android_movie_native_stop_matrix_20261118.json)
  (SHA-256
  `17730967D50AAB539FF29D5DF1C76EDAAFE7A7F2A1CA72C7F3DE4794242720BD`)
- Latest fully default property-off regression:
  [`android_movie_default_regression_latest_20261118.txt`](../analysis/android_movie_default_regression_latest_20261118.txt)
  (SHA-256
  `7B238D4E5D96A0B93B10467E29E507DCFCF6938CB9AB11A9DB824E63C5D2A8C9`)

## Device safety

All Android probes were run through ADB only. The last process was
force-stopped, the host movie and trace properties were reset to `0`, and the
screen returned to `mWakefulness=Asleep`. The 55-second default regression kept
the display awake while the title was active, then confirmed
`mHoldingDisplaySuspendBlocker=false` after shutdown.

The latest rerun used the build containing the native-stop/metadata-tail
diagnostics with every property forced to `0`. It again logged one
`LaunchTitle succeeded`, zero `HLEIG-MOVIE` lines and zero
`HLEIG-HOSTMOVIE` lines, then stopped the process and returned the display to
sleep.

## Next gate

`EaHd.bik` now advances into the guest title/menu flow. The next host movie
step is to stage `Blood.mp4` and verify the same transition with consecutive
host-owned clips, then add A/touch skip through the same native completion
ordering. Do not call `sub_824AE830` directly. Keep the one-call selector
override limited to the host-movie completion window and always restore the
exact original 32-bit word.
