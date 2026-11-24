# Android title Start input reverse audit: 2026-11-18

## Scope and constraints

This is a read-only Android title-input investigation. It does not use ADB,
does not modify `game/`, and does not change the main checkout or its movie
trace. The worktree is `HLEIG-Xbox360-minigame-input-recovered` on
`codex/reverse-minigame-input-state`, based on `b3a3910`.

The question is narrower than the already established sign-in selector:

```text
HLEIG-INPUT down/up
  -> SDL virtual joystick
  -> SDL3 gamepad state
  -> XamInputGetState
  -> title notification
  -> XCustomGetLastActionPress
  -> title menu action state
```

The Android log seen in `HLEIG-INPUT` proves only the first box. It does not
prove that the guest ever sampled Start, that the notification was queued, or
that the title action worker consumed it.

## Evidence

Static evidence:

- generated title input manager:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.48.cpp:33389`
  through `33575`;
- XInput tail call:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.36.cpp:553`;
- raw Start conversion:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.8.cpp:33767`
  through `33785`;
- title update worker:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.17.cpp:32449`;
- notification drain:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.15.cpp:34770`;
- action-2 handler:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.30.cpp:33300`;
- title UI dispatch:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.44.cpp:33509`;
- Android virtual control:
  `android-app/app/src/main/java/com/hleig/xbox360/VirtualXInputView.java`.

Runtime/build evidence:

- current APK:
  `android-app/app/build/outputs/apk/debug/app-debug.apk`
  (`sha256 e138b30acb57d84e3d9dedb817761927d4534da2fe2bb9f4f2fd1df79a933d3f`);
- packaged `librexxam.so` contains the bridge markers
  `HLEIG action notification` and `HLEIG custom action`;
- source `librexxam.so` and packaged `librexxam.so` have different hashes, so
  the current install must be identified from its own log/build metadata rather
  than assumed identical to the source tree;
- observed same-device guest update cadence in
  `analysis/android_movie_splash_truth_context_20261118.txt` is roughly
  0.33 to 0.37 seconds between `splash tick` entries. This is a cadence proxy,
  not a claim that the title worker has a separate fixed timer.

## Confirmed input path

### Java control and SDL

`VirtualXInputView` maps:

```text
BUTTON_START = 4
BUTTON_KEYS[4] = KeyEvent.KEYCODE_BUTTON_START
```

The final 1920x1200 layout places Start at approximately `(1018, 86)`:

```text
edge = min(1920,1200) * 0.045 = 54
systemRadius = min(1920,1200) * 0.027 = 32.4
Start = (1920 * 0.53, 54 + 32.4) = (1017.6, 86.4)
```

The A button is approximately `(1841, 1018)`. A log with
`button down index=0` is therefore not evidence for Start; Start must produce
`button down index=4`. The touch view sends `onNativePadDown` and
`onNativePadUp` directly over the SDL virtual joystick.

### XamInputGetState edge

The Android `librexxam.so` contains the modified runtime path:

```cpp
constexpr u32 kTitleActionNotification = 0x06000003;
constexpr u16 kActionButtons = rex::hid::kPadA | rex::hid::kPadStart;
std::array<u16, IInputSystem::kMaxUsers> last_action_buttons{};

auto result = input->GetState(actual_user_index);
const u16 pressed =
    result->state.buttons & ~last_action_buttons[actual_user_index];
last_action_buttons[actual_user_index] = result->state.buttons;
if (pressed & kActionButtons) {
  CurrentTitle().notifier.BroadcastNotification(
      kTitleActionNotification, 0);
}
```

This is a new-button comparison, not a packet-number comparison. The state is
updated after every successful `XamInputGetState`, even if no title listener
consumes the notification. A down/up pair that occurs entirely between two
`XamInputGetState` calls is invisible. A press that is sampled but released
before the notification handler asks for a keystroke can also produce no
action, because the keystroke synthesizer reads the current pad state.

The source and packaged Android `librexxam.so` have the bridge markers; a raw
XInput state alone is still not enough. It must be followed by the notification
and action path below.

### Guest input manager

`sub_824C1E58` does one input-manager update. It calls
`sub_82126F08`, which tail-calls `__imp__XamInputGetState` with flags `1` and
the manager's user index at `manager+472`.

The generated code shows one call site per manager invocation:

```text
sub_824C1E58
  -> sub_82126F08
  -> XamInputGetState(user, flags=1, &state)
```

After the state read, `sub_824C1E58` gates conversion on `+462`, `+460`, the
current user slot and `+488`, then calls `sub_824C19C8`. `sub_824C19C8` reads
the current `X_INPUT_STATE` at `r4`; it does not consume a packet edge.

The Start conversion is confirmed:

```text
state.buttons & 0x0010
  -> player + 0x48 (decimal +72)
```

That is a raw player state field, not the face-button action table. The
minigame audit's action-table indices `30..33` do not apply to Start.

The input manager is dispatched through guest code references at
`0x82000C44` and `0x82104118`, so there is no direct generated `bl` caller to
read from the C++ output. Runtime and vtable instrumentation must identify the
actual manager callback frequency. The current low-rate trace proxy is
approximately 2.7 to 3.0 guest updates per second.

### Title notification worker

`sub_824C0660` is a title-side worker:

```text
sub_824C0660
  -> sub_824BC128
  -> sub_824A2470
  -> sub_824B5EF8
```

Its code references are `0x82000E68` and `0x82104098`. `sub_824A2470` checks
bit 7 of the global byte at approximately `0x8307E450`; the action worker only
runs when that bit is set. It invokes the notification object from
`[0x8307E47C]` through `sub_824B5EF8`.

`sub_824B5EF8` drains `XNotifyGetNext` until empty. The confirmed dispatch is:

| Notification ID | Guest handler |
| --- | --- |
| `0x02000002` | `sub_824B5C70` |
| `0x06000003` | `sub_824B5DA8` |
| `9` | `XCustomSetAction` branch |

This means notification `0x06000003` is a one-shot queued event. Later
`XamInputGetState` polling does not replay it.

### Action index and title state write

`sub_824B5DA8` calls:

```text
XCustomGetLastActionPress(user*, action*, xuid*)
```

The implemented runtime returns:

```text
action = 2
```

The implementation accepts a down keystroke whose virtual key is XInput A,
XInput Start, Space or Return, and whose flags contain `0x0001`. It uses the
current input-system `GetKeystroke(kAnyUser, Pad|Keyboard)` result. It does not
reuse the notification payload and does not queue the XInput edge itself.

For action `2`, `sub_824B5DA8` writes the title action object:

```text
object + 0 = 3
object + 4 = user index (byte)
object + 8 = XUID
```

Action `3` is a different branch: it calls
`XCustomGetLastActionPressEx`; the Android implementation returns
`X_ERROR_EMPTY`. Action `3` is not the ordinary Start title path.

The exact guest consumer of the action object's state `3` is not yet isolated.
The title UI state machine is reached through
`sub_824862B8 -> sub_824B9D78` and `sub_824B9D78` dispatches title states
through `+1416`, but the generated code does not expose a direct reference to
the action object's `+0/+4/+8` fields outside the notification-side write.
This is an unresolved consumer boundary, not proof that the write is ignored.

## Why HLEIG-INPUT can be down/up while the title remains

The following are distinct checkpoints:

1. Java `VirtualXInputView` receives a touch.
2. The SDL virtual joystick reports Start pressed to the merged pad.
3. The guest calls `XamInputGetState` while Start is held.
4. The runtime sees a new A/Start edge and broadcasts `0x06000003`.
5. The title worker drains the notification.
6. `XCustomGetLastActionPress` obtains a valid Start keystroke and returns
   action `2`.
7. `sub_824B5DA8` writes `object+0=3`.
8. The title menu state machine consumes that state and changes the screen.

The existing Java log proves only checkpoint 1. It cannot distinguish
checkpoints 2 through 8.

The highest-probability failure modes, in order:

1. **Wrong button/coordinate.** The title prompt requires Start. A tap at the
   A button is `HLEIG-INPUT index=0`, not `index=4`; it will not produce Start.
   Verify `button down index=4` at approximately `(1018,86)`.
2. **Short tap lost between guest samples.** At the observed low-rate cadence,
   a one-frame or sub-300 ms tap can be entirely between
   `XamInputGetState` calls. `last_action_buttons` then never sees a new Start
   edge.
3. **Release before the action queue is consumed.** The runtime notification
   can be queued while Start must still be down when
   `XCustomGetLastActionPress -> InputSystem::GetKeystroke` is called. A
   down/up pair logged by Java can therefore yield no action `2`, even if the
   notification was broadcast.
4. **Notification worker not yet armed or not draining.** The global bit-7
   gate, listener mask, or consumer ordering can drop the one-shot
   `0x06000003` event.
5. **Action object written but title consumer not reached.** If
   `object+0=3` is observed and the screen still does not change, the remaining
   work is in the title state machine rather than the Java/SDL input path.

The current build rule out one earlier hypothesis: the packaged Android
`librexxam.so` contains the bridge strings. The failure is not proven to be
"Android has no bridge"; it is now a timing/consumer problem until a guest
checkpoint log says otherwise.

## Polling and hold requirement

There is no fixed title polling timer in the generated code. `XamInputGetState`
is called once per `sub_824C1E58` manager update. The same-device low-rate
trace has about 0.33 to 0.37 seconds between guest update entries, so the
current conservative estimate is:

```text
observed guest update interval:  ~350 ms
at least two samples:           ~700 ms
plus scheduling/present jitter: 800-1000 ms
```

Use a **1000 ms hold** for a deterministic title experiment on the current
Android build. Use at least two guest samples after the button-down event and
do not release until the notification handler has had one worker pass.

At the future 30 FPS target, the nominal minimum is two 33.3 ms frames, about
67 ms; a 100-150 ms hold gives margin for the notification and action queue.
Those numbers are not safe for the current 2.7 to 3.0 updates/s trace.

For the title only, a longer hold has low semantic risk because the bridge
broadcasts only on a new A/Start edge. Do not apply this fixed hold to
long-press-sensitive minigame buttons without a separate action model; use a
latched action/release policy there.

## Minimal on-device experiment

This experiment is proposed only; it was not executed in this read-only task.

1. Ensure the visible state is the exact title screen that contains
   `PRESS START BUTTON TO BEGIN`, not a movie, splash or black post-movie
   state.
2. Enable focused logging:

```text
setprop log.tag.HLEIG-INPUT INFO
setprop log.tag.REXXAM VERBOSE
setprop log.tag.HLEIG-MOVIE INFO
```

3. Hold Start for 1000 ms at approximately `(1018, 86)` in the final
   1920x1200 layout. Repeat three times, with at least two seconds between
   attempts. Each attempt must log `HLEIG-INPUT: button down index=4` and
   `button up index=4`.
4. Run the same attempt with `KEYCODE_ENTER` (`adb shell input keyevent 66`)
   as a control. This exercises the keyboard-as-pad path rather than the
   touch overlay.
5. Capture one monotonic timeline with these five fields:

```text
Java:
  HLEIG-INPUT down/up index
Runtime:
  XamInputGetState user, wButtons, last_action_buttons, pressed mask
Notification:
  BroadcastNotification(0x06000003)
  XNotifyGetNext -> id=0x06000003
Action:
  XCustomGetLastActionPress result, user, action=2, virtual_key, flags=1
Guest:
  sub_824B5DA8 before/after object+0/+4/+8
  title state +1416 and child state +1792/+180
```

The first missing checkpoint identifies the failure:

| Observation | Conclusion |
| --- | --- |
| Java index is not 4 | wrong control/coordinate |
| Java index 4, no guest sample with `0x0010` | hold was lost or input route is wrong |
| guest sample `0x0010`, no notification | edge bridge/listener gate failed |
| notification present, no action 2 | `GetKeystroke`/current-state/release ordering failed |
| action 2 and object `+0=3`, title unchanged | downstream title-state consumer unresolved |
| action 2 not written because object `+0` already nonzero | title action latch needs reset/consumer audit |

The experiment should not call movie cleanup, patch the title state, or write
`object+0/+4/+8`; it is diagnostic only.

## Unresolved questions

- Which vtable owner invokes `sub_824C0660`, and exactly how often relative to
  the title input manager?
- Which title object consumes the action object after `sub_824B5DA8` writes
  `+0=3`?
- Is the current APK's packaged `librexxam.so` exactly the SDK build whose
  source produced the bridge markers?
- Does the Android SDL virtual joystick generate the same pad-state transition
  for `InputSystem::GetKeystroke` as it does for `XamInputGetState`?

The next step is the minimal timeline above, not another blind `game/` or
texture change.

## Historical ADB controls

Three earlier device captures were preserved as comparison points:

| Capture | SHA-256 |
| --- | --- |
| [`android_title_start_input_20261118.full.txt`](../analysis/android_title_start_input_20261118.full.txt) | `5695EC185CE4975D705893406360547C3FB5E8AA7D42C5AE622B456497B98A67` |
| [`android_title_start_guest_background_20261118.full.txt`](../analysis/android_title_start_guest_background_20261118.full.txt) | `2C9F0B14AE0F7CEE0277854346AEE884A6FCF7EFCA12AE76B09720C9860E1AD3` |
| [`android_title_start_double_20261118.full.txt`](../analysis/android_title_start_double_20261118.full.txt) | `F7B7BFD12CB965669A3AD558733D25FD6FA2A0673A85A5EB2FCB62072DBF3B94` |

These runs show the Java overlay receiving the touch while the expected title
transition remains absent. They are the reason the next live test must record
the guest `XamInputGetState`, notification and `GetKeystroke` checkpoints in
one timeline.

## Machine-readable companion

See
[`analysis/android_title_input_re_20261118.json`](../analysis/android_title_input_re_20261118.json)
for the compact address, hash, timing and experiment record.
