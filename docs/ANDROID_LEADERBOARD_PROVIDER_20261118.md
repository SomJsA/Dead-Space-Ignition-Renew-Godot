# Dead Space Ignition local leaderboard provider: 2026-11-18

> Historical implementation note added 2026-11-21: this patch's write/read ABI
> and enumerator wiring remain useful, but its `48/24/32` result-row layout is
> superseded. The generated title and local headers use a `52`-byte row,
> `28`-byte column and inline 16-byte gamertag. Do not reuse the old result
> encoder without the corrections in
> `docs/PRIVATE_SERVER_XAM_ADAPTER_20261120.md`.

## Result

The leaderboard MVP is implemented as an in-process ReXGlue XAM provider. It
does not contact Xbox Live, does not accept real credentials and does not
require a network service.

The patch:

- fixes `XSessionWriteStats` and `XSessionFlushStats` to require the title's
  natural 24-byte ABI;
- decodes the title's 12-byte write-view header and 48-byte input columns;
- persists best values by title, XUID, view and column;
- fills `XUserReadStats` result rows and columns;
- makes `XamUserCreateStatsEnumerator` return a non-empty `XamEnumerate`
  payload when local scores exist;
- preserves the view and column ids supplied by the title instead of guessing
  category names.

The implementation is isolated in
`patches/rexglue-android-leaderboard-provider.patch`.

## Isolation and boundaries

- Main checkout was not switched, checked out or branched.
- Work was done in
  `C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-leaderboard-provider-mvp`
  on branch `codex/leaderboard-provider-mvp`.
- SDK work was done in
  `C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_leaderboard_mvp_20261118`.
- Shared `_tmp_rexglue_sdk_20261115` was read only.
- `game/` was not modified. The `libmain` probe copied generated sources to a
  temporary project and read the main checkout's XEX only as codegen input.
- No tablet or ADB command was used.
- No Xbox Live endpoint or real account credential was used.

## XSessionWriteStats ABI

Before the patch, the runtime used `#pragma pack(4)` and decoded a 20-byte
record:

| Field | Before offset |
| --- | ---: |
| session object pointer | 0 |
| XUID | 4 |
| num views | 12 |
| views pointer | 16 |
| total size | 20 |

After the patch, the parser uses the title's natural layout:

| Field | After offset |
| --- | ---: |
| session object pointer | 0 |
| padding | 4 |
| XUID | 8 |
| num views | 16 |
| views pointer | 20 |
| total size | 24 |

The parser rejects a 20-byte request. The same parser is used by
`XSessionWriteStats` and `XSessionFlushStats`.

## Write-view decode

The title builds one view at `manager+820`:

```text
+0  u32 view id
+4  u32 column count
+8  u32 pointer to 48-byte columns
```

Each input column is decoded as:

```text
+0   u32 column id
+8   u8  value type (1 = integer, 3 = double)
+16  value bytes
```

Only finite doubles and integer values are accepted. The provider never
invents a category from a selector pair.

## Persistent path and schema

The score path is:

```text
<game user content>/leaderboard/58410A7B/<XUID>/stats.bin
```

`<game user content>` is
`ContentManager::ResolveGameUserContentPath()`. Writes use
`rex::platform::WriteHostFile`, whose temporary-file and rename behavior
prevents a partial store from replacing a complete one.

The file is little endian:

```text
header: 32 bytes
  +0   8-byte magic "HLBM0001"
  +8   u32 schema version = 1
  +12  u32 header size = 32
  +16  u32 title id
  +20  u32 record count
  +24  u64 reserved

record: variable, at least 64 bytes
  +0   u32 record size
  +4   u32 view id
  +8   u32 column id
  +12  u32 value type
  +16  u64 XUID
  +24  u64 raw value bits
  +32  u64 submitted FILETIME
  +40  u32 flags
  +44  u32 gamertag UTF-16 code units
  +48  u64 reserved
  +56  u64 reserved
  +64  UTF-16LE gamertag payload
```

There is at most one local best value for a
`(view id, column id, XUID)` key. A better value replaces the old value; an
equal or worse value does not.

## Read and enumerate behavior

The provider parses each 136-byte stats spec:

```text
+0   u32 view id
+4   u32 column count
+8   up to 64 x u16 column ids
```

Rows are ranked on the first requested column with ascending numeric order.
Ties use submitted FILETIME ascending, then XUID ascending. Ranks are 1-based
and are assigned before a by-rank pivot is applied.

The result encoder uses the runtime's established envelope sizes:

```text
results header: 8 bytes
view header:    16 bytes
row header:     48 bytes
column record:  24 bytes
gamertag slot:  32 bytes per row
```

The encoder caps rows so the result remains within the title's 2664-byte
consumer buffer. `XUserReadStats`, the stats enumerator and `XamEnumerate`
all use the same encoder.

Candidate guest layout:

```text
results header:
  +0 u32 view count
  +4 u32 guest pointer to first view

view header:
  +0  u32 view id
  +4  u32 row count
  +8  u32 column count
  +12 u32 guest pointer to first row

row header:
  +0  u64 XUID
  +8  u32 rank
  +12 u32 flags
  +16 u64 submitted FILETIME
  +24 u32 guest pointer to UTF-16 gamertag
  +28 u32 gamertag character count
  +32 u32 gamertag byte count
  +36 u32 reserved
  +40 u32 guest pointer to first column
  +44 u32 reserved

column:
  +0  u32 column id
  +4  u32 value type
  +8  u64 reserved
  +16 u64 raw value bits
```

This layout matches the provider's runtime constants and consumer capacity,
but the exact public `X_USER_STAT` header definition was not available. It is
recorded as a residual compatibility risk rather than presented as certified
wire documentation.

## View mapping status

- Observed internal view ids: `13..20`.
- `ArcadeInfo.xml` candidate view: `64`.
- Four UI categories exist, but selector-to-category and 64-to-13..20 mapping
  remains unresolved.
- The provider therefore keys persistence by the exact view id supplied by the
  title. No category id is hardcoded.

All view id, column id and candidate mapping changes remain configuration-side
or future reverse-engineering work.

## Tests

Standalone tests cover:

- 24-byte natural ABI and rejection of the old 20-byte shape;
- XUID at offset 8, view count at 16 and views pointer at 20;
- 136-byte spec column parsing;
- Trace Route fixture values `39550` and `42100`;
- ascending ranking and 1-based rank;
- serialization and reload;
- non-empty guest result encoding.

Commands:

```powershell
cmake --build <isolated-sdk>/out/build/leaderboard-core-test
ctest --test-dir <isolated-sdk>/out/build/leaderboard-core-test --output-on-failure
```

Result:

```text
1/1 Test #1: leaderboard_stats_core_test ... Passed
100% tests passed, 0 tests failed
```

The core and standalone test also compiled and ran with:

```text
-std=c++23 -Wall -Wextra -Wpedantic -Werror
```

ASan/UBSan was attempted but this Visual Studio LLVM installation does not
contain `clang_rt.asan.lib` or `clang_rt.asan_cxx.lib`. That is an environment
blocker, not a test failure.

## Android build

`librexxam.so` and `libmain.so` both built as AArch64 ELF64 shared objects.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `librexxam.so` | 17,983,112 | `5EB43112DB826F93D0A5E11C23E82CBFA596456036A3C17304CCB24337B72CDA` |
| `libmain.so` | 18,904,704 | `B0B6A3BA15A0506AF77B94DD84F671FE62424044ED95569516BB9E0E43B24D96` |

The project build required the existing
`patches/rexglue-android-frame-diagnostics.patch` in the isolated SDK because
the current title CMake includes `frame_stats_bridge.cpp`. This is unrelated to
the leaderboard provider and was not folded into the leaderboard patch.

## Patch

```text
patches/rexglue-android-leaderboard-provider.patch
bytes:  56,146
SHA256: F8FAEC8C557E7546157C7E59716D2F1D889F6DF11707C19F7A7EC35DC48769D8
```

Validation:

- forward `git apply --check`: passed against the shared read-only baseline;
- reverse `git apply -R --check`: passed against the isolated SDK;
- clean forward-and-reverse round trip: passed.

## Residual risks

- The exact public `X_USER_STAT` header/rows/columns definition remains
  unconfirmed. If the title rejects the candidate layout, inspect the guest
  consumer at the post-`XamEnumerate` stage before changing persistence.
- The four category names are not mapped to view ids 13..20.
- The doubles may be milliseconds, seconds or another duration unit. The
  provider sorts values without rescaling them.
- The local profile supplies one synthetic gamertag. Multiple remote gamertags
  are not imported.
- Real Xbox Live HTTP, certificate, signature and token compatibility remains
  intentionally out of scope.

## Rollback

From an SDK checkout with this patch applied:

```powershell
git apply -R patches/rexglue-android-leaderboard-provider.patch
```

The patch adds only the provider/core files, XAM integration and tests. It does
not alter game assets.
