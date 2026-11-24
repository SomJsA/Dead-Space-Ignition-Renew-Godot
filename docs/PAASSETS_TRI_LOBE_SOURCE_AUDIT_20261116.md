# PacketAttack tri-lobe source audit — 2026-11-16

The PS3 page is 2048×2048, but the two glyphs that appear as the cyan and
green three-lobed board nodes are only about 43×42 and 41×41 pixels inside
that page. The exact PS3 page is `paassets.gpu + 0x440000`; its 4 MiB slice
hash is recorded in
`analysis/paassets_tri_lobe_resolution_audit_20261116.json`.

I scanned the decoded page for saturated green/cyan connected components. The
only matching glyph-sized components are the two regions at `(1648,872)` and
`(1737,873)`; there is no larger duplicate of either icon in that page. The
small crop in `analysis/tri_lobe_ps3_source_20261116.jpg` therefore reflects
the actual source detail, rather than a viewer scaling mistake.

The runtime Xbox page previously identified at guest address `0x0BEF5000`
is byte-identical to `PAAssets.gpu + 0x240000`, but its nearest green
44×44 component is a different icon shape. That rules out a blind whole-page
PS3 copy and explains why the broad page swap did not make the board nodes
clearer.

The texture objective is now narrowed to a local operation: identify the
actual Xbox atlas page used by the node glyph draw, then either transplant only
the matching subresource with the correct Xenos layout or replace the glyph
with a supersampled vector/procedural reconstruction. Upscaling the PS3 page
alone cannot add detail that is absent from the 41–43 pixel source glyph.

## 2026-11-17 full BC2-page search

The search was expanded to the Xbox 512² page at `0x0` and all seven aligned
1024² BC2 pages from `0x40000` through `0x640000`. After correcting an initial
background-contaminated HSV mask, no page reached the 0.70 shape-identity
threshold. Best cyan, green and neutral IoU values were 0.461, 0.549 and 0.496
respectively, and Split View showed different symbols rather than lower-detail
tri-lobes.

This rules out a direct BC2 component match in the enumerated `PAAssets.gpu`
pages. The next step is runtime draw/binding capture for non-BC2, dynamic-atlas
or geometry-generated glyph possibilities. See
[`PAASSETS_GLYPH_ATLAS_SEARCH_20261117.md`](PAASSETS_GLYPH_ATLAS_SEARCH_20261117.md).
