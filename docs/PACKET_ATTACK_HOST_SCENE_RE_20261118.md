# Packet Attack host scene RE and SHADOW boundary

Date: 2026-11-18

Status: static read-only audit. No ADB/device command was run, no file under
`game/` was modified, and no runtime source was changed by this audit. The
checkpoint used for the work is `2defdd6`; the current checkout inspected here
is `44de472` (`android: add dormant host scene snapshot probe`).

## Scope and confidence labels

This document answers four questions for the first Packet Attack SHADOW probe:

1. Is `0x824609B0` suitable as the read-only snapshot hook?
2. Is the point after the original `0x8245FF18` safer?
3. What are the scene, owner, and auxiliary-object lifetimes?
4. What do the currently listed fields actually mean?

The labels are strict:

- **Confirmed**: an instruction/data-flow relationship is visible in the
  recompiled body or the constructor/factory code.
- **Candidate**: the structural use is visible, but the game or UI name is not
  proven.
- **Unresolved**: the current evidence does not identify a safe writer,
  callback, ownership rule, or result transition.

The main evidence files are:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.28.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.50.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.51.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.52.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.54.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.57.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.58.cpp`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.65.cpp`
- `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp`
- `docs/REVERSE_MINIGAME_INPUT_STATE_20261118.md`
- `analysis/reverse_minigame_input_state_20261118.json`
- `docs/PACKET_ATTACK_RENDER_SUPPRESSION_AUDIT_20261118.md`

The screenshots inspected as visual baselines were:

- `analysis/android_packet_clean_board_ready4_20261118_small.jpg`
- `analysis/android_after_campaign_skip2_20261118_small.jpg`
- `analysis/android_hwc_probe_20261118_small.jpg`

They show an actual guest-rendered Packet Attack board. The first screenshot
also shows the diagnostic overlay at about `1.2 FPS`, with present average
about `585 ms` and p95 about `833 ms`. That is evidence that the current
Packet Attack path is still the slow guest path, not evidence of a working host
scene. The screenshots do not identify the internal state from pixels alone.

## Executive decision

Do not use `0x824609B0` as the primary snapshot hook.

Use the point immediately after the original `0x8245FF18` returns as the first
SHADOW boundary. At that point the wrapper has executed its input/action,
internal transition, and later state-preparation work for that invocation.

The first SHADOW implementation must:

- read only bounded scalar fields and the scene class table;
- not dereference `scene+3348`, `scene+3400`, `scene+3404`, or owner-engine
  child arrays;
- not suppress guest draw, transfer, resolve, or present;
- reject the scene if the class table is unknown, an object range is not
  readable, or any bounded field is outside its checked domain;
- keep the guest as the authority for success, failure, retry, script
  transition, and save.

## 1. `0x824609B0` is not a render boundary

### Confirmed body

`ds_ignition_recomp.28.cpp:30372-30420` contains the complete wrapper body.
Its effective data flow is:

```text
scene = r3

obj_a = load_u32(scene + 3400)
if load_u32(obj_a + 8) > 1:
    sub_8246FFD0(load_u32(obj_a + 20))

obj_b = load_u32(scene + 3404)
if obj_b != 0:
    sub_8246FFD0(obj_b)

return
```

This body does not:

- load a draw or render-target pointer;
- submit a draw, clear, transfer, resolve, or present;
- write `scene+1240`, `scene+1244`, `scene+1248`, or `scene+1252`;
- finalize the Packet Attack update wrapper;
- validate that either auxiliary object is still alive.

The called helper `sub_8246FFD0` (definition at
`ds_ignition_recomp.21.cpp:30633`) reads object flags at `obj+16` and can invoke
virtual methods. Its exact game-level name is unresolved. It is an auxiliary
object dispatch or lifecycle helper candidate, not a proven renderer.

The indirect object form also matters: `824609B0` dereferences `obj_a+8`
without first checking `obj_a`. A probe must not call this function speculatively
or with a guessed object graph. It relies on the guest having already installed
valid auxiliary handles.

### Why it can appear not to trigger

- The current source only registers a trace hook for Hardware Crack's
  `sub_82481288`: `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:85-96`.
  There is no Packet Attack hook in that file for `824609B0`.
- The existing callback map places `824609B0` in variant table references
  `0x820E81F0/8230/8270/82B0`. That is evidence of a candidate callback path,
  not proof that the callback runs once per gameplay tick.
- It can be skipped, called only for an auxiliary-handle subpath, or called
  after a variant-specific condition. The current static evidence does not
  establish a one-to-one relationship with gameplay ticks.
- It does not carry the complete state transition for the wrapper. Even when it
  runs, it is not a guaranteed point at which `+1248`, `+1244`, the action
  counters, and the current steering state are all final.

### Decision

**Confirmed: unsuitable as the primary read-only snapshot hook.**

If it is observed later, use it only as a secondary diagnostic after the
original call returns, with a separate scene identity check and a guard that
proves the two auxiliary handles. Do not use it to authorize SHADOW, and do not
use it to infer a Packet Attack tick.

## 2. `0x8245FF18` is the safer first boundary

### Confirmed call sequence

The outer update wrapper starts at
`ds_ignition_recomp.50.cpp:29805`. The relevant flow is:

```text
sub_8245FF18(scene):
    update_mode = u32(scene + 1248)       // 0..3 switch
    helper = i32(f32(scene + 1060) * scale)
    store helper -> scene + 3436

    ... dispatch by update_mode ...

    sub_8245F878(scene)                   // input/action logic
    sub_8245E9B8(scene)                   // internal transition/event handling
    sub_8245E0A8(scene, vector(owner+29152))  // later state preparation

    if u8(scene + 3473) != 0:
        ++u32(scene + 3476)
        ...
```

The three call sites are visible at `ds_ignition_recomp.50.cpp:29878-29897`.
The later preparation call is followed by additional state changes, including
the `+3473/+3476` relay block at lines `29898-29925`.

`8245E9B8` is therefore a post-input transition handler, not the final
`8245FF18` boundary. It consumes and clears the transient object in
`scene+3348` at `ds_ignition_recomp.52.cpp:29599-29787`. `8245E0A8` runs after
it and reads `+1244`, `+1060`, `+3468`, and related state at
`ds_ignition_recomp.54.cpp:30172-30225`.

### Recommended hook shape

Use a post-original wrapper hook, not an entry-only hook:

```cpp
REX_EXTERN(__imp__sub_8245FF18);

REX_HOOK_RAW(sub_8245FF18) {
  const u32 scene_before = ctx.r3.u32;

  // Call the guest implementation exactly once.
  __imp__sub_8245FF18(ctx, base);

  if (PacketAttackProbeEnabled()) {
    // Capture only after the complete wrapper has returned.
    CapturePacketAttackAfterUpdate(base, scene_before);
  }
}
```

Rules for this hook:

- Save `scene` before the original call. The original is free to mutate
  `PPCContext`.
- Call the original exactly once.
- Do not change `ctx.r3`, any guest register, or the returned value.
- Do not sleep, wait on a fence, take an unbounded lock, or call Java/JNI from
  the guest update path.
- Use a thread-local reentrancy guard.
- Copy values into a host-owned snapshot immediately; do not publish a guest
  pointer to the presenter.
- If any validation fails, publish an invalid snapshot and leave guest
  rendering untouched.

**Confirmed: the post-`8245FF18` return is preferable to a post-`8245E9B8`
entry and is the recommended first SHADOW boundary.**

`82460428` is not an outer alternative. It calls `8245CEA0`, reads
`owner_engine+31412`, and dispatches on `scene+4068`; it is a local course
substate/physics handler candidate
(`ds_ignition_recomp.58.cpp:30064-30111`).

## 3. Scene, owner, and auxiliary object lifecycle

### Scene constructors and class tables

The Packet Attack base constructor is `sub_8245C548`
(`ds_ignition_recomp.51.cpp:30659`). It receives the scene as `r3` and the
owner/global engine pointer as `r4`. The owner is stored at `scene+1076`
(`0x434`) at `ds_ignition_recomp.51.cpp:30907`.

The class-table identity whitelist used by this audit is:

| Class table | Constructor | Factory allocation |
| --- | --- | ---: |
| `0x820E81E0` | `8245C548` base | 4064 bytes |
| `0x820E8220` | `8245E800` | 4096 bytes |
| `0x820E8260` | `8245E730` | 4112 bytes |
| `0x820E82A0` | `8245E690` | 4080 bytes |

The class table is stored at `scene+0`. The variant constructors call the base
constructor and then replace the class table:

- `8245E800`: `ds_ignition_recomp.24.cpp:31012-31058`
- `8245E730`: `ds_ignition_recomp.48.cpp:29568-29603`
- `8245E690`: `ds_ignition_recomp.36.cpp:30455-30496`

The factory at `ds_ignition_recomp.65.cpp:28906` constructs ten rows of four
course-piece variants. Its allocation sizes appear at lines `29026`, `29111`,
and the corresponding branches for the other two variants. Constructed
pointers are stored through the owner at `owner+31252`, with 16 bytes per
row/type slot. This is strong evidence for an owner-side table of course
pieces. The precise visual role of each row and the destruction/free path remain
unresolved.

### Identity and lifetime cautions

- `scene+0x434` is the owner/global engine pointer. It is not a child scene
  pointer. The older JSON label `child_pointer` for this offset is misleading.
- `owner+31412` is the active course-object candidate used by `82460428`.
  This is a child/sibling lookup, not a replacement for `scene+1076`.
- `scene+3348` is a transient event/action object handle. `8245E9B8` consumes
  it and can clear it (`ds_ignition_recomp.52.cpp:29599-29787`). It must not
  become the host scene identity.
- `scene+3400` and `scene+3404` are pointer-like auxiliary handles. They are
  passed to `8246FFD0` by `824609B0`, but their allocation owner and release
  order are not proven.
- No guest generation counter was found. A host lease generation must be
  created from constructor/lease events or host object tracking. A scene
  pointer alone is not a generation.
- The exact destructor and free path is unresolved. Until it is audited, an
  invalid snapshot, phase transition, scene-pointer change, or class-table
  change must terminate the host generation.

## 4. Field semantics

The following table separates structural facts from naming guesses.

| Offset | Read as | Confirmed structural meaning | SHADOW use / status |
| --- | --- | --- | --- |
| `scene+0x000` | `u32` | Class-table pointer | Required identity gate. Candidate class tables above only. |
| `scene+0x434` | `u32` | Owner/global engine pointer from constructor argument `r4` | Read as an identity value. Do not dereference in the first snapshot. |
| `scene+0x4AC` | `f32` | Signed steering analogue written by the Packet Attack angle path | Candidate continuous input state; check finite and bounded. |
| `scene+0x4D0` | `u32` | Index used to select a global player/controller object | Candidate player slot, not a board cell or selected row. |
| `scene+0x4D8` | `u32` | Internal reaction/action state; observed writes include `0`, `3`, `4` | Candidate local state enum in `0..4`; not a success/failure result. |
| `scene+0x4DC` | `u32` | Internal course phase; several routines gate `1..4` | Candidate course state in `0..4`; not a script result. |
| `scene+0x4E0` | `u32` | Wrapper dispatch mode switched at `8245FF18` entry, `0..3` | Observed wrapper lifecycle key; not the course phase. |
| `scene+0x4E4` | `u32` | Event/child dispatch mode; observed branches compare `0` and `1` | `0` invokes pending handling, `1` clears/releases the cached event path. Candidate names only. |
| `scene+0x4E8` | `u32` | Cached handle/pointer paired with `scene+3348` | Pointer-like, not a scalar phase flag. Do not dereference in SHADOW. |
| `scene+0xCE0` | `u32` | Consumable action counter decremented by one input branch | X-action counter candidate; confirmed as a counter, semantic button name still candidate. |
| `scene+0xCE4` | `u32` | Consumable action counter decremented by another input branch | B-action counter candidate. |
| `scene+0xCE8` | `u32` | Consumable action counter decremented by another input branch | Y-action counter candidate. |
| `scene+0xD48` | `u32` | Pointer-like auxiliary object handle used by `824609B0` | Not a result counter. Do not snapshot as an integer result. |
| `scene+0xD4C` | `u32` | Pointer-like auxiliary object handle used by `824609B0` | Not a result counter. Do not snapshot as an integer result. |
| `scene+0xD50` | `u8` | Refill/infinite fallback latch read when an action counter is zero | Candidate resource refill flag; exact game rule unresolved. |
| `scene+0xD70` | `u32` | Previous steering sector copied from the current sector | Candidate visual/steering derived state, not a result. |
| `scene+0xD74` | `u32` | Current steering sector, calculated in approximately `0..8` | Candidate derived steering state; do not call it success/failure. |
| `scene+0x424` | `f32` | First float of a transform-like triple used together with `+1064/+1068` | Do not call it a generic timer. |
| `scene+0x428` | `f32` | Second transform-like float | Read only as part of the triple if needed. |
| `scene+0x42C` | `f32` | Third transform-like float | Read only as part of the triple if needed. |
| `scene+0xD6C` | `i32` | Integer derived from `f32(scene+1060)` and a scale | Timing/frame helper candidate, not an outcome. |
| `scene+0xD8C` | `f32` | Cooldown/deadline candidate compared with `scene+1060` | Optional; not part of the first identity gate. |
| `scene+0xD91` | `u8` | Auto/relay active latch | Candidate; business meaning unresolved. |
| `scene+0xD94` | `u32` | Counter incremented while the latch is active; compared with `45` | Candidate; business meaning unresolved. |
| `scene+0xFE4` | `u32` | Local course/physics substate checked as `0..3` | Only valid for 4080/4096/4112-byte variants. |
| `scene+0xFD0` | `u32` | Local count/latch used by later state preparation | Optional, unresolved semantics. |
| `scene+0xFD4` | `u32` | Local count/latch used by later state preparation | Optional, unresolved semantics. |

### Important corrections to older field descriptions

- `+0x4E4` is not a generic phase gate. It selects an event/child handling
  path, with observed `0` and `1` semantics.
- `+0x4E8` is pointer-like and paired with `+3348`; it is not an independent
  result flag.
- `+0xD48` and `+0xD4C` are auxiliary object handles, not result counters.
- `+0xD70/+0xD74` are calculated steering sectors, not outcome fields.
- `+0x424` is the first member of a transform-like float triple, not a
  generic scene timer.
- `+0x434` is the owner engine pointer, not a child pointer.
- `+0xFE4` cannot be read from the 4064-byte base object without an object-size
  proof. It belongs to the 4080/4096/4112-byte subclasses.

## 5. Safe pointer validation

### Why the existing helper is insufficient

`projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:29-31` currently
defines:

```cpp
bool PlausiblePointer(u32 address) {
  return address >= 0x00010000u && address < 0xFFF00000u;
}
```

This is a broad number-range test. It does not establish that the address is
mapped, readable, aligned, or owned by the expected object. It can still fault,
and it would accept unrelated guest heaps.

The SDK does provide bounded translation and copy APIs:

- `GuestAddressSpace::TryTranslateVirtual` checks null, alignment, heap lookup,
  and page protection:
  `_tmp_rexglue_sdk_20261115/include/rex/kernel/heap.h:629-650`
- `MemoryView::TryTranslateVirtual` exposes the same checked translation:
  `_tmp_rexglue_sdk_20261115/include/rex/kernel/memory_view.h:50-61`
- `GuestMemory::CopyFrom`, `GetReadOnlySpan`, and `Load<T>` return memory
  errors for an inaccessible range:
  `_tmp_rexglue_sdk_20261115/include/rex/kernel/guest_memory.h:51-68`

Use one of these facilities after confirming how the host-scene trace obtains
its `GuestMemory`/`GuestAddressSpace` instance. Do not replace the broad range
test with a narrower hard-coded code range. Runtime objects are not guaranteed
to live only in the XEX code window.

### Recommended validation order

1. Save `scene` from `ctx.r3` before calling the original.
2. Reject `scene == 0`.
3. Reject `scene & 3`.
4. Validate the complete class-table read at `scene+0`.
5. Accept only the four class tables listed above.
6. Use the class table to select the known allocation size and validate the
   entire fixed scene range before any field read:
   - base: 4064 bytes;
   - `8245E800`: 4096 bytes;
   - `8245E730`: 4112 bytes;
   - `8245E690`: 4080 bytes.
7. Read `owner_engine` from `scene+1076` only from the validated range.
8. Require `owner_engine != 0`, `owner_engine & 3 == 0`, and a readable mapped
   range of at least 4 bytes. Do not dereference owner children in the first
   SHADOW version.
9. Read only fields whose offsets are below the selected object size.
10. Require all enum/range checks and float checks to pass. On any failure,
    publish `valid=false` and do not replace the guest frame.

Do not use `scene+0xFE4` for the base class table. If the first version wants a
single schema for all four classes, store `local_subphase` only when the
selected size is at least 4072 bytes and mark it invalid otherwise.

## 6. Minimal SHADOW snapshot

The first snapshot should be a value copy, not a pointer graph:

```text
PacketAttackShadowSnapshot {
  magic
  schema_version
  sequence
  capture_tick_ns

  scene
  owner_engine
  class_table

  update_mode          = u32(scene + 1248)    // require 0..3
  course_phase         = u32(scene + 1244)    // require 0..4
  reaction_state       = u32(scene + 1240)    // require 0..4
  player_index         = u32(scene + 1232)    // initial gate 0..3
  steering             = f32(scene + 1196)    // finite, initial abs <= 1.1

  resource_x           = u32(scene + 3296)
  resource_b           = u32(scene + 3300)
  resource_y           = u32(scene + 3304)
  refill_latch         = u8(scene + 3408)

  steering_previous    = u32(scene + 3440)    // require 0..8
  steering_current     = u32(scene + 3444)    // require 0..8

  transform_0          = f32(scene + 1060)
  transform_1          = f32(scene + 1064)
  transform_2          = f32(scene + 1068)

  relay_latch          = u8(scene + 3473)
  relay_counter        = u32(scene + 3476)
  local_subphase       = u32(scene + 4068)    // variant classes only
  local_subphase_valid = bool
}
```

The first version should not include:

- `scene+3348`;
- `scene+3400/+3404`;
- any owner-engine child pointer;
- any object reached from `+0x434`;
- any raw guest address in the presenter-facing snapshot.

The `player_index < 4` and `abs(steering) <= 1.1` checks are conservative
SHADOW gates, not proven game rules. They must be calibrated by a read-only
trace before they are treated as semantic truth.

Publish the snapshot through a host-owned seqlock or double buffer. Use a
release store for `sequence`/`valid` and an acquire load in the consumer. The
GPU thread must only read the already-copied snapshot, and must never call the
guest-memory translator during presentation.

## 7. Mapping simpleperf PCs back to these candidates

After a short Packet Attack sample, symbolize the unstripped runtime library
with llvm-symbolizer or the equivalent symbolizer used by the Android build.
Keep the unsymbolized library and the matching debug information together.

Map a sampled PC in this order:

1. Resolve the host symbol. Look for the generated function name
   `sub_8245FF18`, `sub_8245F878`, `sub_8245E9B8`, `sub_8245E0A8`,
   `sub_82460428`, or `sub_824609B0`.
2. If the PC is inlined, follow the innermost symbolized frame and record both
   the host frame and the guest function name.
3. Treat the post-`8245FF18` sample as the outer wrapper candidate.
4. Treat `82460428` samples as inner course-substate work, not as the outer
   update boundary.
5. Treat `824609B0` samples as auxiliary-handle work. Do not infer Packet
   Attack render cost from that symbol alone.
6. Correlate the symbolized stack with the snapshot sequence, present interval,
   and the `8245FF18` call count. A PC match without those correlations is only
   a lead.

Useful commands, after the runtime is built:

```text
llvm-symbolizer --obj=<unstripped-lib> <pc>
simpleperf report -i <perf.data> -g --symbols
```

If the generated functions were inlined into the host runtime, record the host
symbol and the generated source line from the build's debug information rather
than claiming a direct guest-PC sample.

## 8. Minimal SHADOW acceptance table

| Gate | PASS evidence |
| --- | --- |
| Probe disabled | No Packet Attack hook reads; original flow and visual behavior are unchanged. |
| Hook identity | `8245FF18` is entered; the original is called exactly once per hook invocation. |
| Scene identity | `scene != 0`; class table is one of `0x820E81E0/8220/8260/82A0`; owner value is stable while the scene is stable. |
| Object bounds | The full selected allocation range is readable; no read crosses the class-specific size. |
| Field invariants | `+1248` in `0..3`, `+1244` in `0..4`, `+1240` in `0..4`; steering and transform floats are finite; steering sector in `0..8`. |
| Tick progression | Every accepted snapshot has a strictly increasing host sequence; representative fields change across the recorded update window. |
| Input evidence | A is delivered through raw XInput; the guest consumer remains `8245F878`; no guest action byte or scene state is written by the touch bridge. |
| State continuity | Pointer change, class-table change, invalid range, unreadable field, unknown enum, or script transition invalidates the host generation. |
| Visual SHADOW | No guest draw/present suppression; screenshots/log snapshots agree at start, turn, collision, phase change, and result transition. |
| Result authority | Guest remains authoritative for success, failure, retry, script transition, and save; no result is synthesized from `+1240/+1244/+1252`. |
| Runtime safety | Bounded test duration; no guest-memory writes, sleeps, unbounded pointer chasing, JNI calls, or presenter-side guest reads. |
| Rollback | Property off and clean restart; no Packet Attack hook read and no behavior change. |

## 9. Open items

The following remain candidates or unresolved:

- the game-level names and semantics of `+1240`, `+1244`, `+1252`, and
  `+1256`;
- the exact meaning of `+3408` and whether it is a global refill latch, an
  infinite-resource flag, or a tutorial aid;
- the ownership and release order of `+3400/+3404`;
- the exact active-course index and lifetime at `owner+31412`;
- the destructor/free path for the four scene variants;
- the success/failure callback and the script continuation;
- the runtime range of `player_index` and the steering scale;
- whether the three apparent third-node variants correspond to different board
  node types, different acts, or another visual state.

None of these items may be filled in by naming alone. They require a bounded
read-only trace after the first `8245FF18` snapshot is validated.
