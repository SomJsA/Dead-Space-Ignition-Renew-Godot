# Android Packet Attack SHADOW presenter: 2026-11-19

## Scope

This change adds a default-off, read-only Packet Attack host presenter prototype.
It converts the bounded snapshot from the post-`sub_8245FF18` SHADOW probe into
a flat Android Canvas diagnostic while the guest renderer remains the visible
authority.

The presenter does not suppress or replace:

- guest draws;
- ownership transfers;
- resolves or render-target readback;
- swapchain acquisition, submission or presentation.

It does not modify `game/`, does not take input and does not use ADB.

The implementation was developed in an isolated worktree:

```text
C:\Users\somjs\.codex\worktrees\packet-shadow-presenter-v2\HLEIG-Xbox360
```

## Corrected field semantics

The presenter follows
[`PACKET_ATTACK_HOST_SCENE_RE_20261118.md`](PACKET_ATTACK_HOST_SCENE_RE_20261118.md).
The previous owner/child labels were wrong for the scene fields used here.

| Offset | Presenter name | Meaning |
| --- | --- | --- |
| `scene+0x24` | `handle_24` | Object handle whose full role is not named |
| `scene+0x434` | `engine_434` | Owner/global engine pointer passed to the scene constructor |
| `engine_434+0x71DC` | `engine_offset_71dc` | Engine scalar, not a child-scene field |
| `engine_434+0x7A0C` | `engine_offset_7a0c` | Engine scalar, not a child-scene field |
| `scene+0x4E4` | `event_mode_4e4` | Event/course dispatch mode candidate |
| `scene+0x4E8` | `cached_handle_4e8` | Pointer-like cached handle paired with `scene+3348` |
| `scene+0x4D0` | `player_slot_4d0` | Candidate player/controller slot index |

The native parser now accepts the four documented Packet Attack class tables:

```text
0x820E81E0
0x820E8220
0x820E8260
0x820E82A0
```

## Data path

```text
post-original sub_8245FF18
  -> ReadPacketAttackShadow()
  -> HostScenePublishPacketShadow()
  -> HostSceneBridge.publishPacketAttack(fields, steering, sequence)
  -> PacketAttackShadowSnapshot
  -> PacketAttackShadowOverlayView.updateSnapshot()
  -> Canvas diagnostic
```

The JNI array layout remains 13 integers:

```text
0  scene
1  handle_24
2  reaction_state_4d8
3  course_phase_4dc
4  event_mode_4e4
5  cached_handle_4e8
6  player_slot_4d0
7  resource_ce0
8  resource_ce4
9  resource_ce8
10 engine_434
11 engine_offset_71dc
12 engine_offset_7a0c
```

Steering and sequence remain separate JNI arguments.

## Canvas presentation

`PacketAttackShadowOverlayView` is a passive `View` with a custom `Canvas`
renderer. A `SurfaceView` is unnecessary for this low-frequency diagnostic.

It draws:

- a flattened road ribbon whose direction is derived from `steering_4ac`;
- a forward direction arrow;
- a player marker explicitly labeled as steering-derived, not a world position;
- an `AI?` placeholder that states the source is unresolved;
- the raw `course_phase_4dc` value and bounded phase checkpoints;
- reaction, event-mode and player-slot values;
- CE0, CE4 and CE8 counters with X/B/Y labels marked as candidate semantics;
- `handle_24`, `engine_434`, `engine+71DC`, `engine+7A0C` and sequence identity.

The presenter never invents an AI position. Player and AI visual distinction is
therefore diagnostic only and cannot be used to claim gameplay state parity.

## Default-off behavior

Native publication remains controlled by:

```text
debug.hleig.packet_shadow
```

The default is off. The property is sampled at most once per second on the
publishing thread. The Java view starts `GONE`, becomes visible only after a
valid snapshot and automatically hides after 1.8 seconds without an update.

The view:

- is non-clickable and non-focusable;
- returns `false` from `onTouchEvent()`;
- does not add a window, input region or render surface;
- leaves the virtual controller, diagnostics overlay and Hardware Crack
  overlay ownership unchanged.

## Tests and build verification

Native host test:

```powershell
clang++ -std=c++20 -Wall -Wextra -Werror `
  -Iprojects/ds_ignition/src `
  projects/ds_ignition/src/host_scene_shadow.cpp `
  projects/ds_ignition/tests/test_host_scene_shadow.cpp `
  -o build/packet-shadow-presenter-tests/test_host_scene_shadow
./build/packet-shadow-presenter-tests/test_host_scene_shadow
```

Result:

```text
all Packet Attack shadow tests passed
```

Android unit tests:

```powershell
cd android-app
gradlew.bat testDebugUnitTest --no-daemon
```

Result: `BUILD SUCCESSFUL`, 54 tests, 0 failures.

Debug APK assembly:

```powershell
cd android-app
gradlew.bat assembleDebug --no-daemon
```

Result: `BUILD SUCCESSFUL`.

Debug APK:

```text
android-app/app/build/outputs/apk/debug/app-debug.apk
bytes: 210,775
SHA-256: 70C551F08A7CA519BB844D58E94EABCA8153BCEF7D845CADECE382B34B2EB93
```

No ADB command, device install, device launch or screenshot was used for this
verification.

## Limitations

- This is SHADOW only. It does not replace the guest visual and cannot be used
  as a playability claim.
- The guest draw, transfer, resolve, present and input paths remain unchanged.
- `AI?` is deliberately unresolved because the current snapshot has no AI
  position or identity field.
- The player marker is a steering visualization, not a board/world position.
- The road curve is a diagnostic projection of one scalar, not recovered track
  geometry.
- `course_phase_4dc`, `event_mode_4e4`, CE0/CE4/CE8 and X/B/Y labels remain
  candidates where the reverse-engineering document says so.
- `cached_handle_4e8` is displayed as an opaque identity value and is never
  dereferenced.
- The view is intentionally low frequency and may be visually stale for up to
  1.8 seconds after snapshots stop.
- No device validation exists for this Canvas presenter yet.
- The visible debug panel may cover part of the guest image while enabled. It
  does not consume touches, and it is absent by default.

## Next gate

Do not suppress guest rendering. A later validation pass may compare the
SHADOW panel against several real Packet Attack levels, determine whether the
steering marker is usable for a host course renderer, and only then propose a
separate frame-matching lease. Until that evidence exists, the guest image
remains the only visual authority.
