# Packet Attack current-level identity RE

Date: 2026-11-19 (Asia/Hong_Kong)

Base revision: `5056981`

This was a static, read-only investigation. No ADB command was run, no device
state was changed, no file under `game/` was modified, and the main worktree was
not edited or cleaned. The only output is this document in the isolated
worktree:

```text
C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-packet-tur-open-re-20261119
```

The question was why the live run sees
`Resource\PacketAttack\PAAssets` and the Packet Attack trail scene, but never
sees `PacketAttack\Hack_*.tur` at `sub_824A3F08` or `sub_824C0960`.

## 1. Bottom line

The current campaign level does have an exact runtime path, and it is available
without relying on `sub_824A3F08`:

```text
FrontEndScripts.sbn::savedata
  -> script native sub_824CAC38
  -> gameplay_state+0x3BC
  -> sub_824774E8 caches the owned copy at container+0x574
  -> sub_82477D38
       sub_824A39F0(resource_manager, path, &primary)
       hash(path)
       sub_824A3710(resource_manager, hash) -> secondary
       build level object
       container+0x474 = level object
```

For the first campaign Packet Attack level, the script literal is:

```text
PacketAttack\Hack_1_2.tur
```

It is at `FrontEndScripts.sbn` offset `0x12762`, inside the `savedata` script
member whose bytecode range is `0x12484..0x1414C`.

Because this task intentionally used no ADB, this document does not claim that
the device currently has `Hack_1_2.tur` selected. It establishes where the
device will expose the exact current value and how to bind it to a stable lease.

The absence of a `.tur` at `sub_824A3F08` during the observed scene-entry window
does not disprove a loaded `.tur`. `sub_82477D38` performs a registry lookup,
not a storage open. The later scene entry can reuse a resource that was
registered before the observation window. `sub_824C0960` is likewise not on the
lookup path.

The strongest stable identities now available are:

```text
exact campaign .tur path
parent/container object
manager object
persistent parsed level object at parent+0x474
scene pointer and one of the four approved trail-scene class tables
```

`PAAssets` is support content. It is not the level leaf and must not be used as
the lease identity.

## 2. Confidence labels

- **Confirmed**: direct instruction/data-flow evidence or a direct read of the
  shipped bytes.
- **Strong candidate**: several independent structural paths agree, but the
  game-level class or field name is not proven.
- **Unresolved**: do not use for suppression authority yet.

## 3. Inputs and hashes

All hashes are SHA-256.

```text
default.xex
65FBA1740271FE12D72AE5675B88BF333A994A1DB19B9512898DF7C305FAE674

scripts/FrontEndScripts.sbn
CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1

PacketAttack/Hack_1_2.tur
AC46353442458E6CFB3093CC787AEE6DB2436D7B6349952C4252144B5CEF86F3

Resource/PacketAttack/PAAssets.dat
CD36BD5BEA1C2A3B3DDF6330E3370000C765E7B298C123132BC9FE9318DE9903

Resource/PacketAttack/PAAssets.rel
4C8B3E44240F0225B7BA73DDE7DD8FC743DE4EC36BE081FB4F5E3C8A40C3E9E0

Resource/PacketAttack/PAAssets.gpu
13E1BC26616DD435B85FF559329FF5EF492F79E280C848EA340B4CDBC693F441
```

Static decoding used `build/xex_probe/decoded-image.bin` and
`tools/xex_ppc_query.py`. No binary or game asset was rewritten.

## 4. Script-side current-level path

### 4.1 SBN member and literal

The validated `smospkg2` member table has stride 32 and 41 entries. Parsing the
member table with the established `name_at = record+20`,
`code_at = record+28` layout places `0x12762` in `savedata`:

```text
member          savedata
member start    0x12484
member end      0x1414C
literal offset  0x12762
literal         PacketAttack\Hack_1_2.tur
```

This matters because `savedata` is campaign progression state, not a generic
front-end preload routine.

Near the literal, the bytecode contains:

```text
... 04 "PacketAttack\Hack_1_2.tur" 00
    02 29 67 05 85 51 00
    22 08 00 00 00 00 00 51 00
...
```

The `04`-prefixed NUL-terminated string is confirmed. The exact VM opcode
semantics around `02 29 67 05 85` remain unresolved and are not needed for the
lease hook.

### 4.2 Script native setter `sub_824CAC38`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.23.cpp:32356
```

For a script callback, `r4` is the script execution context. The function:

```text
args = u32 at context+0x0C
path = u32 at args+0x00
global = [0x8267CD48]
gameplay_state = u32 at global+0x14
gameplay_state+0x3BC = path
```

Key instructions/source:

```text
ds_ignition_recomp.23.cpp:32360  lwz r10,12(r4)
ds_ignition_recomp.23.cpp:32362  lwz r11,-12984(r11)
ds_ignition_recomp.23.cpp:32366  lwz r8,20(r11)
ds_ignition_recomp.23.cpp:32368  stw r9,956(r8)
```

The callback does not open a file. It publishes a script-provided path pointer
into the global gameplay state.

Three adjacent callbacks write the other likely level parameters:

| Guest function | Generated source | Destination |
| --- | --- | --- |
| `824CAC38` | `ds_ignition_recomp.23.cpp:32356` | `gameplay_state+0x3BC`, path pointer |
| `824CAC10` | `ds_ignition_recomp.40.cpp:34691` | `gameplay_state+0x3C0`, boolean normalized from arg0 |
| `824CABF0` | `ds_ignition_recomp.12.cpp:33474` | `gameplay_state+0x3C4`, u32 arg0 |
| `824CABD0` | `ds_ignition_recomp.46.cpp:33688` | `gameplay_state+0x3C8`, u32 arg0 |

They share the same script-callback ABI. Their function pointers occur in the
candidate script-native table at `0x8252C4A0`:

```text
0x8252C4A0 + 6*4  = 824CAC38
0x8252C4A0 + 8*4  = 824CAC10
0x8252C4A0 + 10*4 = 824CABF0
0x8252C4A0 + 11*4 = 824CABD0
```

The word at `0x8252C49C` is `33`, consistent with a 33-entry function-pointer
vector ending at `0x8252C524`. `0x82531CD8` contains a pointer/count pair for
that vector. The public scripting names and exact opcode ordinals remain
unresolved, but the callback ABI and assignments are confirmed.

### 4.3 Optional command-line override

`sub_82477248` looks up the console variable `cmdline_turrettest`. If present
with type 5, it returns the override string. Otherwise it returns null.

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.52.cpp:30741
```

`sub_824774E8` therefore has two sources:

1. the optional command-line override from `82477248`;
2. otherwise `gameplay_state+0x3BC`, the script-provided current-level path.

Once resolved, it allocates and copies an owned C string into
`container+0x574` (decimal `1396`):

```text
ds_ignition_recomp.12.cpp:30508  sub_824774E8
ds_ignition_recomp.12.cpp:30525  lwz r3,1396(r3)
ds_ignition_recomp.12.cpp:30564  stw r3,1396(r30)
ds_ignition_recomp.12.cpp:30592  fallback lwz r3,956(r10)
```

This cached copy is the best host-readable path source during level creation:
it is already owned by the game and remains valid for the container lifetime.

## 5. Level construction from the path

### 5.1 `sub_82477D38`

Generated source:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.32.cpp:30189
```

The function is vtable-exposed at `0x820E7964`
(`0x820E7870 + 0xF4`). It takes the game-mode/container object in `r3`.

Confirmed sequence:

```text
state = gameplay_state

if state+0x3C0:
    container+0x4D8 = u32(state+0x3C4)
    container+0x4D4 = u32(state+0x3C8)
else:
    container+0x4D8 = -1
    container+0x4D4 = global default
container+0x492 = (signbit(container+0x4D8) == 0)
container+0x493 = (signbit(container+0x4D8) == 0)

path = sub_824774E8(container)
sub_824A39F0(resource_manager, path, &primary)
hash = hash(path, polynomial 0x04C11DB7)
secondary = sub_824A3710(resource_manager, hash)

free old container+0x474
build level object from primary, secondary, container+0x3EC, flag
container+0x474 = level object
sub_824A59A0(resource_manager, path)  // release registry reference
if level object == null:
    sub_82477AB0(container)           // fallback/error path
```

Key generated-source lines:

```text
ds_ignition_recomp.32.cpp:30264  read state+0x3C0
ds_ignition_recomp.32.cpp:30274  write container+0x4D8
ds_ignition_recomp.32.cpp:30278  write container+0x4D4
ds_ignition_recomp.32.cpp:30498  write container+0x4C4 (runtime selector)
ds_ignition_recomp.32.cpp:30502  call sub_824774E8
ds_ignition_recomp.32.cpp:30519  call sub_824A39F0
ds_ignition_recomp.32.cpp:30552  call sub_824A3710
ds_ignition_recomp.32.cpp:30594  store container+0x474
ds_ignition_recomp.32.cpp:30602  call sub_824A59A0
ds_ignition_recomp.32.cpp:30617  fallback sub_82477AB0
```

The transient registry outputs must not become a long-lived lease key:
`sub_824A59A0` releases the path's registry reference before this function
returns. The persistent parsed object is `container+0x474`.

### 5.2 Registry lookup ABI

`sub_824A39F0(out, resource_manager, path)`:

- hashes the full path;
- searches `resource_manager+0x6350`;
- returns `[[resource+0x10]+4]` in `*out`.

`sub_824A3710(resource_manager, hash)`:

- searches the same registry;
- returns `[[resource+0x10]+8]`.

`sub_824A59A0(resource_manager, path)` releases the reference.

This explains the missing runtime event: an existing registry entry can satisfy
`824A39F0`/`824A3710` without calling `824A3F08` again and without
`824C0960`.

The original storage request that first created the `.tur` registry entry is
still not identified. It may predate the probe window. This does not block a
host lease because the exact path is already available from the script/state
side and the parsed object becomes persistent at `container+0x474`.

## 6. Scene, manager, and container relationship

The current scene is a trail/actor object, not the level descriptor.

Confirmed relation:

```text
scene+0x434                 -> manager
manager+0x71C0              -> container
container+0x440             -> manager
container+0x474             -> persistent parsed level object
container+0x47C             -> PAAssets catalog wrapper
container+0x574             -> owned copy of current level path
container+0x4D4             -> first script-side level parameter
container+0x4D8             -> second script-side level parameter
```

`sub_824589B8(manager, container)` stores the reverse link:

```text
ds_ignition_recomp.9.cpp:30226  sub_824589B8
ds_ignition_recomp.9.cpp:30331  stw r29,29120(r31)  // manager+0x71C0
```

The game-mode/container constructor creates the manager and stores it:

```text
ds_ignition_recomp.5.cpp:27801  sub_8247D088
ds_ignition_recomp.5.cpp:27877  call sub_824589B8(manager, container)
ds_ignition_recomp.5.cpp:27886  stw r11,1088(r31)   // container+0x440
```

`0x820E7870` is the constructor table used by `8247D088`. The game-level class
name is not proven, so call it the **container** rather than assigning a public
type name.

The four accepted trail-scene class tables remain:

```text
820E81E0
820E8220
820E8260
820E82A0
```

## 7. `PAAssets` is support identity, not level identity

Two different paths use `PAAssets`:

### 7.1 Global minigame support constructor

`sub_82477750` registers:

```text
Resource\SystemOverride\SystemOverrideSet.zif   mode 2
Resource\PacketAttack\PAAssets                  mode 5
```

Generated source:

```text
ds_ignition_recomp.9.cpp:31650  sub_82477750
ds_ignition_recomp.9.cpp:31964  register SystemOverrideSet
ds_ignition_recomp.9.cpp:31975-31979  register PAAssets
```

This is a confirmed registration path for the observed
`Resource\PacketAttack\PAAssets mode=5` event.

### 7.2 Packet Attack support catalog

`sub_82477448(container)` lazily allocates a 40-byte catalog wrapper at
`container+0x47C` (`container+1148` decimal), resolves `PAAssets`, then creates
37 support handles:

```text
ds_ignition_recomp.44.cpp:31090  sub_82477448
ds_ignition_recomp.44.cpp:31129  store container+0x47C
ds_ignition_recomp.44.cpp:31138  "Resource\\PacketAttack\\PAAssets"
ds_ignition_recomp.44.cpp:31144  sub_824A39F0
ds_ignition_recomp.44.cpp:31149  descriptor table 0x820BF550
ds_ignition_recomp.44.cpp:31175  store handles starting at container+0xD90
```

The descriptor table contains 37 records of 16 bytes:

```text
record+0x0  u32 asset hash
record+0x4  f32 scale/weight input
record+0x8  pointer to additional float data
record+0xC  additional float data
```

The loop begins at `0x820BF550+4`, advances by 16 and stops at
`0x820BF550+0x254`, yielding 37 handle creations.

`PAAssets.dat` contains:

```text
INFO at 0x0000, size 0x0040
PTEX at 0x0040, size 0x0940
KFRM at 0x0980, size 0x28C0
OBJS at 0x3240, size 0x04C0
```

This is shared Packet Attack visual/support content. A `PAAssets` event may be
recorded as a support fingerprint, but it must never authorize a level lease.

## 8. Recommended host lease identity

### 8.1 Primary identity

Use the following fingerprint for a Packet Attack level generation:

```text
schema_version
generation
timestamp

scene
scene_class_table
manager                         = scene+0x434
container                       = manager+0x71C0
level_object                    = container+0x474

path                            = bounded owned copy of container+0x574
path_hash                       = hash(path)
level_flag                      = container+0x492
level_parameter_a               = container+0x4D4
level_parameter_b               = container+0x4D8

paassets_catalog                = container+0x47C  // support fingerprint only
```

The path must be copied into host-owned storage. Never publish the guest
`char*`.

### 8.2 Required relation checks

Before publishing or extending a lease:

```text
scene != 0
scene_class_table in {820E81E0, 820E8220, 820E8260, 820E82A0}
manager != 0
container != 0
container+0x440 == manager
manager+0x71C0 == container
level_object != 0 and readable
path is a campaign PacketAttack/Hack_*.tur
current parameter values equal the captured generation values
```

The existing `engine_434` snapshot field should eventually be renamed
`manager_434`, and the snapshot should add:

```text
manager_434
container_71c0
level_object_474
level_flag_492
level_parameter_a_4d4
level_parameter_b_4d8
paassets_catalog_47c
```

Do not infer success, failure, retry, or completion from these fields. They are
identity/lifecycle gates only.

### 8.3 Generation lifecycle

Recommended lifecycle:

```text
IDLE
  -> PENDING: script setter or sub_82477D38 starts
  -> LEVEL_READY: sub_82477D38 returned with non-null container+0x474
  -> SCENE_READY: first accepted post-sub_8245FF18 snapshot and relation checks
  -> ACTIVE: host presenter/lease may be used
  -> REVOKE: any relation, path, object, scene, or generation mismatch
  -> GUEST_FALLBACK
```

Rules:

- increment generation on a confirmed new `sub_82477D38` level build or a
  path/level-object change;
- do not increment generation on every scene draw;
- clear a pending record on path change, level-object change, manager/container
  mismatch, scene exit, or timeout;
- keep scene replacement separate from level replacement;
- expire on stale snapshots, but never retain the previous level path as a
  fallback;
- if any check fails, leave guest rendering untouched.

## 9. Default-off hook plan

Property:

```text
debug.hleig.packet_level_identity=0
```

The property must be sampled once at process start. All code is observational
and default-off.

### Hook A: pre-original `sub_824CAC38`

Purpose: capture the exact script-supplied path before it can change.

Read:

```text
machine = r3
script_context = r4
args = bounded readable u32 at script_context+0x0C
path = bounded NUL-terminated ASCII at args+0x00, max 260 bytes
```

Accept only:

```text
case-insensitive PacketAttack\Hack_*.tur
```

Record the script context pointer, thread ID, timestamp, path bytes and path
hash. Copy immediately into host memory.

### Hook B: pre/post `sub_824774E8`

Purpose: observe the owned cached path actually selected for level setup.

Pre-original:

```text
container = r3
```

Post-original:

```text
returned_path = r3
cached_path = readable char* at container+0x574
```

Accept only if the returned and cached strings agree.

### Hook C: pre/post `sub_82477D38`

Purpose: bind the path to the persistent level object.

Pre-original:

```text
container = r3
```

Post-original:

```text
level_object = [container+0x474]
manager = [container+0x440]
manager_backref = [manager+0x71C0]
```

Publish `LEVEL_READY` only when:

```text
manager_backref == container
level_object != 0
path is the currently staged campaign path
```

Optional one-shot evidence at this point:

```text
primary   = stack output of sub_824A39F0
secondary = return of sub_824A3710
```

Do not retain either pointer after `sub_824A59A0` releases the registry
reference.

### Hook D: post `sub_824589B8`

Purpose: create/verify the container-manager pair.

Capture:

```text
manager = r3
container = r4
manager+0x71C0 must equal container
```

### Hook E: post `sub_8245FF18`

Purpose: attach the accepted trail scene to an already staged level.

Reuse the existing validated scene hook, but extend the relation checks:

```text
scene+0x434 == manager
manager+0x71C0 == container
```

Only then publish `SCENE_READY`.

### Hook F: optional `sub_82477448`

Record `PAAssets` and the catalog wrapper only as support evidence:

```text
container+0x47C
loaded PAAssets pointer (one-shot only)
handle count 37
```

This hook must not create or extend a level lease.

### Hook G: optional caller-filtered `sub_824A39F0`

For resource-liveness evidence, record `r5` only when the immediate caller is
the level-build site `0x82477F68`. This proves the exact staged path resolves
to a registered resource without globally logging every resource lookup.

## 10. Log schema

Suggested tag: `HLEIG-LEVELID`

```text
script path context=%08X hash=%08X path=%s
cache context=%08X returned=%08X cached=%08X path=%s
level begin context=%08X path=%s
level ready context=%08X manager=%08X level_object=%08X flag=%u a=%d b=%d path=%s
scene ready context=%08X manager=%08X scene=%08X class=%08X sequence=%u
level revoke context=%08X reason=%s path=%s
paassets support context=%08X catalog=%08X handles=%u
```

Rate-limit repeating lines. Log every identity transition, not every draw.

## 11. Minimal tests

### Static/unit tests

1. Accept only campaign
   `PacketAttack\Hack_*.tur`, normalizing slash and case.
2. Reject `PAAssets`, `.hack`, `.crack`, `.zif`, `.gpu`, `.rel`, and
   `PacketAttack\mp_map*.tur`.
3. Reject a path with no NUL inside the bounded read window.
4. Reject non-printable bytes.
5. A new path invalidates the old level object, scene and generation.
6. `container+0x440 != manager` or `manager+0x71C0 != container` rejects the
   candidate.
7. A valid level with no accepted scene remains `LEVEL_READY`, not `ACTIVE`.
8. A scene pointer change revokes scene activation but does not silently reuse
   the previous scene.
9. A stale `LEVEL_READY` record expires and never authorizes a later scene from
   the same slot.
10. A `PAAssets` observation cannot advance the level state machine.

### Later runtime matrix

No ADB was used in this investigation. When device work is explicitly resumed:

| Case | Property | Expected evidence |
| --- | ---: | --- |
| L0 | 0 | No `HLEIG-LEVELID`; baseline draw/present unchanged |
| L1 | 1 | `savedata` path captured; `Hack_1_2.tur` links to non-null level object |
| L2 | 1 | `PAAssets` appears only as support |
| L3 | 1 | `scene+0x434`, `manager+0x71C0`, `container+0x440` form a stable cycle |
| L4 | 1 | First accepted Packet Attack scene reaches `SCENE_READY` |
| L5 | 1 | Menu/title/story produce no campaign-level lease |
| L6 | 1 | A different Packet Attack act changes path and generation |
| L7 | 1 | Exit/retry/result invalidates and never reuses stale identity |
| L8 | 0 | After restart, no hook log and no behavior change |

The first positive expected path is:

```text
PacketAttack\Hack_1_2.tur
```

The test must not require a fresh `sub_824A3F08` event. The success criterion is
the script path, persistent level object and scene relation, not the storage
read event.

## 12. Minimal code surface for the next observational patch

```text
projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp
projects/ds_ignition/src/host_scene_draw_lease.cpp
projects/ds_ignition/src/host_scene_draw_lease.h
projects/ds_ignition/src/host_scene_shadow.cpp
projects/ds_ignition/src/host_scene_shadow.h
projects/ds_ignition/tests/test_host_scene_draw_lease.cpp
projects/ds_ignition/tests/test_host_scene_shadow.cpp
```

Do not add suppression in the identity patch. The Vulkan observer remains
statistics-only until the identity reaches `SCENE_READY` across level changes
and result transitions.

## 13. Remaining uncertainty

- The public game-level names and semantics of `gameplay_state+0x3C4/+0x3C8`
  and `container+0x4D4/+0x4D8` remain unresolved.
- The function that first registers the campaign `.tur` before the later
  registry lookup is still unknown.
- The public scripting names for the four adjacent script native callbacks are
  unknown.
- The schema of the persistent object at `container+0x474` is only partially
  understood.
- The game-mode/container class name represented by `0x820E7870` is not proven.

None of these uncertainties blocks a read-only host lease built from path,
container, manager, level object, scene and relation checks.
