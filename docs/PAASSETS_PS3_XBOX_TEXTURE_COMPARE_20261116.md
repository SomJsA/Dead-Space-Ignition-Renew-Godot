# PacketAttack PS3/Xbox texture comparison - 2026-11-16

The comparison uses the paired PacketAttack/PAAssets resources from the local Xbox 360 extraction and the PS3 artifact. Both sources were read-only during the probe.

The icon atlas page in the Xbox GPU stream is the page at 0x240000. Its extent is 0x100000 bytes and decodes as a 1024x1024 Xenos compressed page. The matching PS3 atlas page is at 0x440000; its extent is 0x400000 bytes and its descriptor carries 0x0800 x 0x0800, so it decodes as 2048x2048 BC3/DXT5-compatible data. The decoded previews pair the same hex/node/control motifs and panel geometry.

That establishes a real material-resolution difference: PS3 has twice the texel dimension and four times the texel count for this atlas. A 4K render target or point sampling cannot recreate those missing source texels. The next injection step must use the PS3 page as source, with platform-specific packing and a rollback profile; copying the PS3 bytes directly into the Xbox stream is unsafe because the page sizes and descriptor layouts differ.

Evidence:

- machine-readable comparison: analysis/paassets_texture_resolution_compare_20261116.json
- icon crop comparison: analysis/xenos_texture_dumps_20261116/paassets_icon_compare3.jpg
- PS3 page preview: analysis/xenos_texture_dumps_20261116/ps3_pa_440000_full.jpg

The PC runtime was also taken into the Hardware Crack board with the 4K/60 profile. The remaining task is to map the board exact node-glyph subresource (it may be a subregion or a non-DXT page) before promoting an injection.

## Conversion proof

The PS3 page at 0x440000 was decoded and re-encoded as a 4 MiB Xbox Xenos tiled BC2 page by tools/packetattack_ps3_to_xenos_probe.py. A full 2048x2048 re-decode measured MAE 0.761 and PSNR 41.29 dB. The candidate is kept under analysis only; no game asset has been promoted.

The exact green tri-lobe source tile is isolated at analysis/tri_lobe_ps3_source_20261116.jpg from page 0x440000, source coordinates (1736,872)-(1784,920) in the decoded 2048² page.
