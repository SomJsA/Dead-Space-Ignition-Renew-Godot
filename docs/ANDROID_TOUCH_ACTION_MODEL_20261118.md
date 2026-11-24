# Android touch and host-scene action model: 2026-11-18

## Scene identity

Use per-level resource requests as the scene gate. Do not switch host rendering
when the startup bundle names (`HardwareCrackSet`, `PacketAttack`,
`SystemOverrideSet`) are merely opened; those bundles are preloaded during
startup.

| Host scene | Per-level request | Data |
| --- | --- | --- |
| Hardware Crack | `HardwareCrack/*.crack` | `.crack` |
| Packet Attack | `PacketAttack/*.tur` | `.tur` |
| System Override | `SoftwareHack/*.hack` plus `SystemOverrideSet` | `.hack` |

`scripts/FrontEndScripts.sbn` contains the first three requests at decimal
offsets 75448 (`Hack_1_1.hack`), 75618 (`Hack_1_2.tur`) and 75787
(`Hack_1_3.crack`), repeating through Act 4.

## Authority boundary

Guest code remains authoritative for:

- `XamInputGetState` and action conversion through `sub_824C1E58` /
  `sub_824C19C8`;
- scripted level sequencing in `sub_823F0E68`;
- success, failure, retry, score, inventory and story branching;
- save/profile, achievement and leaderboard state.

Host code may read a bounded guest-thread snapshot and render it. Host code must
not write gameplay state or synthesize a completion callback.

## Action mapping

| Scene | Touch action | Semantic action | Guest translation |
| --- | --- | --- | --- |
| Hardware Crack | Drag board | `MoveSelection(x,y)` | Left stick |
| Hardware Crack | Tap selected tile | `PlaceOrRotate` | A |
| Hardware Crack | Long-press obstacle/tool | `RemoveOrUseTool` | X |
| Hardware Crack | Toolbar selection | `SelectBeamTool` | Direct action; map after callback trace |
| Packet Attack | Drag lower third | `Steer(x,y)` | Left stick |
| Packet Attack | Two action buttons | `Boost`, `HoldBrake` | Candidate A/B; trace consumers first |
| Packet Attack | One action button | `DeployFirewall` | Candidate X; preserve guest inversion |
| System Override | Drag hex board | `MoveCursor(x,y)` | Left stick |
| System Override | Virus slot then cell | `DeployVirus(type)` | A/B/X/Y |
| System Override | Defense/tool | `UseDefenseTool` | X/Y after callback trace |

Packet Attack face-button assignments are provisional until their guest action
consumers are identified.

## HostSceneBridge

Introduce a platform-neutral bridge with:

- `SceneLease { kind, levelPath, instanceId, generation }`, opened only by a
  matching per-level request;
- a guest-thread read-only snapshot of board, entities, timer, inventory,
  positions and result state;
- a bounded SPSC `InputAction` queue from touch to guest, latching each action
  until at least one guest input sample consumes it;
- a scene-specific Java view, retaining `VirtualXInputView` for unknown scenes;
- a JNI layer modeled on `host_movie_bridge.cpp`, without touching the movie
  completion path;
- scene-scoped guest draw suppression while the lease/snapshot is valid;
- immediate fallback to guest rendering on staleness, script transition, result
  write or any unsupported state.

## First implementation

Start with Hardware Crack only. Its current Android path already renders and
has a measured 353.8 ms median present time.

Implement behind an environment flag such as
`debug.hleig.host_scene=hardware_crack`:

1. trace one PC Hardware Crack level and capture the per-level object, update
   callback, render callback and result-state write;
2. add the action queue plus cached 2D host renderer;
3. suppress guest Xenos draws only for the leased Hardware Crack instance;
4. release the lease after the guest writes its outcome, then restore guest
   rendering for the next script state;
5. keep the existing guest renderer as a one-frame fallback.

Acceptance for the Android 30 FPS gate:

- p95 host-render frame time at or below 33.3 ms for 300 frames;
- guest logic advances at 30 ticks/s;
- no active guest Xenos draw submissions for the leased scene;
- touch actions are acknowledged within one guest tick;
- success, failure and retry return through the unmodified guest script.

## Dependencies

- the movie/scene continuation investigation must still be resolved before a
  full playable flow can exercise these scenes;
- Packet Attack and System Override callback traces are separate follow-up
  work and must not be inferred from Hardware Crack;
- real-device action-latency and thermal measurements remain required.
