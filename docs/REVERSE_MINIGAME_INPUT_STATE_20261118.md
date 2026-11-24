# Minigame input/state reverse audit: 2026-11-18

## Scope and evidence

This audit covers Hardware Crack, Packet Attack and System Override input
consumers, scene objects, per-level resource gates, read-only snapshot fields,
update/render candidates, result writes and fallback rules.

The work was performed in an independent worktree on
`codex/reverse-minigame-input-state`, merged from main at `7a68c7d`. No ADB
device was used, no `game/` file was modified, and the main checkout's movie
trace was not touched.

Evidence sources:

- decoded `default.xex` in ignored `build/xex_probe/decoded-image.bin`;
- ReXGlue recompiled C/C++ in `projects/ds_ignition/generated/default`;
- runtime action-table captures in
  `analysis/pc_facebutton_action_probe_20261118.txt`;
- `scripts/FrontEndScripts.sbn`, opened read-only;
- read-only PPC queries from `tools/xex_ppc_query.py`.

Labels below are strict:

- **confirmed**: observed in code plus a runtime capture or an exact script
  resource read;
- **candidate**: consumer address and fields are known, but semantic naming or
  callback ownership is not yet proven;
- **unresolved**: no safe callback or state writer has been established.

## Confirmed input chain

The guest-visible authoritative chain remains:

```text
XamInputGetState
  -> callback state
  -> sub_824C1E58
  -> sub_824A9EB8
  -> sub_824C19C8
  -> sub_824AA050
```

`sub_824C1E58` dispatches to `sub_824C19C8` only while manager `+0x1E8`
(`+488`) is `0` or `1`. The current player comes from
`manager[452 + 2]`. `sub_824AA050` then maintains a 46-byte action table at
manager `+0xD4` (`+212`).

The raw XInput button conversion in `sub_824C19C8` is confirmed as:

| XInput button | Mask | Guest float field |
| --- | ---: | ---: |
| D-pad up | `0x0001` | player `+0x1C` (`+28`) |
| D-pad down | `0x0002` | player `+0x20` (`+32`) |
| D-pad left | `0x0004` | player `+0x24` (`+36`) |
| D-pad right | `0x0008` | player `+0x28` (`+40`) |
| Start | `0x0010` | player `+0x48` (`+72`) |
| Back | `0x0020` | player `+0x4C` (`+76`) |
| LThumb click | `0x0040` | player `+0x3C` (`+60`) |
| RThumb click | `0x0080` | player `+0x40` (`+64`) |
| LB | `0x0100` | player `+0x04` |
| RB | `0x0200` | player `+0x0C` |
| A | `0x1000` | player `+0x58` (`+88`) |
| B | `0x2000` | player `+0x5C` (`+92`) |
| X | `0x4000` | player `+0x50` (`+80`) |
| Y | `0x8000` | player `+0x54` (`+84`) |

Left-stick X/Y packet fields `+8/+0A` are copied to guest floats `+0x2C/+0x30`
(`+44/+48`). Right-stick fields `+0C/+0E` are copied to `+0x34/+0x38`
(`+52/+56`). Triggers `+6/+7` are copied to `+0x08/+0x10`. The three minigames
consume left-stick input; no confirmed minigame consumer of the right stick was
found.

The runtime face-button sweep confirms these action-table mappings:

| Control | XInput mask | Action index | Guest byte | Runtime-held bit |
| --- | ---: | ---: | ---: | --- |
| Y | `0x8000` | `30` | `+0xF2` (`+242`) | `0x01` |
| A | `0x1000` | `31` | `+0xF3` (`+243`) | `0x01` |
| X | `0x4000` | `32` | `+0xF4` (`+244`) | `0x01` |
| B | `0x2000` | `33` | `+0xF5` (`+245`) | `0x01` |

Holding a face button also set the mirrored indices `35..38`, but the scene
consumers audited here read indices `30..33`. The bridge must inject the raw
XInput sample and let the guest build the action table. It must not write
`+0xF2..+0xF5` directly.

## Confirmed scene action consumers

### Hardware Crack

The input callback `sub_82481618` reads:

- A: `u8(player + 0xF3) & 0x01`;
- X: `u8(player + 0xF4) & 0x10`;
- Y: `u8(player + 0xF2) & 0x10`;
- B: `u8(player + 0xF5) & 0x10`;
- left-stick-derived movement from `player + 221/+222`;
- digital directions via bit `0x10` at `player + 235/+236/+237/+238`
  for up, down, left and right respectively.

The A branch emits event `19` and calls `sub_8247EBC0` for an empty/out-of-board
selection; an occupied cell owned by the current player emits event `20`.
The X branch is associated with the `+0x10` edge, event `27`, then
`sub_8247EC98` and `sub_8247EA90` on an eligible owned cell. This is consistent
with delete/use, but semantic UI naming remains **candidate**.

The Y branch is associated with event `21` and `sub_8247EA90` for eligible
piece types. It is a rotate/select candidate, not confirmed UI copy.

The B branch checks the same high action bit and only proceeds for selected
cell types/ownership combinations. No reliable semantic name was proven.

Do not use UI labels such as "tap", "rotate" or "delete" as the bridge's
authority. Bind the raw controls and assert the exact guest bits above.

### Packet Attack

`sub_8245F878` is called directly by update wrapper `sub_8245FF18`. It reads:

- A: `u8(player + 0xF3) & 0x01`;
- X: `u8(player + 0xF4) & 0x10`;
- B: `u8(player + 0xF5) & 0x10`;
- Y: `u8(player + 0xF2) & 0x10`;
- left-stick axes through the guest angle calculation, with the selected
  signed analogue stored at scene `+0x4AC` (`+1196`).

A calls `sub_8245CCA8(1)` and `sub_8245B4A8(7)`.

X consumes one unit from `+0xCE0` (`+3296`), sets scene action state
`+0x4D8` (`+1240`) to `3`, and uses event path `sub_8245B0F8`.

B consumes one unit from `+0xCE4` (`+3300`) and uses event path
`sub_8245B0F8`.

Y consumes one unit from `+0xCE8` (`+3304`) and uses events `6`/`11`.

The earlier names `Boost`, `HoldBrake` and `DeployFirewall` remain
**candidate** labels. The confirmed contract is A/positive low-bit, and
X/B/Y positive high-bit plus the named resource counters.

### System Override

The 31,456-byte child scene is allocated by `sub_8247D088` and linked from the
parent at `+0x440` (`+1088`). If manager `+956` is null, the constructor uses
the literal `SoftwareHack/ScratchPad1.hack`.

The board action/render consumer `sub_8247A3C0` reads:

- Y: `u8(player + 0xF2) & 0x01`;
- X: `u8(player + 0xF4) & 0x01`;
- B: `u8(player + 0xF5) & 0x01`;
- no corresponding A read in this board consumer.

The same consumer reads resource counters `+0xCE0/+0xCE4/+0xCE8`
(`+3296/+3300/+3304`) and common state byte `+0x7A0C` (`+31244`). It drives
effect/command slots selected through the child pointer at parent `+0x448`
(`+1096`) and writes selection/render state around child `+0x3F0..+0x438`.

System Override cursor/touch movement is not proven at this consumer. Keep the
generic VirtualXInput path for movement until a separate axis consumer is
identified.

## Scene objects and callbacks

| Scene | Object/constructor evidence | Update | Input/action | Render |
| --- | --- | --- | --- | --- |
| Hardware Crack | scene at `[input_ctx + 0x0C]`; owner at `[scene + 0x24]` | `sub_8247F4A8`, table ref `0x820E771C` | `sub_82481618`, table ref `0x820E73B4` | `sub_82481288`, table ref `0x820E770C`; HUD/draw `sub_82480E38`, ref `0x820E775C` |
| Packet Attack | constructor `sub_8245C548`; parent `sub_8245FF18` | `sub_8245FF18`, table ref `0x820E81EC` | logic `sub_8245F878`; post-update `sub_8245E9B8` | `sub_824609B0`, table refs `0x820E81F0/8230/8270/82B0` |
| System Override | constructor `sub_8247C658`; child factory `sub_8247D088` | wrapper candidates `sub_8247C558`, `sub_8247B8C0` | `sub_8247A3C0` | `sub_8247B978`/`sub_8247A3C0` candidate |

For System Override, `sub_8247C658` stores the class table at object `+0` and
initializes fields through `+0x468`. `sub_8247C558` performs activation/resource
setup. `sub_8247B978` rebuilds 24 transform entries. Their exact virtual slot
names remain **candidate**; host rendering should use the observed function
identities, not guessed method names.

## Read-only snapshots

All pointer reads must be bounded and copied while guest code is stopped or at
a defined guest-thread handoff point. The host renderer must never dereference
guest memory while presenting.

### Hardware Crack snapshot

| Field | Address |
| --- | --- |
| scene wrapper | `[input_ctx + 0x0C]` |
| board owner | `[scene + 0x24]` |
| grid pointer entries | `owner + 0x518` (`+1304`), row-major 20x20 |
| width / height | `u8(owner + 0x40C)` / `u8(owner + 0x410)` |
| current player slot | `u32(owner + 0xC48)` (`+3144`) |
| input latch | `u8(owner + 0xC50)` (`+3152`) |
| latch timer | `f32(owner + 0xC4C)` (`+3148`) |
| scene timer | `f32(owner + 0xB6C)` (`+2924`) |
| cell pointer | `[owner + 0x518 + (row * 20 + col) * 4]` |
| cell type | `u32(cell + 0x64)` (`+100`) |
| cell owner | `u32(cell + 0x70)` (`+112`) |

The input callback also maintains cursor coordinates at wrapper `+0x10/+0x11`
and per-player coordinates at `+0x12/+0x13` when player 1 is active.

### Packet Attack snapshot

| Field | Address |
| --- | --- |
| reaction/action state | `u32(scene + 0x4D8)` (`+1240`) |
| course/render phase | `u32(scene + 0x4DC)` (`+1244`) |
| phase gate | `u32(scene + 0x4E4)` (`+1252`) |
| additional phase flag | `u32(scene + 0x4E8)` (`+1256`) |
| selected slot | `u32(scene + 0x4D0)` (`+1232`) |
| signed steering analogue | `f32(scene + 0x4AC)` (`+1196`) |
| resource counters | `u32(scene + 0xCE0/+0xCE4/+0xCE8)` |
| child gate | `u8([scene + 0x434] + 0x71DC)` (`+29148`) |
| child mode | `u8([scene + 0x434] + 0x7A0C)` (`+31244`) |
| timer / state counters | `f32(scene + 0x424)`, `u32(scene + 0xD48/+0xD4C)`, `u8(scene + 0xD50)` |

### System Override snapshot

| Field | Address |
| --- | --- |
| parent child pointer | `u32(parent + 0x440)` (`+1088`) |
| secondary child/base pointer | `u32(parent + 0x448)` (`+1096`) |
| child counters | `u32(child + 0x71F8/+0x71FC/+0x7200)` |
| child mode flags | `u8(child + 0x7A0C/+0x7A0D/+0x7A0E)` |
| board resource counters | `u32(child + 0xCE0/+0xCE4/+0xCE8)` |
| action status | `u8(player + 0xF2/+0xF4/+0xF5)` |
| render/selection state | child `+0x3F0..+0x438`, copied only after ownership checks |

The child pointers and the `+0x440` / `+0x448` distinction remain
**candidate** until a runtime object-map trace confirms both point into the
same 31,456-byte allocation.

## Per-level lease gates and script transitions

Open a lease only for an actual per-level content request:

| Scene | Accepted per-level path | Rejected preload |
| --- | --- | --- |
| Hardware Crack | `HardwareCrack/*.crack` | `HardwareCrackSet.zif` and other bundles |
| Packet Attack | `PacketAttack/*.tur` | `PAAssets` and other startup bundles |
| System Override | `SoftwareHack/*.hack` | `SoftwareHackSet.zif`, `SystemOverrideSet.zif` |

`FrontEndScripts.sbn` contains these confirmed first-act requests:

| Offset | Script label before request | Per-level request |
| ---: | --- | --- |
| `0x126B8` | `Act 11`, `Comic1_1` | `SoftwareHack\Hack_1_1.hack` |
| `0x12762` | `Act 12`, `Comic1_2` | `PacketAttack\Hack_1_2.tur` |
| `0x1280B` | `Act 13`, `Comic1_3` | `HardwareCrack\Hack_1_3.crack` |
| `0x128B8` | `Act 14a`, `Comic1_4` | `HardwareCrack\Hack_1_5.crack` |
| `0x1295A` | `Act 14b` | `SoftwareHack\Hack_1_4.hack` |

The script has a request for every later act, ending at
`SoftwareHack\Hack_4_1D.hack` at `0x13EEE`. The JSON evidence contains the
complete list.

Any of the following immediately invalidates the lease:

- level path changes or the script act token changes;
- scene pointer or owner pointer becomes null;
- object generation differs from the lease generation;
- snapshot address range becomes unreadable;
- guest leaves every supported state for the scene;
- a result/outcome state or script transition is observed;
- the host misses its bounded snapshot deadline;
- the guest consumes a different action sample than the queued touch action.

## Result state and callbacks

No direct, safe minigame result callback was proven.

### Hardware Crack

`0x82484410` maps state IDs to names. IDs `17..31` are the HWC states, and state
`26` is `State_HWCLevelComplete` (`0x820E6FE0`). The writer that transitions to
state `26`, and the subsequent script continuation, are **unresolved**.

`sub_8247EA90` is local action feedback/state advancement and must not be
treated as level completion.

### Packet Attack

Reset/transition writers include `sub_82450B98`, `sub_82454540`,
`sub_82454DCC` inside `sub_82454690`, and `sub_82456FA8`. They write phase
fields `+1244/+1252/+3464/+3468`. None is proven to be the successful/failed
script result callback. Do not synthesize a result from these fields.

### System Override

The child uses counters `+29176/+29180/+29184`, gate `+29148`, and mode bytes
`+31244/+31245/+31246`. No writer tied to script success/failure was proven.

Until callbacks are found, the bridge must release the host lease and restore
guest rendering immediately after any observed script transition or result-like
write. The guest remains the only authority for success, failure, retry and
story branching.

## HostSceneBridge behavior table

The bridge should expose raw guest controls, not guessed gesture semantics.

| Scene | Touch control | Guest sample | Guest consumer trigger | Lease snapshot | Result path | Fallback |
| --- | --- | --- | --- | --- | --- | --- |
| Hardware Crack | steer board | left stick `+8/+0A` -> guest `+0x2C/+0x30` | `sub_82481618` movement | owner/grid/slot/timer | unresolved | generation/state/grid mismatch |
| Hardware Crack | raw A | button `0x1000` -> action `31`, byte `+0xF3` | `& 0x01`, event `19` candidate place/select | cell type/owner | unresolved | occupied cell mismatch or no snapshot |
| Hardware Crack | raw X | button `0x4000` -> action `32`, byte `+0xF4` | `& 0x10`, event `27` candidate delete/use | selected cell | unresolved | unsupported cell type |
| Hardware Crack | raw Y | button `0x8000` -> action `30`, byte `+0xF2` | `& 0x10`, event `21` candidate rotate | selected cell | unresolved | unsupported piece/state |
| Hardware Crack | raw B | button `0x2000` -> action `33`, byte `+0xF5` | `& 0x10` branch | selected cell | unresolved | ownership/type mismatch |
| Packet Attack | steer packet | left stick `+8/+0A` | `sub_8245F878` angle path -> `+1196` | steering/phase/resources | unresolved | curve/phase unsupported |
| Packet Attack | raw A | button `0x1000` -> action `31` | `& 0x01`, event `7`, `sub_8245CCA8(1)` | phase/resources | unresolved | guest mode not `1..2` |
| Packet Attack | raw X | button `0x4000` -> action `32` | `& 0x10`, consume `+3296` | `+3296`, phase `+1240` | unresolved | counter/gate invalid |
| Packet Attack | raw B | button `0x2000` -> action `33` | `& 0x10`, consume `+3300` | `+3300`, gate | unresolved | counter/gate invalid |
| Packet Attack | raw Y | button `0x8000` -> action `30` | `& 0x10`, consume `+3304` | `+3304`, gate | unresolved | counter/gate invalid |
| System Override | cursor move | not proven | separate axis consumer unresolved | child selection candidate | unresolved | keep generic VirtualXInput |
| System Override | raw Y | button `0x8000` -> action `30` | `& 0x01` | child resources/selection | unresolved | child pointer/state invalid |
| System Override | raw X | button `0x4000` -> action `32` | `& 0x01` | child resources/selection | unresolved | child pointer/state invalid |
| System Override | raw B | button `0x2000` -> action `33` | `& 0x01` | child resources/selection | unresolved | child pointer/state invalid |

## Landing constraints

1. Feed VirtualXInput samples; do not write guest action bytes or scene fields.
2. Open a host leased renderer only after the exact per-level path is observed.
3. Snapshot only bounded fields listed above and only with a valid generation.
4. Keep result/script authority in guest code.
5. Fall back to guest rendering and generic VirtualXInput on every unproven
   state, especially System Override cursor movement.
6. Treat Packet names and non-A face semantics as candidate, not UI-derived
   truth.

The machine-readable table is
[`analysis/reverse_minigame_input_state_20261118.json`](../analysis/reverse_minigame_input_state_20261118.json).
