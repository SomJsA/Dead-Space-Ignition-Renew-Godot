# Three-game texture resolution audit — 2026-11-16

This audit answers the specific question behind the blur: does the PS3 build
actually contain more source texels, or is the PC renderer merely sampling the
same Xbox texture badly? Source files were read-only throughout the audit.

## Result

The board shown in the user's screenshot is the PacketAttack hex-node atlas.
That pair is a confirmed source-resolution mismatch:

| Resource | Xbox 360 | PS3 | Evidence |
| --- | ---: | ---: | --- |
| PacketAttack icon atlas page | 1024×1024, 1 MiB Xenos page | 2048×2048, 4 MiB PS3 DXT5 page | `analysis/paassets_texture_resolution_compare_20261116.json` |
| Green tri-lobe node tile | 24-ish texel class in the Xbox atlas | 48×48 source tile at `(1736,872)-(1784,920)` | `analysis/tri_lobe_ps3_source_20261116.jpg` |

The PS3 page has twice the texel dimension and four times the texel count.
Increasing the PC render target to 4K or changing the sampler cannot recreate
those missing Xbox source texels. The correct direction for this resource is a
PS3 decode followed by an Xbox Xenos re-encode.

The conversion proof is complete but intentionally isolated: the generated
4 MiB Xenos BC2 candidate re-decodes with MAE `0.761` and PSNR `41.29 dB`.
It has not been promoted into the game tree because the runtime guest address
for the board atlas still needs identity proof.

## Other two games

The same conclusion cannot be claimed for every family just because the PS3
art looks cleaner. Cross-record probes show that the other resources mostly
pair at the same nominal dimensions:

- **Hardware Crack:** the strongest known pair is Xbox section 80 → PS3 section
  81 at 512×512 (RGB distance `0.782`); other high-confidence pairs include
  1024×1024 pages. This demonstrates a valid platform-specific transcode path,
  not a PS3 resolution uplift. The 512×512 pair is kept as the reversible
  transcode smoke test.
- **Software Hack:** 104 Xbox records and 99 PS3-decodable records were found;
  31 matches are below the RGB-distance threshold. The strongest same-section
  pair is 512×512. No 2× page-size uplift was proven in this family.
- **System Override:** 28 Xbox and 28 PS3 records decode across eight nominal
  dimensions, but the current record matcher found no low-distance pair. No
  replacement is promoted from this result.

Therefore the implementation target is now split: use the PS3 atlas as the
source for PacketAttack, while Hardware Crack, Software Hack, and System
Override require per-page identity mapping before any source replacement. If a
family has equal dimensions, the safe improvement is platform-correct
transcoding plus filtering or an explicitly generated high-resolution asset;
blindly copying PS3 bytes is invalid.

## Runtime state

The PC executable has a reversible override hook:
`xenos_texture_overrides/xenos_<guest-address>_<base-bytes>.bin`. A byte-
identical 4 MiB override was applied successfully and the 4K/60 process stayed
alive. A PS3 candidate negative-identity test also stayed alive, but was not
promoted. Removing the override file is the rollback.

The capture hook now covers square 512, 1024, and 2048 DXT2/3 pages. The
current clean process remains on the PC path at 3840×2160, internal scale 3,
anisotropic 5, post effect disabled, and frame limit 60. No tablet was used.

## Tracked evidence

- `docs/PAASSETS_PS3_XBOX_TEXTURE_COMPARE_20261116.md`
- `analysis/paassets_texture_resolution_compare_20261116.json`
- `tools/packetattack_ps3_to_xenos_probe.py`
- `patches/rexglue-xenos-texture-override.patch`
