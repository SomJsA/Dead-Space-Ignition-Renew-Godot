# Android Packet Attack 30 FPS structural audit

Date: 2026-11-19 (Asia/Hong_Kong)

## Scope

This is a source-and-capture audit. No Android device command was run, no file
under `game/` was accessed, and no gameplay/render state was changed.

Inputs:

- `analysis/android_packet_draw_identity_20261118.txt`, 4,531,617 bytes,
  SHA-256 `4B5F1B5AE266948B0633AA6F2B6E11A022F4CADE57897BFA8B63F56A5C0067A8`;
- `analysis/android_packet_draw_identity_20261118.json`, 26,908 bytes,
  SHA-256 `241BB064433174C8ED1E041FDF8594DD649EA851B455727C459B39F39B05B966`;
- `analysis/pc_packetattack_all_draws_summary_20261118.json`;
- `analysis/pc_packetattack_all_draws_20261118.log`;
- `docs/ANDROID_GPU_WAIT_AND_PACKET_BASELINE_20261118.md`;
- current repository source and the read-only ReXGlue snapshot at
  `C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_combo_20261118`.

## Measured split

Packet Attack already has the required logic cadence:

- `RuntimeScriptProbeTick()` reported repeated 28-32 dispatches/s, including
  `rate_hz=30.3` windows;
- consecutive guest presents were commonly 0.7-0.9 seconds apart, with
  `vkQueuePresentKHR` commonly occupying 720-900 ms.

Therefore the missing 30 FPS is rendering/presentation structure, not the
Packet Attack gameplay tick. See
[`ANDROID_GPU_WAIT_AND_PACKET_BASELINE_20261118.md:81`](ANDROID_GPU_WAIT_AND_PACKET_BASELINE_20261118.md).

## Android draw table

The identity capture contains 15,478 draws, 1,242 transfer records and 309
resolve records. Segmentation at `HLEIG-VK present` boundaries shows eight
full-scene windows and eight intervening tiny two-draw windows.

Per full-scene window:

| Measure | Average | Minimum | Maximum |
| --- | ---: | ---: | ---: |
| Draw records | 1,754.1 | 1,439 | 1,921 |
| Transfer records | 143.5 | 128 | 148 |
| Resolve records | 36.75 | 33 | 38 |

The draw identity probe records logical transfers before the existing dead
stencil suppression decision, so the transfer counts are not exact executed
draw counts.

### Repeated draw families

Across the eight full-scene windows:

| Average/frame | Total | VS | PS | Primitive/indices | Render target |
| ---: | ---: | --- | --- | --- | --- |
| 454.0 | 3,632 | `3291EB6B17552818` | `5FFE2B7BA8E3093F` | 4 / 78 | depth `00688300...`, color `00088000...` |
| 414.6 | 3,317 | `E249929DCADB4D8F` | `202C375F8559CCE8` | 4 / 6 | same 1280-wide pair |
| 168.0 | 1,344 | `B6C9863F710683EC` | `NULL` | 1 / 1 | color-only `000...` |
| 156.0 | 1,248 | `9830A538530FABD7` | `74A6809AF68DCF27` | 4 / 6 | same 1280-wide pair |
| 91.5 | 732 | `5F2340B14E44E60A` | `3222945D337B8737` | 4 / 6 | same 1280-wide pair |
| 90.0 | 720 | `978E33F4BF2A4F06` | `91FBF79958B949AB` | 4 / 6 | 640-wide pair |
| 76.5 | 612 | `B821D98C5AF0BB19` | `468FD9C4D41A5343` | 4 / 78 | 640-wide pair |

The top two families alone account for about half of all full-frame draw
submissions. They repeat the same shader and render-target tuple, but the
Android identity does not contain vertex/index-buffer contents, shader
constants, blend state or the material instance. The PC table shows the
`3291.../5FFE...` identity alternating between two textures:

- `0BAC8000`, 512x128, 920 occurrences;
- `0BB00000`, 1024x512, 230 occurrences.

Those are distinct glyph/background batches, not safe duplicate submissions.
The `E249...` family likewise remains a repeated sprite/line-style state tuple
without payload identity.

### Transfer table

| Average/frame | Total | Mode |
| ---: | ---: | --- |
| 37.6 | 301 | 3, depth to color |
| 24.9 | 199 | 1, color to color |
| 22.5 | 180 | 5, depth to stencil bit |
| 17.1 | 137 | 0, color to depth |
| 17.1 | 137 | 4, color to stencil bit |
| 14.8 | 118 | 2, depth to depth |
| 5.8 | 46 | 9, host-depth-copy to depth |
| 3.8 | 30 | 7, depth and host depth to depth |

The common `mode 0` and `mode 4` records use the same source/destination but
write different aspects. The common `mode 2` and `mode 5` records are the same
kind of depth/stencil pair. They are paired ownership operations, not
duplicated work that can be removed by shader hash alone.

## Safety classification

### A. Safe standalone candidate: zero-output point family

`B6C9863F710683EC/NULL` is the only repeated family that can be reduced without
a host-owned Packet Attack frame:

- 168 calls per full frame, about 9.6% of draw submissions;
- primitive is point list;
- one index/vertex;
- no pixel shader;
- color mask zero;
- depth and stencil disabled;
- no texture bindings in the PC capture.

A Vulkan draw with those properties has no render side effect only if:

- the vertex shader has no memexport;
- no guest occlusion query is active.

The experiment patch therefore checks both conditions at the existing
post-`RenderTargetCache::Update` draw seam. It is default-off and preserves PM4
parsing, ownership transfers, resolves and present.

This family is cheap per draw and its removal is not expected to reach 30 FPS
alone. It is a low-risk structural cleanup and measurement of command/dispatch
overhead.

### B. Visible board families: host-takeover only

The `3291...`, `E249...`, `9830...`, `5F234...`, `978E...` and `B821...`
families are not safe duplicate-drop targets. Even when the full identity tuple
repeats, one or more of the following is unknown:

- vertex/index payload;
- shader constants;
- blend state;
- depth/stencil accumulation;
- render-target history;
- query/memexport effects.

They can be suppressed only after a complete Packet Attack shadow frame is
valid and the lease identity matches, as described in
[`PACKET_ATTACK_RENDER_SUPPRESSION_AUDIT_20261118.md:295`](PACKET_ATTACK_RENDER_SUPPRESSION_AUDIT_20261118.md).

### C. Transfers: no standalone global or tuple-based deduplication

There are no consecutive byte-identical transfer records within a frame.
Removing a transfer because another transfer with the same mode/source/
destination appeared earlier would ignore render-target writes between them.
Do not ship:

- global transfer skip;
- selective stencil-mask removal;
- arbitrary same-render-target transfer removal;
- deduplication keyed only by transfer mode and RenderTargetKey.

The existing dead-stencil rule remains valid for the exact full-screen
depth/stencil overwrite draw. Transfers inside a Packet Attack lease may be
suppressed only when the host owns the complete leased render target and the
lease/resource epoch is still valid.

## Default-off implementation order

### 1. Zero-output point experiment

Artifact:
`patches/rexglue-android-packet-no-output-point-probe.patch`.

Property:

```text
debug.hleig.packet_no_output_points=1
```

Default and rollback are `0`. The property is read once per process.

Predicate:

```text
VS hash             = B6C9863F710683EC
primitive          = point list
index count        = 1
pixel shader       = NULL
color mask         = 0
depth/stencil      = disabled
vertex memexport   = false
active query       = false
render pass key    = 00000008
```

The skip executes after `RenderTargetCache::Update` and draw logging, and
before pipeline configuration. It returns `true`; it never aborts PM4 parsing
or skips transfer/resolve/present.

### 2. Payload/effect identity probe

Before extending draw deduplication, extend the dormant identity record with:

```text
vertex/index buffer content hash
shader constant hash
blend state
vertex/pixel memexport flags
active occlusion query flag
```

This is required because the current identity is not a payload identity.
Without it, “same family” cannot be called “same draw.”

### 3. Packet Attack host-owned frame lease

After the shadow snapshot and parser are validated:

1. publish an immutable Packet Attack frame ticket;
2. require exact `.tur` path, scene generation, gameplay phase and resource
   epoch;
3. suppress only the captured Packet Attack family allowlist;
4. keep all unknown draws on the guest path;
5. retain `IssueSwap` and a complete fallback frame.

This is the only measured route that can remove the large board families
without guessing that repeated state means duplicate work.

### 4. Lease-internal transfer reduction

Only after the host frame owns every dependent render target:

- suppress transfers whose source and destination are both inside the lease;
- retain transfers touching guest output or unresolved aliases;
- retain all transfers for result/exit/stale tickets;
- log exact mode/source/destination/tile ranges on both hit and fallback.

No transfer reduction belongs in the first zero-output point patch.

## A/B measurement plan

Use the same Packet Attack board, camera, tutorial step and input script.

For each build:

1. warm for 20 seconds on the named board;
2. run 120 seconds, three alternating A/B pairs;
3. record `RuntimeScriptProbeTick()` rate;
4. record frame p50/p95, present API p50/p95 and max present;
5. record draw, transfer and resolve counts;
6. hash matching gameplay screenshots;
7. verify touch action acknowledgement and the same tutorial/phase result.

Immediate point-family acceptance:

- script rate remains 28-32 Hz;
- visual output and input behavior are unchanged;
- present p50 or p95 improves by at least 5%;
- no transfer/resolve count regression;
- if improvement is below noise, keep the property off.

Host-renderer acceptance remains the existing harder gate: Packet Attack
host-frame p95 at most 33.3 ms, zero guest draws for the leased board, and
guest-authoritative success/failure/retry behavior.

## Build validation

The experiment patch was applied after the existing Android texture and draw
identity patches and the `rexgpu-xenos-vulkan` ARM64 target rebuilt
successfully.

The staged Android runtime is:

| Item | Value |
| --- | --- |
| `librexgpu-xenos-vulkan.so` bytes | 52,953,512 |
| SHA-256 | `5A98BBFFEC6C7EE7E5165D2BFECDBBA669D8BA674DA7DFE7B779AD037600741D` |
| Required strings | `HLEIG-DRAWID`, `HLEIG-TEXBIND`, `debug.hleig.packet_no_output_points` |

The property remains `0` by default. Device A/B measured no 5% improvement on
present API p50/p95 or present interval, and the property-1 capture showed
large static-noise corruption. The experiment is rejected and remains
disabled. See
[`ANDROID_PACKET_POINT_PROBE_AB_20261119.md`](ANDROID_PACKET_POINT_PROBE_AB_20261119.md).

## Rollback

Runtime:

```powershell
adb shell setprop debug.hleig.packet_no_output_points 0
```

Source:

```powershell
git apply --reverse patches/rexglue-android-packet-no-output-point-probe.patch
```

No rollback requires a save migration or `game/` change.

## Explicitly rejected

- yield or wait-backoff changes as the Packet Attack fix;
- one-shader replacement;
- global transfer skip;
- dropping repeated top families by shader/RT identity alone;
- dropping `mode 4/5` without checking the paired depth/stencil aspect;
- suppressing result, exit, script transition or `IssueSwap`.

