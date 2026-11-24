# PacketAttack normal navigation identity RE

Date: 2026-11-19 (Asia/Hong_Kong)

Base revision: `f028d29`

## 1. Bottom line

The current Android observation of `SoftwareHack\Hack_1_1.hack` is not a
PacketAttack identity and must not authorize PacketAttack presentation or draw
suppression.

The static front-end script establishes this first-act order:

```text
Act 11 / Comic1_1
  -> SoftwareHack\Hack_1_1.hack

Act 12 / Comic1_2
  -> PacketAttack\Hack_1_2.tur
```

Both paths are emitted from the `savedata` member of
`scripts/FrontEndScripts.sbn`. The PacketAttack path occurs later in the same
script member. Seeing the first `.hack` path therefore means the campaign is
at the first minigame transition, not that the PacketAttack scene lease was
opened under a stale name.

The current Android save package is present, but this work did not prove that
the guest selected and parsed it from the menu. The previous save audit found
no content-open/read or validity check triggered by the observed `Ignition`
selection. The exact reason the run starts at Act 11 is therefore:

- confirmed: normal first-act script order starts with
  `SoftwareHack\Hack_1_1.hack`;
- not proven: whether the current menu selected a valid saved progression or
  started a new game;
- rejected: using `PAAssets`, the trail scene class, or
  `SoftwareHack\Hack_1_1.hack` as PacketAttack level identity.

## 2. Exact script evidence

Input:

```text
game/x360rs_verified/58410A7B/scripts/FrontEndScripts.sbn
SHA-256 CC99AC87916CDF04D8E912D3A90C6A895EEAD8F9B3D7D6168873CA31183D04B1
```

The `savedata` member begins its embedded `smosbinB` block at `0x12484`.
The first-act literal sequence is:

| Offset | Literal or request |
| ---: | --- |
| `0x1261E` | `-->Entered savedata.smos` |
| `0x12661` | `Act 11` |
| `0x12669` | `Act 1` |
| `0x1269C` | `Comic1_1` |
| `0x126B8` | `SoftwareHack\Hack_1_1.hack` |
| `0x126E4` | `BgFrames001` |
| `0x1270F` | `Act 12` |
| `0x12746` | `Comic1_2` |
| `0x12762` | `PacketAttack\Hack_1_2.tur` |
| `0x1278D` | `BgFrames002` |
| `0x127B8` | `Act 13` |
| `0x1280B` | `HardwareCrack\Hack_1_3.crack` |

The script VM dispatcher is `sub_823F0E68`, which indexes the 93-entry table at
`0x823F3840` by `opcode - 1`. The relevant opcode forms are:

| Opcode | Confirmed VM behavior |
| ---: | --- |
| `0x02` | push a 32-bit immediate |
| `0x04` | push a pointer to an inline NUL-terminated string |
| `0x05` | read a signed 16-bit relative string reference and push its pointer; it is not a branch |
| `0x51` | read a signed 8-bit immediate and push it |
| `0x22` | external/native dispatch using `slot`, `flag`, and `argc` |

The `0x05 FF 50` bytes immediately after `Act 12` reference the earlier
`Act 1` string. They do not select Act 12. The campaign request records are
constructed sequentially in `savedata`; no conditional branch from Act 11 to
Act 12 was found in this member.

The `.hack` request is followed by native callback token `0x412FAF0D`. The
`.tur` request is followed by token `0x29670585`. The public names of these
tokens remain unresolved, but their distinct positions confirm that the
PacketAttack transition is a separate later script step.

The runtime native vector at `0x8252C4A0` contains `sub_824CAC38` at index 6.
However, the bytecode `22 08` slot value has not been proven to be that vector
index. The confirmed fact is the eventual write:

```text
[[0x8267CD48] + 0x14] + 0x3BC = script path pointer
```

The bytecode slot-to-native-vector mapping remains unresolved and is not used
as an identity assumption.

The script is a progression table for the whole campaign. Later PacketAttack
requests include:

```text
0x12BFC  PacketAttack\Hack_2A_3.tur
0x12DF4  PacketAttack\Hack_2B_1.tur
0x12FF3  PacketAttack\Hack_2B_3B.tur
0x1327E  PacketAttack\Hack_3A_3C.tur
0x13510  PacketAttack\Hack_3B_2.tur
0x137DE  PacketAttack\Hack_3C_2.tur
0x13943  PacketAttack\Hack_3C_4.tur
0x139F7  PacketAttack\Hack_3D_1.tur
0x13BEE  PacketAttack\Hack_3D_4C.tur
0x13DBF  PacketAttack\Hack_4_1B.tur
```

This confirms that a campaign `.tur` leaf is selected from `savedata`
progression, not from the startup `PAAssets` bundle.

## 3. Normal runtime path to inspect

The useful host-visible chain is:

```text
FrontEndScripts.sbn::savedata
  -> sub_824CAC38
       gameplay_state+0x3BC = script path pointer
  -> sub_824774E8
       container+0x574 = owned copy of selected path
  -> sub_82477D38
       sub_824A39F0(resource manager, path, &primary)
       sub_824A3710(resource manager, path_hash)
       container+0x474 = persistent parsed level object
  -> sub_824589B8
       manager+0x71C0 = container
       container+0x440 = manager
  -> sub_8245FF18
       accepted trail scene
       scene+0x434 = manager
```

`sub_824A3F08` and `sub_824C0960` are not identity authorities. A registry
entry may already exist, and a pack hit can bypass the loose-file opening
path. They remain useful storage/liveness evidence only.

## 4. Minimal read-only observation points

Property:

```text
debug.hleig.packet_level_identity=0
```

The property is sampled once at process start. When zero, the probes and all
logs are disabled.

### A. `sub_824CAC38` pre-original

Record:

```text
machine
script_context
context+0x0C arguments
arguments+0x00 path pointer
bounded NUL-terminated path
campaign_packet classification
```

This is the earliest exact point that proves the front-end script selected a
path. It does not authorize rendering by itself.

### B. `sub_824774E8` post-original

Record:

```text
container
returned path pointer and string
container+0x574 cached path pointer and string
normalized equivalence
```

The returned and cached paths must agree before the value can participate in
the level identity.

### C. `sub_82477D38` post-original

Record:

```text
container
manager
manager+0x71C0 back-reference
level object at container+0x474
flag at container+0x492
parameters at container+0x4D4/+0x4D8
cached path at container+0x574
```

The build is only `LEVEL_READY` when:

```text
manager+0x71C0 == container
level object != null and readable
path is a campaign PacketAttack\Hack_*.tur
```

### D. `sub_824589B8` post-original

Record the manager/container pair and require:

```text
manager+0x71C0 == container
container+0x440 == manager
```

### E. `sub_8245FF18` post-original

Reuse the existing bounded PacketAttack shadow read. The scene can advance to
eligible state only when all of these agree in one observation:

```text
scene
accepted PacketAttack class table
scene+0x434 manager
manager+0x71C0 container
container+0x440 manager
gameplay_state+0x3BC path
container+0x574 cached path
normalized script/cached paths equal
container+0x474 persistent level object readable
```

`PAAssets`, scene class, animation phase, and a trail pointer are support or
presentation evidence only.

## 5. Implemented identity corrections

### Strict snapshot identity

`ReadPacketAttackShadow()` now requires both:

- the global script path from `gameplay_state+0x3BC`;
- the owned cached path from `container+0x574`.

The paths must be equivalent after slash and case normalization. The manager
cycle, cached path pointer, and persistent level object must also be readable.
`level_identity_ready` is false when any link is missing.

The snapshot now distinguishes:

```text
global_path_pointer_3bc
level_path_pointer_574
```

### Strict draw lease

`IsVerifiedPacketAttackLeaseIdentity()` requires:

```text
campaign PacketAttack path accepted
candidate and snapshot paths equivalent
snapshot.level_identity_ready
supported PacketAttack scene class
scene, manager, container, both path pointers, and level object non-null
container+0x440 == manager
```

The draw lease is not published while a candidate path event is pending. A
read failure, path mismatch, broken object cycle, missing level object, or
unsupported class clears the runtime lease immediately.

The previous unknown-path diagnostic path no longer authorizes a lease.

## 6. Why no misauthorization

The following observations are insufficient by themselves:

| Observation | Reason it is not authority |
| --- | --- |
| `Resource\PacketAttack\PAAssets` | Shared support bundle, not a level leaf |
| accepted trail scene class | Shared by multiple Packet Attack scene variants |
| `scene+0x434` readable | Proves a manager pointer, not the selected level |
| `SoftwareHack\Hack_1_1.hack` | Confirmed System Override first-act path |
| a registry or loose-file `.tur` event | Does not bind the active scene and persistent level object |
| `container+0x574` string alone | May be staged for a level not yet built |
| `container+0x474` alone | Does not prove the path/scene generation |

The lease requires the path, persistent level object, manager/container cycle,
and accepted scene to agree in one generation.

## 7. Validation matrix

| Case | Property | Expected result | Current status |
| --- | ---: | --- | --- |
| N0 | `0` | no `HLEIG-LEVELID` output; no lease behavior | source implemented |
| N1 | `1` | first new-game path reports `SoftwareHack\Hack_1_1.hack` | static confirmed; runtime sample did not reach path callback |
| N2 | `1` | next script transition reports `PacketAttack\Hack_1_2.tur` | static confirmed; runtime not reached |
| N3 | `1` | `PAAssets` never advances level identity | unit-tested by path gate and support-only role |
| N4 | `1` | `.hack`, `.crack`, `.zif`, `.gpu`, `.rel`, multiplayer map reject | unit-tested |
| N5 | `1` | script/cached path mismatch rejects identity | unit-tested |
| N6 | `1` | broken manager/container cycle rejects identity | unit-tested |
| N7 | `1` | missing or unreadable level object rejects identity | unit-tested |
| N8 | `1` | unsupported scene class cannot publish lease | unit-tested |
| N9 | `0` | no behavior change after restart | property gate implemented |

## 8. Verification performed

Host logic:

```text
test_host_scene_shadow.exe         passed
test_host_scene_draw_lease.exe     passed
```

Android:

```text
libmain.so Android arm64 build     passed
JVM/Gradle assembleDebug           passed
APK install on dc6ffe9             passed
packet identity property gate      built default-off
draw suppression                   unchanged and disabled
```

Device run:

```text
property debug.hleig.packet_level_identity=1
property debug.hleig.packet_shadow=0
property debug.hleig.packet_draw_lease=0
```

The bounded launch reached the title/input stage but did not reach a
`sub_824CAC38` path write before the run was stopped. No runtime claim is made
for `.hack` or `.tur` beyond the prior observed `.hack` state.

Final device state after the run:

```text
level       97%
temperature 25.9 C
wakefulness transitioning to sleep
game        force-stopped
```

## 9. Unverified items

1. The exact menu label and save-manager callback that chooses Continue versus
   new game are still unresolved.
2. The guest did not prove it opened and parsed the staged Android save.
3. No completed first-act transition was observed with the new
   `HLEIG-LEVELID` probe.
4. The exact first-load event that creates the campaign `.tur` registry entry
   remains unknown; this does not block identity because the script path and
   persistent object are observable later.
5. Result, retry, and return-to-menu invalidation for a real PacketAttack level
   remain to be exercised.

## 10. Next bounded gate

Do not add another navigation branch. The next test should start with the new
property and simply reach Act 12 through guest progression or a proven guest
save load. Success requires one log window containing:

```text
PacketAttack\Hack_1_2.tur
manager+0x71C0 == container
container+0x440 == manager
container+0x474 != null
accepted PacketAttack scene
```

Until that evidence exists, PacketAttack host presentation remains SHADOW and
draw suppression remains disabled.
