# PC Packet Attack glyph atlas RE - 2026-11-18

## Scope and guardrails

This document records the PC ReXGlue D3D12 investigation of the Packet Attack
node glyph. It is a recoverable checkpoint, not approval for a whole-page
texture replacement.

- Shared tree remained on `main` at checkpoint `70cce00`.
- `game/` was not modified.
- No Android device or tablet was used.
- No whole-page PS3 texture was copied or promoted.
- Visualization used a normal 3840x2160 window and the process was closed
  after capture.
- PC temporary dumps were moved under ignored `build/pc_glyph_tmp_20261118/`.

## Corrected result

The actual Packet Attack node sprite draw is:

```text
VS: 15F91B1AD2D45F81
PS: E8992BE7C75C54AA
mask: 00000001
primitive: 4 (triangle list)
indices: 6
host vertices: 6
uses in the 4,847-record capture: 30
fetch slot: 0
guest base: 0x0BAB8000
```

The count of 30 uses matches the approximately 30 cyan/green node sprites in
the board screenshot. The 6-index triangle list is one two-triangle quad per
node.

The earlier `03E356B7D9DAC2C5` / `2EE9A270D8F6DA5E` observation is still useful
but is not the node draw. Its 1,268 four-index triangle strips sample horizontal
UI strips from `0x0BEF5000`; all captured V coordinates are zero. It must not be
used as the node-glyph replacement target.

## Actual atlas metadata

| Field | Value |
| --- | --- |
| Guest base | `0x0BAB8000` |
| Size | `128x128` |
| Xenos format | `20` (`0x14`, `k_DXT5`) |
| Base bytes | `16,384` |
| Pitch, logged texels | `128` |
| Raw key pitch | `4` 32-texel units |
| Endianness | `1` (`k8in16`) |
| Tiled | `1` |
| Packed mips | `1` |
| Mip max level | `7` |
| Mip levels | `8` |
| Mip page | `0x0BABC000` |
| Mips bytes | `49,152` |
| Array/depth | `1` |
| Dimension | `1` (`k2DOrStacked`) |
| Base blocks | `32x32x1` |
| Host swizzle | `0x00000688` |

Runtime base-page SHA-256:

```text
4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399
```

The atlas decodes as a small grey/white radio-flower mask with a central hole.
The shader supplies the cyan/green tint. This makes it the correct local
replacement target and explains why searching only saturated cyan/green source
pixels in `PAAssets.gpu` did not find the glyph.

## Excluded UI-strip binding

The high-frequency draw below was initially mistaken for the node glyph:

```text
VS: 03E356B7D9DAC2C5
PS: 2EE9A270D8F6DA5E
mask: 00000001
primitive: 6 (triangle strip)
indices: 4
uses: 1,268
guest base: 0x0BEF5000
size: 1024x1024
format: 19 (k_DXT2_3)
pitch: 1024 texels (raw key pitch 32)
endianness: 1 (k8in16)
tiled: 1
packed_mips: 0
mip max level: 0
array/depth: 1
base blocks: 256x256x1
base bytes: 1,048,576
mips bytes: 0
```

The UV hook recorded eight unique `fetch=95` rectangles from that draw. All
had constant V and horizontal U spans, for example:

```text
u=0.808593750..0.856445312 v=0
u=0.886718750..0.958984375 v=0
u=0.757812500..0.884765625 v=0
u=0.000000000..0.247070312 v=0
```

These strips are retained as negative evidence, not as a glyph atlas rectangle.

## Subresource status

The DXT5 atlas has a packed mip chain. The exact mip used by the on-screen node
size is not yet proven. The safe replacement target remains:

```text
guest base: 0x0BAB8000
array layer: 0
base mip: 0
format: k_DXT5
```

The exact node UV rectangle has not yet been captured from the `15F91B1A`
shader. A local override is therefore identified by page and format, but not
yet authorized for insertion.

## Reversible replacement candidate

Candidate A, local BC3 block patch:

- Decode the original `0x0BAB8000` base page and preserve its SHA-256.
- After UV/mip capture, replace only the BC3 4x4-block rectangle used by the
  node sprite in mip 0 / layer 0.
- Refuse unaligned rectangles and any rectangle crossing the mip or layer
  boundary.
- Roll back by deleting the local block-override plan and restoring the
  original 16 KiB base page.

Candidate B, procedural/supersampled glyph:

- Use the recovered radio-flower alpha mask and UV rectangle.
- Rebuild only the matching BC3 block range with a higher-resolution mask.
- Preserve the shader tint, alpha test, and mip path.
- Do not replace the full 128x128 atlas or the packed mip tail.

## Local replacement patch status

No local texture replacement patch is active. The previous file-based runtime
hook is a whole-base-page mechanism and must not be used for this atlas.

The next implementation must add a guarded manifest keyed by:

```text
base=0x0BAB8000
format=k_DXT5
mip=0
array=0
block_rect=<captured from the 15F91B1A node draw>
```

Until that rectangle is captured, the rollback condition is simply that no
override plan exists.

## Evidence

- [All-draw log](<../analysis/pc_packetattack_all_draws_20261118.log>)
- [Checkpoint JSON](<../analysis/pc_packetattack_glyph_checkpoint_20261118.json>)
- [Board screenshot](<../analysis/pc_glyph_uv3_screen_20261118.jpg>)
- [DXT5 atlas/node comparison](<../analysis/pc_packetattack_glyph_atlas_0BAB8000_20261118.jpg>)
- [All-draw summary](<../analysis/pc_packetattack_all_draws_summary_20261118.json>)
- [Excluded 0BEF atlas preview](<../analysis/pc_atlas_0BEF5000_full_20261118.jpg>)
- [Runtime 0BAB8000 texture key](<../projects/ds_ignition/out/build/win-amd64-x64/Release/xenos_texture_dumps/key_0BAB8000_128x128_fmt14_16384.txt>)

The runtime key is an ignored build artifact. Its contents are captured in the
checkpoint JSON.

Evidence hashes:

| Artifact | SHA-256 |
| --- | --- |
| DXT5 base page | `4B5F13B7730656E031E9202E82B416B61C233B0D610F91372C466DEA2ECA8399` |
| All-draw log | `49B45EE4E6AD01DB85066BC470C264282AB79211DB3874E75C655E1B1C4843EA` |
| All-draw summary | `CC362B2EC2FDEBB9D3E57429C9AF4FF1DFC60FC19CB44EE89387FC21DC0CE2FE` |
| Board screenshot | `5555E3FD1978010CEF588621F60D3B4FA3ABE81EBD6854C7173B226416F47AED` |
| DXT5 atlas/node comparison | `40EB89C7D5FFEA41BF164BD60F0A954619EE92D8E70113784393914B8C1D3465` |
| Checkpoint JSON | `6EE634267EA8BDA8DD956A4F60EAB4403CDB1EC8697A426DBE5020AB851E5EB7` |
| D3D12 identity-capture DLL | `552C9F3EE77EE70385BEE06CF75D43B59470C28FECAEAC0BFB9191ED1C4B479A` |
| D3D12 UV-hook DLL | `E4D0D904B8B319CC0F75ED683C98A7FA2983602047C1C00F6DB703C53F869BFA` |

## Unresolved

- Capture the exact four UV corners for the `15F91B1A`/`0BAB8000` node draw.
- Determine whether the rendered node size selects mip 0 or a packed mip.
- Distinguish cyan and green states and any additive glow pass.
- Implement the guarded BC3 block-range override.
- Validate cold launch, visual A/B, and rollback to the original 16 KiB page
  byte-for-byte.

## Reproduction artifacts

- `patches/rexglue-xenos-draw-binding-capture.patch` records shader pair,
  primitive, counts, fetch slots, and full texture metadata.
- `patches/rexglue-xenos-glyph-uv-capture.patch` records the generalized
  vertex/UV capture path used to reject the `0BEF5000` UI strips.
