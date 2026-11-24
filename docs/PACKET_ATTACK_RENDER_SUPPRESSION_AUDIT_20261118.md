# Packet Attack guest draw suppression boundary audit

Date: 2026-11-18

Status: static audit only. No ADB/device command was run. No file under `game/`
was modified. This document is the only file added by this audit.

## Analysis base

- Repository: `C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360`
- Git remote: `https://github.com/SomJsA/Dead-Space-Ignition-Port.git`
- Audited `HEAD`: `44de472` (`android: add dormant host scene snapshot probe`)
- External SDK: `C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_20261115`
- SDK upstream base: `ebac1cf` (`Release v0.11.0`), with local Android/render
  probe modifications already present in that worktree

The repository currently has no identifier or implementation named `SHADOW`.
For this audit, **SHADOW** means a host-owned, fully validated shadow scene and
retained fallback frame for one Packet Attack scene generation. That meaning is
an explicit assumption, not a proven repository fact.

## Bottom line

After SHADOW is pixel/state-correct, Packet Attack guest rendering should be
suppressed with a leased, frame-stable draw filter:

```text
PacketAttack/*.tur scene lease
  + exact instance/generation
  + exact gameplay phase
  + exact render-target resource epoch
  + exact draw identity allowlist
  + a complete shadow fallback for this frame
```

The suppression action must happen inside Vulkan
`CommandProcessor::IssueDraw`, after `RenderTargetCache::Update` and after the
decision-free draw identity is available, but before pipeline configuration and
the Vulkan draw commands. This preserves PM4 parsing, register writes,
render-target ownership, all transfer/resolve bookkeeping, and the swap path.

Do not implement this as a false return from PM4 draw parsing and do not
globally skip transfers or `IssueSwap`.

## Evidence

### E1: host-scene integration is still dormant

The current host-scene probe is read-only and explicitly does not suppress or
replace guest rendering:

- `docs/ANDROID_HOST_SCENE_PROBE_20261118.md:5`
- `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:88`

The independent sidecar already defines the intended lease boundary:

- `projects/ds_ignition/host_scene/include/ds_host_scene/host_scene_protocol.h:24`
- `projects/ds_ignition/host_scene/include/ds_host_scene/host_scene_protocol.h:86`
- `docs/ANDROID_HOST_SCENE_SIDECAR_20261118.md:160`

Its own integration rule says suppression requires an active lease, a valid
first snapshot, the lease generation, and the exact draw identity tuple.

### E2: Packet Attack has a distinct runtime scene identity

Static reverse engineering identifies:

- constructor `sub_8245C548`;
- parent/update `sub_8245FF18`;
- logic `sub_8245F878`;
- post-update `sub_8245E9B8`;
- render-related callback `sub_824609B0`;
- level resources under `PacketAttack/*.tur`;
- startup bundle `PacketAttack` must not open a scene lease.

Evidence:

- `docs/REVERSE_MINIGAME_INPUT_STATE_20261118.md:115`
- `docs/REVERSE_MINIGAME_INPUT_STATE_20261118.md:162`
- `docs/REVERSE_MINIGAME_INPUT_STATE_20261118.md:201`
- `docs/ANDROID_HOST_SCENE_SIDECAR_20261118.md:125`

The snapshot fields include reaction/action `+0x4D8`, course/render phase
`+0x4DC`, phase gate `+0x4E4`, additional phase flag `+0x4E8`, selected slot
`+0x4D0`, resource counters `+0xCE0/+0xCE4/+0xCE8`, and child mode fields.
Their exact values for "gameplay", "result" and "exit" still need an Android
A/B trace before they can authorize suppression.

### E3: the SDK has the correct state-preserving draw seam

PM4 draw packets parse and consume their input, then call `IssueDraw`:

- `src/gpu/xenos/command_processor.cpp:1246`
- `src/gpu/xenos/command_processor.cpp:1311`

The Vulkan `IssueDraw` path does this in order:

```text
resolve shaders / memexport / rasterization state
PrimitiveProcessor::Process
texture and sampler requests
RenderTargetCache::Update
LogDrawIdentity
ConfigurePipeline
draw command submission
```

Exact locations:

- `src/gpu/xenos/vulkan/command_processor.cpp:3405`
- `src/gpu/xenos/vulkan/command_processor.cpp:3621`
- `src/gpu/xenos/vulkan/command_processor.cpp:3628`
- `src/gpu/xenos/vulkan/command_processor.cpp:3632`
- `src/gpu/xenos/vulkan/command_processor.cpp:3640`
- `src/gpu/xenos/vulkan/command_processor.cpp:3856`

`RenderTargetCache::Update` performs all ownership transfers before returning:

- `src/gpu/xenos/vulkan/render_target_cache.cpp:1354`

Therefore a state-preserving suppression check belongs after
`RenderTargetCache::Update` and `LogDrawIdentity`, but before
`ConfigurePipeline`.

### E4: transfers, resolves and present are separate phases

Ownership transfers are internal render-target-cache draws:

- `src/gpu/xenos/vulkan/render_target_cache.h:785`
- `src/gpu/xenos/vulkan/render_target_cache.cpp:4266`

Guest-memory resolves and clears are a separate path:

- `src/gpu/xenos/vulkan/render_target_cache.cpp:1076`

Guest presentation is separate again:

- `src/gpu/xenos/vulkan/command_processor.cpp:2134`
- `src/gpu/xenos/vulkan/command_processor.cpp:2176`

This separation is the architectural reason to place suppression in
`IssueDraw`: transfer/resolve/present code remains on its original path without
special cases.

### E5: transfer modes that exist and have already been observed

The exact `TransferMode` enumeration is at:

- `src/gpu/xenos/vulkan/render_target_cache.h:467`

Observed Android/title modes were:

```text
0 ColorToDepth
1 ColorToColor
2 DepthToDepth
3 DepthToColor
4 ColorToStencilBit
5 DepthToStencilBit
6 ColorAndHostDepthToDepth
7 DepthAndHostDepthToDepth
9 DepthAndHostDepthCopyToDepth
```

Evidence:

- `analysis/android_draw_identity_title_capture_20261118.json`
- `docs/ANDROID_TRANSFER_COMMAND_PROFILE_20261117.md`
- `docs/ANDROID_RT_TRANSFER_PROBE_20261117.md`

### E6: global suppression is not an acceptable substitute

Hardware Crack measurements establish why coarse filters are unsafe:

- all render-target transfers disabled: about 6.4 FPS;
- all guest draws disabled: about 18.8 FPS;
- the full-screen depth/stencil family is consumed by later passes, so replacing
  or removing it without a whole-scene takeover is incorrect.

Evidence:

- `docs/ANDROID_HOST_SCENE_PERFORMANCE_20261118.md:8`
- `docs/ANDROID_HOST_SCENE_PERFORMANCE_20261118.md:17`

These numbers are Hardware Crack evidence, not proof for Packet Attack, but they
prove that transfer suppression and draw suppression have different semantics.

### E7: Packet Attack currently remains on the slow guest path

The current Android Packet Attack log shows roughly 360 ms present intervals and
about 2.7 guest FPS, while the script continues to dispatch at roughly 50-85 Hz:

- `analysis/android_packet_baseline_logcat_20261118.txt:1`
- `analysis/android_packet_baseline_logcat_20261118.txt:10`

This confirms that Packet Attack still needs a render takeover; no current code
implements that takeover.

## Proposed suppression state machine

### Scene identity

A suppressible scene key is:

```text
SceneKey {
  kind          = DS_HOST_SCENE_PACKET_ATTACK
  level_path    = exact PacketAttack/*.tur leaf resource
  instance_id   = scene instance
  generation    = monotonically increasing lease generation
}
```

`PacketAttackSet` or another startup bundle never opens this key.

### Lifecycle phase

Do not infer lifecycle from FPS, frame count, or presentation state. Use an
explicit scene phase:

```text
Inactive
 -> Loading
 -> ShadowValidating
 -> Gameplay
 -> Result
 -> Exiting
 -> Released
```

Only `Gameplay` is suppressible. `Result`, `Exiting`, any script transition,
and any parser/resource mismatch are mandatory passthrough.

The existing candidate guest fields for the transition are
`scene+0x4DC`, `scene+0x4E4`, `scene+0x4E8`, and the child mode/gate fields.
Their exact values are not yet proven, so they must be captured and frozen in a
Packet Attack trace before implementation.

### Resource epoch

For every draw, capture the current render-target resource epoch:

```text
ResourceEpoch {
  render_pass_key
  pitch_tiles_at_32bpp
  depth RenderTargetKey
  color[0..3] RenderTargetKey
  framebuffer identity
}
```

Each `RenderTargetKey` contains:

```text
base_tiles
pitch_tiles_at_32bpp
msaa_samples
is_depth
resource_format
```

Evidence:

- `src/gpu/xenos/pipeline/render_target/cache.h:172`
- `src/gpu/xenos/vulkan/render_target_cache.h:42`
- `src/gpu/xenos/vulkan/render_target_cache.h:381`

The allowlist must be captured per Packet Attack generation. A texture binding
alone, including the known `0x0BAB8000` glyph page, is not sufficient identity
because other scenes may sample the same page.

### Frame ticket

At the first draw after `RenderTargetCache::Update` in a new frame, freeze:

```text
FrameTicket {
  scene_key
  generation
  phase
  snapshot_sequence
  resource_epoch
  allowlist_epoch
  shadow_frame_sequence
  valid
}
```

Every later draw in the frame must match the ticket. Any mismatch revokes the
ticket. The command processor must never read guest memory or call JNI from the
GPU thread; it reads only an immutable atomic snapshot published by the guest
thread.

## Exact draw predicate

Suppress a guest draw only if every condition below is true:

```text
ticket.valid
scene.kind == PacketAttack
lease.state == Active
lease.generation == ticket.generation
phase == Gameplay
snapshot valid and sequence == ticket.snapshot_sequence
resource_epoch == ticket.resource_epoch
draw render targets are a subset of the Packet Attack owned RT allowlist
draw identity is in the captured Packet Attack draw allowlist
draw does not touch guest output/frontbuffer
draw is not an ownership transfer or resolve
draw has no vertex or pixel memexport
no guest occlusion/visibility query depends on the draw
shadow fallback frame is complete for this ticket
```

The exact draw identity should contain:

```text
VS ucode hash
PS ucode hash or NULL
primitive type
index/vertex count
normalized color mask
normalized depth/stencil control
RenderPassKey
bound render-target keys
```

The identity schema already exists in
`analysis/android_draw_identity_probe_20261118.schema.json` and is emitted from
`VulkanRenderTargetCache::LogDrawIdentity`.

The initial allowlist should be generated from a complete Packet Attack
generation, not copied from title/menu logs. If any draw identity is unknown,
draw it in the guest renderer for that frame and log the miss.

## Required placement in code

Recommended first implementation, correctness first:

```cpp
// src/gpu/xenos/vulkan/command_processor.cpp, IssueDraw
if (!render_target_cache_->Update(...)) {
  return draw_fail("render_target_update");
}

render_target_cache_->LogDrawIdentity(...);

// All render-target ownership transfers have now executed.
if (!memexport_writes_possible &&
    !has_draw_side_effect_requiring_guest_execution &&
    ShouldSuppressPacketAttackGuestDraw(
        current_draw_identity,
        render_target_cache_->GetCurrentDrawResourceKey())) {
  return true;
}

if (!pipeline_cache_->ConfigurePipeline(...)) {
  return draw_fail("configure_pipeline");
}
```

The added check must return `true`, not an error: the PM4 stream already
advanced and must continue.

Do not put the first implementation in
`CommandProcessor::ExecutePacketType3Draw` before `IssueDraw`. Doing so bypasses
`RenderTargetCache::Update`, ownership transfers, clears and EDRAM bookkeeping.

An optional later fast path at PM4 draw parsing is valid only after proving a
stable lease/resource epoch and that no RT update is required between the
current and skipped draws. It is not part of this minimal patch.

## Render-target transfer policy

### Must retain in the first implementation

Retain all of the following unchanged:

1. Every `PerformTransfersAndResolveClears` invocation produced by
   `RenderTargetCache::Update`.
2. Transfer modes 0-7 and 9 above, including depth/stencil ownership modes.
3. Any transfer touching the guest output, swap texture, or frontbuffer.
4. Any transfer crossing into or out of the leased Packet Attack render-target
   set.
5. All `Resolve` copies, resolve clears, `TryDirectResolve`, and
   `DumpRenderTargets` that write guest/shared memory.
6. Any transfer consumed by a later render pass, query, memexport, screenshot,
   save flow, UI composition, or script transition.

This means the first patch suppresses **guest `IssueDraw` submission only**.
Transfer and resolve command counts should remain within baseline noise.

### Potential later suppression

A transfer may be dropped only after a separate proof that:

- source and destination are both fully inside the current Packet Attack lease;
- no guest consumer reads either side before lease release;
- the host shadow renderer does not depend on that transferred result;
- the transfer is not required for query/memexport/readback state;
- generation and resource epoch are still valid.

Even then, suppress the transfer by a dedicated mode-aware transfer decision,
never by disabling `PerformTransfersAndResolveClears` globally.

## Menu, story and present protection

The following must never be routed through the Packet Attack predicate:

- `IssueCopy`;
- `LoadShader`-driven pass-through draws outside a valid scene ticket;
- title/menu UI draws;
- cinematic/story draw families;
- all `Resolve` and readback paths;
- `RequestSwapTexture`;
- `IssueSwap`;
- `EndSubmission(true)`;
- host presenter and guest-output refresh.

The safest structural guard is that the predicate exists only inside
`VulkanCommandProcessor::IssueDraw`. Present, transfer and resolve are separate
functions and therefore cannot be disabled by an accidental boolean reuse.

Scene exit is also a destructive boundary: release the lease before the result
screen, story continuation, or next menu begins. No stale generation may remain
suppressing after a `.tur` scene returns.

## Unknown-state recovery within one frame

A partially skipped guest frame cannot be reconstructed after several draws
have already been dropped. Therefore one-frame recovery requires a retained
complete frame:

```text
last_valid_guest_or_shadow_output
  + matching frame sequence
  + matching scene generation
  + matching resource epoch
```

Recovery rules:

1. If ticket validation fails before the first suppressed draw, run the whole
   frame through the guest renderer and suppress nothing.
2. If validation fails after a draw was suppressed, mark the ticket revoked and
   execute every remaining draw.
3. At the current `IssueSwap`, present `last_valid_guest_or_shadow_output`
   instead of the partial guest frame.
4. Release the scene lease before the next frame, or mark it stale and require
   a fresh validated shadow frame before suppression resumes.
5. Never skip the swap itself. A bad takeover must degrade to a repeated valid
   frame for one present, not to a frozen or absent present path.

This one-frame guarantee is an assumption/requirement of SHADOW. The current SDK
does not yet expose a validated last-frame fallback source, so it must be built
and tested.

Unknown conditions that immediately revoke suppression:

- generation mismatch;
- snapshot sequence not advanced or marked invalid;
- `.tur` resource close/reopen;
- script transition or result write;
- unsupported primitive or shader identity;
- render target outside the allowlist;
- changed `RenderPassKey`, pitch, MSAA or attachment format;
- active memexport;
- active occlusion/visibility query;
- transfer/resolve dependency on leased resources;
- any parser, scene pointer, or snapshot bounds failure.

## Minimal code landing

### SDK changes

1. `src/gpu/xenos/vulkan/command_processor.cpp:3628`
   Add the suppression decision after `RenderTargetCache::Update` and
   `LogDrawIdentity`, before `ConfigurePipeline`.

2. `src/gpu/xenos/vulkan/command_processor.h`
   Add a non-blocking, GPU-thread-safe suppression callback or a small generic
   interface for an immutable `FrameTicket` and `DrawIdentity`.

3. `src/gpu/xenos/vulkan/render_target_cache.h`
   Add a read-only getter exposing the current draw's depth/color
   `RenderTargetKey` set and `RenderPassKey`. Do not change transfer behavior.

4. `src/gpu/xenos/vulkan/command_processor.cpp:2134`
   Add a validated shadow-frame fallback selector at `IssueSwap`, or expose a
   presenter source decision to the host-scene layer. Present must still run.

5. Do not change:
   - `RenderTargetCache::Update` transfer order;
   - `PerformTransfersAndResolveClears`;
   - `Resolve`;
   - `IssueCopy`;
   - `IssueSwap` submission/fence behavior except fallback source selection.

### Project changes

1. Extend the host-scene lease wrapper with the explicit lifecycle phase and
   visual epoch; keep `host_scene_protocol.c` device-neutral.

2. Add a Packet Attack suppression controller that publishes an atomic,
   immutable frame ticket from the guest thread. It should consume:
   - scene open/constructor `sub_8245C548`;
   - lifecycle/update `sub_8245FF18`;
   - logic/post-update `sub_8245F878` / `sub_8245E9B8`;
   - result/exit callbacks once identified;
   - bounded reads of Packet Attack snapshot fields.

3. Never read guest pointers or call Java/JNI from `IssueDraw`. The GPU thread
   consumes only the already-copied ticket.

4. Keep the existing host-scene snapshot overlay read-only. Add a separate,
   property-gated suppression property; do not overload
   `debug.hleig.host_scene_probe`.

Proposed properties:

```text
debug.hleig.packet_attack_shadow=0|1
debug.hleig.packet_attack_suppress=0|1
debug.hleig.packet_attack_trace=0|1
```

Default values must remain `0`.

## A/B acceptance matrix

Run identical scripted navigation for every case and compare screenshot,
present timing, draw count, transfer count, script transitions and outcome.

| Case | SHADOW | Suppression | Required result |
| --- | --- | --- | --- |
| A0 | off | off | Guest Packet Attack baseline and known outcome |
| A1 | on | off | Visual/state match; no guest draw loss |
| A2 | on | Packet Attack only | Matching scene, guest allowed draws absent |
| A3 | on | A2 + stale generation injection | One-frame fallback, lease released, guest resumes |
| A4 | on | A2 + result write injection | Immediate passthrough; result screen correct |
| A5 | on | A2 + exit/re-enter | New generation required; no stale suppression |
| A6 | on | A2, navigate title/story/menu | Zero Packet Attack suppression hits |
| A7 | on | A2 + transfer trace | Transfer/resolve modes and counts unchanged |
| A8 | on | A2 + forced unknown draw identity | Unknown draw executes, ticket revoked |
| A9 | on | A2 + app background/resume | No suppression without fresh shadow frame |

### Hard acceptance gates

1. `HLEIG-SCENE` shows the expected lease generation and gameplay phase.
2. Every `HLEIG-SUPPRESS` hit contains the exact scene key, generation,
   resource epoch and draw identity.
3. No suppression hit occurs outside `PacketAttack/*.tur`.
4. Menu, title, cinematic, result and story log windows have zero hits.
5. Transfer/resolve counts and transfer modes match A1 within agreed noise.
6. `HLEIG-PRESENT` continues for every frame; no skipped swap.
7. Unknown/stale injection presents a valid prior frame and resumes guest draw
   on the next frame.
8. Packet Attack success, failure, retry and script return match A0.
9. Host scene p95 frame time is at most 33.3 ms over a fixed 30-second run.
10. Guest logic tick rate does not regress relative to A1.
11. No shader/pipeline placeholder frame is presented as a validated shadow
    frame.
12. Default-property run remains on the untouched guest path.

## Open questions

- What exact Packet Attack lifecycle values authorize `Gameplay` versus
  `Result` and `Exit`?
- Which render target keys belong to the board, HUD, post effects and final
  composition for each `.tur` resource?
- Does Packet Attack use occlusion queries, memexport, or guest-visible depth
  results during gameplay?
- Which transfer modes are consumed by Packet Attack itself rather than the
  surrounding UI composition?
- Does the host presenter support a retained shadow frame compatible with the
  Android swapchain and virtual-controller overlay?

Until these are answered by a Packet Attack-specific identity/state capture,
suppression must remain off and every unknown draw must fall through to the
guest renderer.
