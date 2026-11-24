# PacketAttack runtime identity — 2026-11-16

The same continue trace loaded one runtime atlas page consistently, rather
than leaving the resource identity as a visual guess:

- Guest address: `0x0BEF5000`
- Runtime key: `1024×1024`, Xenos format `0x13`, base extent `0x100000`
- Xbox source: `PAAssets.gpu + 0x240000`
- Captured runtime page and Xbox source: byte-identical, SHA-256
  `6cae4dabd4b425a588a957d955657c89068ff80873016ac979c03811f39a1d3f`

The PS3 counterpart remains the 2048×2048 page at `paassets.gpu + 0x440000`.
The 4 MiB PS3→Xenos candidate is therefore mapped to the same atlas family,
but a direct 4 MiB copy cannot be used with the stock 1024 key. A follow-up
source audit also shows that the PS3 cyan/green tri-lobe glyphs are only about
41–43 pixels wide, while the nearest green component in this Xbox page is a
different shape. This page is therefore not yet a safe target for a blind
node-glyph replacement; see `docs/PAASSETS_TRI_LOBE_SOURCE_AUDIT_20261116.md`.

I tested a reversible key-size experiment that changed only this texture to
2048×2048 and supplied the 4 MiB PS3 candidate. The process stayed alive, but
the board's Xenos tiles were laid out incorrectly. The experiment is rolled
back. The failure shows that the next implementation must rebuild the host
texture resource and its Xenos address/layout interpretation together; changing
the guest key dimensions alone is insufficient.

A second safe check downsampled the PS3 page to the stock 1024² dimensions and
re-encoded it as a 1 MiB Xbox page. Its decoded RGB MAE against the original
Xbox page was `36.02` (PSNR `10.26 dB`), confirming that the two atlases do not
share a byte-for-byte packing layout. That candidate is also not promoted;
the next replacement must map individual atlas subresources instead of
copying the whole PS3 page.

The clean PC process is restored at 3840×2160, internal scale 3, anisotropic 5,
post effect disabled, and frame limit 60. No override file is active.
