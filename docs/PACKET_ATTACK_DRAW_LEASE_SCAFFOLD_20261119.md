# Packet Attack draw lease scaffold - 2026-11-19

Runtime status: the statistics-only lease has been integrated and exercised on
the physical device. The measured node tuple uses `color_mask=0x00000007`;
exact campaign `.tur` identity remains a hard gate and suppression is still
absent. See
[`ANDROID_PACKET_DRAW_LEASE_RUNTIME_20261119.md`](ANDROID_PACKET_DRAW_LEASE_RUNTIME_20261119.md).

## Status and scope

This change adds a default-off, statistics-only lease from the verified Packet
Attack SHADOW scene to Vulkan `IssueDraw`. It does not suppress a draw, transfer,
resolve, copy, swap or present. It does not read or write guest state from the
Vulkan thread and does not modify `game/`.

The implementation was developed in isolated worktrees:

```text
project:
  C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-packet-draw-lease-20261119
  branch codex/packet-attack-draw-lease

SDK:
  C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_packet_draw_lease_20261119

SDK patch:
  patches/rexglue-android-packet-draw-lease-scaffold.patch
```

No ADB command or device run was used.

## Evidence

### Host scene and resource identity

- The Packet Attack post-update hook reads a bounded, validated snapshot and can
  now run for either SHADOW or draw-lease tracing:
  `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:142`,
  `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:205`.
- `sub_821495F8` is the generic file-open helper and receives the guest path in
  `r3`; see the generated function at
  `projects/ds_ignition/generated/default/ds_ignition_recomp.54.cpp:1734` and
  `docs/ANDROID_MOVIE_OPEN_TRACE_20261117.md:19`.
- The new open hook copies and normalizes that host-visible string before calling
  the original:
  `projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:220`.
- Only a path containing `PacketAttack/` and ending in `.tur` opens a lease.
  Startup bundles and unrelated `.tur` files are rejected:
  `projects/ds_ignition/src/host_scene_shadow.cpp:47`.

### Exact first candidate

The first allowlist entry is the known node-quad identity:

```text
VS        15F91B1AD2D45F81
PS        E8992BE7C75C54AA
primitive 4
indices   6
mask      00000001
```

Evidence:

- `docs/PC_GLYPH_ATLAS_RE_20261118.md:19`
- `analysis/android_packet_draw_identity_20261118.json:615`
- `docs/ANDROID_PACKET_SHADOW_AND_ATLAS_VERIFICATION_20261119.md:107`

The rejected UI-strip family
`03E356B7D9DAC2C5 / 2EE9A270D8F6DA5E` is deliberately absent.

This is a candidate observation target, not yet suppression authority. Android
has confirmed the packet pixel shader and atlas, but a complete per-level board
capture still needs to show that the full tuple is stable across levels and
phases.

### Assumptions still being tested

- A `.tur` open may overlap one or more updates from the previous scene. The
  lease records both events so the trace can establish their ordering; it does
  not assume that the first pairing is suppressible.
- Scene pointer identity is not a level-name lookup. The exact path and scene
  pair must be checked in the new generation logs.
- No validated gameplay/result phase value is published yet.

### Vulkan seam

The candidate is formed after `RenderTargetCache::Update` and
`LogDrawIdentity`, before pipeline configuration:

```text
SDK/src/gpu/xenos/vulkan/command_processor.cpp:3629
  RenderTargetCache::Update
SDK/src/gpu/xenos/vulkan/command_processor.cpp:3639
  build draw key
SDK/src/gpu/xenos/vulkan/command_processor.cpp:3665
  ObserveXenosGuestDrawLeaseCandidate
SDK/src/gpu/xenos/vulkan/command_processor.cpp:3670
  ConfigurePipeline
```

The read-only render-target getter is at
`SDK/src/gpu/xenos/vulkan/render_target_cache.h:113`.

The observer returns `void`. There is no boolean gate and no `return` in this
patch. All render-target ownership transfers, resolve clears, pipeline setup,
draw submission, swap and present remain on their original paths.

## Lease data

The project publishes:

```text
scene kind              PacketAttack
scene instance          scene pointer from the validated snapshot
generation              increments on .tur open and scene-instance change
scene sequence          latest SHADOW snapshot sequence
level path              exact PacketAttack/*.tur path
validity                500 ms
allowlist               first node-quad candidate
```

Project publication is implemented at
`projects/ds_ignition/src/host_scene_draw_lease.cpp:97`,
`projects/ds_ignition/src/host_scene_draw_lease.cpp:115`, and
`projects/ds_ignition/src/host_scene_draw_lease.cpp:132`.

The SDK schema and C ABI are at
`SDK/include/rex/gpu/xenos_guest_draw_lease.h:60` and
`SDK/include/rex/gpu/xenos_guest_draw_lease.h:99`.

The Vulkan driver is loaded dynamically by the existing app. The project
therefore resolves the lease C ABI from the already loaded
`librexgpu-xenos-vulkan.so`; it does not add a new link-time dependency or load
the driver early. A missing or incompatible ABI is a no-op and can be retried
until the driver is present.

## Properties

```text
debug.hleig.packet_draw_lease  0 = off, 1 = publish/evaluate candidate stats
debug.hleig.packet_shadow      0 = no JNI overlay, 1 = existing SHADOW overlay
```

Both default to `0` and are sampled once at process start.

`packet_draw_lease` no longer depends on `packet_shadow` for snapshot parsing.
This keeps the A/B comparison free of JNI overlay work. When SHADOW is also
enabled, the JNI publication remains unchanged
(`projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp:149`).

## Log behavior

SDK tag: `HLEIG-DRAWLEASE`

```text
lease published generation=... scene=... sequence=... allowlist=... path=...
candidate evaluated generation=... scene=... sequence=... evaluated=...
                    matches=... path=...
candidate match generation=... scene=... sequence=... evaluated=...
                matches=... path=...
lease expired generation=... scene=... sequence=... path=...
```

Counters reset only when a new generation becomes active. `evaluated` is
emitted on the first observed draw and every 1000 candidates; `match` is emitted
on the first match and every 100 matches. These logs are bounded diagnostics,
not a suppression signal.

## Verification performed

| Check | Result |
| --- | --- |
| SDK Android `rexgpu-xenos-vulkan` build | passed |
| Project Android `libmain.so` link | passed, AArch64 ELF64 |
| `test_host_scene_shadow` | passed |
| `guest_draw_lease_test` on Windows host | passed, `-Wall -Wextra -Werror` |
| Windows syntax check of project lease bridge | passed |
| SDK patch index-base apply check | passed |

The isolated SDK snapshot did not contain the project's pre-existing
`include/rex/gpu/frame_diagnostics.h` dependency. The build used the existing
header from `_tmp_rexglue_diag_20261118` as an external build input; it is not
part of this patch.

`libmain.so`:

```text
projects/ds_ignition/out/build/android-arm64-packet-draw-lease/libmain.so
bytes 19,110,360
```

The generated build is intentionally not part of the patch.

## ADB trace matrix

Do not run this matrix until a deliberate device session is authorized. Keep
the same level, scripted navigation, camera and input timing for A/B rows.

| Case | `packet_draw_lease` | `packet_shadow` | Required observation |
| --- | --- | --- | --- |
| L0 | 0 | 0 | No `HLEIG-DRAWLEASE`; guest path and present unchanged |
| L1 | 1 | 0 | Path/generation/evaluated logs; no SHADOW overlay required |
| L2 | 0 | 1 | Existing SHADOW logs only; no draw-lease logs |
| L3 | 1 | 1 | Lease `sequence` and SHADOW snapshot sequence correlate |
| L4 | 1 | 0 | Stable board: candidate evaluated count advances |
| L5 | 1 | 0 | Title/menu/story/result: no active Path A match |
| L6 | 1 | 0 | Re-enter/different level: new path and generation |
| L7 | 1 | 0 | Old ABI or missing driver: one warning, no crash |

Suggested bounded collection after a deliberate ADB authorization:

```powershell
adb shell setprop debug.hleig.packet_draw_lease 1
adb shell setprop debug.hleig.packet_shadow 0
adb logcat -c
adb logcat -v threadtime |
  Select-String 'HLEIG-DRAWLEASE|HLEIG-HOSTSCENE|HLEIG-DRAWID|HLEIG-VK'
```

For each case, record the `.tur` path, scene pointer, generation, snapshot
sequence, evaluated count, match count and screenshot. End with both properties
set to `0`.

## Acceptance for this scaffold

1. Default properties produce no lease publication.
2. A Packet Attack level open clears the previous lease and publishes a
   generation greater than the previous one for the validated path and scene
   instance.
3. Candidate evaluations occur only while a lease is active.
4. The node tuple either produces a match on the real board or produces an
   explicit miss result; absence is not treated as proof.
5. Menu, cinematic, title and story windows produce no Path A match.
6. Leaving/re-entering Packet Attack increments generation and never reuses a
   stale path/scene pair.
7. Build and runtime logs show no change to transfer, resolve, swap or present
   count attributable to this patch.
8. The SDK patch applies to the chosen SDK base without including unrelated local
   changes.

## Next gate, not included

Suppression remains disabled. Before adding a skip, the following evidence must
exist:

- complete Android per-level candidate capture;
- exact phase values that separate gameplay from result/exit;
- render-target ownership set for each draw family;
- validated SHADOW frame ticket and one-frame fallback;
- proof that no memexport, query or guest readback consumes a skipped draw.

Only then may `IssueDraw` turn `ObserveXenosGuestDrawLeaseCandidate` into a
separate `ShouldSuppress...` decision that returns `true` after render-target
update. This patch intentionally provides no path that can stop a draw.
