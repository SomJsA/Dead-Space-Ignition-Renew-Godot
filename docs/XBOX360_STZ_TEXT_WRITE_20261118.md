# Xbox 360 STZ capacity-preserving text write: 2026-11-18

## Result

`tools/xbox360_stz_text_write.py` adds the next output-only localization
capability after the byte-stable round trip:

- replaces only existing eight-digit `TEXT` keys;
- preserves the source `TEXT` chunk capacity byte-for-byte;
- preserves every non-`TEXT` PTEX chunk byte;
- preserves RELO raw data and texture stored bytes;
- updates only the outer PTEX stored size and later stream offsets;
- writes only below an output path outside every `game/` directory;
- refuses any container layout that has not been proven writable.

The checked-in mapping contract is
`localization/xbox360-text-write.schema.json`.

## Mapping contract

Example:

```json
{
  "schema_version": 1,
  "encoding": "utf-8",
  "source_sha256": "5bd2ce42106197bfe5b3c9e12cd3d7e5f039a5373dfa32cfe8e0dc922f4089d9",
  "replacements": [
    {
      "key": "0092E24C",
      "text": "开始游戏"
    }
  ]
}
```

Run:

```powershell
python tools/xbox360_stz_text_write.py `
  --source 'game/unpacked/Resource/SumoTool/Frontend_EN.stz' `
  --mapping 'build/xbox360-stz-text-write/mapping.json' `
  --out 'build/xbox360-stz-text-write/Frontend_EN.stz' `
  --overwrite
```

`source_sha256` is optional, but when present it must match the input. Every
mapping key must already exist in the selected resource. Duplicate keys,
literal NUL characters, invalid encodings, unknown fields, and unsupported
resource names are rejected before output creation.

## Capacity strategy

The writer does not grow the `TEXT` chunk. It rebuilds the canonical key table
and string area, keeps the source chunk `size`, and fills the unused tail with
zero bytes. The source usage and new usage are both checked against the fixed
capacity.

If a replacement is shorter, the chunk keeps its original capacity rather than
shrinking. This keeps every following PTEX chunk at the same raw offset.
Strings that shared one source pointer remain shared if they receive the same
replacement; a partial replacement deliberately splits only the affected
pointer group.

The PTEX stream is recompressed at zlib level 9. Because compressed length may
change, the writer preserves the original inter-stream gaps, aligns the moved
RELO and texture streams to 8 bytes, and updates outer header words 11, 12,
and 15. All other header words must remain unchanged.

## Encoding policy

The selected STZ `TEXT` payload is a single-NUL-terminated byte-string table
with no encoding marker. All 15 checked resources decode as strict UTF-8.

The mapping loader therefore models and strictly validates UTF-8, UTF-16BE,
and UTF-16LE, including BOM-free encoding and decode equality. Only UTF-8 can
be written to this container contract. UTF-16 writes are refused explicitly:
writing two-byte code units into an untyped single-NUL table would make the
renderer and parser interpret embedded zero bytes as terminators.

This is deliberate rejection, not silent conversion to UTF-8. Supporting
UTF-16 requires an actual XML/STZ field encoding marker or a separately proven
runtime convention.

## Unwritable-resource refusal

The writer refuses a resource when any of these conditions holds:

- the source is not one of `Frontend_*`, `MCMsgs_*`, or
  `subtitles_proj_*`;
- the outer header has unresolved non-zero metadata;
- a known stream offset is not 8-byte aligned;
- the header-to-PTEX, PTEX-to-RELO, or RELO-to-texture gap contains unknown
  non-zero bytes;
- stream ranges overlap or leave the file;
- PTEX or TEXT is not byte-canonical;
- a requested encoding is not safely representable as this UTF-8 byte table;
- the rebuilt payload exceeds the source TEXT capacity;
- a replacement key does not exist;
- any non-TEXT PTEX byte, RELO raw byte, or texture stored byte changes;
- the output is the input or lies below any path component named `game`.

No fallback mode guesses at unknown gap data or relocates it.

## Real-resource evidence

An in-memory audit over the 15 selected Xbox 360 resources found:

| Family | Identity mapping | Changed-text prototype |
|---|---:|---:|
| `Frontend` | 5/5 byte-identical | 5/5 capacity-preserving |
| `MCMsgs` | 0/5, refused | 0/5, refused |
| `subtitles_proj` | 5/5 byte-identical | 5/5 capacity-preserving |
| Total | 10/15 byte-identical | 10/15 capacity-preserving |

All five `MCMsgs` files contain non-zero bytes in a gap not described by the
current outer-index model. The writer refuses them rather than moving or
discarding those bytes. `Frontend` and `subtitles_proj` pass both an identity
mapping with zero byte delta and an empty-string replacement prototype.

The empty-string prototype is an in-memory structural test only. It is not a
reviewed localization and no real game payload was written.

One output-only CLI smoke wrote `Frontend_EN.stz` under `build/` after replacing
key `0092E24C` with an empty structural value. The source SHA-256 remained
`5bd2ce42106197bfe5b3c9e12cd3d7e5f039a5373dfa32cfe8e0dc922f4089d9`;
the output was 4,978,264 bytes with SHA-256
`8e726d2ade95450ca2581b509d269f5d536d59240ce644f4af2d24c6db022025`.
PTEX compressed size moved by -10 bytes while the 20,800-byte TEXT capacity
and all non-TEXT PTEX bytes were preserved.

The compact machine record is
[`xbox360_stz_text_write_20261118.json`](../analysis/xbox360_stz_text_write_20261118.json).

## Fixture coverage

`tools/test_xbox360_stz_text_write.py` covers:

- byte-identical identity mappings;
- UTF-8 replacements including non-ASCII text;
- pointer sharing and partial pointer-group splitting;
- fixed-capacity and overflow refusal;
- UTF-16BE/LE encoding validation and explicit container refusal;
- literal NUL and unknown-key refusal;
- non-zero gap and unknown-header refusal;
- non-canonical TEXT refusal;
- mapping schema and source-hash guard;
- `game/` output refusal with source immutability.

Run:

```powershell
python tools/test_xbox360_stz_inventory.py -v
python tools/test_xbox360_stz_roundtrip.py -v
python tools/test_xbox360_stz_text_write.py -v
```

Observed: 22 tests passed with zero failures.

## Remaining blockers

- `MCMsgs` gap semantics and unknown metadata must be decoded before those five
  resources become writable.
- The 8-byte RELO/texture relocation rule is container-structural evidence,
  not an in-game acceptance test.
- `TEXT` key binding to `OBJS`, `KFRM`, and `SCNE` layout records remains
  unresolved.
- Font glyph coverage, raster bounds, wrapping, width, and kerning remain
  unresolved.
- No reviewed Chinese corpus or runtime screenshot acceptance is claimed.
- UTF-16 writing remains blocked on a proven per-resource encoding marker.
