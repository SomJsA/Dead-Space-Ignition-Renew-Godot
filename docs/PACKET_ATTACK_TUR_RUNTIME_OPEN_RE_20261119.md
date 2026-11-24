# Packet Attack `.tur` runtime open/mapping RE

Date: 2026-11-19

Base commit: `5056981b9eeb8f1dd918735932f3178de2a7a9c9`

This was a read-only investigation against the main workspace. No file under
`game/` was modified and ADB was not used. The only intended output from this
worktree is this document.

## 1. Bottom line

The campaign Packet Attack level path is authored in
`scripts/FrontEndScripts.sbn`, not as an ASCII literal in `default.xex`.

The first campaign level contains this exact full leaf:

```text
PacketAttack\Hack_1_2.tur
```

`PAAssets` is a separate Packet Attack support bundle. It is not the level
leaf and must not be used as the scene/level identity.

The existing hook on `sub_821495F8` observes only the **loose-file fallback**.
Before that call, the game has already:

1. turned the script string into a resource-registry request;
2. hashed and deduplicated the path;
3. selected a loader by resource mode;
4. searched the game's pack index.

A pack hit bypasses `sub_821495F8` completely. Therefore “no
`PacketAttack/*.tur` in the `sub_821495F8` log” does not mean the resource was
not loaded.

The most reliable leaf-path capture point is the pre-original hook on:

```text
sub_824A3F08(r3=resource_system, r4=path, r5=mode, r6=bool)
```

Use `sub_8243D1B8` as the primary script-level correlation hook and
`sub_824A2D70`/`sub_824C0960` to classify pack-hit versus loose-file open.

## 2. Evidence inputs

All hashes are SHA-256.

```text
default.xex
65FBA1740271FE12D72AE5675B88BF333A994A1DB19B9512898DF7C305FAE674

FrontEndScripts.sbn
CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1

PacketAttack/Hack_1_2.tur
AC46353442458E6CFB3093CC787AEE6DB2436D7B6349952C4252144B5CEF86F3

decoded-image.bin
573D65A90BEFD03795F8629913F4795A6EEA5EDDAC458DEA3703475C306D89BE
```

Static helpers used:

- `tools/xex_probe` output at `build/xex_probe/decoded-image.bin`;
- `tools/xex_ppc_query.py`;
- `tools/xex_string_xref.py`;
- binary string scan of `FrontEndScripts.sbn`.

## 3. `.tur` leaf is present in the front-end script

`FrontEndScripts.sbn` contains complete NUL-terminated paths. It does not rely
on the executable to hold `Hack_*.tur` literals.

Campaign leaves:

| File offset | Literal |
| ---: | --- |
| `0x12762` | `PacketAttack\Hack_1_2.tur` |
| `0x12BFC` | `PacketAttack\Hack_2A_3.tur` |
| `0x12DF4` | `PacketAttack\Hack_2B_1.tur` |
| `0x12FF3` | `PacketAttack\Hack_2B_3B.tur` |
| `0x1327E` | `PacketAttack\Hack_3A_3C.tur` |
| `0x13510` | `PacketAttack\Hack_3B_2.tur` |
| `0x137DE` | `PacketAttack\Hack_3C_2.tur` |
| `0x13943` | `PacketAttack\Hack_3C_4.tur` |
| `0x139F7` | `PacketAttack\Hack_3D_1.tur` |
| `0x13BEE` | `PacketAttack\Hack_3D_4C.tur` |
| `0x13DBF` | `PacketAttack\Hack_4_1B.tur` |

Multiplayer leaves:

| File offset | Literal |
| ---: | --- |
| `0xD39F` | `PacketAttack\mp_map1.tur` |
| `0xD3B9` | `PacketAttack\mp_map2.tur` |
| `0xD3D3` | `PacketAttack\mp_map3.tur` |
| `0xD3ED` | `PacketAttack\mp_map4.tur` |
| `0xD407` | `PacketAttack\mp_map5.tur` |

There is also an earlier table-form copy containing
`PacketAttack\Hack_2A_3.tur` at `0xAADB`. This indicates both a level table
and executable script records can carry the same path family.

`default.xex` has no `PacketAttack\Hack_*.tur` string. Its relevant literals
are:

| Guest address | Literal |
| --- | --- |
| `0x820E5DB8` | `Resource/packfile.xpac` |
| `0x820E7928` | `Resource\PacketAttack\PAAssets` |
| `0x820E5E20` | `Scripts/FrontEndScripts.sbn` |
| `0x820E5E3C` | `Scripts/SuMemcardScripts.sbn` |

This rules out a global executable lookup table as the immediate source of a
`.tur` leaf.

## 4. Runtime chain

The inferred complete chain is:

```text
FrontEndScripts.sbn
  -> script resource request
     8243D1B8 or the 8243D280..8243D910 request/wait family
  -> sub_824A3F08(manager, full_path, mode, flag)
  -> resource object in manager+0x6350 registry
  -> manager+0x6364 pending/update list
  -> sub_824A32F8 consumes the request
  -> mode table at 0x8252D274
  -> modes 8..13 all use sub_824A4658 raw-data loader
  -> storage resolver / reader
       sub_824C0960(manager, requested_path, ...)
         -> builds "%s\%s" from manager+0x6374 and requested_path
         -> normalizes '/' to '\'
         -> sub_824A2D70 searches the pack index
              HIT  -> no loose-file NtCreateFile
              MISS -> sub_821495F8 -> NtCreateFile
  -> sub_824C1110 stateful read/decode pump
       pack hit: read from pack entry
       loose hit: sub_821497F0 read, sub_82149970 close
  -> loaded buffer/object is stored in resource+0x04
  -> sub_824A39F0 returns resource+0x04 for the path hash
  -> sub_8243D1B8 stores it in script_context+0x14 and sets state 3
```

### 4.1 Front-end script request

`sub_8243D1B8` is a script callback:

```text
r3 = VM machine
r4 = script execution context

arg_descriptors = u32 at context+0x0C
path            = char* at arg_descriptors+0x00
```

It hashes/looks up the path through `sub_824A39F0`, then writes the returned
loaded object to `context+0x14` and sets `context+0x18 = 3`.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.11.cpp:27965-28022`
- path load: lines `27980-27994`
- result/state store: lines `27995-28009`

This callback is useful for proving which script supplied the current path, but
it may run only after the resource was registered by a different callback.

The sibling family `sub_8243D280`, `8243D328`, `8243D3D0`, `8243D478`,
`8243D520`, `8243D5C8`, `8243D670`, `8243D718`, `8243D7C0`, `8243D868`, and
`8243D910` uses the same script ABI and directly calls `sub_824A3F08`. The
observed mode arguments are:

```text
8243D868 -> 1
8243D910 -> 2
8243D670 -> 4
8243D7C0 -> 5
8243D718 -> 6
8243D5C8 -> 8
8243D520 -> 9
8243D478 -> 10
8243D3D0 -> 11
8243D280 -> 12
8243D328 -> 13
```

Do not guess the `.tur` mode from extension alone. The pre-original
`sub_824A3F08` trace should record it on the first live request.

### 4.2 Resource registry request

`sub_824A3F08` ABI:

```text
r3 = global resource-system pointer
r4 = const char* path
r5 = u32 resource mode
r6 = bool flag copied to resource+0x24
```

The global pointer slot is guest address `0x8267CD4C`:

```text
lis r11,-32152        ; 0x82680000
lwz r3,-12980(r11)    ; [0x8267CD4C]
```

The function:

- computes a registry hash with `sub_82422F68`;
- searches `resource_system+0x6350`;
- increments `resource+0x14` if already present;
- otherwise allocates a 40-byte resource object, copies the path, sets state 0,
  and inserts it into the registry and update list.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.6.cpp:33756`
- hash and lookup: lines `33776-33822`
- existing-resource refcount increment: lines `33825-33832`
- new resource allocation and fields: lines `33838-33947`
- registry insert: lines `33961-34020`

This is the earliest path-bearing point that is independent of pack versus
loose-file storage.

### 4.3 Resource object ABI

Confirmed fields of the 40-byte resource request object:

| Offset | Type | Meaning |
| ---: | --- | --- |
| `+0x00` | `u32` | resource mode passed to `sub_824A3F08` |
| `+0x04` | `u32` | loaded object/data pointer; zero until success |
| `+0x08` | `u32` | loader-owned secondary result |
| `+0x0C` | `char*` | owned copy of the exact requested path |
| `+0x10` | `u32` | state: `0=new`, `1=loading`, `2=success`, `3=failure` |
| `+0x14` | `u32` | reference count |
| `+0x1C` | `u32` | loader phase/state |
| `+0x20` | `u32` | loader opaque/current result token |
| `+0x24` | `u8` | input flag copied from `r6` |

This object, not the scene, is the authoritative runtime owner of the path.

### 4.4 Mode dispatch

`sub_824A32F8(manager)` processes `manager+0x6364`, reads the resource mode from
`resource+0x00`, looks it up in the table at guest address `0x8252D274`, sets
state to 1, and invokes the loader.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.29.cpp:30688-30890`
- state transitions: lines `30731-30806`
- list removal after terminal state: lines `30807-30818`

Mode table:

| Mode | Loader | Current interpretation |
| ---: | --- | --- |
| 0 | null | invalid/none |
| 1 | `824A3000` | special resource |
| 2 | `824A3B88` | `.zif/.zig` family |
| 3 | `824A3620` | `.VScache` family |
| 4 | `824A3548` | script `.sbn` |
| 5 | `824A4BB8` | GPU/localized data family |
| 6 | `824A5630` | audio/stream family candidate |
| 7 | `824A2E80` | special resource |
| 8 | `824A4658` | raw resource |
| 9 | `824A4658` | raw resource |
| 10 | `824A4658` | raw resource |
| 11 | `824A4658` | raw resource |
| 12 | `824A4658` | raw resource |
| 13 | `824A4658` | raw resource |
| 14 | `824A2F40` | special resource |

Generated source for the raw loader:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.24.cpp:33957`
- stateful read/parse: lines `33957-34736`

Thus the campaign `.tur` should use one of modes 8 through 13. The exact one
must be measured; there is not enough static evidence to safely collapse that
range to a single value.

### 4.5 Registry lookup and release

`sub_824A39F0(out, manager, path)`:

- hashes the path;
- calls `sub_824A3958` with the hash;
- if found, waits for loading;
- on state 2, writes `resource+0x04` to `*out`.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.7.cpp:32764-32832`
- `projects/ds_ignition/generated/default/ds_ignition_recomp.53.cpp:32455-32542`

`sub_824A3490(manager, path)` returns true only when the resource state is
`2` (`ds_ignition_recomp.38.cpp:32838`).

`sub_824A3408(manager, path)` resolves the entry and drives/waits for loading
without returning the data pointer (`ds_ignition_recomp.62.cpp:32319`).

`sub_824A59A0(manager, path)` decrements `resource+0x14`. At zero it dispatches
the per-mode cleanup path and removes the registry entry
(`ds_ignition_recomp.17.cpp:31414`).

### 4.6 Pack versus loose-file storage

The resource system has one virtual root prefix at `resource_system+0x6374`.
`sub_824C0960` formats:

```text
"%s\%s"
```

from that root and the requested leaf, then changes every `/` in the result to
`\`.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.25.cpp:34150`
- format and normalization: lines `34162-34212`
- pack lookup: line `34228`
- pack-hit branch: lines `34238-34247`
- loose-file fallback: lines `34249-34271`

`sub_824A2D70(manager, full_path, &pack_node, &pack_entry)`:

- hashes the normalized full path with `sub_824A2BA0`;
- walks the list rooted at `manager+0x6380`;
- returns true on a pack hit.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.17.cpp:31337-31411`

Pack entries are added by `sub_824A3A68(manager, path)` after it opens and
indexes an `.xpac`:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.40.cpp:33325-33475`

On a pack hit, `sub_824C0960` marks `manager+0x63AC = 1` and takes the data
location from the pack entry. `sub_821495F8` is not called.

On a miss, it marks the same flag zero and calls `sub_821495F8`, whose
pre-original ABI is:

```text
r3 = const char* loose path
```

The read state machine at `sub_824C1110` then uses:

- `manager+0x6388`: loose-file handle or packed token;
- `manager+0x63A8/63A9/63AA/63AC`: active/read/packed flags;
- `manager+0x63A0/63A4`: caller output pointers;
- `manager+0x6394/6398`: read cursor/state.

Generated source:

- `projects/ds_ignition/generated/default/ds_ignition_recomp.19.cpp:34801-35176`
- loose-file read: lines `34952-34958`
- packed-direct branch: lines `35006-35037`
- cleanup and handle close: near lines `35154-35176`

No evidence was found for guest `mmap` of an individual `.tur`. The observed
game path is open/read into a loader-owned buffer. The game's custom pack index
is a separate in-process lookup layer.

## 5. Why the current lease path is empty

The current uncommitted lease scaffold feeds
`HostPacketDrawLeaseResourceOpened()` only from `sub_821495F8`.

That is insufficient because:

1. a pack hit bypasses `sub_821495F8`;
2. the level request may already have been registered before the interactive
   scene update starts;
3. `PAAssets` is not a `.tur` leaf;
4. the scene object does not contain the level path.

`ReadPacketAttackShadow()` confirms that scene state is numeric only. Its
documented and implemented reads cover position, trail, phase, manager, and
auxiliary handles; no string/path field is read
(`projects/ds_ignition/src/host_scene_shadow.cpp:64-245`).

Do not treat `scene+0xD14` or the `CE0/CE4/CE8` words as a level path. They are
path/actor/resource state, not a string pointer.

## 6. Recommended hooks

### Primary: pre-original `sub_824A3F08`

Capture:

```text
resource_system = ctx.r3.u32
path            = bounded ASCII from ctx.r4.u32
mode            = ctx.r5.u32
flag            = ctx.r6.u32
```

Filter only after copying the full bounded string. Normalize only for
comparison, preserving the original bytes in evidence.

Accept campaign leaf:

```text
case-insensitive prefix after optional drive/root: PacketAttack\
basename begins Hack_
suffix .tur
```

Do not accept `PAAssets` or unrelated `.dat/.rel/.gpu` files.

Record both path and mode. The mode is required to distinguish which script
callback requested the leaf.

### Correlation: pre-original `sub_8243D1B8`

Capture the exact script argument:

```text
machine         = ctx.r3.u32
script_context  = ctx.r4.u32
args            = u32 at script_context+0x0C
path            = char* at args+0x00
```

This hook proves the request came from `FrontEndScripts.sbn` execution rather
than an unrelated C++ preload.

### Storage classification: `sub_824A2D70`

Use a post-original hook or entry/return logger. Record:

```text
r4  full normalized path
r3  return: 1 = pack hit, 0 = miss
*r5 pack node on hit
*r6 pack entry on hit
```

This is the authoritative discriminator between packed and loose storage.

### Loose-file evidence: keep `sub_821495F8`

Keep the existing hook as a fallback observation, not as the resource
identity source. It should be labeled “loose file opened”, not “resource
opened”.

### Avoid as primary

- `PAAssets` constructor/lookup (`sub_82477448`): not the level leaf.
- `sub_824A39F0` alone: it hashes the path, but a miss returns zero and it does
  not prove which script requested the path.
- scene pointer/class table alone: valid for scene ownership, but not leaf
  identity.
- raw `NtOpenFile` alone: catches loose I/O only and requires object-attribute
  parsing; package hits remain invisible.

## 7. Lease lifecycle recommendation

Do not publish a usable host lease merely because a matching string was seen.

Maintain a bounded request record:

```text
request_id
monotonic_time_ns
thread_id
manager
path
mode
flag
registry_hash
resource_object
resource_state
loaded_data
packed
file_handle
```

Publish a lease only when all of these agree:

1. `path` is a campaign `PacketAttack\Hack_*.tur`;
2. a request record exists in the current generation;
3. `resource+0x10 == 2`;
4. `resource+0x04 != 0`;
5. after `sub_8245FF18` returns, `scene` and class table are in the accepted
   Packet Attack set;
6. manager/phase fields are within the audited range.

Invalidate immediately when any of these changes:

- scene pointer;
- class table;
- resource object;
- resource state;
- mode;
- manager;
- course phase;
- script request generation.

Keep path, resource pointer, and scene pointer as separate identities. Do not
replace one with another.

## 8. Minimal validation plan

This plan is for a later default-off instrumentation build. It does not
authorize draw suppression yet.

1. Add a bounded ASCII reader capped at 260 bytes. Require NUL termination and
   printable bytes only.
2. Hook `sub_824A3F08` before the original and log any `.tur` request with
   mode, flag, thread, and timestamp.
3. Hook `sub_8243D1B8` before the original and log the script-context path.
4. Hook `sub_824A2D70` after the original and log pack hit/miss and outputs.
5. Keep the existing loose-open hook and label it separately.
6. On the post-`8245FF18` boundary, associate the latest valid campaign request
   within a bounded time window and publish a SHADOW-only lease.
7. Verify the first campaign level reports exactly
   `PacketAttack\Hack_1_2.tur`; mode may be 8 through 13.
8. Change level and verify the path changes to the corresponding `Hack_*.tur`.
9. Repeat from a fresh process to ensure no stale path is reused.
10. Only after path/resource/scene identity is stable, evaluate the existing
    draw allowlist.

Expected negative controls:

- title/menu: no campaign `.tur` request;
- `PAAssets` load: no level lease;
- Hardware Crack/Software Hack: no Packet Attack `.tur` lease;
- multiplayer maps: rejected by a campaign-only gate even though they are
  valid `.tur` files.

Expected positive controls:

- loose-file branch: both `sub_824A3F08` and `sub_821495F8` see the leaf;
- packed branch: `sub_824A3F08` sees the leaf, `sub_824A2D70` reports hit, and
  `sub_821495F8` is absent;
- immediately after `Initializing Hack`, the same path/resource identity is
  still current before `sub_8245FF18`.

## 9. Minimal merge set

For this read-only investigation, merge only:

```text
docs/PACKET_ATTACK_TUR_RUNTIME_OPEN_RE_20261119.md
```

For the next executable patch, the minimum code surface should be:

```text
projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp
projects/ds_ignition/src/host_scene_draw_lease.cpp
projects/ds_ignition/src/host_scene_draw_lease.h
projects/ds_ignition/tests/test_host_scene_draw_lease.cpp
```

The generated `projects/ds_ignition/generated/default/*` files are local,
ignored codegen output and must not be merged as source. No `game/` or patch to
`sub_8245FF18` is required for path discovery.

The first executable patch should stay default-off and observational. Draw
suppression remains blocked until the path hook proves the expected leaf and
resource state on the target runtime.

## 10. Remaining uncertainty

- The exact one of modes 8 through 13 used by campaign `.tur` is not proven
  statically.
- The currently mounted pack set is not proven because no runtime path trace is
  available in this read-only task.
- The SBN native-dispatch index is not named; the recommendation avoids
  depending on it by hooking the common path acceptor.
- Resource hash collision behavior is not documented; keep the full path and
  do not key presentation solely by hash.
- The transition from loaded raw buffer to the Packet Attack manager node graph
  still needs a scoped follow-up trace.
