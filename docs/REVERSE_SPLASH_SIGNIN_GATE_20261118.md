# Dead Space Ignition splash sign-in gate

Date: 2026-11-18

Status: static reverse-engineering complete for the requested splash/sign-in
path. No ADB command was run for this analysis. No file under `game/` was
modified.

Analysis base:

- Main commit: `7a68c7db12453434634bc7b79deb26a77a737b57`
- Generated code: `projects/ds_ignition/generated/default/ds_ignition_recomp.*.cpp`
- ReXGlue XAM: `_tmp_rexglue_sdk_20261115`

## Bottom line

`0x8267CA5C` is not a system-UI object and it is not a set of UI widget
slots. It is the singleton pointer for the game's sign-in/profile manager.
For user index `i` in `0..3`:

```text
manager = *(u32*)0x8267CA5C
signin_state[i] = *(u32*)(manager + 4 + i * 4)
signin_state[i] = XamUserGetSigninState(i)
```

The runtime value previously recorded as `slots = 1,0,0,0` is therefore:

```text
user 0: signed in locally, XUSER_SIGNIN_STATE = 1
user 1: not signed in
user 2: not signed in
user 3: not signed in
```

ReXGlue currently hardcodes user 0 to sign-in state 1 in
`UserProfile::GetSigninState()` and exposes a synthetic XUID/name. A value of
1 is enough to block the splash exit countdown because `sub_824C03E0` treats
every nonzero sign-in state as occupied.

The exact exit condition is:

```text
root+24 != 0                         // splash enter flag published by F820
root+25 != 0                         // splash exit request published by F800
signin_manager->state[selected] == 0 // selected user must be signed out
```

When all three hold, `root+388` increments once per `sub_824C03E0` call. The
cleanup/bootstrap sequence fires on the call where the counter becomes 31
(the source test is `counter > 30`). Any nonzero selected sign-in state resets
`root+388` to zero on every tick.

This supersedes the earlier shorthand that called the `1,0,0,0` values
"UI slots". They are sign-in states.

## Global object identification

| Global | Meaning | Proof |
| --- | --- | --- |
| `0x8267CA5C` | pointer to the game's sign-in manager | `sub_824BB830` stores `XamUserGetSigninState(i)` at `manager+4+i*4`; `sub_824BC128` pumps that manager's XNotify handle |
| `0x8267CD38` | splash root singleton | `sub_824BFE70` installs the root; `sub_824C03E0` reads `root+24`, `root+25`, and `root+388` |
| `0x8267CD48` | wait/progress presenter object pointer | `sub_824C03E0` updates its `+120/+128/+132/+133` state while the 31-tick exit is active |
| `0x8267CA56` | movie/teardown byte inspected by `sub_824C03E0` | when nonzero, the exit sequence calls `sub_824AE830` |

The splash root's vtable observed by device tracing was `0x82000E60`; the root
children the runtime engine through `root+20`.

## Sign-in manager layout

The following offsets are directly supported by the requested functions:

| Offset | Size | Meaning | Writer/reader |
| --- | ---: | --- | --- |
| `+0x00` | 4 | XNotify listener handle | `sub_824BBEF8`, `sub_824BC128` |
| `+0x04..+0x10` | 16 | live sign-in state for users 0..3 | `sub_824BB830`, read throughout `sub_824BB*` |
| `+0x18..+0x37` | 32 | four 64-bit XUIDs | `sub_824BB830` calls `XamUserGetXUID(i, 7, ...)` |
| `+0x38..+0x77` | 64 | four 16-byte user names | `sub_824BB830` calls `XamUserGetName(i, ..., 16)` |
| `+0x80..+0x83` | 4 | sign-in state snapshot | `sub_824BB900` copies from it; `sub_824BB928` returns it |
| `+0x94..+0x97` | 4 | previous sign-in snapshot | `sub_824BB900` copies `+0x80` to `+0x94` |
| `+0x98` | 4 | selected profile-read user | `sub_824BBCF8` stores it |
| `+0x99` | 1 | profile-read active flag | `sub_824BBCF8` sets it; `sub_824BB9B8` returns it |
| `+0x9C` | 4 | profile-read result/request state | `sub_824BBCF8`, `sub_824BBDE0` |
| `+0xA0` | 4 | profile-read buffer/overlapped state | `sub_824BBCF8`, `sub_824BBDE0` |

`sub_824BB830` is the authority that converts XAM answers into this layout:

```text
for i in 0..3:
    state = XamUserGetSigninState(i)
    manager->state[i] = state
    if state != 0:
        XamUserGetXUID(i, 7, &manager->xuid[i])
        XamUserGetName(i, &manager->name[i], 16)
```

ReXGlue source confirms the input side:

- `XamUserGetSigninState_entry` returns
  `CurrentXAM().GetUserProfile().GetSigninState()` for user 0 and 0 for users
  1..3.
- `UserProfile::GetSigninState()` currently returns the literal `1`.
- The default XUID is `0xB13EBABEBABEBABE`; the default name is `User`.

This exactly explains the device snapshot `manager=0xBAE140C0`,
`slots=[1,0,0,0]`.

## Sign-in manager function map

All addresses are guest PPC addresses.

| Address | Proven role | Key behavior |
| --- | --- | --- |
| `sub_824BB830` | refresh sign-in snapshot | loops four users, calls `XamUserGetSigninState`, then XUID/name for nonzero users |
| `sub_824BB900` | snapshot commit | copies cached state byte `+0x80+i` to `+0x94+i` for `i < 4` |
| `sub_824BB928` | cached-state query | returns `manager+0x80+i`; returns sentinel 2 for `i >= 4` |
| `sub_824BB9B8` | profile-read-active query | returns byte `manager+0x99` |
| `sub_824BB9F8` | name lookup | if live sign-in state is nonzero, returns `manager+0x38+i*16`; otherwise null |
| `sub_824BBAA8` | signed-user count | counts the four live sign-in states that are nonzero |
| `sub_824BBC20` | LIVE/XUID check | returns true only when state is exactly 2 and the XUID header passes the additional `0xF == 9` / `0xC0 != 0` test |
| `sub_824BBCF8` | profile settings reader | selects a user, issues `XamUserReadProfileSettings`, stores request state, sets `+0x99=1` |
| `sub_824BBDE0` | transient reset | releases the profile request, resets cached states to 2, clears profile/name bookkeeping |
| `sub_824BBEF8` | manager initialization | creates the XNotify listener, resets transient state, refreshes users, starts profile read |
| `sub_824BC128` | notification pump | calls `XNotifyGetNext`; notification 10/14 refreshes the snapshot; notification 11 tracks a separate UI/storage state |

The `sub_824BBC20` LIVE test is separate from the splash gate. A value of 2
would still block `sub_824C03E0` because that function only tests zero versus
nonzero.

## System UI is elsewhere

The game does import `XamShowSigninUI`. Its generated wrapper is:

```text
sub_8214A5A0 -> __imp__XamShowSigninUI
```

It is called from `sub_8249DC78` when the signed-user count is zero, or when
the selected sign-in state is zero. That is a profile/sign-in presentation
path. It is not the value stored in the table at `0x8267CA5C`, and
`sub_824C03E0` does not call it.

Therefore:

- `0x8267CA5C` is not a system UI state block.
- It is not `XamUserGetSigninInfo` output either. The game builds its own
  manager from `XamUserGetSigninState`, `XamUserGetXUID`, and
  `XamUserGetName`.
- The four values are sign-in states, not UI selection slots.

## Splash root flags and callbacks

`sub_8243F820` and `sub_8243F800` share the same script-call-frame shape:

```text
argument = *(u32*)(*(u32*)(call_frame + 12))
```

They publish booleans:

| Callback | Write | Condition |
| --- | --- | --- |
| `sub_8243F820` | `root+24 = (argument != 0)` | script enter/splash active flag |
| `sub_8243F800` | `root+25 = (argument != 0)` | script exit request flag |

The device baseline captured both callbacks from caller `0x823F1A2C`, but
both arguments were zero. Consequently both flags stayed zero.

Static code does not impose a separate timestamp or event queue here. It only
requires the two booleans to be set when `sub_824C03E0` runs. However, setting
the flags alone is not a completion event; the sign-in state and 31-tick
countdown still have to pass.

## Relevant splash root layout

| Offset | Size | Meaning | Evidence |
| --- | ---: | --- | --- |
| `+0x14` | 4 | child engine pointer | `sub_824C03E0` loads it before reading the selected user |
| `+0x18` | 1 | enter flag | written by `sub_8243F820` |
| `+0x19` | 1 | exit request flag | written by `sub_8243F800` |
| `+0x180` | 1 | completed latch | set to 1 on the cleanup call |
| `+0x181` | 1 | post-exit selected-user result | set from the per-user blocker byte on cleanup |
| `+0x184` | 4 | 31-tick countdown | incremented while exit is active |
| `+0x18B..+0x18E` | 4 | per-user blocker bytes | seeded during root construction and updated by the sign-in branch |

`sub_824BFE70` initializes the root at `0x8267CD38`; among its final work it
copies the four nonzero sign-in states into `root+0x18B..+0x18E`. In the
current ReXGlue profile this seeds user 0 as blocked.

## Exact `sub_824C03E0` state machine

Let:

```text
R24 = byte(root + 0x18)
R25 = byte(root + 0x19)
C   = u32(root + 0x184)
E   = u32*(root + 0x14)
U   = u32*(E + 0x960)
M   = u32*(0x8267CA5C)
S   = (U < 4) ? u32*(M + 4 + U*4) : 0
B   = byte(root + 0x18B + U)
```

`sub_8243B1B0` proves that `E+0x960` is a script-selected user index. It reads
the first script argument, stores it when it is less than 16, and otherwise
falls back to 0. `sub_8243B140` explicitly clears the same field.

Each `sub_824C03E0` invocation follows this logic:

```text
if R24 == 0:
    clear the wait/progress presenter state
    do not run cleanup
else:
    U = selected_user(E)
    S = (U < 4) ? signin_state[U] : 0

    if S != 0:
        B = 1
        C = 0
    else if R25 == 0:
        C = 0
    else:
        C += 1
        enable wait/progress presenter fields
        if presenter request is idle:
            initialize its request using a time/state comparison
        call sub_824A5DA8(presenter)

    if C > 30:
        run the cleanup/scene-bootstrap sequence once
```

Important consequences:

1. `R24=0` bypasses the whole sign-in/countdown path even if `R25=1`.
2. `R24=1, R25=0` keeps resetting the counter.
3. `R24=1, R25=1, S != 0` also keeps resetting the counter.
4. `S=1` and `S=2` are both blocking values.
5. The counter is a tick count, not seconds. It reaches 31 on the 31st
   qualifying invocation.

The negative device run that set `root+24=1`, `root+25=1`, kept
`manager=[1,0,0,0]`, and observed `root+388=0` for 286 splash ticks is a
direct confirmation of rule 3.

## Exact cleanup and bootstrap order

When `C > 30`, `sub_824C03E0` performs the following order:

```text
E+0x964 = 0
E+0x968 = 0
C = 0
root+0x180 = 1
root+0x181 = (B == 0)
B = 0

sub_824AACE8(root)

if *(byte*)0x8267CA56 != 0:
    sub_824AE830()                 // destructive movie teardown

sub_824A1280(0)                    // global resource/render reset
wait_presenter+0x74 = 0
sub_824A0C10(E, 1)                 // destroy E+0x3B0 UI object
E+0x3B8 = 0
sub_824A8458(E, 0)                 // set input/system mode 0 over 16 entries
sub_82484080(E+0x358)              // release linked UI objects
sub_824A0E70(E, 3)                 // select/activate UI action/state 3
sub_82430B28()                     // finalize the pending object tree

sub_8249FFC8()
sub_8249DE60(global_scene_object)
set a global initialization bit
sub_8249B7D8(global_scene_state)
sub_823EB108()
sub_823EAD90()
sub_824A0330(..., 1)
```

The exact order matters. Prior Android experiments that called
`sub_824AE830` directly skipped `sub_824A0E70(E,3)`, `sub_824A8458`, and the
remaining post-cleanup bootstrap. The observed black frame is consistent with
that bypass.

The function then calls the root vtable slot at `+16` and updates the root's
elapsed-time fields at `+8/+12`. That timing work is not the sign-in decision.

## Requested function coverage

| Address | Generated source | Proven behavior |
| --- | --- | --- |
| `sub_824C03E0` | `recomp.56.cpp:37147` | splash/sign-in state machine, 31-tick counter, cleanup/bootstrap |
| `sub_824BFE70` | `recomp.27.cpp:33207` | splash root constructor; allocates engine at `root+20`; seeds blocker bytes from sign-in states |
| `sub_824A8310` | `recomp.62.cpp:32450` | main frame/game-loop pump; updates child engine, handles asset/render work, exits when child reports done |
| `sub_824A1280` | `recomp.44.cpp:32586` | releases three global resource handles when arg is nonzero; otherwise forces mode 4 |
| `sub_824A0C10` | `recomp.29.cpp:30608` | tears down `engine+944` UI object, optionally calls its vtable `+140`, clears slot |
| `sub_824A8458` | `recomp.66.cpp:31611` | applies a mode byte to 16 child systems; writes `engine+2412` |
| `sub_82484080` | `recomp.21.cpp:31328` | releases a linked object list at `engine+856` and clears list head |
| `sub_824A0E70` | `recomp.62.cpp:32232` | searches 42 UI entries for the requested action, selects it, updates engine `+932/+912` |
| `sub_82430B28` | `recomp.51.cpp:28816` | walks/finalizes a global object tree |
| `sub_824BB830` | `recomp.16.cpp:32325` | refreshes four XAM sign-in/XUID/name records |
| `sub_824BB900` | `recomp.26.cpp:34097` | copies cached sign-in snapshot |
| `sub_824BB928` | `recomp.33.cpp:32908` | returns cached sign-in state |
| `sub_824BB9B8` | `recomp.12.cpp:33043` | returns profile-read-active flag |
| `sub_824BB9F8` | `recomp.12.cpp:33055` | returns a user's name buffer only when that user is signed in |
| `sub_824BBAA8` | `recomp.45.cpp:32787` | counts nonzero sign-in states |
| `sub_824BBC20` | `recomp.25.cpp:34039` | state-2 plus XUID-format check |
| `sub_824BBCF8` | `recomp.19.cpp:34655` | starts profile settings read for a selected user |
| `sub_824BBDE0` | `recomp.57.cpp:33704` | releases/reset profile manager transient state |
| `sub_824BBEF8` | `recomp.33.cpp:32933` | constructs/initializes the sign-in manager |
| `sub_824BC128` | `recomp.1.cpp:34154` | pumps XNotify and refreshes the manager |

Supporting callbacks and selectors:

| Address | Behavior |
| --- | --- |
| `sub_8243F820` | writes `root+24 = arg0 != 0` |
| `sub_8243F800` | writes `root+25 = arg0 != 0` |
| `sub_8243B1B0` | script writes selected user at `engine+960`, clamped to 0 for values >= 16 |
| `sub_8243B140` | clears selected user at `engine+960` |
| `sub_8249DC78` | profile/sign-in UI path; calls `XamShowSigninUI` when no selected user is signed in |

## Call graph

```text
sub_824C1558 (title/bootstrap)
  -> sub_824BBEF8 (create sign-in manager)
       -> XamNotifyCreateListener
       -> sub_824BBDE0
       -> sub_824BB830
            -> XamUserGetSigninState x4
            -> XamUserGetXUID / XamUserGetName for signed-in users
       -> sub_824BBCF8
  -> sub_824BFE70 (create splash root)
       -> alloc/init child engine at root+20
       -> sub_824A9938
       -> seed root+395..398 from sign-in states
  -> sub_824A8310 (main frame loop)

sub_824BC128 (XNotify pump)
  -> XNotifyGetNext
  -> ID 14: sub_824BB830 -> sub_824BBDE0 -> sub_824BBCF8
  -> ID 10: sub_824BBDE0 -> sub_824BB830 -> sub_824BBCF8
  -> ID 11: storage/UI-specific state update
  -> sub_824BBF70 when profile read is active

sub_8243F820 -> root+24
sub_8243F800 -> root+25

sub_824C03E0
  -> sign-in state lookup through 0x8267CA5C
  -> sub_82422F68 (wait/progress presentation)
  -> sub_824A5DA8
  -> conditional cleanup/bootstrap sequence listed above
```

## Why ReXGlue state 1 blocks the splash

The current chain is:

```text
ReXGlue UserProfile::GetSigninState()
  -> returns 1
XamUserGetSigninState(0)
  -> 1
sub_824BB830
  -> manager+4 = 1
sub_824BFE70
  -> root+395 = 1
sub_824C03E0
  -> selected user 0, state 1
  -> B=1, C=0
  -> next tick repeats
```

This does not mean the player must complete an interactive sign-in. It means
the port's compatibility profile is advertising an occupied local user while
the splash exit owner is coded to count only a zero state.

Changing 1 to 2 would not help `sub_824C03E0`; both values take the blocking
branch. Returning 2 only satisfies the separate LIVE/XUID test in
`sub_824BBC20`.

## Minimal rollback scheme A: call-window-only bypass

Purpose: keep the real XAM profile at state 1 everywhere except while the
game is building the splash snapshot.

Implementation shape:

1. Add a dormant host thread-local guard, default off.
2. Wrap `sub_824BBEF8` and the initial `sub_824BB830` refresh. Set the guard
   only while `sub_824BB830` is executing during the pre-splash boot epoch.
3. In the XAM adapter, if the guard is active and `user_index == 0`, return 0
   from this one compatibility query. Do not mutate `UserProfile`.
4. Keep the manager snapshot at `0,0,0,0` until the real splash transition
   has completed. After `sub_824C03E0` sets `root+0x180=1`, clear the guard and
   perform one normal `sub_824BB830` refresh outside the guard so the manager
   returns to `1,0,0,0`.
5. Expose a debug property or compile-time switch that disables both the
   guard and the refresh trigger. The default build must be unchanged.

This is the smallest change that preserves the real profile object and does
not write guest memory directly. It still touches the XAM query behavior, so
it must prove that the profile/sign-in UI path does not run during the guarded
window.

Acceptance:

1. A trace at manager initialization shows sign-in states `0,0,0,0`; the
   same query outside the guard still returns 1.
2. With `root+24=1` and `root+25=1` and selected user 0, `root+388` advances
   through 1..31 without reset.
3. The cleanup sequence occurs exactly once, in the order documented above.
4. `root+0x180` becomes 1, `root+0x184` returns to 0, and the selected-user
   blocker is cleared by the native code.
5. The first post-cleanup scene reaches a nonblank clear and a real first
   draw, not only a green clear.
6. After leaving the splash epoch, `XamUserGetSigninState(0)` and a new
   manager refresh report 1 again; profile read, save-root access, and
   notifications still work.
7. Disabling the switch reproduces the current conservative baseline.

Risk:

- `sub_8249DC78` calls `XamShowSigninUI` when the selected state is zero. A
  guarded boot state can therefore create an unintended system sign-in UI
  unless that path is scheduled after the splash exit or explicitly tested.
- If the guard is accidentally left set, all later XAM consumers see a
  signed-out user while the profile object still contains user data.
- If the refresh trigger runs before the cleanup latch is complete, the
  manager can flip back to 1 and block the last countdown ticks.

## Minimal rollback scheme B: host state compatibility layer

Purpose: make the boot/splash profile epoch explicit instead of relying on a
call-stack or wrapper-local guard.

Implementation shape:

1. Add a first-class host state machine:

   ```text
   BootProfileEpoch:
       splash_unsigned
       scene_signed_in
   ```

2. `XamUserGetSigninState(0)` returns the epoch's virtual value only while
   the XAM compatibility policy is enabled:

   ```text
   splash_unsigned -> 0
   scene_signed_in -> real profile state (currently 1)
   ```

3. Keep the real `UserProfile` object untouched. XUID, name, settings,
   entitlements, and save path continue to use the real profile data.
4. Transition to `scene_signed_in` only after the native splash cleanup latch
   is observed, not from a fixed timer and not from Android surface state.
5. Publish the epoch as a read-only diagnostic property and provide a
   persistent launcher/debug switch to force the compatibility behavior off.

This is larger in surface area than scheme A, but it is easier to reason
about, log, test, and reuse for future profile-aware startup work.

Acceptance:

1. The epoch is visible in logs before any XAM query is answered.
2. During the splash epoch, the manager cache is `0,0,0,0` and the root
   blocker bytes are zero.
3. The 31-tick exit and native cleanup order are identical to the PC guest
   path.
4. The first scene establishes a nonblack Vulkan frame and receives input.
5. After the scene transition, the epoch changes exactly once and the manager
   refresh returns `1,0,0,0`.
6. Save/profile reads and writes still target the audited Android user roots.
7. A forced rollback to the current ReXGlue state-1 behavior produces the
   existing baseline with no debug hooks or properties left enabled.

Risk:

- This affects every caller of `XamUserGetSigninState`, not only the manager
  refresh. That is why a matching `XamShowSigninUI` policy and epoch
  transition must be part of the design.
- If the epoch is tied to a wall-clock timeout, slow devices can transition
  during movie playback and recreate the same blocking state.
- If the epoch is tied to the first swapchain image instead of the native
  cleanup latch, it can change behavior before the game has established its
  post-splash scene.

## Recommendation

Start with scheme A as a diagnostic containment experiment. It answers the
single hard question: does a zero selected-user sign-in state allow
`sub_824C03E0` to reach `sub_824A0E70(E,3)` and the rest of the post-movie
bootstrap? Scheme A should not be promoted to a product feature until the
sign-in UI path and post-epoch profile refresh are proven.

If that experiment succeeds, implement scheme B as the durable policy with
the same acceptance gates. Do not use direct writes to `root+24`, `root+25`,
or `0x8267CA5C` as a workaround. Do not call `sub_824AE830` outside
`sub_824C03E0`.

## Evidence and source binding

Static source hashes used for this review:

| File | SHA-256 |
| --- | --- |
| `ds_ignition_recomp.1.cpp` | `BCDD93187F06F952E333F88CC45CB29024F9876714473A48E6F8919A0848C3FD` |
| `ds_ignition_recomp.6.cpp` | `4D6B6192065DE8365A02BD7FB2C244D8BC2591CF4CA03C2D9E27AD8DF54E5D00` |
| `ds_ignition_recomp.10.cpp` | `7D873364D04C5B0FEBDFC155239986F3B7B558FE24504A3F3907AF10A452859C` |
| `ds_ignition_recomp.12.cpp` | `CAAEA9732EAADCFBC146B93505F221A1C907D6F4056EF820CB98905CE3B75A5A` |
| `ds_ignition_recomp.13.cpp` | `B3EC6E4D547AC5B40C983393E8043DCB10224780530C7A43F5385AF7A6296510` |
| `ds_ignition_recomp.16.cpp` | `8DBEC3E8A50A732D73B88A73F6251E4801D3787D2FCBC123523843CC79E53A00` |
| `ds_ignition_recomp.19.cpp` | `E5ED9CC2E55096CCF2FD73F6AC04952FFDDB6B55E855CCF51A530AFAE75D50C4` |
| `ds_ignition_recomp.21.cpp` | `EED3BE074B766AC3D75DB6D266F56B06FF0CEFBDDB9CA64E60FEBB0EBCC963FB` |
| `ds_ignition_recomp.25.cpp` | `E9E5D35C9D493E6294C2239A9C1C5CDCC06F977479F840BC2C3E9A9749100FBB` |
| `ds_ignition_recomp.26.cpp` | `B87EC063097938AB8FAC9223C45CB0634621078F212AE816DD0158E0D1DA3CA9` |
| `ds_ignition_recomp.27.cpp` | `712138D033348BAE0D3EE5AAC41966D76A747F5419C6EC2D3FBC684FF79229B5` |
| `ds_ignition_recomp.29.cpp` | `481EB0028C5882F5E63E17AB738CCA70F4CA436ACB793C489BD11CE764B0A63F` |
| `ds_ignition_recomp.33.cpp` | `2901F7306ECE8F597C2D7EB9CBBF8524D37A8C63061D11F8CF6CC1ACAD92A816` |
| `ds_ignition_recomp.34.cpp` | `8428A1EE55E52CB06FE5F53DFB52EFF4A6E8F3D050F5AD5A709284104CAB9706` |
| `ds_ignition_recomp.44.cpp` | `0AE72939CE3BE44E61585555F9787F068F84544B83A9B777FF29D39EC4FDD261` |
| `ds_ignition_recomp.45.cpp` | `46CC517E3D0AB220ED277C75F81D373E7B7D80DF22C97666894F8FB2B3CD63D1` |
| `ds_ignition_recomp.51.cpp` | `11DE0FE3D03E880032A142B64100E0BC1E119A5E0EFF605F7A3EB36004695576` |
| `ds_ignition_recomp.52.cpp` | `E4B6E76E77EAA0D9B3A1E554D3E2829BC07E1085E3949286C9B3A46B100F3F9A` |
| `ds_ignition_recomp.53.cpp` | `FC7DFFEADB8E827413BE108953E51076234E5D8AD08E78A6F0231B0AAF0F60DE` |
| `ds_ignition_recomp.56.cpp` | `10AA89BA22E4BB9A39233E256A11AAD351AD828191CE7C63A9A44105DA2817DB` |
| `ds_ignition_recomp.57.cpp` | `E067225E2A3E408EF8C2B4B920972B04A23E7D2B567DC17B4E0E657EA1DDC4E2` |
| `ds_ignition_recomp.62.cpp` | `99F678BB2C98C13C171A3C393C7F382B58E4E41A5598EEDFD460E9CEB1201BF6` |
| `ds_ignition_recomp.64.cpp` | `96869B59AB3B909D3045006804DF6230AB4AA0A97438F3D930F1C060CF6F5807` |
| `ds_ignition_recomp.66.cpp` | `1BB32509BA28D0FA20A901D3A199E33D1B5C9DF2420CF882B7E572B48550EE65` |
| `_tmp_rexglue_sdk_20261115/src/xam/xam_user.cpp` | `0F6AFD5D0B237A58D7B0AF5ACAAFD779FA4DCE2203E010523A4EAA089D7B11B9` |
| `_tmp_rexglue_sdk_20261115/include/rex/xam/user_profile.h` | `A1A68ACD3D6704AC938755911A2B7D5DEF81CB5B2EB0A5983F6A29730489B7E3` |
| `_tmp_rexglue_sdk_20261115/src/xam/xam_notify.cpp` | `210E4BCB8A47C90FD7DFFC6B81331B64702BCC792950AEF2D35FCC715BD7FBD8` |

The machine-readable function table, call edges, state-machine conditions,
and rollback acceptance matrix are in
[`analysis/reverse_splash_signin_gate_20261118.json`](../analysis/reverse_splash_signin_gate_20261118.json).
The JSON was validated with `python -m json.tool`; all 27 recorded source
hashes matched their live files, and all 20 requested function addresses were
present in the function table.

Existing runtime evidence reviewed read-only:

- [`android_splash_root_baseline_20261118.json`](../analysis/android_splash_root_baseline_20261118.json)
- [`android_movie_splash_context_scan_20261118.json`](../analysis/android_movie_splash_context_scan_20261118.json)
- [`ANDROID_MOVIE_STATE_MACHINE_20261118.md`](ANDROID_MOVIE_STATE_MACHINE_20261118.md)

No new device claim is made here. The device evidence says the observed
manager values were `1,0,0,0`; static code now establishes what those values
mean.
