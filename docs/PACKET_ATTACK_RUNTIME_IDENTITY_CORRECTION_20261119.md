# Packet Attack runtime identity correction

Date: 2026-11-19 (Asia/Hong_Kong)

Scope: static, read-only reverse engineering against the current main checkout.
No ADB command was run, no device was operated, no file under `game/` was
modified, and no file in the main worktree was edited. The only output is in
this isolated worktree.

Base facts supplied by the latest device run:

```text
scene                         BBA568E0
scene class table             820E81E0
scene+0x434                   BBA4A400
scene+0x434+0x71C0            BB76B260
scene+0x434+0x71C0+0x440      BBA4A400
scene+0x434+0x71C0+0x474      3F800000
scene+0x434+0x71C0+0x574      0
global script path            SoftwareHack\Hack_1_1.hack
```

## 1. Bottom line

The current scene is a verified Packet Attack trail/actor scene, but that does
not make the current level a Packet Attack level.

The live object graph is:

```text
trail scene (BBA568E0, class 820E81E0)
  +0x434 -> shared owner/child (BBA4A400)
              +0x71C0 -> parent object (BB76B260)
  parent object (BB76B260)
  +0x440 -> shared owner/child (BBA4A400)
```

The previous parser called `BBA4A400` a "manager" and then called
`BBA4A400+0x71C0` a "container". That second name is wrong for this graph:

```text
scene+0x434       = actor owner / shared child
child+0x71C0      = reverse link to the parent
parent+0x440      = forward link back to the child
```

Consequently, `parent+0x474` and `parent+0x574` are not the level object and
staged level path for the child scene. They must not be used as lease identity
until the parent class is identified independently.

The strongest current identity is the exact runtime script path:

```text
SoftwareHack\Hack_1_1.hack
```

That is a System Override (`.hack`) path, not a Packet Attack (`.tur`) path.
The current active gameplay family is therefore System Override while the
shared owner still owns Packet Attack trail actor objects.

This is intentional scene/actor reuse, not proof that the global path is stale.
The Packet Attack trail class is also constructed as part of the shared
three-game owner. It is not a level-family discriminator.

## 2. Confidence and evidence

### Confirmed by direct data flow

- `8245C548` constructs the Packet Attack trail actor and stores its constructor
  owner at `scene+0x434`:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.51.cpp:30659`.
- The common base constructor `82445818` stores `r4` at `+0x434`:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.17.cpp:27713`.
- `8247D088` allocates a 31,456-byte shared child, passes the parent to
  `824589B8`, and stores the child at `parent+0x440`:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.5.cpp:27801`,
  `:27877`, `:27886`.
- `824589B8` stores its `r4` argument at `child+0x71C0` and initializes
  `child+0x71C4` to zero:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.9.cpp:30226`,
  `:30331`, `:30333`.
- `8247D088` later fills `child+0x71C4` with `[parent+0x43C]` and also mirrors
  that pointer to `child+0x11C`:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.5.cpp:28247`.
- The Packet Attack update wrapper reads `scene+0x434`, then
  `child+0x71C4`, and treats the latter as an auxiliary object:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.50.cpp:29805`.
- `8245A410` calls the forty-actor trail factory `82459EC0` for the shared
  child:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.32.cpp:28732`,
  `:28858`.
- `82459EC0` constructs the four trail variants and checks the owner's
  `+0x1144` style selector:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.65.cpp:28906`.
- The script callback `824CAC38` writes the script-provided path pointer to
  `[0x8267CD48]+0x14+0x3BC`:
  `projects/ds_ignition/generated/default/ds_ignition_recomp.23.cpp:32356`.

### Exact path source

`824774E8` first checks `object+0x574`. If that owned staged string is null, it
falls back to `[0x8267CD48]+0x14`, then reads `+0x3BC`:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.12.cpp:30508
```

`82477D38` then consumes that path, resolves the resource, and only after a
successful load writes the persistent result to `object+0x474`:

```text
projects/ds_ignition/generated/default/ds_ignition_recomp.32.cpp:30189
  :30502  sub_824774E8
  :30594  object+0x474 = result
```

These offsets belong to the object passed to `82477D38` (the shared child in
the observed graph), not to the parent found at `child+0x71C0`.

## 3. Why `3F800000` and `path=0` do not identify the level

`3F800000` is the IEEE-754 representation of `1.0f`. It is not a mapped guest
pointer:

```text
0x3F800000 -> 1.0f
```

The current source evidence does not contain a Packet Attack level loader that
writes `0x3F800000` to `object+0x474`. Known constructors and clear paths write
zero there, while `82477D38` writes a pointer after a successful load. A raw
`3F800000` at the current parent's `+0x474` therefore means one of:

- the field is a scalar in the parent class at that offset; or
- the parent class has a different layout and the offset name is not universal;
- the field is runtime data unrelated to the child level object.

It is not safe to dereference it, compare it to a resource pointer, or use it
as a lease key.

`parent+0x574 == 0` means the parent does not have an owned staged path at that
offset. In the current graph, that is expected and irrelevant: path caching is
defined on the child passed to `824774E8`/`82477D38`. It is not evidence of a
missing Packet Attack level and it is not evidence that the global path is
stale.

## 4. FrontEndScripts savedata order

The shipped SBN bytes contain the first campaign leaves in this order:

| File offset | Script label context | Path |
| ---: | --- | --- |
| `0x126B8` | `Act 11`, `Comic1_1` | `SoftwareHack\Hack_1_1.hack` |
| `0x12762` | `Act 12`, `Comic1_2` | `PacketAttack\Hack_1_2.tur` |
| `0x1280B` | `Act 13`, `Comic1_3` | `HardwareCrack\Hack_1_3.crack` |
| `0x128B8` | `Act 14a`, `Comic1_4` | `HardwareCrack\Hack_1_5.crack` |
| `0x1295A` | `Act 14b` | `SoftwareHack\Hack_1_4.hack` |

The first gameplay path is therefore `SoftwareHack\Hack_1_1.hack`. A live
`SoftwareHack\Hack_1_1.hack` value is consistent with being in Act 11 and does
not by itself prove that the Packet Attack transition has happened.

The `savedata` member range recorded by the existing SBN analysis is
`0x12484..0x1414C`. The Packet Attack leaf is physically present but is later
in the script order than the current Software Hack leaf.

## 5. What the current Packet Attack-looking scene really is

The `0x820E81E0` class is a trail actor class family. `82459EC0` creates ten
rows of four variants and stores them in the owner object. The factory is
reachable from the shared child setup at `8245A410`, which is called by
`8247D088` before the child is fully published.

That means all of the following can be true at the same time:

```text
current script path       = SoftwareHack\Hack_1_1.hack
shared child exists       = yes
PacketAttack trail actors = allocated and updating
PAAssets                  = loaded as shared support data
actual active gameplay    = System Override
```

`PAAssets` is support content, not a `.tur` level leaf. The same is true of the
trail actor's node atlas: its shader/class identity is useful for host drawing,
but it cannot decide which minigame owns the current script level.

## 6. Correct runtime identity for the next observations

Use two separate records. Do not collapse them into the old
`manager/container` names.

### Scene actor record

```text
actor_scene
actor_class_table
actor_owner_434
actor_style_1144
actor_trail_capacity
actor_trail_index
```

### Shared level owner record

```text
shared_child              = actor_owner_434
parent_71c0               = [shared_child+0x71C0]
parent_backref_440        = [parent_71c0+0x440]
aux_71c4                  = [shared_child+0x71C4]
aux_parent_43c            = [parent_71c0+0x43C]
child_level_object_474     = [shared_child+0x474]
child_cached_path_ptr_574  = [shared_child+0x574]
parent_474_raw             diagnostic only
parent_574_raw             diagnostic only
global_script_path_ptr     = [[0x8267CD48]+0x14]+0x3BC
global_script_path         bounded ASCII copy
path_source                child-cache | global-script | default-literal
mismatch                   child-cache vs global-script
```

The validation order must be:

1. Copy the global script path and the child cached path with bounded reads.
2. If the child cached path is non-null, require it to equal the global path
   after slash/case normalization; otherwise set `mismatch`.
3. Require the exact path family:
   `SoftwareHack/Hack_*.hack` is System Override;
   `PacketAttack/Hack_*.tur` is Packet Attack.
4. Require the child/parent cycle:
   `parent_backref_440 == shared_child`.
5. Only then allow a level lease to become `LEVEL_READY`.
6. Do not dereference `child_level_object_474` until the class/layout and the
   successful `82477D38` generation are both proven.

For the supplied live state, the expected classification is:

```text
actor class family:       PacketAttack trail actor
current gameplay family:  System Override
current exact level id:   SoftwareHack\Hack_1_1.hack
PacketAttack lease:       rejected
suppression authority:    none
```

## 7. Default-off diagnostic hook

Property:

```text
debug.hleig.packet_level_identity_diag=0
```

It must be sampled once at process start. The hook is observational and must
never suppress a draw, transfer, resolve, swap, or present.

### Hook A: script path publication

Pre-original `sub_824CAC38`:

```text
context = r4
args = bounded_read_u32(context + 0x0C)
path_ptr = bounded_read_u32(args)
path = bounded_ascii(path_ptr, 260)
global = bounded_read_u32(0x8267CD48)
state = bounded_read_u32(global + 0x14)
old_path_ptr = bounded_read_u32(state + 0x3BC)
```

Post-original, re-read the pointer and publish:

```text
event=SCRIPT_PATH
seq
path_ptr
old_path_ptr
path
path_family
```

This is the only event that can advance the global script identity generation.

### Hook B: shared child factory

Pre-original `sub_8247D088`:

```text
parent = r3
parent_old_child = bounded_read_u32(parent + 0x440)
```

Post-original:

```text
child = bounded_read_u32(parent + 0x440)
child_parent = bounded_read_u32(child + 0x71C0)
child_aux = bounded_read_u32(child + 0x71C4)
parent_aux = bounded_read_u32(parent + 0x43C)
child_cached_path_ptr = bounded_read_u32(child + 0x574)
```

Publish only if `child != 0`, `child_parent == parent`, and the address ranges
are readable. This event creates a new shared-child generation; it does not by
itself authorize a Packet Attack lease.

### Hook C: level construction

Pre-original `sub_82477D38`:

```text
object = r3
old_level_object = bounded_read_u32(object + 0x474)
old_path_ptr = bounded_read_u32(object + 0x574)
```

Post-original:

```text
cached_path_ptr = bounded_read_u32(object + 0x574)
level_object = bounded_read_u32(object + 0x474)
manager = bounded_read_u32(object + 0x440)
```

Publish `LEVEL_READY` only when:

```text
cached_path_ptr is a bounded readable string OR global path is valid
level_object != 0 and readable
manager != 0 and readable
```

Do not publish `LEVEL_READY` from the parent object merely because
`parent+0x474` is nonzero.

### Hook D: trail-factory observation

Pre-original `sub_8245A410`:

```text
shared_child = r3
requested_path_ptr = r4
requested_path = bounded_ascii(r4, 260)
style = bounded_read_u32(shared_child + 0x1144)
```

Post-original:

```text
child_parent = bounded_read_u32(shared_child + 0x71C0)
aux = bounded_read_u32(shared_child + 0x71C4)
```

Publish `TRAIL_FACTORY` with `action=allocated/refreshed` and the exact actor
count when the factory loop is instrumented. This event is useful evidence that
Packet Attack-style actors exist while the gameplay path is System Override.

### Hook E: actor post-update snapshot

Use the existing post-`8245FF18` boundary, but include:

```text
actor_scene
actor_class_table
actor_owner_434
owner_parent_71c0
parent_backref_440
owner_aux_71c4
parent_474_raw
parent_574_raw
owner_level_object_474
owner_cached_path_ptr_574
global_script_path_ptr
global_script_path
```

Never use `parent+0x474` or `parent+0x574` to set `level_identity_ready`.

## 8. Log schema

Suggested tag: `HLEIG-LEVELID2`

One bounded line for each event:

```text
event=... seq=... tick=... actor=%08X class=%08X owner=%08X parent=%08X
backref=%08X aux=%08X parent474=%08X parent574=%08X
levelobj=%08X path574=%08X script=%08X mismatch=%u
path_source=... family=... path=...
```

Suggested rejection reasons:

```text
path-null
path-unreadable
path-nonprintable
path-family-mismatch
child-parent-cycle-mismatch
child-aux-mismatch
level-object-unreadable
level-stale
```

## 9. Acceptance matrix for the next device run

No ADB is used by this document. When a future run is explicitly authorized:

| Case | Expected |
| --- | --- |
| Act 11 / Software Hack | global path is `.hack`; `PacketAttack` trail actors may exist but `PacketAttack` lease is rejected |
| Act 12 / Packet Attack | global path becomes `PacketAttack\Hack_1_2.tur`; child generation increments; `.tur` path is exact |
| Return to System Override | global path returns to `.hack`; old `.tur` identity is invalidated |
| `parent+0x474` is `0x3F800000` | log raw value only; no pointer dereference, no lease |
| `parent+0x574` is zero | log raw value only; no lease rejection by itself |
| child cached path disagrees with global | log mismatch and reject lease |
| child/parent cycle broken | reject and fall back immediately |

## 10. Inputs and hashes

Read-only evidence hashes:

```text
FrontEndScripts.sbn
CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1

SoftwareHack/Hack_1_1.hack
40E4938DC82B0C469E5AAD8048750677D23AC9CC8941F4545FF5057E5404C16B
size 187180
```

The SBN literal offsets were verified directly against the shipped file:

```text
SoftwareHack\Hack_1_1.hack      0x126B8
PacketAttack\Hack_1_2.tur       0x12762
```

## 11. Remaining uncertainty

- The exact class of the parent object at `child+0x71C0` is not proven.
- `parent+0x474`'s scalar meaning is not proven; only its non-pointer use is
  established for this live graph.
- The successful `82477D38` generation and the live child `+0x474` resource
  pointer were not captured in the supplied device facts.
- The resource hash returned by the game's path hash is not recorded here.

Until those are captured, use the exact script path plus the child/parent
relation cycle. Do not classify the active game from the trail scene's class
table and do not authorize Packet Attack suppression from a `PAAssets` event.
