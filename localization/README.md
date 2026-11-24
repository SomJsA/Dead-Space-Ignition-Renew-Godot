# Localization contracts

The Android launcher owns product settings and subtitle selection. Game assets
remain outside `game/` and are never rewritten by the launcher.

## Xbox 360 STZ text inventory

`tools/xbox360_stz_inventory.py` is a read-only inventory for the `Frontend`,
`MCMsgs`, and `subtitles_proj` STZ families. It records:

- source resource and decompressed stream SHA-256 values;
- stable `TEXT` record identities and source string hashes;
- source text and source-only required codepoints;
- unreviewed zh-CN text placeholders;
- unresolved font/layout placeholders.

The checked-in contract is
[`xbox360-map.schema.json`](xbox360-map.schema.json). Generated maps must be
written outside `game/`; the tool rejects output paths below that directory.

```powershell
python tools/xbox360_stz_inventory.py `
  --source-root game/unpacked/Resource/SumoTool `
  --out build/xbox360-localization/xbox360-map.json `
  --overwrite
```

[`../tools/xbox360_stz_roundtrip.py`](../tools/xbox360_stz_roundtrip.py) adds
an unchanged-`TEXT` round-trip gate. It reconstructs the canonical `TEXT`
chunk, preserves the 72-byte outer index and inter-stream gaps, and writes a
single output outside `game/` only when the complete resource is byte
identical. It validates outer ranges, chunk framing, and all declared zlib
sizes.

```powershell
python tools/xbox360_stz_roundtrip.py `
  --source game/unpacked/Resource/SumoTool/MCMsgs_EN.stz `
  --out build/xbox360-stz-roundtrip/MCMsgs_EN.stz `
  --overwrite
```

The round trip does not replace strings, decode or reinterpret texture
content, resolve font/object layout, or serve as evidence of completed Xbox
360 gameplay localization. See
[`../docs/XBOX360_STZ_TEXT_ROUNDTRIP_20261118.md`](../docs/XBOX360_STZ_TEXT_ROUNDTRIP_20261118.md)
for the exact strategy and evidence.

[`../tools/xbox360_stz_text_write.py`](../tools/xbox360_stz_text_write.py)
adds capacity-preserving replacement of existing `TEXT` keys. The source
`TEXT` chunk size is retained, non-`TEXT` PTEX bytes remain unchanged, and
outer stream offsets are updated only when the recompressed PTEX length moves.
The mapping contract is
[`xbox360-text-write.schema.json`](xbox360-text-write.schema.json).

```powershell
python tools/xbox360_stz_text_write.py `
  --source game/unpacked/Resource/SumoTool/Frontend_EN.stz `
  --mapping build/xbox360-stz-text-write/mapping.json `
  --out build/xbox360-stz-text-write/Frontend_EN.stz `
  --overwrite
```

Only strict UTF-8 can be written to the current single-NUL `TEXT` layout.
UTF-16BE/LE encoding is validated in preflight and deliberately refused for
storage because the resource has no encoding marker. Non-zero unknown gap
bytes, non-canonical TEXT, unresolved header metadata, and insufficient
capacity are also refused. See
[`../docs/XBOX360_STZ_TEXT_WRITE_20261118.md`](../docs/XBOX360_STZ_TEXT_WRITE_20261118.md).

## UI locales

Current launcher resources:

- English: `android-app/app/src/main/res/values/strings.xml`
- Simplified Chinese: `android-app/app/src/main/res/values-zh-rCN/strings.xml`

The selected locale is persisted as `language_tag` and applied to both the
launcher and the SDL title Activity.

The real device locale is captured separately from the launcher/app locale.
Subtitle selection set to Follow System uses that captured device locale, not
the process-wide default possibly changed by `language_tag`.

Guest title text comes from the installed game data. The separate
`guest_text_language_tag` preference does not currently switch resource packs.

## Simplified Chinese game data

`tools/xbox360_game_chinese.py` builds a separate game data tree containing the
machine-translated native `TEXT` tables and Xenos BC2 glyph pages. It uses the
shared font-page tools at `../HLEIG/tools`, the requested story font, and the
resource-keyed machine draft as inputs. Visible menu terminology is corrected
in [xbox360-zh-CN-terms.json](xbox360-zh-CN-terms.json). The builder verifies
the original string hashes, formatting markers, relocated pointers, and the
translated text read back from the staged resource.

Use the staged tree as the `--game` argument to
`tools/package_xbox360_preview.py data`. Windows and the embedded Android build
use that same data archive. Both launchers import the archive into the v3
Chinese data directory and check for its `hleig-zh-cn-v3` marker. The profile
directory is separate from the game data. The v3 import can run alongside
previous English and Chinese installations.

The draft preserves numbered parameters, line breaks, native controller glyphs
and `STR_` placeholders. `translate_xbox360_preview.py` substitutes the matching
Xbox controller button names when exporting host SRT tracks. The SRT tracks use
the original cue times. The rebuilt English resource slot supplies Simplified
Chinese to the game. The launcher and host subtitle language settings are
independent of that slot.

Both internal launchers use the included Chinese font for the in-game room
status, including latency, reconnect, pause and the shared resume countdown.
The Windows and Android packages are linked from the
[game localization delivery](../out/multiplayer-lan-prototype/lobby-candidate-r15-zh-v3/README.md).

## Movie subtitles

Subtitles are independent from movie audio and are enabled separately in the
launcher. Host movie playback looks for UTF-8 SRT files beside the staged MP4:

```text
host_movies/<Movie>.<language-tag>.srt
host_movies/<Movie>.<parent-language-tag>.srt
host_movies/<Movie>.srt
```

Examples:

```text
EaHd.zh-CN.srt
EaHd.zh.srt
EaHd.en.srt
EaHd.srt
```

Lookup is specific-to-generic. For example, `zh-Hant-TW` tries
`zh-Hant-TW`, then `zh-Hant`, then `zh`; canonical and lowercase tag spellings
are checked for each step. The bare `<Movie>.srt` is considered only after all
language-specific and parent-language names. The subtitle preference remains
independent of the launcher/app locale. No subtitle file is generated or
copied automatically.

## Reference material

The prior PS3 workspace was inspected read-only:

```text
C:\Users\somjs\Documents\ChatGPT\HLEIG\localization
C:\Users\somjs\Documents\ChatGPT\HLEIG\tools\ignition_l10n
```

Those files provide a Chinese source corpus, movie cue references, and a
workbook pipeline. They are not yet promoted into this Xbox360 repository
because cue-to-Xbox-resource mapping and release-specific review remain open.

## Boundary

Current completed localization:

- launcher UI resources for English and Simplified Chinese;
- persisted locale selection;
- independent subtitle preference;
- host movie SRT loading and overlay, with 42 Chinese tracks;
- Simplified Chinese machine draft applied to the English Xbox `TEXT` tables,
  including menu, save, leaderboard, minigame and native subtitle text;
- Simplified Chinese in-game room latency and status.

Still open:

- verification of visible text baked into texture and video frames and literals
  in scripts;
- release-specific terminology review and Android on-device visual verification.

The original subtitle project has no group for `Comic3C_6`. A speech detection
check found no reliable dialogue in this clip. The pack uses the original clip.
