# Packet Attack glyph local-fix reverse engineering

Date: 2026-11-19 (Asia/Hong_Kong)

Status: read-only analysis. No tablet or PC foreground session was used. No
file under `game/` was modified. This document does not modify the
black-frame/present path and does not promote a texture replacement.

## Decision summary

The node glyph draw and its runtime atlas are now identified, but the exact
UV rectangle and selected mip level are not. A local replacement is therefore
not authorized yet.

Confirmed draw identity:

```text
VS             15F91B1AD2D45F81
PS             E8992BE7C75C54AA
primitive      4 (triangle list)
indices        6
host vertices  6
fetch slot     0
```

Confirmed atlas identity:

```text
PC guest base          0x0BAB8000
Android guest physical 0x0C8C7000
logical size           128x128
format                 20 (0x14, k_DXT5)
pitch                  128 texels (raw key pitch 4 x 32)
endianness             1 (k8in16)
tiled                  1
packed mips            1
mip max level          7 (8 levels)
base extent            16,384 bytes
base SHA-256           4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399
```

The old UV capture is negative evidence only. It matched the wrong shader and
the wrong atlas:

```text
VS 03E356B7D9DAC2C5
PS 2EE9A270D8F6DA5E
atlas 0x0BEF5000, 1024x1024 k_DXT2_3
```

Every record in `analysis/pc_packetattack_glyph_uv_records_20261118.txt`
belongs to that horizontal UI-strip family. It must not be used to derive the
node block rectangle.

## 1. Why this is the node draw

The PC all-draw window contains 4,847 draw records. The
`15F91B1AD2D45F81 / E8992BE7C75C54AA` tuple occurs 30 times, with one six-index
triangle-list quad and one binding per occurrence. The board screenshot shows
approximately 30 cyan/green flower nodes. No transfer, resolve, present or
render-target operation is involved in this identity.

Evidence:

| Artifact | Observation |
| --- | --- |
| `analysis/pc_packetattack_glyph_checkpoint_20261118.json` | 30 uses, six indices, binding `0x0BAB8000` |
| `analysis/pc_packetattack_all_draws_summary_20261118.json` | 30-use shader pair and texture frequency |
| `analysis/pc_glyph_capture3_20261118.jpg` | Board with approximately 30 flower nodes |
| `analysis/pc_packetattack_glyph_atlas_0BAB8000_20261118.jpg` | Decoded mask and board-node crop |
| `analysis/android_packet_draw_identity_20261118.json` | Android sees the same shader pair |
| `analysis/android_packet_texbind_entry_20261118.txt` | Pixel shader `E8992BE7C75C54AA` binds 128x128 DXT5 at `0x0C8C7000` |

Android reports two draw identities sharing vertex shader `15F91B1AD2D45F81`:

| Pixel shader | Occurrences in sampled log | Interpretation |
| --- | ---: | --- |
| `E8992BE7C75C54AA` | 112 | Node glyph pass and the local-fix target |
| `C89F5709C3382777` | 96 | Related pass; not yet proven to share the same texture or tint path |

The Android node tuple uses color mask `0x00000007`, while the PC capture
reports `0x00000001`. Color mask is therefore a useful validation field but
not a portable draw identity.

## 2. Texture key and logical page

The complete measured metadata is:

| Field | PC | Android |
| --- | --- | --- |
| Guest address | `0x0BAB8000` | `0x0C8C7000` |
| Base bytes | 16,384 | 16,384 |
| Width x height | 128x128 | 128x128 |
| Format | `20 / 0x14 / k_DXT5` | `20 / 0x14 / k_DXT5` |
| Pitch | 128 texels | 128 texels |
| Raw key pitch | 4 | 4 |
| Endianness | `1 / k8in16` | `1 / k8in16` |
| Tiled | true | true |
| Packed mips | true | true |
| Mip max level | 7 | 7 |
| Array/depth | 1 | 1 |
| Dimension | `1 / k2DOrStacked` | `1 / k2DOrStacked` |
| Base blocks | `32x32x1` | `32x32x1` |
| Base bytes | 16,384 | 16,384 |
| Mip extent reported by key | 49,152 | not logged |
| PC mip page | `0x0BABC000` | not logged |
| Host swizzle | `0x00000688` | `0x00000688` |

The PC and Android 16 KiB base pages are byte-identical:

```text
4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399
```

Bounded Android full-page capture:

```text
base  [0x0000, 0x4000)  SHA-256 4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399
mips  [0x4000, 0x10000) SHA-256 6F32ED51EAF64DA518686E710AB622FD07FFD9386B09092EBB1D3516D5E1B3FA
whole [0x0000, 0x10000) SHA-256 5EF2D52FDC7B59380688D7897800B667D345023D8FC07ACD0EAFF9F621C64BC7
```

The key's 49,152-byte mip extent must not be treated as a tightly packed DDS
mip chain. The observed allocation is 64 KiB including the 16 KiB base page.
Any replacement must preserve the Xenos address layout and the exact selected
mip subresources.

### Is the base page in `PAAssets.gpu`?

The exact 16 KiB base page is not present verbatim in `PAAssets.gpu`,
`PAAssets_EN.gpu`, or other raw non-BIK files under the verified tree. The
runtime page is deterministic across PC and Android, but its raw source cannot
be identified by a direct byte search. It may be decoded, unpacked or
constructed during resource loading. Do not key the override only to a file
offset in `PAAssets.gpu`.

## 3. Shader proof for the vertex format and UV source

The captured vertex shader disassembly is:

```text
vfetch_full r4.xyz1, r0.x, vf0, DataFormat=FMT_32_32_32_FLOAT, Stride=6
vfetch_mini r1.xyz_, Offset=3, DataFormat=FMT_2_10_10_10, Signed=true
vfetch_mini r2.zyxw, Offset=4, DataFormat=FMT_8_8_8_8
vfetch_mini r0._yx_, Offset=5, DataFormat=FMT_16_16_FLOAT, Signed=true
max o1.xy__, r0.yxxx, r0.yxxx
```

The pixel shader is:

```text
tfetch2D r1, r1.xy, tf0
mul r1.xyz_, r1.xyzz, c0.yyyy
maxs r1._, r1.ww
mul oC0.xyz_, r1.xyzz, r2.xyzz
muls_prev oC0.___w, r2.w
```

The resulting vertex layout is:

| Byte offset | Shader fetch | Meaning |
| ---: | --- | --- |
| `0..11` | `vf0`, offset 0, `FMT_32_32_32_FLOAT` | position xyz |
| `12..15` | `vf0`, offset 3, `FMT_2_10_10_10` | packed signed attribute |
| `16..19` | `vf0`, offset 4, `FMT_8_8_8_8` | vertex color |
| `20..23` | `vf0`, offset 5, `FMT_16_16_FLOAT` | two half-float UV components |

The UV pair reaches `o1.xy` and is consumed by `tfetch2D ... tf0`. The texture
supplies both RGB and alpha; `c0.y` and the vertex color modulate the result.
A local replacement must therefore preserve the symbol's RGB, alpha, tint and
blend behavior, not only a binary alpha mask.

### Why the old capture missed it

`patches/rexglue-xenos-glyph-uv-capture.patch`:

- filters `vertex_shader == 03E356B7D9DAC2C5`;
- filters index count 4;
- requires texture base `0x0BEF5000`;
- reads U from byte 8 and V from byte 16 of a 24-byte vertex.

For the real node shader, U and V are two half floats at bytes 20 and 22.
Byte 16 is vertex color. The existing UV records are valid for the UI-strip
draw but cannot identify the node corners.

## 4. Atlas support and candidate block rectangle

Decoding the captured base page with the project's Xenos BC3 block-address
function gives:

```text
nonzero alpha pixels       8,795 / 16,384
alpha > 0 pixel bounds     x=4..123, y=4..123 inclusive
alpha > 0 block bounds     x=1..30, y=1..30 inclusive
half-open pixel rect       [4, 4, 124, 124)
half-open block rect       [1, 1, 31, 31)
```

The page has a four-texel transparent border around the visible flower. This
supports two possible UV conventions:

```text
A. full quad:       (0.0, 0.0) .. (1.0, 1.0)
B. content-tight:   (0.03125, 0.03125) .. (0.96875, 0.96875)
```

Neither convention is authorized. The support rectangle describes where the
mask exists, not what vertices the game submitted. The exact four corners must
come from the corrected vertex capture.

## 5. Mip and sampler evidence

The texture key proves that eight mip levels exist. It does not prove which
mip is sampled on screen.

This distinction is critical:

- the node appears smaller than the 128x128 source mask in the board view;
- a plausible minified path can select mip 1 or later;
- changing only mip 0 can therefore produce no visible improvement;
- changing only the base page while retaining old mips can improve one camera
  distance or device UI scale while leaving others unchanged;
- the final override must know `mip_min_level`, `mip_max_level`, LOD bias and
  the actual selected level, not just `mip_max_level=7`.

The current draw-binding evidence has no sampler fetch-constant dump. The next
capture must record, for `tf0`:

```text
min/mag/mip filters
mip_min_level
mip_max_level
lod_bias
anisotropy
the computed level for every captured node vertex/fragment footprint
```

## 6. PS3 page comparison

The PS3 `paassets.gpu + 0x440000` page is 2048x2048 DXT5, but the documented
cyan and green tri-lobe sources are only 43x42 and 41x41 pixels. No larger
duplicate was found in that page. The broad Xbox BC2 page search also found no
shape reaching the 0.70 identity threshold; the best neutral candidate was
0.496.

The confirmed runtime atlas is instead a 128x128 DXT5 page with a 120x120
visible region and a distinct byte hash. Therefore:

- do not copy the 4 MiB PS3 page;
- do not substitute the 1024x1024 `0x0BEF5000` UI atlas;
- do not treat the similarly colored PS3 crop as a higher-resolution copy of
  the runtime mask without a shape and alpha comparison;
- do not use the old `0x240000` "icon family" page merely because it is a
  Packet Attack asset.

A PS3 subresource transplant is not the recommended first candidate. The
available PS3 source is no denser than the visible Xbox mask and its identity
is not proven.

## 7. Candidate A: guarded local BC3 block patch

This is the smallest implementation that can answer whether the glyph can be
improved without changing the shader or render pass.

### Appearance

1. Reconstruct the flower from the captured base page using a topology-aware
   vector or signed-distance conversion.
2. Supersample at 512x512 or 1024x1024.
3. Preserve the existing tint and use the captured RGB/alpha relationship.
4. Encode only the mapped BC3 block rectangle for the selected mip/layer.
5. Leave all unrelated blocks and, unless explicitly rebuilt, all untouched
   mip levels byte-identical.

### Required manifest identity

```text
schema                  packet_attack_glyph_patch/v1
target logical size     128x128
target format           k_DXT5 (0x14)
target endianness       k8in16
target tiled            true
target packed mips      true
base page SHA-256       4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399
draw VS                 15F91B1AD2D45F81
draw PS                 E8992BE7C75C54AA
draw primitive          4
draw indices            6
texture fetch slot      0
level path              exact PacketAttack\\Hack_*.tur or PacketAttack/*.tur
UV corners              captured, not yet available
block rect              captured UV mapped to BC3 blocks
mip/layer               captured sampler result, not guessed
replacement SHA-256     same for every run
```

Guest base must be recorded as a diagnostic, but it must not be the sole
identity because Android and PC allocate different addresses.

### Runtime seam

Prefer a host texture-resource substitution after the guest key has been
validated and translated. This avoids mutating guest physical memory and makes
disable/restart rollback immediate. The existing file-based
`xenos_texture_overrides/xenos_<base>_<size>.bin` hook is a whole-base-page
mechanism and is not acceptable for this glyph.

If a physical-memory experiment is used for PC-only diagnosis, it must:

- copy only the exact block range;
- preserve all bytes outside the range;
- validate the original page hash before writing;
- record the physical block offsets from the standard Xenos address function;
- be disabled by default and never loaded from `game/`.

### Rollback

Rollback is satisfied when all of the following are true:

1. The manifest is absent or the property is off.
2. The original 16 KiB base hash and 49,152-byte mip hash match.
3. The draw key and exact campaign `.tur` identity still match.
4. Cold restart produces the baseline screenshot without an injected texture
   log line.

## 8. Candidate B: programmatic reconstruction

This path generates a host texture from a deterministic vector/SDF description
instead of encoding an in-memory byte patch.

It is the stronger long-term option because it can generate a coherent mip
chain and preserve platform-independent quality. It is also more invasive:
the host cache must replace only the validated DXT5 resource after guest
translation, while keeping the original sampler, binding, render pass and
guest code untouched.

Recommended generated data:

```text
base resolution       512x512 or 1024x1024 RGBA
visible geometry      three petals, central ring, four-texel margin contract
tint                   not baked; shader/vertex modulation remains authoritative
alpha                 thresholded and distance-filtered, not a hard binary edge
mips                  generated from the same high-resolution mask
BC encoding           BC3, then Xenos tiling/endian conversion
```

The generator must retain the source vector, rasterized RGBA reference,
encoded BC3 reference, Xenos block mapping and resulting hashes. A change to
the inferred center, petal curvature or hole radius must create a new manifest
revision rather than silently replacing the old one.

### Comparison

| Property | A: local BC3 block patch | B: procedural resource |
| --- | --- | --- |
| Blast radius | small block range or one mip | one validated host texture resource |
| Rollback | remove manifest / property | disable resource replacement |
| Mip quality | weak unless all used mips rebuilt | coherent by construction |
| Guest memory mutation | avoidable | avoidable |
| Implementation risk | lower | higher |
| Visual ceiling | limited by patch scope and BC3 | higher |
| Best use | PC proof of concept | Android/PC production path after capture |

Recommended sequence:

1. Correct and validate the UV/sampler capture.
2. Run Candidate A with a procedurally generated source, not the PS3 page.
3. Promote Candidate B only if A proves that mip selection or the host upload
   seam needs a full resource replacement.

## 9. Acceptance gates

No patch should be enabled until the capture gate passes:

| Gate | Required evidence |
| --- | --- |
| Draw identity | exact VS/PS/primitive/index count and texture fetch slot |
| Level identity | exact `PacketAttack\\Hack_*.tur` path and active scene generation |
| Texture identity | 128x128, DXT5, k8in16, tiled, packed mips, base hash |
| UV identity | four corners for both triangles and all six vertices |
| Vertex identity | 24-byte stride, UV at byte 20, color at byte 16 |
| Mip identity | sampler min/max LOD and actual level used on screen |
| Source identity | generated source hash and matching block rectangle |
| Fallback | unknown path/scene/key/UV => no patch and untouched guest draw |

Visual acceptance should use the same save, level, camera and node selection:

1. Capture baseline and patched screenshots before any gameplay input.
2. Crop every visible flower node and compare against the original.
3. Require unchanged node position, color, alpha silhouette and central hole.
4. Require improved edge transition or OCR/rosette readability at the native
   output resolution.
5. Verify non-node regions are pixel-identical outside a tight antialiasing
   tolerance.
6. Verify the same node is not sharper only because the camera or mip changed.

Hash acceptance:

```text
original base page hash        unchanged before patch application
patched base page hash         expected manifest hash
bytes outside block rect       exactly equal
untouched mip subresources     exactly equal
generated BC3 block hash       reproducible
rollback after restart         original hashes restored
```

The present mix of `0x00000001` and `0x00000007` color masks means the
acceptance test must compare the full tuple and texture key, not a color mask
alone.

## 10. Missing runtime evidence

The following are unresolved and block promotion:

- exact four UV corners for `15F91B1AD2D45F81`;
- vertex fetch base, extent, endian and all six 24-byte vertex records;
- exact index values and the two-triangle winding;
- the actual texture fetch sampler state for `tf0`;
- actual selected mip/LOD at the board camera distance on PC and Android;
- whether the `C89F5709C3382777` related pass consumes the same atlas or a
  different page;
- the source mechanism that creates the 16 KiB page at runtime;
- exact campaign level identity attached to this capture, rather than merely
  a visually similar board;
- whether alpha test/blending or an additional glow pass is responsible for
  part of the perceived softness.

## 11. Evidence inventory

| Artifact | SHA-256 or role |
| --- | --- |
| `analysis/pc_packetattack_all_draws_20261118.log` | `49B45EE4E6AD01DB85066BC470C264282AB79211DB3874E75C655E1B1C4843EA` |
| `analysis/pc_packetattack_all_draws_summary_20261118.json` | `CC362B2EC2FDEBB9D3E57429C9AF4FF1DFC60FC19CB44EE89387FC21DC0CE2FE` |
| `analysis/pc_packetattack_glyph_checkpoint_20261118.json` | `6EE634267EA8BDA8DD956A4F60EAB4403CDB1EC8697A426DBE5020AB851E5EB7` |
| `analysis/pc_glyph_capture3_20261118.jpg` | `0ED8555696897478039A74A364B1E6EF68663FF974CFD6F86A4585588F3D946C` |
| `analysis/pc_packetattack_glyph_atlas_0BAB8000_20261118.jpg` | `40EB89C7D5FFEA41BF164BD60F0A954619EE92D8E70113784393914B8C1D3465` |
| `projects/ds_ignition/out/build/win-amd64-x64/Release/xenos_texture_dumps/xenos_0BAB8000_128x128_fmt14_16384.bin` | `4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399` |
| `analysis/android_packet_node_atlas_0C8C7000_guestphysical_20261118.bin` | same base hash as PC |
| `analysis/android_packet_node_atlas_0C8C7000_packed_mips_20261118.bin` | `5EF2D52FDC7B59380688D7897800B667D345023D8FC07ACD0EAFF9F621C64BC7` |
| `build/pc_glyph_tmp_20261118/analysis/pc_packetattack_shader_dump_20261118/shader_15F91B1AD2D45F81.ucode.vert` | `C374A79EBEBC96D3D2E10DD99595744FAF7A219082DDB9F336D319238787D6A3` |
| ... same directory, `shader_E8992BE7C75C54AA.ucode.frag` | `4006460C2EEBDC644C13DA81EAA366BE21F2318B5DD3048EDA4B35441C9561CD` |

The shader dumps are ignored build artifacts. The required instruction lines
are copied into this document so the conclusion remains reviewable without
the build directory.

## 12. Final recommendation

Do not generate a PS3-page override. Do not activate a texture override yet.

The next safe implementation is a default-off, hash-guarded capture patch that
correctly reads the `15F91B1A` vertex format, records the four UV corners and
sampler/mip state, and emits a manifest without changing the draw. Once that
capture is reviewed, implement Candidate A using a deterministic reconstructed
source and the smallest captured block range. Keep Candidate B as the
follow-up only if the captured sampler proves that a coherent replacement mip
chain is required.
