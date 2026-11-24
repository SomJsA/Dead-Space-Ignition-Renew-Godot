# Xbox 360 STZ unchanged TEXT round trip: 2026-11-18

## Scope

`tools/xbox360_stz_roundtrip.py` adds an output-only rebuild gate for one
selected `Frontend`, `MCMsgs`, or `subtitles_proj` STZ resource. The source is
opened read-only. The destination must be outside every path component named
`game/`, and overwriting the source path is forbidden.

The writer currently supports unchanged `TEXT` payloads only. It does not
replace strings, change table keys, resolve font/layout metadata, or claim that
Xbox 360 text localization is complete.

## Deterministic TEXT strategy

For a selected PTEX stream, the writer:

- requires exactly one `TEXT` chunk;
- validates the record count, unique eight-digit keys, UTF-8 strings, NUL
  termination, and payload extents;
- preserves key/table order and the source physical order of string bytes;
- emits a zero gap from the key table to the next 16-byte boundary;
- emits strings contiguously with no changes to their source bytes;
- aligns the `TEXT` chunk to 64 bytes and requires zero chunk padding.

That canonical form is compared with the original chunk. All 15 checked real
variants reproduce their original `TEXT` chunk byte-for-byte; fixtures cover
all three resource families, shared string pointers, UTF-8, newlines, and
private-use glyphs.

## Container strategy

The rebuild preserves the original 72-byte big-endian outer index, prefix,
inter-stream gaps, texture stream, and trailing bytes. PTEX and RELO are
rebuilt and compressed at zlib level 9. The result is refused unless both
compressed byte sequences exactly match the source. The texture zlib stream is
size/CRC-validated in streaming mode without retaining or interpreting its
decompressed contents.

Before writing, the tool reparses the candidate and checks:

- non-overlapping outer stream ranges and declared sizes;
- PTEX/RELO chunk framing;
- zlib end-of-stream, output size, and checksum validity;
- unchanged outer index and semantic `TEXT` inventory hash;
- byte identity with the source.

No canonicalized delta mode is enabled. A valid but non-canonical source, a
different zlib encoding, or any other output delta is rejected.

The subsequent capacity-preserving replacement writer is documented in
[`XBOX360_STZ_TEXT_WRITE_20261118.md`](XBOX360_STZ_TEXT_WRITE_20261118.md).
It keeps this byte-identical path as the no-change gate and adds only
existing-key UTF-8 replacements that fit the original `TEXT` capacity.

## Real-resource evidence

Command:

```powershell
python tools/xbox360_stz_roundtrip.py `
  --source 'C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360\game\unpacked\Resource\SumoTool\MCMsgs_EN.stz' `
  --out 'build\xbox360-stz-roundtrip\MCMsgs_EN.stz' `
  --overwrite
```

Observed result:

- status: `byte-identical`;
- size: 5,728 bytes before and after;
- SHA-256: `a1b6fff260f10ea538320cf0e293b6355a3bef668e96e1d5ed78981af3dc3c25`;
- `TEXT`: 311 records, 16,384-byte chunk, zero-byte delta;
- semantic inventory SHA-256:
  `ec5a09be98cf2765734b353c9fdb765d450296ee69d1fe6b67b5898851b059e3`;
- PTEX and RELO zlib streams: exact at level 9;
- outer index, stream ranges, chunk framing, zlib sizes, and semantic equality:
  validated.

Only the one ignored output under `build/xbox360-stz-roundtrip/` was written.
All 15 selected variants were also rebuilt in memory; every result reported
`byte-identical`, zero byte delta, and the expected record count (601
`Frontend`, 311 `MCMsgs`, and 881 `subtitles_proj` records per language).

The compact machine record is
[`xbox360_stz_roundtrip_20261118.json`](../analysis/xbox360_stz_roundtrip_20261118.json)
with SHA-256
`B4B5564639A53CF047CBDB63A72CC2B9C3698529399581238A5B5BB7B83E90F0`.
The aggregate test suite ran 12 tests with zero failures.

## Remaining blockers

- The unchanged path remains intentionally strict; changed text uses the
  separate capacity-preserving writer.
- `TEXT` key binding to `OBJS`, `KFRM`, and `SCNE` layout records is still
  unresolved.
- Font keys, glyph coverage, raster bounds, wrapping, width, and kerning are
  unresolved.
- The selected UTF-8-to-Xbox renderer path has no in-game acceptance test yet.
- A general STZ writer for arbitrary stream sizes and non-level-9 zlib streams
  is not implemented.
