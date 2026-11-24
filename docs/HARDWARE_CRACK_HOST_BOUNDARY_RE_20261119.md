# Hardware Crack host-authority boundary RE

Date: 2026-11-19 (Asia/Hong_Kong)

Task-start revision: `f028d29`

Validated after fast-forwarding the isolated worktree to current `main`:
`984c28b`

This is a static, read-only investigation. No ADB command was used, no file
under `game/` was modified, and the main worktree was not edited. The only
tracked output is this document in the isolated worktree:

```text
C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-hardware-crack-open-re-20261119
```

## 1. Bottom line

The guest-authoritative gameplay boundary is now identifiable:

```text
raw XInput packet
  -> sub_824C1E58
  -> sub_824C19C8
  -> sub_824AA050 action table
  -> sub_82481618 Hardware Crack input/action consumer
  -> sub_8247F4A8 Hardware Crack logic/animation update
  -> completion event 26 at 0x8248210C
```

Event `26` is `State_HWCLevelComplete`. The fallback path at
`0x82482120` submits the same event through `owner+0x394`. A host lease must
revoke before either path is allowed to enqueue that event.

The current campaign `.crack` path is available independently of loose-file
I/O:

```text
FrontEndScripts.sbn
  -> script native sub_824CAC38
  -> gameplay_state+0x3BC
  -> owned copy at level_container+0x574
  -> sub_82477D38
  -> parsed level object at level_container+0x474
```

`Resource\HardwareCrack\HardwareCrackSet.zif` is support content and must never
authorize a lease.

The important correction is the object level expected by the existing runtime
probe:

```text
input_context r3
  +0x0C -> scene
scene+0x24 -> board_owner
board_owner is the r3 argument to both sub_82481618 and sub_8247F4A8
board_owner is also the r3 argument to sub_82481288
```

The existing `REX_HOOK_RAW(sub_82481288)` implementation passes `ctx.r3`
directly to `PublishHardwareCrack`, whose first operation is:

```cpp
ReadGuestU32(reader, scene + 0x24, owner)
```

That treats `board_owner` as a scene wrapper and dereferences
`board_owner+0x24`. This is an object-level mismatch and is a strong static
explanation for a missing Hardware Crack snapshot. The next snapshot producer
should use `board_owner = ctx.r3` directly, or hook `sub_82481618` to capture
the `(scene, owner)` pair.

Confidence labels:

- **Confirmed**: direct instruction/data-flow or shipped-byte evidence.
- **Strong candidate**: multiple structural paths agree, but one runtime
  equality remains unobserved.
- **Unresolved**: not safe for activation or draw suppression.

## 2. Inputs and hashes

All hashes are SHA-256.

```text
default.xex
65FBA1740271FE12D72AE5675B88BF333A994A1DB19B9512898DF7C305FAE674

scripts/FrontEndScripts.sbn
CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1

HardwareCrack/Hack_1_3.crack
F0325534C3E28E0017AB001D95BF4C4759B1127671DDFD20FDA16F1A32CD6FE7
2696 bytes
```

Static decoding used:

```text
build/xex_probe/decoded-image.bin
projects/ds_ignition/generated/default
tools/xex_ppc_query.py
```

`generated/default` is ignored local codegen output. It must not be added as
source or committed as part of this work.

## 3. Current campaign path

### 3.1 Script literals

The Xbox 360 front-end script contains these campaign paths:

| SBN offset | Current-level leaf |
| ---: | --- |
| `0x0AA68` | `HardwareCrack\Hack_1_3.crack` table-form copy |
| `0x1280B` | `HardwareCrack\Hack_1_3.crack` |
| `0x128B8` | `HardwareCrack\Hack_1_5.crack` |
| `0x12AA0` | `HardwareCrack\Hack_2A_1.crack` |
| `0x12C9E` | `HardwareCrack\Hack_2A_4.crack` |
| `0x12EA0` | `HardwareCrack\Hack_2B_2.crack` |
| `0x1313D` | `HardwareCrack\Hack_3A_3A.crack` |
| `0x13321` | `HardwareCrack\Hack_3A_5.crack` |
| `0x135BC` | `HardwareCrack\Hack_3B_3.crack` |
| `0x1372C` | `HardwareCrack\Hack_3C_1.crack` |
| `0x13AA6` | `HardwareCrack\Hack_3D_4A.crack` |
| `0x13E55` | `HardwareCrack\Hack_4_1C.crack` |

The first campaign request is:

```text
HardwareCrack\Hack_1_3.crack
```

For the fully qualified storage form, normalize slashes but preserve the
original bytes in evidence.

### 3.2 Script setter `sub_824CAC38`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.23.cpp:32356
```

Confirmed ABI and data flow:

```text
r4 = script execution context
context+0x0C = argument descriptor array
arg[0] = NUL-terminated path pointer
[0x8267CD48] = global holder
[global+0x14] = gameplay state
gameplay_state+0x3BC = path pointer
```

This callback only publishes the script path. It does not open or parse
`Hack_*.crack`.

### 3.3 Owned cached path `sub_824774E8`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.12.cpp:30508
```

Confirmed behavior:

```text
if level_container+0x574 != NULL:
    return level_container+0x574
else:
    path = optional command-line override or [global+0x14]+0x3BC
    allocate and copy path
    level_container+0x574 = owned copy
    return level_container+0x574
```

Use `level_container+0x574` as the long-lived, host-readable path. Do not keep
the script argument pointer or gameplay-state pointer after the callback.

### 3.4 Level construction `sub_82477D38`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.32.cpp:30189
```

Confirmed sequence:

```text
path = sub_824774E8(level_container)
sub_824A39F0(level_container, path, &primary)
secondary = sub_824A3710(level_container, hash(path))
destroy old level_container+0x474
build parsed level object
level_container+0x474 = new level object
sub_824A59A0(level_container, path)
```

The currently available identity anchors are:

```text
scene+0x434          -> manager
manager+0x71C0       -> level_container
level_container+0x440 -> manager
level_container+0x474 -> persistent parsed level object
level_container+0x574 -> owned current-level path
level_container+0x4D4/0x4D8 -> script-side level parameters
```

The primary/registry pointer from `sub_824A39F0` is transient. Keep the parsed
object and owned path, not the temporary registry reference.

### 3.5 Path gate

Accept for a campaign hardware lease:

```text
directory, normalized case-insensitively: HardwareCrack
basename starts with: Hack_
extension, case-insensitively: .crack
```

Reject:

```text
Resource\HardwareCrack\HardwareCrackSet.zif
Resource\HardwareCrack\HardwareCrackSet.zig
HardwareCrack\*_hint.crack
HardwareCrack\mp_test*.crack
HardwareCrack\ScratchPad*.crack
PacketAttack\*
SoftwareHack\*
```

The actual first path is `HardwareCrack\Hack_1_3.crack`, not the bundle path.

## 4. Hardware Crack object and callbacks

### 4.1 Input-context relation

`sub_82481618` is the Hardware Crack input/action consumer.

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.54.cpp:31591
```

At entry:

```text
scene = u32(input_context+0x0C)
board_owner = u32(scene+0x24)
```

The player cursor for player 0 is at `input_context+0x10/+0x11`; player 1 uses
`input_context+0x12/+0x13`. The function converts left-stick movement into a
cursor and updates the selection cell.

This is a confirmed `(input_context, scene, board_owner)` capture point.

### 4.2 Logic update

`sub_8247F4A8` is the Hardware Crack update/animation callback.

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.59.cpp:29951
```

It takes `board_owner` in `r3` and reads the same fields as
`sub_82481618`, including `+0xB6C`, `+0xC44`, `+0xC4C`, and `+0xC54`. Its
direct callbacks include the action/animation helpers and scene timer update.

Use the return of this function as the preferred stable guest-logic snapshot
boundary. Do not publish the snapshot from the render callback.

### 4.3 Render/draw callbacks

`sub_82481288` reads `r3+0xC44` and calls:

```text
sub_82480D38
sub_8247F258
```

`sub_82480E38` performs draw/camera-related work. The Act 13 device logs
from runs 20, 21 and 23 each recorded `sub_82481288` once, before the
direct campaign board load, while the owner still had the initial 12x10
dimensions. Treat that callback as an initialization marker for this
route. Establish per-frame ownership from the verified scene and PM4
writer and consumer evidence.

The dispatch table at `0x820E7700` contains:

```text
+0x00 824823A8
+0x04 8247EB78
+0x08 8247EB30
+0x0C 82481288
+0x10 82483CF0
+0x14 82133A18
+0x18 824811F8
+0x1C 8247F4A8
```

This table identifies the initialization and update callback candidates.
The runtime update probe verified `8247F4A8` as the recurring source of
board updates for the loaded 10x8 scene.

### 4.4 Board snapshot fields

Confirmed fields:

| Field | Address/type | Meaning |
| --- | --- | --- |
| `board_owner` | `u32(scene+0x24)` | Hardware Crack logic object |
| active flag | `u8(owner+0xC44)` | local activity/player gate; not the global game-state id |
| current player | `u32(owner+0xC48)` | observed `0` or `1` |
| input latch timer | `f32(owner+0xC4C)` | action debounce/latch timer |
| input latch | `u8(owner+0xC50)` | latches an accepted action |
| scene timer | `f32(owner+0xB6C)` | update timer |
| grid width | `be_u32(owner+0x40C)` | campaign grids are 10 or 12 |
| grid height | `be_u32(owner+0x410)` | campaign grids are 8 or 10 |
| grid pointers | `u32[20*20]` at `owner+0x518` | guest index is `20 * column + row` |
| cell type | `u32(cell+0x64)` | consumer-observed values `0..15` |
| cell owner | `u32(cell+0x70)` | observed player slot or non-owner value |
| type-3 flags | `u8(cell+0x80), u8(cell+0x81)` | gate selection/rotation path |
| type-11 flags | `u8(cell+0x90), u8(cell+0x91)` | gate selection/rotation path |

Tool/slot counter candidates are grouped around:

```text
player 0: owner+0xB88, +0xB92, +0xBA8, +0xBB2, +0xBC8, +0xBD2
player 1: owner+0xBE8, +0xBF2, +0xC08, +0xC12, +0xC28, +0xC32
```

The consumer uses these counters to gate placement/removal actions. Their
public names and mapping to `.crack` records remain **unresolved**.

### 4.5 `.crack` data versus runtime cells

The sidecar parser currently proves only the conservative payload shape:

```text
header:
  big-endian packed signature
  format id 7 for gameplay files, 4 for ScratchPad files
  grid 10x8 or 12x10
  cell dimensions 28x28

52-byte candidate record:
  +0x00 u32 3
  +0x04 u32 0
  +0x08 u32 4
  +0x0C u8 x, u8 y, u16 attributes
  +0x10 u32 0
  +0x14..+0x30 eight opaque words retained verbatim
```

Current-main corpus result:

```text
30/30 .crack files accepted
723 conservative node candidates
7 files at 10x8
23 files at 12x10
```

No static evidence proves a one-to-one mapping from a 52-byte candidate record
to the runtime object at a `owner+0x518` grid pointer. Do not call the opaque
record words tool ids, link pointers, materials, or collision data until a
runtime pointer/content trace proves it.

For the first ACTIVE implementation:

- publish the runtime cell `type`, `owner`, and bounded flag bytes;
- treat the 52-byte resource records as immutable level metadata;
- keep all record semantics not listed above opaque;
- never write a parsed candidate back into a guest cell.

## 5. Input authority and semantic actions

### 5.1 Confirmed chain

```text
XamInputGetState
  -> sub_824C1E58
  -> sub_824A9EB8
  -> sub_824C19C8
  -> sub_824AA050
  -> sub_82481618 Hardware Crack consumer
```

### 5.2 `sub_824C1E58`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.48.cpp:33392
```

Confirmed gates:

```text
input_manager+0x1E8 must be 0 or 1
input_manager+0x1C4 is the selected player index
```

Raw packet argument `r4` is passed to `sub_824C19C8`.

### 5.3 `sub_824C19C8`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.8.cpp:33657
```

Observed packet layout:

| Offset | Type | Meaning |
| ---: | --- | --- |
| `+0x04` | `u16` | XInput button mask |
| `+0x06` | `u8` | left trigger |
| `+0x07` | `u8` | right trigger |
| `+0x08` | `s16` | left stick X |
| `+0x0A` | `s16` | left stick Y |
| `+0x0C` | `s16` | right stick X |
| `+0x0E` | `s16` | right stick Y |

Confirmed face-button source masks:

| Control | XInput mask | Player source field |
| --- | ---: | ---: |
| Y | `0x8000` | `+0x54` |
| A | `0x1000` | `+0x58` |
| X | `0x4000` | `+0x50` |
| B | `0x2000` | `+0x5C` |

The left stick is copied to player fields `+0x2C/+0x30`. The right stick is
copied to `+0x34/+0x38`.

Do not write player fields or action bytes from the touch bridge. Queue raw
XInput state and let `sub_824C19C8 -> sub_824AA050` produce guest actions.

### 5.4 Action table `sub_824AA050`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.13.cpp:33889
```

Confirmed:

```text
manager+0xD4 (decimal 212) is the action-byte table
manager+0x1E8 (decimal 488) selects dispatch mode
manager+0x1C4 (decimal 452) selects player
face-button action bytes are seen at manager+0xF2..0xF5
```

The previous documentation's bit names were imprecise. Direct PPC consumer
instructions read bit 3:

```text
lbz    r11, 0xF2/0xF3/0xF4/0xF5(player)
rlwinm r11, r11, 0x1C, 0x1F, 0x1F
```

Thus the Hardware Crack consumer tests action-byte bit `0x08`, not simply
`0x01` or `0x10`. The exact edge/repeat lifecycle belongs to
`sub_824AA050`; the touch code must preserve down/up samples and must not
manually synthesize this byte.

### 5.5 Hardware Crack action branches

In `sub_82481618`:

| Raw control | Confirmed guest branch |
| --- | --- |
| Y | action byte `+0xF2` bit 3; emits event `21` on the eligible selection path |
| A | action byte `+0xF3` bit 3; empty/out-of-board path emits event `19`, occupied self path emits event `20` |
| X | action byte `+0xF4` bit 3; eligible owned path emits event `27` |
| B | action byte `+0xF5` bit 3; checks owner and cell type `2` or `7`; no separate completion event proven |

The guest receives events `19/20/21/27` only after cell, owner, cursor, tool
counter, and latch checks. Do not map touch gesture names directly to guest
state. Preserve the raw control and let the guest decide whether it is a
placement, rotation, removal, or rejected action.

### 5.6 Completion

At `0x8248210C`, the input consumer submits event `26`:

```text
0x824820FC  lwz r3, 4(r30)
0x82482100  li  r4, 0x1A
0x82482108  beq 0x8248211C
0x8248210C  bl  0x8246C680
```

Fallback:

```text
0x8248211C  addi r3, r30, 0x394
0x82482120  bl   0x82485050
```

`0x1A` is decimal `26`, mapped by `sub_82484410` to
`State_HWCLevelComplete`.

Use a pre-original bounded event hook to revoke:

```text
sub_8246C680 with ctx.lr == 0x82482110 and ctx.r4 == 26
sub_82485050 with ctx.lr == 0x82482124 and ctx.r4 == 26
```

Revoke before the original event submission. Do not wait for the next render
frame or the next save write.

### 5.7 Failure, retry, script return, and save

- **Success event**: event `26` is the confirmed completion event. Do not treat
  the bare number as the whole result gate; require the exact completion caller,
  same-owner revoke, active receiver evidence, and a non-anomalous board frame.
- **Failure**: no dedicated failure state was found in the HWC state map
  `17..31`. Do not invent a failure callback from a rejected cell action.
- **Retry**: the generic state table includes `State_Restart` id `12`, but no
  direct HWC call to id `12` was proven. A new `sub_82477D38` level build or
  any state transition outside the HWC allowlist must revoke the lease.
- **Script return**: event `26` is the proven handoff back to the outer game
  flow. The subsequent compiled script path remains unresolved.
- **Save write**: the low-level guest save boundary is
  `sub_8249DFA0 -> NtWriteFile`; package creation/delete are
  `sub_8249DA60` and `sub_8249D870`. No static edge from HWC event `26` to a
  particular save write was proven.

The save write is an assertion boundary, not the primary lease invalidator.
If any save write is observed while the HWC lease is `ACTIVE`, that is a lease
bug. The lease must already be revoked by event `26`, path change, restart, or
scene exit.

The receiver/completion helper is `sub_82461AE0`. At `824820FC` the input
consumer calls it as `sub_82461AE0(owner+1264, 0)`. If that does not complete,
the `owner+2924` gate is checked; for one board mode it then calls the same
helper with mode `1`. Only after those checks does the guest submit event `26`.

The helper walks the pointer range
`[owner+1264+0x0C, owner+1264+0x10)`. The object at
`u32(owner+1264+0x20)` supplies the branch selector at `+0x9D`. It reads cell
type at `cell+0x64`, and uses `u8(cell+0x89)` as the active flag while checking:

```text
group A: cell types 4, 5, 6
group B: cell types 13, 14
```

The mode/type branch and the all-active checks are at generated lines
`29091..29226`. `cell+0x89` is therefore a real activation field for these
receiver groups, not an unexplained global flag. It is still not completion:
event `26` remains the result authority, and `0xC44`, `0x0C`, and `0xB6C`
cannot substitute for it.

## 6. Recommended default-off probe and lease

### 6.1 Properties

All default to zero:

```text
debug.hleig.hardware_crack_probe=0
debug.hleig.hardware_crack_shadow=0
debug.hleig.hardware_crack_active=0
debug.hleig.hardware_crack_draw_suppress=0
```

`shadow=1` may publish read-only state and draw an overlay. It must not
suppress, clear, transfer, resolve, or present any guest work.

### 6.2 Three hooks plus assertions

Hook A, pre/post `sub_824CAC38`:

```text
capture and copy the script path, max 256 bytes
accept only campaign HardwareCrack\Hack_*.crack
increment path_generation when the copied value changes
```

Hook B, post `sub_82477D38`:

```text
level_container = r3
manager = [level_container+0x440]
manager_backref = [manager+0x71C0]
path = owned copy of [level_container+0x574]
level_object = [level_container+0x474]
publish LEVEL_READY only if relation checks pass
```

Hook C, entry of `sub_82481618`, then post `sub_8247F4A8`:

```text
input_context = r3
scene = [input_context+0x0C]
owner = [scene+0x24]
record owner->scene for the current guest thread and generation
after update returns, publish a snapshot only when:
  update r3 == recorded owner
  path_generation is unchanged
  level_object and manager relation are unchanged
  grid/cell bounds are valid
```

Completion/save assertion hooks:

```text
pre sub_8246C680 caller-filtered event 26 -> REVOKING
pre sub_82485050 caller-filtered event 26 -> REVOKING
loose NtWriteFile begin while ACTIVE -> record invariant failure and revoke
```

### 6.3 State machine

```text
EMPTY
  -> PATH_READY       exact campaign .crack path copied
  -> LEVEL_READY      post 82477D38 relation checks pass
  -> SCENE_BOUND      82481618 exposes scene and owner
  -> SNAPSHOT_VALID   bounded reads pass after 8247F4A8
  -> SHADOW            host presents diagnostics only
  -> ACTIVE            explicit opt-in after all runtime proofs
  -> REVOKING          event 26, path/level/scene change, or stale
  -> GUEST_FALLBACK    guest rendering and input remain authoritative
```

Do not jump from `PATH_READY` directly to `ACTIVE`.

### 6.4 Required relation checks

Before a snapshot is accepted:

```text
path_generation != 0
path is exact campaign HardwareCrack\Hack_*.crack
level_container != 0
manager != 0
[level_container+0x440] == manager
[manager+0x71C0] == level_container
[level_container+0x474] != 0
scene != 0
owner == [scene+0x24]
owner != 0
owner+0xC48 is 0 or 1
owner+0x40C is 10 or 12 and owner+0x410 is 8 or 10
all 20*20 grid pointer slots are either zero or bounded-readable
every non-null cell has a bounded type and owner read
snapshot sequence is monotonic
```

The one relation not proven by static code alone is:

```text
owner observed through 82481618 belongs to
the level object built by the current post-82477D38 generation
```

The callback relation strongly supports it, but no direct pointer field from
`level_container+0x474` to `owner` was established. Keep this as
`OWNER_LEVEL_LINK=unproven` until the later ADB trace shows the same owner
across a full path build, scene input call, and update call.

This uncertainty blocks demand-based ACTIVE suppression, not the read-only
SHADOW probe.

### 6.5 Staleness and fallback

- Increment `scene_epoch` whenever `scene` or `owner` changes.
- Increment `level_generation` only on a new accepted path/level build.
- Expire snapshot validity after the earlier of:
  - 1,500 ms without a post-`8247F4A8` update; or
  - three consecutive expected update callbacks with the same owner missing.
- Do not use a 100 ms deadline. Hardware Crack can update slowly while guest
  render/present is blocked.
- Any mismatch immediately leaves `ACTIVE`, disables host draw suppression,
  invalidates the snapshot, and restores guest presentation.
- Never reuse the previous path when the current path read fails.

### 6.6 Snapshot ownership

The published object must be immutable host memory:

```text
generation, sequence, scene, owner, path hash
grid width/height
current player, local active flag, latch and timers
cell pointer validity and copied cell type/owner/flags
completion-event epoch
timestamp and guest update count
```

Never publish guest pointers. The presenter must not dereference guest memory.

## 7. Draw lease boundary

`sub_82481288` identifies the Act 13 initialization and `sub_82480E38`
is a candidate scope for drawing. Evidence for a recurring draw lease must
link the loaded scene to the exact PM4 draw packets.

The first ACTIVE experiment must require all of:

```text
state == ACTIVE
snapshot still valid
exact scene/owner generation
exact VS/PS/primitive/index tuple
exact RenderPassKey.key
exact framebuffer pitch and attachment[0..4] RenderTargetKey
caller belongs to the leased scene
```

Keep all of these enabled until the guest renderer is fully replaced:

```text
render-target transfer
resolve
final present
unknown draw families
UI and transition draws
```

Do not revive global no-draw, global no-transfer, or arbitrary yield backoff.

## 8. Tests

### 8.1 Static and unit tests

1. Accept only normalized campaign
   `HardwareCrack\Hack_*.crack`.
2. Reject `HardwareCrackSet.zif`, `.zig`, `_hint.crack`, `mp_test*.crack`,
   `ScratchPad*.crack`, `.tur`, `.hack`, `.zif`, `.zig`, `.gpu`, and `.rel`.
3. Require a NUL terminator and printable ASCII within 256 bytes.
4. Require the path hash and copied path to change atomically.
5. Reject `level_container+0x440 != manager` or
   `manager+0x71C0 != level_container`.
6. Reject a non-zero null level object after `sub_82477D38`.
7. Reject owner mismatch between `82481618` and `8247F4A8`.
8. Reject current player outside `0..1`.
9. Reject width/height outside the audited `10/8` or `12/10` sets.
10. Reject any non-null cell pointer that cannot be read.
11. Preserve unknown cell type values but mark the snapshot unsupported for
    ACTIVE rendering.
12. Revoke on synthetic completion event `26` before event submission.
13. Revoke on level generation change, scene pointer change, owner pointer
    change, path change, or stale update.
14. A save write while SHADOW or ACTIVE records a hard invariant failure.
15. `shadow=1` never changes draw, transfer, resolve, present, input, or save
    counts.
16. `active=0` after restart produces no probe or suppression activity.

### 8.2 Current-main reproducible checks

The sidecar was rebuilt and tested in the isolated worktree:

```powershell
cmake -S projects/ds_ignition/host_scene `
  -B projects/ds_ignition/out/host_scene-sidecar `
  -G "Visual Studio 17 2022" -A x64
cmake --build projects/ds_ignition/out/host_scene-sidecar --config Release
ctest --test-dir projects/ds_ignition/out/host_scene-sidecar `
  -C Release --output-on-failure
```

Result:

```text
1/1 CTest target passed
MSVC 19.44 build completed
```

The parser CLI was run over the read-only game corpus:

```powershell
$exe = "projects/ds_ignition/out/host_scene-sidecar/Release/ds_crack_scene_cli.exe"
Get-ChildItem "<game>/x360rs_verified/58410A7B/HardwareCrack" -Filter "*.crack" |
  ForEach-Object { & $exe --json $_.FullName }
```

Result:

```text
30 files
30 accepted
0 failed
723 node candidates
10x8: 7 files
12x10: 23 files
```

### 8.3 Later ADB matrix

No ADB command was run in this task. When device work resumes, use fresh
processes and preserve the 5% / 45 C gate:

| Case | Properties | Expected evidence |
| --- | --- | --- |
| H0 | all `0` | no HWC probe logs, snapshots, suppression, or behavior change |
| H1 | `probe=1` | first campaign path is `Hack_1_3.crack`; support bundle is separately labeled and rejected |
| H2 | `probe=1` | post-`82477D38` manager/container/level-object cycle is stable |
| H3 | `probe=1` | `82481618` and `8247F4A8` see the same owner and monotonic snapshots |
| H4 | `probe=1` | cursor, player, latch, timer, grid dimensions and cell type/owner match guest pixels |
| H5 | `probe=1` | Y/A/X/B down/up pulses hit the expected action byte bit 3 and guest event ids |
| H6 | `probe=1` | completion revokes before event `26`; save/script transition follows guest authority |
| H7 | `probe=1` | restart/exit/stale snapshot/focus loss revoke and restore guest rendering |
| H8 | `probe=1` | next HWC level `Hack_1_5.crack` changes path generation and invalidates the old owner |
| H9 | `shadow=1` | Canvas/overlay matches the guest board but draw/transfer/present counts do not change |
| H10 | `active=1`, suppress `0` | host presenter and guest presenter can coexist without state divergence |
| H11 | narrow draw allowlist | only exact leased draws disappear; transfer/resolve/present remain intact |
| H12 | failure injection | forced unknown state or render-target mismatch falls back on the next accepted guest frame |

Do not advance to H10/H11 until H1-H9 produce no relation or content mismatch.

## 9. Minimal implementation surface

The next executable patch should remain default-off:

```text
projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp
projects/ds_ignition/src/host_scene_bridge.h
projects/ds_ignition/src/host_scene_bridge.cpp
projects/ds_ignition/src/host_scene_shadow.h
projects/ds_ignition/src/host_scene_shadow.cpp
projects/ds_ignition/src/host_scene_draw_lease.h
projects/ds_ignition/src/host_scene_draw_lease.cpp
projects/ds_ignition/tests/test_host_scene_shadow.cpp
projects/ds_ignition/tests/test_host_scene_draw_lease.cpp
```

If the code is kept Hardware Crack-specific, add:

```text
projects/ds_ignition/src/host_scene_hardware_crack.h
projects/ds_ignition/src/host_scene_hardware_crack.cpp
projects/ds_ignition/tests/test_host_scene_hardware_crack.cpp
```

Host-side parser and lease prototypes already exist:

```text
projects/ds_ignition/host_scene/include/ds_host_scene/crack_resource.h
projects/ds_ignition/host_scene/include/ds_host_scene/host_scene_protocol.h
projects/ds_ignition/host_scene/src/crack_resource.c
projects/ds_ignition/host_scene/src/host_scene_protocol.c
```

For this read-only investigation, the only intended merge is:

```text
docs/HARDWARE_CRACK_HOST_BOUNDARY_RE_20261119.md
```

Do not merge `generated/default`, build outputs, logs, screenshots, or any
`game/` change.

## 10. Landing decision

The guest-authoritative input, update, completion, and save-assertion
boundaries are sufficiently proven for a default-off SHADOW implementation.

ACTIVE draw suppression is not yet authorized. The missing proof is the
runtime equality that binds the board owner observed through `82481618` and
`8247F4A8` to the current level generation built by `82477D38`. The next probe
must capture that equality over a full level, a restart, and a second HWC
level before any exact draw-family suppression is enabled.

This preserves guest authority while keeping the host renderer on the shortest
path to a real Hardware Crack end-to-end closure.

## 11. Direct campaign SHADOW publication

The direct Act 13 board load validates the campaign path, resource dimensions,
owner, input scene and stable guest update epoch. Its host ticket identifies a
direct board with the manager, container and level-object fields empty. The
linked route continues to require all three fields, and the publisher rejects
tickets with conflicting source flags. Both routes use the same publication
receipt, expiry and scene-generation checks.

Run 29 cold-started `HardwareCrack\Hack_1_3.crack` from Continue. Android
logged 48 sampled SHADOW receipts and displayed the 10x8 host overlay at
generation 3. The snapshot carried direct-source flags `0000000E` and a zero
container. Nominal 60 ms left and up touches produced XInput bits `0004`
and `0001` with neutral analog axes. The authoritative guest cursor and
published cursor reached `(5,4)`, `(4,4)` and `(4,3)`.

The completion hooks revoke the matching owner before event 26 on either
audited call path. Same-owner restart invalidation passed the portable C++
tests. Event 26 still needs a successful board completion to verify it on
device. The renderer remains in SHADOW pending the draw-family and content
proofs for a visible replacement.

Evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-29-direct-board-shadow`.
The route capture SHA-256 is
`D5EE0188F94C39DCC3D704E60FC6C3AB95F2D94AFB3051989E82DF9F34233128`.
The game stopped with the screen off at 100% battery and 26.3°C.
The save payload and header matched their pre-run hashes.

## 12. Deferred draw recording on the direct route

Run 32 followed all 710 and 692 board color draws in two complete Act 13
frames through the same physical address and word count at inline capture
`0x82113C78`, deferred worker submission, and primary-ring consumption.
The render producer had entered the matching owner at `0x82480E38` within
`0x824A7F08` before recording those descriptors. This also included
521 and 500 other direct raster draws, respectively. Replacement requires
per-draw classification inside the attributed buffers and a host rendering
comparison with the same transfer and resolve order. See the
[Android renderer investigation](ANDROID_PRESENT_253MS_AUDIT_20261119.md#board-owner-and-deferred-queue-recording).

The runtime SHADOW observer now checks the primary packet and current
board ticket on Android. In run 34 it matched 728/728 and 718/718 board
draws and zero other draws across two complete frames. The 20 other
draws from the same recorder still ran through the guest path, as did all
SHADOW candidates. The recorded completion epoch and descriptor tables
are checked or invalidated at the corresponding lifecycle hooks. Revocation
at a real successful or failed board and the visible host image comparison
remain to be verified. See the
[runtime evidence](ANDROID_PRESENT_253MS_AUDIT_20261119.md#vulkan-per-draw-shadow).

## 13. Android host board submission and invalidation

The Android bridge now carries the guest ticket, lease instance and expiry
with each immutable snapshot. The UI orders offers and revocation by ticket,
drops paused offers, clears the visible view on pause and expires snapshots
on the UI thread. Each receipt identifies the snapshot actually drawn.
Android runs the receipt callback after committing the hardware-rendered
window frame for composition. The observer callback is registered before
draw traversal.
[Android frame commit API](https://developer.android.com/reference/android/view/ViewTreeObserver#registerFrameCommitCallback(java.lang.Runnable)),
[Android 14 ViewRootImpl ordering](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-14.0.0_r30/core/java/android/view/ViewRootImpl.java#L4440-L4524).

The native receipt gate requires the exact offered ticket and lease, an
unexpired offer and a live guest ticket with matching generation, path,
level build, owner, scene, completion and draw-family epochs. The guest can
publish a newer update under the same identity before the UI callback.
A guest lifecycle invalidation clears the offer and sends its ticket to the
UI. An Android activity pause also revokes the native ticket. The view remains
a read-only SHADOW renderer while the guest supplies gameplay and presentation.

Run 44 showed the 10x8 host grid and the guest cursor steps under the first
receipt gate, which accepted zero callbacks. Run 45 verified the revised
gate. Android committed offered ticket 446, lease 184, generation 3,
with native guest ticket 449. After the HOME test, the guest revoked
ticket 458 for focus loss. The main thread logged that same ticket hidden
0.604 ms later. The accepted log recorded zero commits for the old tickets
after revocation. Returning through the normal launcher published
generation 4 in the same process at the cursor position `(4,3)`. The power
guard stopped the process before a fresh host frame receipt. The next
resume test exercises continuous ADB input through a foreground round trip
with the existing screen-off safety policy intact.

The route observed real 60 ms left and up XInput touches from `(5,4)` to
`(4,4)` to `(4,3)`, with neutral analog axes. Across 35 guest present
intervals, SurfaceFlinger measured 1.124 FPS, with p50/p95/p99 of
924.415/1136.043/1603.852 ms. The 1% low was 0.623 FPS from one interval.
There were too few accepted host receipts for a host cadence estimate.
Host draw coverage, steady commit cadence and gameplay exit/retry
transitions remain required for takeover.

The 64 Android unit tests and portable Hardware Crack tests passed.
Cleanup verified that the display was off and the process had exited.
Battery was 100% at 26.0°C. Both save hashes matched.
Run 45 evidence is under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-45-host-board-focus-recovery`.
The filtered log SHA-256 is
`D1582230A9476198A05B6804986A29B03DA5F0A19A1C73F41D30131D70FF2C3E`.
The APK SHA-256 is
`1711408372E62C65723EC769D112A61599E92F80E4D6F875ABF929806DF6AA14`.

## 14. Delayed receipts and Android surface recreation

The Android view keeps a draw-specific record for each submitted snapshot.
It can acknowledge a delayed commit after a newer snapshot arrives.
The UI compares the original ticket against the revocation and expiry
watermarks. The native bridge matches the exact ticket and lease to
one of the last 64 offers and checks the current guest identity. It
discards offers on revocation and accepts commits in ticket order.

Runs 46 and 47 confirmed delayed receipts. In run 46, the six accepted
callbacks arrived 786–1,437 ms after their offers. All were seven guest
tickets behind the live update at acknowledgement. The guest presented
1.136 FPS. After focus loss the launcher appeared again, and the test
did not establish that the existing game had regained foreground.
Run 47 explicitly verified the same activity resumed. The main
thread logged ticket 454 hidden 0.790 ms after native revocation.
The guest presented 1.134 FPS during its pre-pause window.

In run 47 the Vulkan presentation thread aborted on a destroyed mutex
after Android recreated the SDL surface. The crash stack included
`vkCreateAndroidSurfaceKHR` from the Vulkan renderer. The SDL Android
driver clears its window property and releases the native-window
reference at destruction. Vulkan reconnection used the pointer cached
at the original window attach. The replacement path reads the current
SDL property under its lock, holds a native-window reference through
Vulkan surface creation, and retries after temporary Android surface
loss. The Android native build passed.
[SDL property lifetime](https://wiki.libsdl.org/SDL3/SDL_GetPointerProperty),
[Vulkan Android surface references](https://docs.vulkan.org/refpages/latest/refpages/source/vkCreateAndroidSurfaceKHR.html).

The run 47 crash trace and host receipt summary are under
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-47-host-board-foreground-recovery`.
The filtered game log SHA-256 is
`D4592355ADBB40C5F33931F522E38C21232488DD504BCA486C38828852C51C4D`.
Both routes kept guest rendering active.

The [SDL surface recovery patch](../patches/rexglue-android-vulkan-surface-reacquire.patch)
passed the same-process foreground round trip on the Adreno 610 in run 49.
Android revoked ticket 482 and hid displayed ticket 478 after 6.671 ms.
PID 9799 returned through the normal launcher without a process restart.
Vulkan created the replacement surface successfully. About 1.00 s later,
Android committed new ticket 515 in guest generation 4. The guest
preserved cursor `(4,3)`. The accepted log recorded zero old tickets
after revocation. The harness selected a later generation's hide event
as the final hide and ended early. The replayed predicate selects a
hide ticket within the revoked generation, and the retained threadtime
log contains the full recovery sequence.

Across 38 pre-pause game presentation intervals, SurfaceFlinger measured
1.220 FPS, with p50/p95/p99 of 846.504/1113.782/1202.876 ms and a
one-interval 1% low of 0.831 FPS. Seven accepted frame receipts in that
window were behind the latest guest update at callback time. The guest
update counter advanced at 4.616/s between those receipts. The guest
draw path remained active during this test. The full-window board
composition dependency and sustained host cadence remain open.
[Resolve coverage evidence](ANDROID_PRESENT_253MS_AUDIT_20261119.md#act-13-resolve-writes-and-texture-readers).

Run 49 evidence is in
`HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-49-vulkan-surface-focus-recovery`.
The log SHA-256 is
`873D01B67C030FE2347B8984A616A129E2904ED839BC70D66397BCFC197300CB`.
The APK SHA-256 is
`376769DC4C582D285DB1039D172BFE0D91209D8E1D51BC80B1195346E69E71F0`.
The Android unit and portable Hardware Crack suites passed. Cleanup
confirmed the display off and no game process. ADB reported 100% battery,
26.6°C and unchanged save payload and header hashes.
