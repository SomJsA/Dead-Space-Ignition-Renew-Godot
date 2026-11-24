# Xbox 360 STZ text inventory: 2026-11-18

## Result

The repository now has a read-only localization foundation for the Xbox 360
`Frontend`, `MCMsgs`, and `subtitles_proj` STZ families:

- checked-in map schema:
  `localization/xbox360-map.schema.json`;
- inventory tool: `tools/xbox360_stz_inventory.py`;
- focused fixture tests: `tools/test_xbox360_stz_inventory.py`.
- unchanged-`TEXT` round-trip writer: `tools/xbox360_stz_roundtrip.py`;
- round-trip evidence:
  `docs/XBOX360_STZ_TEXT_ROUNDTRIP_20261118.md`.
- capacity-preserving text writer:
  `tools/xbox360_stz_text_write.py`;
- text-write evidence:
  `docs/XBOX360_STZ_TEXT_WRITE_20261118.md`.

The tool refuses to write below `game/`. It resolves inputs relative to the
current directory and writes one JSON output file elsewhere.

## Observed read-only inventory

The tool ran against the original Xbox checkout's ignored
`game/unpacked/Resource/SumoTool` directory. All 15 expected variants were
found and read:

| Resource | Bytes | TEXT records | FONT records | Source SHA-256 |
|---|---:|---:|---:|---|
| `Frontend_EN.stz` | 4,978,272 | 601 | 5 | `5bd2ce42106197bfe5b3c9e12cd3d7e5f039a5373dfa32cfe8e0dc922f4089d9` |
| `Frontend_FR.stz` | 4,978,976 | 601 | 5 | `ed72e085db30bfd06edd9afb57af9f48a3f184a1b851c0e4a8aa6d4e7c25faad` |
| `Frontend_GE.stz` | 4,979,040 | 601 | 5 | `e0b26249731e9193798313205d30fdc980a2777707661e5be20c11f67aa9a66f` |
| `Frontend_IT.stz` | 4,978,976 | 601 | 5 | `4353092f2b38f1121b5779e35b5490dd2eae48e626322ced1e39919c9f7a53a2` |
| `Frontend_SP.stz` | 4,979,104 | 601 | 5 | `5cf8c2d92be379cc3a6308702e039c4890bfe58c59f6e9f04d34d260681f6dfc` |
| `MCMsgs_EN.stz` | 5,728 | 311 | 0 | `a1b6fff260f10ea538320cf0e293b6355a3bef668e96e1d5ed78981af3dc3c25` |
| `MCMsgs_FR.stz` | 6,112 | 311 | 0 | `6fefec2701b2da9be33d90a6715e7d5e687698fa50f47c0477084c91f5693f76` |
| `MCMsgs_GE.stz` | 6,176 | 311 | 0 | `04a1152b6e3795b2d42b976910a1a3295eff5cfb4cd743a355d97f279f1be20b` |
| `MCMsgs_IT.stz` | 5,984 | 311 | 0 | `f79658f76af17b2b14d98973881d137e4d66eb072a84903d0ae0ed4bc2b63585` |
| `MCMsgs_SP.stz` | 6,048 | 311 | 0 | `a31c377eac16383049236a676344a5b5f83216653a42e315eb0fdd526152db5d` |
| `subtitles_proj_EN.stz` | 93,088 | 881 | 1 | `d782da0644d5722bd5225467ef135d6805f3beb29c4b1b4c3cd5933778b425bc` |
| `subtitles_proj_FR.stz` | 92,448 | 881 | 1 | `93f3965c814ab7c8bddd29b5a9ab6f88e1590daf10e96fdeeaccc62518f4601d` |
| `subtitles_proj_GE.stz` | 95,136 | 881 | 1 | `fccc40eb7fdb0506ce4ac0006bd634cf9ffdaaa651882b2f5c934a459115a060` |
| `subtitles_proj_IT.stz` | 94,688 | 881 | 1 | `56e3bf4cbdeb6bf1667bddf43024a9f51e1ac022c5fead342bc5525a074c8058` |
| `subtitles_proj_SP.stz` | 94,176 | 881 | 1 | `9fc0b45ecb151ec7cec7780dbbac8bac484e8803264aa31cbc968dfae3d6d370` |

Totals: 15 resources, 8,965 `TEXT` records, and 6,395 unique UTF-8 source
string hashes. Every selected source string decoded as strict UTF-8.

The main-worktree rerun used redaction and wrote only to
`build/xbox360-localization/main-check.json`. The generated 13,314,774-byte map
has SHA-256
`69F5485F2E5D45A16C75526098B4CD3981CA59EF0624CC6DCF671CBBE20B5AE6`,
validated against the checked-in Draft 2020-12 schema. The compact evidence
record is
[`xbox360_stz_inventory_20261118.json`](../analysis/xbox360_stz_inventory_20261118.json)
(SHA-256
`EAB3F8162CDC8F06DAA6559D029A11724B391554238C7B6EE9E3C3905B212AF4`).
Five focused fixture tests passed with zero failures.

## Proven boundary

For these 15 files, the tool validates:

- the 72-byte big-endian STZ outer index;
- PTEX and RELO zlib streams against their declared raw sizes;
- PTEX and RELO chunk framing;
- `TEXT` table extents, key uniqueness, NUL termination, and UTF-8 decoding;
- `FONT` descriptor-table extent for the descriptor count.

The separate round-trip writer additionally rebuilds the canonical `TEXT`
chunk and proves byte identity after preserving the outer index and gaps. The
text-write sidecar accepts UTF-8 replacements that fit the original chunk
capacity and refuses unknown gap bytes, non-canonical input, unsupported
encodings, and unresolved header metadata.

The inventory records the texture stream by offset and sizes only. The tooling
does not:

- decompress or interpret texture content;
- bind `TEXT` keys to `OBJS`, `KFRM`, or `SCNE` layout;
- resolve font keys, raster bounds, line width, wrapping, or kerning;
- replace any game text or support arbitrary changed-size STZ rebuilds.

The map therefore proves a read-only inventory path and an unchanged-payload
byte-stability gate, not completed STZ text replacement and not complete
localization.

## Map contract

Each resource has a source SHA-256 and container metadata. Each `TEXT` record
has:

- `record_identity`: `TEXT` kind, eight-digit key, one-based ordinal;
- `source_text`: source string (or redacted null), SHA-256, and UTF-8 byte count;
- `reviewed_zh_cn`: unreviewed null-text placeholder with reviewer/time fields;
- `encoding_layout`: validated UTF-8 source encoding plus unresolved layout
  placeholders;
- `required_glyphs`: source codepoints and an empty reviewed-zh-CN set.

Use `--redact-source-text` when only identities, hashes, and glyph requirements
should be retained.

## Reproduction

From this worktree, with the original game payload available read-only:

```powershell
python tools/xbox360_stz_inventory.py `
  --source-root 'C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360\game\unpacked\Resource\SumoTool' `
  --out build/xbox360-localization/xbox360-map.json `
  --overwrite
```

Expected count output:

```json
{"resource_count": 15, "expected_resource_count": 15, "complete_variant_set": true, "record_count": 8965, "unique_source_text_count": 6395, "by_family": {"Frontend": 5, "MCMsgs": 5, "subtitles_proj": 5}, "by_source_language": {"EN": 3, "FR": 3, "GE": 3, "IT": 3, "SP": 3}}
```

The generated map remains in ignored `build/`; only the schema, tool, tests,
and evidence document are checked in.

The round-trip reproduction and observed byte identity are recorded in
`docs/XBOX360_STZ_TEXT_ROUNDTRIP_20261118.md`.

## Remaining blockers

- Locale resources use different `TEXT` keys; cross-language identity requires
  an explicit, reviewed mapping rather than ordinal matching.
- `TEXT` key to object/font/layout binding still needs a typed `OBJS`,
  `KFRM`, and `SCNE` reader.
- Chinese glyph coverage must be audited against the actual font atlases and
  renderer.
- No reviewed zh-CN corpus is imported into this Xbox360 repository yet.
- Canonical `TEXT` round trips and capacity-preserving existing-key UTF-8
  replacements are implemented. Arbitrary chunk growth and UTF-16 storage
  remain unsupported.
- In-game replacement remains unimplemented until runtime acceptance exists.
