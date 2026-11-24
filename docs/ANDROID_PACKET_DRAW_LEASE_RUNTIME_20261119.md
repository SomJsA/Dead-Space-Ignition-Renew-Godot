# Packet Attack draw lease runtime checkpoint (2026-11-19)

## Status

The Vulkan draw-lease scaffold is integrated, default-off and statistics-only.
It never returns false from `IssueDraw`, never skips a draw and does not affect
transfer, resolve, swapchain or present.

Two device facts are now established:

1. The verified node-quad tuple uses `color_mask=0x00000007`, not `0x1`.
2. Scene class alone is not level identity. The current save can expose the
   same trail-scene class while the script state still names Software Hack.

The exact `PacketAttack\Hack_*.tur` path is not yet accepted as a lease in the
current save. Guest path identity remains a hard gate; `unknown_path=1` exists
only for statistics and must remain off by default.

## Integrated identity inputs

The host snapshot now reads:

```text
scene
scene class table
manager = scene+0x434
container = manager+0x71C0
container reverse link = container+0x440
level object candidate = container+0x474
level flag = container+0x492
level parameters = container+0x4D4 / +0x4D8
PAAssets catalog = container+0x47C
owned staged path = container+0x574
global script path = [0x8267CD48]+0x14 then +0x3BC
```

The global script path currently reports:

```text
SoftwareHack\Hack_1_1.hack
```

while the trail scene is active. Therefore the lease is not activated from the
scene class alone. The current save and navigation order must be resolved to a
campaign `PacketAttack\Hack_1_2.tur` state before draw suppression can be
considered.

The container relation is stable in the observed scene:

```text
container           BB76B260
container+0x440     BBA4A400
manager              BBA4A400
```

`container+0x474` is `3F800000` in this state, so it is not a mapped level
object. The parser records it but does not dereference it.

## Corrected node tuple

The complete measured tuple is:

```text
VS         15F91B1AD2D45F81
PS         E8992BE7C75C54AA
primitive  4
indices    6
color mask 00000007
```

The old `color_mask=1` produced zero matches. With `0x7`, the statistics-only
lease observed matches on the active board.

Device match evidence from the 15-second run:

| Metric | Value |
| --- | ---: |
| Candidate-evaluation log batches | 23 |
| Candidate-match log batches | 4 |
| Maximum observed evaluated count in one active window | 13,000 |
| Maximum observed match count in one active window | 168 |
| Present API p50 | 438,819 us |
| Present API p95 | 768,528 us |
| Present interval p50 | 460 ms |
| Present interval p95 | 845 ms |
| Script rate p50 | 30.54 Hz |

This run used `unknown_path=1` solely to measure the tuple while exact level
identity was unresolved. It is not a suppression authorization.

## SDK seam

The observer runs after `RenderTargetCache::Update` and
`LogDrawIdentity`, before `ConfigurePipeline`. It builds a draw key from shader
hashes, primitive, index count, color mask, depth control, render-pass key and
render-target keys, then calls:

```text
ObserveXenosGuestDrawLeaseCandidate(key)
```

The observer returns `void`. There is no skip branch in `IssueDraw`.

## Properties

All properties default to `0`:

```text
debug.hleig.packet_shadow
debug.hleig.packet_draw_lease
debug.hleig.packet_draw_lease_unknown_path
debug.hleig.draw_identity
```

`packet_draw_lease=1` publishes statistics only when a validated path or the
explicit `unknown_path=1` diagnostic fallback is present.

## Evidence

- Match-run log:
  `analysis/android_packet_draw_lease_match_20261119.logcat.txt`
  - 14,600 bytes
  - SHA-256 `B33E27184C8536A0890B73CA2011F501B2203FF22CD53B2DECB3C8C0966A3B52`
- Match-run capture:
  `analysis/android_packet_draw_lease_match_20261119.png`
  - 1,915,683 bytes
  - SHA-256 `B53FBA5B6FF3395776602560DC98E85661BB633E4337AA3F33E67D5EB2BFFE76`
- Review-sized capture:
  `analysis/android_packet_draw_lease_match_20261119_small.jpg`
  - SHA-256 `5D75378D5C0FA78B4B2EE6E3F034552A8CE8AF397E933861F990C06E4C291BA0`
- Structured summary:
  `analysis/android_packet_draw_lease_match_20261119.summary.json`
- Node tuple evidence:
  `analysis/android_packet_node_draw_identity_20261119.txt`
  - 767 bytes
  - SHA-256 `E702B9314703DAED827EA17C51CAFFEAF63B0D7FEA271C27A4E195985A3B2C93`

The at-the-time APK was
`F4052412888F4E1D7CB957B8690B23F7BA9ADDD102A78697746837257AE9D014`;
the runtime was
`30807241C4F4ABF317E992FE74E2C2DEF728404DC85D5234E9B97B3D3FB3BB82`.

The process was force-stopped and the display returned to sleep after each
device run.

## Verification

```text
native Packet Attack snapshot tests   passed
guest draw lease ABI tests            passed
Android SDK Vulkan build              passed
Android libmain build                 passed
Android JVM tests                     passed
Gradle assembleDebug                  passed
draw suppression                      absent
game/ modification                    none
```

## Next gate

1. Reach the exact campaign PacketAttack script state and verify
   `PacketAttack\Hack_1_2.tur` through the global script path or staged path.
2. Require a mapped persistent level object before allowing suppression.
3. Correlate scene, manager, container, path, level object and phase in one
   observation window.
4. Only then add a separate default-off suppression decision with immediate
   guest fallback. Keep transfer, resolve and present untouched.
