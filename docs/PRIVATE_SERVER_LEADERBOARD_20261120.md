# Dead Space Ignition Private Leaderboard Server - 2026-11-20

> 2026-11-21 review update: SQLite remains the default, and an optional
> in-memory store with atomic JSON persistence is now available via
> `--storage json`. A compileable, default-disabled same-process observe hook
> and an independent evidence audit were also added. See
> `private-server/README.zh-CN.md` and `private-server/REVIEW_20261121.md`.
>
> A later 2026-11-21 pass fixed ByXuid versus ByRank pivot semantics,
> separated view 64's proven column-2 sort key from payload column order,
> added local-profile gamertag propagation, and added frozen protocol fixtures
> plus a loopback HTTP/restart/capture end-to-end test. See
> [`PRIVATE_SERVER_PIVOT_SEMANTICS_20261121.md`](PRIVATE_SERVER_PIVOT_SEMANTICS_20261121.md).
> The game still has not reached or displayed the local provider, so
> `title_reachable=false` and `wire_valid=false` remain unchanged.

## Result

Yes, a local private data service is practical, but the current title cannot
use a standalone HTTP server without an adapter inside ReXGlue.

The verified title boundary is:

```text
guest title
  -> XMsgStartIORequest app 0xFB
     -> stats message 0x000B0021 or 0x000B0025/0x000B0026
  -> XamUserCreateStatsEnumerator / XamEnumerate
  -> in-process XAM runtime
```

The `/xstats/*.ashx` strings found in the image belong to the system Xbox LIVE
client layer. They are not title-owned LAN endpoints. Replacing that layer
would require Xbox LIVE certificate, signature, token and service-trust
compatibility that this project intentionally does not forge.

This implementation therefore provides:

- A runnable, loopback-first HTTP compatibility service.
- SQLite persistence, plus an optional in-memory store with atomic JSON
  persistence.
- Semantic endpoints matching the observed XAM read/write/flush behavior.
- A strict decoder for the observed 24-byte write, 28-byte read and 136-byte
  stats-spec layouts.
- An opt-in test adapter for the generated consumer's `48`-byte row and
  `24`-byte column strides, with a candidate field layout and strict failure fallback.
- Explicit metadata stating `live_compatible=false` and
  `title_reachable=false`.

It is not an Xbox LIVE replacement and is not currently called by the game.

## Verified Protocol

| Item | Observed contract |
| --- | --- |
| Title ID | `58410A7B` |
| Stats app | `0xFB` |
| Read | `0x000B0021`, `XUserReadStats`, 28-byte big-endian request |
| Write | `0x000B0025`, `XSessionWriteStats`, aligned 24-byte request |
| Flush | `0x000B0026`, `XSessionFlushStats`, aligned 24-byte request |
| Read fields | title, XUID count/pointer, spec count/pointer, result size/pointer |
| Write fields | session pointer, pad, XUID, view count, view pointer |
| Write view | 12 bytes: view id, column count, column pointer |
| Write column | 48 bytes: column id, type at +8, value at +16 |
| Value types | `1` integer, `3` double |
| Read spec | 136 bytes: view id, count, up to 64 big-endian `u16` columns |
| Enumerator limits | 10 specs, 100 rows, 64 columns |

The previous SDK parser expected a packed 20-byte write payload. That is wrong
for this title; its XUID begins at byte 8 and the payload is 24 bytes.

The generated title verifies a 2664-byte result capacity using a `52/28`
arithmetic upper bound. The actual consumer advances by `48`-byte rows and
`24`-byte columns. A non-empty producer capture is still required before the
inline 16-byte gamertag and wire behavior can be called validated.

No title-owned HTTP, XHR/IXHR, UPnP or direct XamLive API call was found in the
generated title imports. The runtime exposes sockets, but that does not create
a title-specific leaderboard endpoint.

## Implemented Service

Files:

```text
private-server/run.py
private-server/hleig_private/app.py
private-server/hleig_private/db.py
private-server/hleig_private/json_store.py
private-server/hleig_private/identity.py
private-server/hleig_private/http_server.py
private-server/hleig_private/xam_compat.py
private-server/tests/test_private_server.py
private-server/tests/test_xam_compat.py
```

Default database:

```text
private-server/data/leaderboard.sqlite3
```

The service uses only the Python standard library. SQLite runs in WAL mode.
Each XUID/view/column row keeps its best lower numeric value. Equal values keep
the earlier submission. Rows are ranked by the first requested column, then
submission timestamp, then XUID. A read spec or leaderboard query can explicitly
select `order=asc` or `order=desc`; the default is ascending. XUID-filtered
queries preserve the row's global rank.

The observed `Best Time` metadata is ascending, so lower values rank first.
The actual time unit and category-to-view mapping remain unresolved, so the
server never invents a view mapping or converts units.

### Start

```bash
python3 private-server/run.py \
  --db private-server/data/leaderboard.sqlite3
```

Optional local bearer token:

```bash
python3 private-server/run.py \
  --db private-server/data/leaderboard.sqlite3 \
  --token local-development-token
```

The bearer token is only a local access control. It is not Xbox LIVE
authentication. TLS is not implemented because the default bind is loopback.
Binding beyond loopback now requires `--allow-non-loopback` and prints a
security warning. Prefer SSH forwarding or a trusted tunnel.

Optional in-memory store with atomic JSON persistence:

```bash
python3 private-server/run.py \
  --storage json \
  --db private-server/data/leaderboard.json
```

### Write A Semantic Stats Record

```bash
curl -s http://127.0.0.1:8787/v1/stats/write \
  -H 'Content-Type: application/json' \
  -d '{
    "xuid": "F000000000000001",
    "gamertag": "Local Alpha",
    "views": [{
      "view_id": 13,
      "board_key": "leaderboard.trace_route",
      "values": [
        {"column_id": 2, "value_type": "double", "value": 39550.0},
        {"column_id": 1, "value_type": "integer", "value": 7}
      ]
    }]
  }'
```

### Read A Leaderboard

```bash
curl -s http://127.0.0.1:8787/v1/xam/read-stats \
  -H 'Content-Type: application/json' \
  -d '{
    "specs": [{"view_id": 13, "columns": [2, 1]}],
    "by_rank": true,
    "pivot": 1,
    "max_rows": 100
  }'
```

Equivalent convenience read:

```bash
curl -s 'http://127.0.0.1:8787/v1/leaderboard/13?columns=2,1&limit=100'
```

### Achievements

The current runtime already persists local achievement unlocks. This service
provides a matching compatibility record, but does not synchronize with Xbox
LIVE and is not yet wired to `IAchievementManager`.

```bash
curl -s http://127.0.0.1:8787/v1/achievements/unlock \
  -H 'Content-Type: application/json' \
  -d '{"xuid":"F000000000000001","achievement_id":42,"name":"Local Test"}'

curl -s 'http://127.0.0.1:8787/v1/achievements?xuid=F000000000000001'
```

### Routes

| Method | Route | Purpose |
| --- | --- | --- |
| GET | `/healthz` | unauthenticated liveness and LIVE disclaimer |
| GET | `/v1/info` | compatibility status, ABI sizes and local limits |
| POST | `/v1/stats/write` | semantic XSessionWriteStats |
| POST | `/v1/xam/write-stats` | alias |
| POST | `/v1/stats/read` | semantic XUserReadStats |
| POST | `/v1/xam/read-stats` | alias |
| POST | `/v1/xam/flush-stats` | synchronous-persistence compatibility no-op |
| GET | `/v1/leaderboard/<view_id>` | ranked view query |
| POST | `/v1/leaderboard/<view_id>/submit` | explicit single-score submit |
| POST | `/v1/achievements/unlock` | idempotent local achievement record |
| GET | `/v1/achievements?xuid=...` | local achievement listing |

## Authentication And TLS

- No Xbox LIVE certificate, signature or token verification is implemented.
- No real account credentials are accepted or generated.
- Optional bearer authentication protects the local HTTP surface.
- Default HTTP is unencrypted loopback only.
- Remote device access should use SSH port forwarding or a trusted tunnel.

## Validation

Run tests from the repository root:

```bash
python3 -m unittest discover -s private-server/tests -v
```

The tests cover:

- 28-byte read and 24-byte write ABI parsing.
- Rejection of the old 20-byte packed shape.
- 136-byte stats specs and 48-byte columns.
- Explicit ascending/descending rank order, rank pivoting, global rank under
  XUID filtering and row limits.
- Better-only duplicate updates.
- SQLite persistence across store restart.
- Idempotent achievement unlock and listing.
- Optional bearer token and explicit non-LIVE metadata.

Observed on 2026-11-20:

- `python3 -m unittest discover -s private-server/tests -v`: 68 tests passed
  on 2026-11-21 after the consumer-layout correction.
- A real server process on `127.0.0.1:18787` returned HTTP 200 for health,
  write and read requests.
- Two synthetic scores ranked correctly as 39550 then 42100.
- The smoke-test process stopped cleanly with `Ctrl+C`.

## Remaining Risks

1. The current game and APK do not call this service. A future adapter inside
   the XAM boundary must forward `0xB0021/25/26`; production code was not
   modified in this task.
2. The result encoder now follows the disassembled `48/24` consumer strides,
   but non-empty producer capture, gamertag encoding and actual title display
   validation are still required before claiming wire compatibility.
3. Internal view IDs 13..20 and `ArcadeInfo view=64` are not mapped to the four
   displayed categories.
4. The `Double` score unit is unresolved. The server preserves raw values and
   does not convert seconds or milliseconds.
5. Duplicate retention currently treats a lower value as better because that
   is proven for `Best Time` column 2. Other column directions still need a
   title-side mapping.
6. Achievements are local compatibility records only. No LIVE sync, online
   unlock, presence or other service emulation is implemented.
7. Real LIVE HTTPS authentication, certificates and signatures remain
   intentionally unsupported.

## Next Step

The test-only semantic adapter is implemented. A compileable observation-only
hook now exists under `private-server/native-hook/`. The next step is to build
it into an isolated SDK target, capture the real 2664-byte buffer written by
`XamEnumerate`, and replay that capture. Treat the adapter as successful only
when the game displays the submitted row, rank, gamertag and value without
visual or state anomalies.

The standalone semantic adapter and patch audit are now available:

- [`PRIVATE_SERVER_XAM_ADAPTER_20261120.md`](PRIVATE_SERVER_XAM_ADAPTER_20261120.md)
- `private-server/hleig_private/adapter/`
- `private-server/tools/audit_historical_provider_patch.py`
- `private-server/tools/audit_evidence.py`
- `private-server/native-hook/`
- [`XAM_OBSERVE_DEVICE_RUN_20261121.md`](XAM_OBSERVE_DEVICE_RUN_20261121.md)

It uses the historical in-process provider patch for the ABI entry points but
replaces its appended-gamertag result encoding with the consumer's `48/24`
layout and inline 16-byte gamertag slot. The encoder remains disabled by
default and `wire_valid=false`. The remaining connection work is the guarded
same-process hook and real capture.

