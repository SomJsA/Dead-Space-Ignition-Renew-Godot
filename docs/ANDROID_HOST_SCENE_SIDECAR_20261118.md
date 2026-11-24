# Android host-scene sidecar: 2026-11-18

## Status

An independent C11 prototype now covers the offline part of the Hardware Crack
host-scene path:

- parsed every shipped Xbox 360 `.crack` resource without modifying it;
- exposes the board grid and conservative node-candidate records;
- defines `SceneLease`, semantic `InputAction`, path gating and lifecycle tests;
- builds with MSVC `/W4 /WX`;
- has a read-only CLI for reproducible audits.

This is not yet connected to the title, movie path, renderer or gameplay. No
ADB command was run, `game/` was not modified, and
`projects/ds_ignition/src/ds_ignition_movie_trace.cpp` was not touched.

## Resource findings

The format id and grid dimensions are packed in the first big-endian word:

```text
signature = 0x00070A08
format id = (signature >> 16) & 0xFFFF = 7
grid      = (signature >> 8) & 0xFF by signature & 0xFF = 10 x 8
```

The remaining audited header fields are:

| Offset | Finding |
| --- | --- |
| `0x04` | object/link count hint; it must not be treated as a unique cell count |
| `0x08` | cell width, `28` in all shipped files |
| `0x0C` | cell height, `28` in all shipped files |
| `0x10..0x1C` | stage/material/rule words, retained but not assigned gameplay meaning |

The node-candidate subset is a 52-byte, 4-byte-aligned record:

```text
+0x00  u32  3
+0x04  u32  0
+0x08  u32  4
+0x0C  u8   x, u8 y, u16 attributes
+0x10  u32  0
+0x14..+0x30  eight opaque words retained verbatim
```

The record is called a candidate because the corpus proves its position and
raw shape, but not the complete object/link/material interpretation. Duplicate
coordinates can represent layers or different record roles and are preserved.
Connection, material, tool, collision and result-state semantics remain open.

## Corpus audit

The CLI accepted all 30 `.crack` files under the Xbox 360 HardwareCrack
directory:

- 92,696 input bytes;
- 30 of 30 files parsed;
- two grid variants: `10x8` and `12x10`;
- 723 conservative node candidates;
- maximum 39 candidates in one file;
- format id `7` for 27 gameplay/test files;
- format id `4` for the three `ScratchPad` files, which expose no candidate
  records.

| File | Grid | Count hint | Candidates |
| --- | --- | ---: | ---: |
| `Hack_1_3.crack` | 10x8 | 37 | 39 |
| `Hack_1_3_hint.crack` | 10x8 | 40 | 20 |
| `Hack_1_5.crack` | 10x8 | 31 | 21 |
| `Hack_1_5_hint.crack` | 12x10 | 56 | 33 |
| `Hack_2A_1.crack` | 12x10 | 42 | 32 |
| `Hack_2A_1_hint.crack` | 12x10 | 63 | 25 |
| `Hack_2A_4.crack` | 10x8 | 26 | 18 |
| `Hack_2A_4_hint.crack` | 10x8 | 40 | 13 |
| `Hack_2B_2.crack` | 10x8 | 27 | 16 |
| `Hack_2B_2_hint.crack` | 10x8 | 40 | 13 |
| `Hack_3A_3A.crack` | 12x10 | 45 | 31 |
| `Hack_3A_3A_hint.crack` | 12x10 | 64 | 31 |
| `Hack_3A_5.crack` | 12x10 | 44 | 36 |
| `Hack_3A_5_hint.crack` | 12x10 | 62 | 33 |
| `Hack_3B_3.crack` | 12x10 | 39 | 25 |
| `Hack_3B_3_hint.crack` | 12x10 | 51 | 25 |
| `Hack_3C_1.crack` | 12x10 | 42 | 36 |
| `Hack_3C_1_hint.crack` | 12x10 | 58 | 32 |
| `Hack_3D_4A.crack` | 12x10 | 49 | 30 |
| `Hack_3D_4A_hint.crack` | 12x10 | 61 | 27 |
| `Hack_4_1C.crack` | 12x10 | 62 | 33 |
| `Hack_4_1C_hint.crack` | 12x10 | 82 | 33 |
| `mp_test1.crack` | 12x10 | 42 | 30 |
| `mp_test2.crack` | 12x10 | 46 | 29 |
| `mp_test3.crack` | 12x10 | 28 | 14 |
| `mp_test4.crack` | 12x10 | 50 | 24 |
| `mp_test5.crack` | 12x10 | 44 | 24 |
| `ScratchPad1.crack` | 12x10 | 47 | 0 |
| `ScratchPad2.crack` | 12x10 | 48 | 0 |
| `ScratchPad3.crack` | 12x10 | 48 | 0 |

For `Hack_1_3.crack`, the first records decode as:

```text
grid = 10 x 8, node candidates = 39
[0] offset 0x060 x=2 y=4 attributes=0x0000
[1] offset 0x094 x=0 y=4 attributes=0x0080
[2] offset 0x0C8 x=0 y=3 attributes=0x803F
[3] offset 0x0FC x=2 y=3 attributes=0x0000
```

## Public contract

`ds_scene_lease` contains:

- scene kind;
- active/stale/released state;
- level path;
- instance id and generation;
- open and last-snapshot ticks;
- snapshot sequence and validity flags.

A lease opens only for the documented per-level resources:

```text
HardwareCrack/*.crack
PacketAttack/*.tur
SoftwareHack/*.hack
```

`HardwareCrackSet`, `PacketAttack` and `SystemOverrideSet` startup bundles are
rejected by extension and exact leaf-directory checks.

`ds_semantic_input_action` carries:

- semantic action id;
- begin/update/end/cancel phase;
- lease generation and monotonically assigned sequence;
- normalized Q16 x/y;
- opaque action parameter and flags.

The action table covers Hardware Crack, Packet Attack and System Override
without embedding screen coordinates or virtual-controller buttons.

## Integration seam

The current integration evidence is insufficient for runtime takeover. A
future title patch should add the sidecar in this order:

1. Add `host_scene/src/crack_resource.c` and
   `host_scene/src/host_scene_protocol.c` to the existing common object library,
   with only the standalone `host_scene/include` include directory.
2. At the per-level resource-open result, call
   `ds_scene_kind_from_level_path` and `ds_scene_lease_open`. Do not trigger on
   the preloaded set bundle.
3. Add a guest-thread, read-only snapshot producer for board/object/timer/result
   state. Publish it with `ds_scene_lease_update_snapshot`; never write guest
   gameplay state from the host renderer.
4. Insert a bounded SPSC action queue at the bridge boundary. Touch produces
   `ds_semantic_input_action`; the existing input consumer at
   `sub_824C1E58 -> sub_824C19C8` remains the only guest authority.
5. Suppress guest Xenos draws only after the lease is active and the first
   snapshot is valid. The suppression predicate must include the lease
   generation and exact draw identity tuple.
6. Release immediately on result write, script transition, stale generation,
   unsupported object type or parser mismatch. Keep the existing guest renderer
   as a one-frame fallback.

Still required before enabling host presentation:

- capture the actual per-level `.crack` open and scene-instance callback;
- map object/link/tool fields beyond the proven coordinate prefix;
- capture update, render and result-write callbacks;
- validate touch-to-action acknowledgement within one guest tick;
- implement a Hardware Crack 2D renderer and 30 FPS presenter;
- repeat identity and state work separately for `.tur` and `.hack`.

## Verification

Configure and build:

```powershell
cmake -S projects/ds_ignition/host_scene -B projects/ds_ignition/out/host_scene-sidecar -G "Visual Studio 17 2022" -A x64
cmake --build projects/ds_ignition/out/host_scene-sidecar --config Release
ctest --test-dir projects/ds_ignition/out/host_scene-sidecar -C Release --output-on-failure
```

Result: MSVC 19.44, `/W4 /WX`, build passed; 1/1 CTest executable passed with
all synthetic parser, path-gate, lease and action assertions.

Corpus audit:

```powershell
$exe = "projects/ds_ignition/out/host_scene-sidecar/Release/ds_crack_scene_cli.exe"
Get-ChildItem "game/x360rs_verified/58410A7B/HardwareCrack" -Filter "*.crack" |
  ForEach-Object { & $exe --json $_.FullName }
```

Result: 30/30 files accepted; totals are recorded in the table above.
