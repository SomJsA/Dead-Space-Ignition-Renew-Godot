# Packet Attack host presenter data RE

Date: 2026-11-19 (Asia/Hong_Kong)

Status: static, read-only analysis. No ADB command was run, no device was
operated, and no file under `game/` was modified. This document does not change
runtime source.

The current interactive scene is the device-verified Packet Attack scene with
class table `0x820E81E0`, update wrapper `0x8245FF18`, and the internal post
handler `0x8245E9B8`. The verified snapshot values are recorded in
`docs/ANDROID_PACKET_SHADOW_AND_ATLAS_VERIFICATION_20261119.md`.

The device anchor currently observed is:

```text
scene=BBA568E0 class=820E81E0
manager (current snapshot field name "child")=BBAA4A00
4D8=2 4DC=1 4E4=0 4E8=0 4D0=0 4AC=-0.0000
CE0=2 CE4=2 CE8=0
manager+71DC=1 manager+7A0C=0
```

This anchor is confirmed by the Android shadow log; it is not a PC capture.

Labels in this document:

- **Confirmed**: direct instruction/data flow in the recompiled code, or a
  direct read of the shipped resource bytes.
- **Candidate**: the structure is visible, but the game/UI name or ownership is
  not proven.
- **Unresolved**: the current evidence does not identify the field safely.

## 1. The important object correction

The current base scene is not the whole Packet Attack board manager. It is a
trail/actor scene object. The scene constructor is `sub_8245C548`:

- `sub_8245C548(scene, manager_argument)` stores the constructor argument at
  `scene+0x434` (decimal `+1076`):
  `ds_ignition_recomp.51.cpp:30659-30907`.
- The factory `sub_82459EC0` constructs ten rows of four trail variants and
  passes the factory owner as that constructor argument:
  `ds_ignition_recomp.65.cpp:28906-29200`.
- The current device snapshot reports this pointer as `child=BBAA4A00`.
  The verified scene is `BBA568E0`.

The manager pointer is therefore `scene+0x434`. It drives the board/path
renderer through fields around `+0x71F8`, `+0x7A04`, `+0x7A14`, and
`+0x7AB4`. The previous document's description of `+0x434` as an owner is
closer to the truth than calling it a leaf child, but the presenter contract
should call it the **Packet Attack manager/owner pointer**, not a scene child.

The pointer at `scene+0x24` is populated in the current runtime snapshot as
`F95FEFFA`; the existing `host_scene_shadow.cpp` labels it `owner`. The current
static Packet Attack path/render flow does not use `scene+0x24`; it uses
`scene+0x434` and the manager. Treat `scene+0x24` as a legacy/base-list pointer
until its owner and renderer role are proven. Do not make it the presenter
ownership key.

The four base/class variants are:

| Class table | Constructor | Allocation | Base trail style |
| --- | --- | ---: | --- |
| `0x820E81E0` | `8245C548` | 4064 bytes | style index `0` |
| `0x820E8220` | `8245E800` | 4096 bytes | style index `1` |
| `0x820E8260` | `8245E730` | 4112 bytes | style index `2` |
| `0x820E82A0` | `8245E690` | 4080 bytes | style index `3` |

The base 4064-byte object is the current target. It has no safe
`scene+0xFE4` field; that offset belongs to the larger variant objects.

## 2. Confirmed render path

The scene-level render candidate is `sub_8245BF60`
(`ds_ignition_recomp.13.cpp:30714-31170`). Its vtable slot is the fifth entry
after the update slot in the base table at `0x820E81E0`:

```text
0x820E81E0 + 0x00: 0x82134150
0x820E81E0 + 0x04: 0x824470C0
0x820E81E0 + 0x08: 0x824470D8
0x820E81E0 + 0x0C: 0x8245FF18   update
0x820E81E0 + 0x10: 0x824609B0   auxiliary status handler
0x820E81E0 + 0x14: 0x8245BF60   trail/board render candidate
```

`8245BF60` does all of the following:

- reads the fixed trail ring at `scene+0x508`;
- builds `(x, y, z)` segments and calls `sub_824C24A8`;
- passes the packed color/style word from `scene+0x4CC` to the geometry
  builder;
- calls the manager-level board renderer entry `sub_8245A9F8` inside
  `8245A608` at source line `8245C070`
  (`ds_ignition_recomp.13.cpp:30869-30871`,
  `ds_ignition_recomp.34.cpp:29814-30403`).

The manager-level renderer `8245A608` is confirmed by data flow:

- it reads manager fields `+0x7A04`, `+0x7A0C`, `+0x7AB4`, and node lists;
- it emits board outlines and link lines through `824C24A8`;
- it traverses manager node pointers and calls child render methods;
- it loops ten entries starting at manager `+0x7AB4`
  (`ds_ignition_recomp.34.cpp:30309-30349`).

`824609B0` is not the board renderer. It only calls `8246FFD0` for two
auxiliary status handles at `scene+0x3400/+0x3404`; see
`ds_ignition_recomp.28.cpp:30372-30420`. The verified `8245FF18` hook is a
state boundary, not a renderer entry.

## 3. Scene trail, pose, and path fields

All offsets below are shown in decimal and hexadecimal where useful. The base
object size is 4064 bytes, so all offsets below `0xFE0` are in the base
allocation. The inline trail buffer ends at `0xCD8`.

### 3.1 Fixed trail ring

The constructor initializes a 2000-byte buffer at `scene+0x508` with a nominal
capacity of 250 records:

- `scene+0x4EC` (`+1260`): `u8` ring/full/active flag;
- `scene+0x4F0` (`+1264`): `u32` current count or write index;
- `scene+0x4F4` (`+1268`): `u32` first gap/wrap index candidate;
- `scene+0x4F8` (`+1272`): `u32` second gap/wrap index candidate;
- `scene+0x4FC` (`+1276`): `f32` ring step/spacing candidate;
- `scene+0x500` (`+1280`): `f32` ring step/spacing candidate;
- `scene+0x504` (`+1284`): `u32` capacity/limit, initialized to `250`;
- `scene+0x508` (`+1288`): start of the inline `{f32 x, f32 y}` ring.

`8245BF60` starts at `scene+0x510`, reads each pair with overlapping 64-bit
loads, and uses `scene+0xCD0/+0xCD4` as the final ring slot. Thus
`+0xCD0/+0xCD4` are **ring slot 249**, not separate current/target fields.
The last ring byte ends at `0xCD7`.

The ring is a trail/line history. It is not yet proven to be the complete
track centerline. The static renderer treats adjacent ring pairs as line
segments and closes/skips segments at the wrap indices.

### 3.2 Current position and path segment

The scene's current 2D position is at:

- `scene+0x424` (`+1060`): `f32` current x;
- `scene+0x428` (`+1064`): `f32` current y;
- `scene+0x42C` (`+1068`): `f32` fixed trail/board z.

These fields are written from the path-search result in `8245DDD8`
(`ds_ignition_recomp.61.cpp:31121-31367`) and from the movement/collision path
in `8245CEA0` (`ds_ignition_recomp.23.cpp:28267-28573`).

The selected path segment object is at:

- `scene+0xD14` (`+3348`): pointer to the selected path/curve node;
- `scene+0xD18` (`+3352`): tangent/normal x state;
- `scene+0xD1C` (`+3356`): tangent/normal y state;
- `scene+0xD30` (`+3376`): transformed candidate x, committed to `+0x424`;
- `scene+0xD34` (`+3380`): transformed candidate y, committed to `+0x428`;
- `scene+0xD38` (`+3384`): path/segment active or hit flag;
- `scene+0xD3C` (`+3388`): path lookup index/selector candidate;
- `scene+0xD40` (`+3392`): path lookup index/selector candidate;
- `scene+0xD44` (`+3396`): path animation tick/counter.

The `+0xD14` object is not a transient result handle. `8245DDD8` looks it up
through `sub_824573F8`, stores it at `+0xD14`, and sets `+0xD38` when a path
node is found. `sub_824573F8` traverses a linked path graph and tests the
object geometry (`ds_ignition_recomp.50.cpp:29474-29630`).

The path object currently exposes these structural fields:

| Path-object offset | Meaning |
| --- | --- |
| `+0x004` | `u8` valid/active candidate |
| `+0x008` | geometry/curve payload candidate |
| `+0x45C` (`+1116`) | alias/owner pointer used by `8245DDD8` |
| `+0x430` (`+1072`) | path kind/mode candidate, observed `0..7` |
| `+0x470` (`+1136`) | adjacent linked-object candidate |
| `+0x67C` (`+1660`) | next linked path node candidate |

The exact ownership and graph role of `+0x45C`, `+0x470`, and `+0x67C`
remain unresolved. They must not be traversed from the presenter without a
bounded pointer walk and a cycle guard.

The inline ring at `+0x508` is a recent-trail history. It is confirmed as
render input, but it is not yet proven to be the level's static centerline.
The actual spline/control-point payload is inside the object at `+0xD14`
(candidate geometry at `+0x008`) and, separately, in the pre-name-table area
of the `.tur` resource. The mapping between those two representations is
unresolved.

### 3.3 State fields around the trail

The following fields are useful for snapshot validation and render gating,
even when they are not themselves draw data:

| Scene offset | Current interpretation | Confidence |
| --- | --- | --- |
| `+0x4D8` (`+1240`) | local reaction/action state, observed `0..4` | candidate |
| `+0x4DC` (`+1244`) | internal course phase, gated around `1..4` | candidate |
| `+0x4D0` (`+1232`) | player/controller index candidate | candidate |
| `+0x4E0` (`+1248`) | wrapper dispatch mode `0..3` | confirmed structural use |
| `+0x4E4` (`+1252`) | event dispatch mode `0/1` candidate | candidate |
| `+0x4E8` (`+1256`) | cached event/path handle candidate | unresolved |

These values are not result states. Do not derive success or failure from
`+0x4D8`, `+0x4DC`, or the current render mode.

### 3.4 Scene and subobject lifecycle

- The factory owns the ten-by-four trail scene table and passes the manager
  into each scene constructor.
- `scene+0xD14` is replaced by `8245DDD8` when the path lookup returns a new
  path object. It is a per-update selection, not a stable scene identity.
- `scene+0xD48/+0xD4C` are factory-initialized auxiliary handles for the trail
  and `Status` objects. They are not safe presenter identity keys.
- `scene+0xD58/+0xD5C/+0xD60/+0xD68` are resource/effect handles initialized
  by `824602B8`. Their ownership and release path is not fully proven.
- The exact destructor/free path of the base scene and manager is unresolved.
  Expire a host lease on pointer change, class-table change, invalid path
  state, or an unknown manager mode.

### 3.5 Steering, style, and color

- `scene+0x4AC` (`+1196`) is the signed steering analogue. It is read by the
  movement path and is confirmed as a local steering value, not a result.
- `scene+0x478` (`+1144`) selects the code-trail style. The table at
  `0x8252C750` contains the six style names:

```text
index 0: codeTrail_Blue
index 1: codeTrail_Green
index 2: codeTrail_Yellow
index 3: codeTrail_White
index 4: codeTrail_Red
index 5: codeTrail_Multiplayer
```

The base constructor initializes the style index to `0`; the larger variants
set it to `1`, `2`, or `3`. The factory initializer `824602B8` creates the
trail object from the style name and stores its handle at
`scene+0xD48` (`+3400`).

- `scene+0x4CC` (`+1228`) is passed as a packed geometry color/style word to
  `824C24A8` in `8245BF60`. Its exact ARGB layout is not yet proven.
- `0xFF25AFC4`, `0xFF007F7F`, and `0xFF00FF00` are constants observed in the
  scene/manager render paths. They are candidate trail/link colors, not a
  complete node palette.

Do not infer a node color from the node glyph atlas. The atlas is a DXT5
mask; the shader and draw color provide the visible tint.

### 3.6 Time, animation, and auxiliaries

- `scene+0xD44` (`+3396`) is incremented by the path update and is used as a
  modulo-8 animation/path counter candidate.
- `scene+0xD6C` (`+3436`) is an integer derived from `f32(scene+0x424)` and a
  scale in `8245FF18`; it is a frame/path helper candidate, not a result.
- `scene+0xD8C` (`+3468`) is a cooldown/deadline candidate.
- `scene+0xD91` (`+3473`) and `scene+0xD94` (`+3476`) are an auto/relay latch
  and its 45-tick counter candidate.
- `scene+0xD48` (`+3400`): code-trail object handle.
- `scene+0xD4C` (`+3404`): `Status` auxiliary object handle.
- `scene+0xD54` (`+3412`): status/resource activation state candidate.
- `scene+0xD58/+0xD5C/+0xD60/+0xD68` (`+3416/+3420/+3424/+3432`): resource
  handles created from hashed names in `824602B8`.
- `scene+0xD50` (`+3408`): resource refill/fallback latch candidate.

The resource names and the exact asset kinds for `+0xD58..+0xD68` are not yet
proven. They are not a substitute for the node/geometry data.

## 4. Manager and actor data

The manager pointer is `scene+0x434`. The manager constructor is
`sub_824589B8` (`ds_ignition_recomp.9.cpp:30226-30394`). It initializes large
node/actor tables and a mode selector.

The following manager fields are the best candidates for the board presenter:

| Manager offset | Read as | Evidence / status |
| --- | --- | --- |
| `+0x71C0` (`+29120`) | `u32` | parent/runtime pointer stored by constructor; candidate |
| `+0x71C4` (`+29124`) | `u32` | linked/current object pointer candidate |
| `+0x71D0` (`+29136`) | `u32` | active path/actor context pointer candidate |
| `+0x71DC` (`+29148`) | `u8` | runtime gate; verified value `1` on current scene |
| `+0x71F8` (`+29176`) | `u32` | first node/list count candidate |
| `+0x71FC` (`+29180`) | `u32` | second node/list count candidate |
| `+0x7200` (`+29184`) | `u32` | first pointer-table header, initialized to zero |
| `+0x7204` (`+29188`) | pointer table | 128 entries, 8-byte stride; `824567F0` reads it |
| `+0x7604` (`+30212`) | pointer table | 128 entries, 8-byte stride; `82456770` reads it |
| `+0x7A04` (`+31236`) | `u32` | current path/node index candidate |
| `+0x7A08` (`+31240`) | `u32` | maximum path/node index candidate |
| `+0x7A0C` (`+31244`) | `u8` | lifecycle/game mode; verified value `0` |
| `+0x7A0D` (`+31245`) | `u8` | secondary mode flag candidate |
| `+0x7A0E` (`+31246`) | `u8` | board color/fade mode candidate |
| `+0x7A10` (`+31248`) | `f32` | board/effect scalar candidate |
| `+0x7A14` (`+31252`) | pointer table | ten rows times four trail variants, 16-byte row stride |
| `+0x7AB4` (`+31412`) | pointer table | ten active/rendered trail scenes |

The two pointer tables at `+0x7204` and `+0x7604` are confirmed as
index-accessed structures by `824567F0` and `82456770`:

- `ds_ignition_recomp.38.cpp:29798-29881`
- `ds_ignition_recomp.52.cpp:29231-29306`

The manager renderer traverses ten pointers at `+0x7AB4` and calls their
virtual render paths. This makes `+0x7AB4` the strongest candidate for
player/AI trail instances. It is not yet proven which row is the player and
which rows are AI.

The ten-by-four construction at `+0x7A14` is confirmed by the factory
(`82459EC0`), but the mapping from row/column to player, AI, lane, and style is
unresolved.

For a future player/AI overlay, the candidate read is:

```text
for i in 0..9:
    actor = u32(manager + 0x7AB4 + i * 4)
    if actor is readable and actor class is in the Packet Attack whitelist:
        position = (f32(actor + 0x424), f32(actor + 0x428))
        style = u32(actor + 0x478)
        trail_active = u8(actor + 0x4EC)
```

Do not assume row `i` is the player or an AI until a bounded table dump
identifies the current scene and each row. The current scene may be one of the
ten entries, or the table may contain only render-active trails.

## 5. Node and obstacle data in the level resource

The shipped level resource provides a stronger static source for the board
than the scene object alone. A direct read-only scan of
`game/x360rs_verified/58410A7B/PacketAttack/Hack_1_2.tur` found:

```text
0x00  "TurD"
0x04  u32 body length
0x08  header/magic fields
...
0xB4C start of the first name record in Hack_1_2.tur
record = u8 name_length
         ASCII name
         5 raw metadata bytes
```

The first five metadata bytes are currently interpreted only as a
candidate structure:

```text
byte 0: family/type candidate
byte 1: subtype/layer/flag candidate
byte 2: grid x candidate
byte 3: grid y candidate
byte 4: visual class/radius/height candidate
```

The name and raw metadata are confirmed bytes. The semantic names for bytes
0, 1, and 4 are not fully proven.

For `Hack_1_2.tur`, the 28 raw records start at `0xB4C`:

| Name | Raw metadata | Candidate coordinates |
| --- | --- | --- |
| `Quarantine_003` | `02 00 0A 09 09` | x=10, y=9 |
| `Firewall_016` | `02 00 08 0A 09` | x=8, y=10 |
| `Firewall_017` | `02 04 09 09 09` | x=9, y=9 |
| `Quarantine_006` | `02 00 08 08 09` | x=8, y=8 |
| `Firewall_018` | `02 00 09 07 09` | x=9, y=7 |
| `Firewall_019` | `02 04 0A 07 09` | x=10, y=7 |
| `Quarantine_008` | `02 00 04 0C 09` | x=4, y=12 |
| `Firewall_020` | `02 00 04 0D 09` | x=4, y=13 |
| `Firewall_021` | `02 00 0D 0B 09` | x=13, y=11 |
| `Firewall_022` | `02 00 0C 0B 09` | x=12, y=11 |
| `Firewall_023` | `02 00 0B 0A 09` | x=11, y=10 |
| `Firewall_024` | `02 04 0D 0C 09` | x=13, y=12 |
| `Quarantine_009` | `02 00 04 0E 09` | x=4, y=14 |
| `Firewall_025` | `02 00 04 0F 09` | x=4, y=15 |
| `Firewall_026` | `02 00 06 0F 09` | x=6, y=15 |
| `Firewall_027` | `02 00 04 07 09` | x=4, y=7 |
| `Firewall_029` | `02 00 05 06 09` | x=5, y=6 |
| `Firewall_031` | `02 00 05 07 09` | x=5, y=7 |
| `Firewall_032` | `02 00 04 08 09` | x=4, y=8 |
| `Firewall_033` | `02 08 07 07 09` | x=7, y=7 |
| `Scanner_001` | `02 00 04 09 09` | x=4, y=9 |
| `Firewall_035` | `02 04 05 08 09` | x=5, y=8 |
| `Quarantine_012` | `01 01 0A 0F 06` | x=10, y=15 |
| `GridExitBlob_004` | `02 00 0B 0D 09` | x=11, y=13 |
| `Firewall_036` | `02 04 08 05 09` | x=8, y=5 |
| `Quarantine_013` | `01 00 0A 04 06` | x=10, y=4 |
| `GridEntryBlob_005` | `00 00 0A 03 06` | x=10, y=3 |
| `SpawnPt_005` | `00 00 00 00 00` | position not encoded in these bytes |

The other shipped `.tur` files expose the same name families and additional
counts. A read-only scan found:

| Resource | Records | Coordinate range of candidate nodes |
| --- | ---: | --- |
| `Hack_1_2.tur` | 28 | x 4..13, y 3..15 |
| `Hack_2A_3.tur` | 38 | x 5..19, y 4..21 |
| `Hack_2B_1.tur` | 36 | x 4..16, y 3..23 |
| `Hack_2B_3B.tur` | 58 | x 5..23, y 3..24 |
| `Hack_3A_3C.tur` | 65 | x 5..24, y 3..29 |
| `Hack_3B_2.tur` | 70 | x 6..23, y 5..29 |
| `Hack_3C_2.tur` | 41 | x 6..16, y 3..24 |
| `Hack_3C_4.tur` | 80 | x 4..22, y 3..26 |
| `Hack_3D_1.tur` | 75 | x 6..25, y 1..28 |
| `Hack_3D_4C.tur` | 85 | x 4..21, y 4..28 |
| `Hack_4_1B.tur` | 99 | x 4..23, y 4..26 |

The static resource is sufficient to draw node markers at plausible grid
coordinates in SHADOW. It is not yet proven sufficient for collisions,
links, firewall logic, scanner behavior, or the exact draw-order graph.

The actual node sprite draw is separate from the level data:

```text
VS: 15F91B1AD2D45F81
PS: E8992BE7C75C54AA
primitive: triangle list
indices/host vertices: 6/6
atlas: 128x128 DXT5
PC guest base: 0x0BAB8000
Android guest physical binding: 0x0C8C7000
```

The node atlas is a runtime texture binding, not a field in the scene object.
Use the existing local atlas/procedural replacement plan; do not add an atlas
page pointer to the scene snapshot.

## 6. Camera and projection

No explicit 4x4 camera matrix has been proven in the base scene object.
The current evidence shows:

- `8245BF60` builds 3D points from 2D ring coordinates and the fixed z at
  `scene+0x42C`;
- `824C24A8` appends a 32-byte record containing two 3D points and two
  color/style words;
- `8245A608` emits manager-level board geometry with fixed coordinates and
  node/actor transforms;
- the scene/update fields do not expose a clear view/projection matrix.

Therefore the first host presenter should use a fixed **orthographic board
projection** calibrated from the captured board screenshot. Do not claim that
the guest camera has been recovered, and do not derive a perspective camera
from `scene+0x42C` alone.

If a camera exists in the manager, its fields are still unresolved. The
candidate manager range around `+0x7A04..+0x7AB8` is a state/actor range, not
a proven camera block.

## 7. Minimum host renderer

### Stage A: safe first frame

The first host renderer should draw only the scene-local trail and current
marker over the untouched guest board:

```text
required:
  scene class table == 0x820E81E0
  scene+0x434 manager pointer (identity only)

pose:
  scene+0x424 f32 x
  scene+0x428 f32 y
  scene+0x42C f32 z

trail ring:
  scene+0x4EC u8 flag
  scene+0x4F0 u32 count/index
  scene+0x4F4 u32 gap A
  scene+0x4F8 u32 gap B
  scene+0x504 u32 capacity (expect 250)
  scene+0x508 .. scene+0xCD7: 250 x {f32 x, f32 y}

path state:
  scene+0xD14 pointer-like path node (optional for stage A)
  scene+0xD18/D1C tangent
  scene+0xD38 active flag
  scene+0xD3C/D40 node indices
  scene+0xD44 animation tick

style:
  scene+0x478 style index
  scene+0x4CC packed color/style word

time:
  scene+0x4AC steering
  scene+0xD6C path/frame helper
```

The stage-A renderer must not dereference `scene+0xD14`,
`scene+0xD48/+0xD4C`, the manager pointer, or any node table. It can consume
the inline ring only after validating the full 4064-byte base object.

For a 2D host frame, use the calibrated grid-to-screen orthographic mapping:

```text
screen.x = board_origin.x + cell_x * board_scale.x
screen.y = board_origin.y + cell_y * board_scale.y
```

The exact calibration constants are presentation choices, not guest state.

### Stage B: board node overlay

After Stage A matches the guest trail, add static node markers from the
exact `.tur` resource:

```text
level file: PacketAttack/<exact leaf>.tur
node record: u8 length + name + 5 raw metadata bytes
initial drawing: name + candidate x/y + family byte
```

This can be a host resource parser. It still does not authorize guest draw
suppression.

### Stage C: manager actor overlay

Only after a read-only runtime table dump proves ownership, read:

```text
manager = scene+0x434
manager+0x7A04 current index
manager+0x7A08 max index
manager+0x7A0C mode
manager+0x7A14 10 x 4 trail-scene table
manager+0x7AB4 10 active scene pointers
```

For each non-null active pointer, validate the class table and copy only the
Stage-A scalar fields. Never recursively render a guest child in the presenter
thread.

`manager+0x7204` and `manager+0x7604` are the first node-list candidates for
track connections. They should remain diagnostics until their entries are
matched against the `.tur` names and coordinates.

## 8. Hook read ranges

### Recommended boundary

Keep the first read at the original `8245FF18` return. It is after the normal
input, transition, and later state-preparation work. `8245E9B8` is an internal
post-update handler; a hook immediately after it can miss changes made by
`8245E0A8` and the `+0xD91/+0xD94` relay block.

### Scene range

For the verified base class `0x820E81E0`, the safe fixed range is:

```text
scene + 0x000 .. scene + 0xFDF   (4064 bytes)
```

Use the SDK's mapped-range reader (`GuestMemory::CopyFrom`,
`GuestMemory::GetReadOnlySpan`, or an equivalent `TryTranslateVirtual` range
check). Do not use a broad numeric pointer test, and do not read `+0xFE4` for
the base class.

The fixed trail ring is inside this range:

```text
scene + 0x508 .. scene + 0xCD7
```

### Dynamic pointer ranges

These are three separate validation units:

1. `scene+0xD14` path object:
   - validate the pointer;
   - bounded-copy only `+0x004`, `+0x008`, `+0x430`, `+0x45C`, and
     `+0x67C` if needed;
   - reject cycles and stop after one link for the first version.
2. `scene+0xD48/+0xD4C` auxiliary handles:
   - validate non-null and mapped only;
   - do not recurse into them in Stage A.
3. `scene+0x434` manager:
   - validate non-null and mapped;
   - copy only the manager offsets listed in section 4;
   - do not walk `+0x7204/+0x7604` until the pointer-table boundary, entry
     count, and cycle rules are proven.

No host pointer or guest object pointer should be published to the presenter.
Publish a copied, immutable scene snapshot and a copied manager ticket.

## 9. Acceptance for the first host renderer

| Gate | Required evidence |
| --- | --- |
| Scene identity | class `0x820E81E0`, scene and `+0x434` non-null and stable |
| Trail bounds | fixed ring fully readable; capacity `<=250`; count/index in range |
| Pose sanity | `+0x424/+0x428/+0x42C` finite; trajectory lies inside calibrated board |
| Style sanity | style index in `0..5`; packed color passed through unchanged |
| Path object | if read, only bounded fields; active flag and mode read as opaque values |
| Actor table | disabled until manager table dump proves pointer count and ownership |
| No recursion | no unbounded pointer walk, no guest write, no JNI on update thread |
| Visual gate | host trail/current marker overlays the unchanged guest board |
| Rollback | property off produces no new reads and no visual change |
| Suppression | disabled; no draw, transfer, resolve, swap, or present suppression |

## 10. Unresolved data

The following must be resolved by a later read-only runtime dump or by more
static reversing:

- exact meanings of `.tur` metadata bytes 0, 1, and 4;
- path/control-point records before the `.tur` name table;
- mapping between `.tur` names and manager node pointers;
- relationship between manager `+0x7204` and `+0x7604`;
- player versus AI row ownership;
- exact ARGB interpretation of `scene+0x4CC`;
- path-object geometry fields at `+0x008/+0x45C/+0x660/+0x67C`;
- camera/projection fields, if any;
- final color/alpha per node and per trail style;
- exact state values that separate gameplay, result, and exit.

None of these should be guessed from the visual screenshot alone. The
screenshot is the comparison oracle, not the state contract.
