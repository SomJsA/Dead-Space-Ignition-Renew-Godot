# Tool notes

This directory will hold source-only helper scripts for LIVE/STFS inventory and ReXGlue/XenonRecomp setup. Do not vendor proprietary SDKs or game data.

`stage_hybrid_resources.py` creates an isolated A/B tree with the Xbox `.zif`
index and a losslessly rewrapped PS3 `.zig` payload for one or all three
resource families. It refuses an existing destination and never writes to the
source trees.

`fore_section_map.py` reports the shared FORE section ordinals and platform
offset/size deltas for a paired Xbox/PS3 `.zif`. It is a read-only map for the
next converter stage.

`fore_section_records.py` counts the known descriptor flags inside those shared
sections, which helps separate stable resource records from platform-specific
record layouts.

`fore_conversion_plan.py` combines the section map and stable descriptor pairs
into a read-only converter contract. It deliberately reports zero pairs for
families whose descriptor grammar is not proven yet.

`fore_stable_records.py` pairs the broader `0xFFFF0000` family by stable hash,
section ordinal, and occurrence. Pointer/offset words remain platform-local.

`fore_pointer_relocation.py` classifies each paired raw word as equal,
anchor-relative, or unresolved and refuses to authorize a write when any field
is unresolved.

`fore_descriptor_rebuild_probe.py` applies an authorized relocation plan only
to an in-memory copy and verifies the patched fields against the Xbox target;
it never promotes the result to a game resource.

`fore_section_transplant_probe.py` writes an isolated Xbox-wrapped `.zif`
candidate only when all relocation fields are resolved. It keeps the source
trees read-only and does not claim that the matching `.zig` payload is already
converted.

`xbox360_stz_inventory.py` reads the selected `Frontend`, `MCMsgs`, and
`subtitles_proj` STZ resources without modifying them. It records source and
stream hashes, `TEXT` identities, source strings, required source codepoints,
and unreviewed zh-CN/layout placeholders under the checked-in
`localization/xbox360-map.schema.json` contract. Output under `game/` is
refused. It does not decode texture content or replace game text.

`xbox360_stz_roundtrip.py` validates one selected STZ resource, rebuilds its
unchanged canonical `TEXT` chunk, and writes a single output only when the
whole resource remains byte-identical. It preserves the outer index and gaps,
requires exact zlib level-9 PTEX/RELO bytes, validates all declared stream
sizes, and refuses any output path below `game/`.

`xbox360_stz_text_write.py` replaces existing `TEXT` keys without changing the
source chunk capacity. It preserves non-`TEXT` PTEX bytes, RELO raw data, and
texture stored bytes; only the compressed PTEX size and later offsets may
move. The mapping contract supports strict UTF-8/UTF-16 preflight, but current
single-NUL resources accept UTF-8 writes only. Non-zero unknown gaps,
non-canonical input, insufficient capacity, unknown keys, and `game/` outputs
are refused.

`android_vulkan_black_frame_matrix.py` classifies Android ReXGlue Vulkan
black-frame captures without touching the device. It reads the default-off
`HLEIG-BF` structured probe plus the older `HLEIG-VK`, `HLEIG-GUEST` and
`HLEIG-SWAP` markers, optionally samples the central image area, and emits a
machine-readable diagnosis. See
`docs/ANDROID_VULKAN_BLACK_FRAME_RE_20261118.md` for the state matrix and patch
order.

`summarize_android_phase_trace.py` reads `HLEIG-PHASE` frame records and emits
the sampled FPS, frame-interval and phase percentiles, draw-entry classes and
per-transfer-mode counts. It is read-only and is used to compare bounded
default-off A/B runs without loading full logcat output into the conversation.

`host_movie_pipeline.py` audits the complete game media tree and transcodes
canonical Bink movies to source-resolution H.264/AAC for Android's host video
player. It supports resume, source/spec/output SHA-256 checks, full decode
verification, faststart validation, and ADB command generation. Outputs are
written outside `game/` and are never promoted into the game tree. See
`docs/ANDROID_HOST_MOVIE_PIPELINE_20261118.md`.

`xex_probe` decodes `default.xex` into an ignored virtual image. Build it with
`REXSDK_ROOT` and `REXSDK_BIN`; the resulting image is input to
`xex_ppc_query.py`.

`xex_ppc_query.py` is a read-only Capstone query helper for decoded Xbox 360
images. It uses `.pdata` function boundaries and supports exact-range
disassembly, function summaries, direct branch callers, and pointer references.
It is intended for reverse evidence, not runtime emulation.

Run the focused tests with:

```powershell
python tools/test_xbox360_stz_inventory.py -v
python tools/test_xbox360_stz_roundtrip.py -v
python tools/test_xbox360_stz_text_write.py -v
python tools/test_android_vulkan_black_frame_matrix.py -v
python tools/test_host_movie_pipeline.py -v
```
