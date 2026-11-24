# 排行榜本地候选响应验证（2026-11-21）

> 2026-11-21 最终缺口复核：标题静态 spec 仍是
> `view=13 requested_columns=0`。没有 view-13 本地记录时 provider 只返回
> `required=8` 的空 header；最新 seeded-store v17 run 已由真实 provider
> 推导两列、返回 `required=120`，并让标题消费一行 48/24 数据，且
> candidate hook 未启用。由于该记录来自合成 provider-store seed，而不是
> 标题真实 `XSessionWriteStats`，`wire_valid=false` 仍必须保持。
>
> 静态 selector 表与同次 Trace Route 日志支持
> `selector 5 -> template 0 -> view 13` 的候选对应关系，但四个 UI 标签的完整
> selector/view/column 映射仍未闭环。Best Time candidate double 已由受控两行
> 实验证明按毫秒投影，默认关闭的 override 显示为
> `00:00:01.000` / `00:01:00.000`；production tick 字段同步仍未接入。复核命令：
> `python private-server/tools/audit_leaderboard_gaps.py`。
> 最新 provider 证据见
> [LEADERBOARD_PROVIDER_ASYNC_20261121.md](LEADERBOARD_PROVIDER_ASYNC_20261121.md)。

## 结论

标题已经实际进入：

```text
sub_824B6DD0
  -> sub_824B6D18
  -> XamUserCreateStatsEnumerator
  -> XamEnumerate
```

这修正了早期“请求构造点未到达”的判断。ByRank 和 ByXuid 两条路径均已在
真机命中；前者 pivot 为 rank 1，后者 pivot 为合成 XUID
`B13EBABEBABEBABE`。

本地候选结果随后被标题消费者接受并显示：

```text
Pos        Gamertag      Time
1          Local User    displayed in the title-owned Time column
```

因此，“ReXGlue 进程内的窄范围排行榜私服”不只停留在 HTTP/SQLite 层，已经
打通到标题真实消费链。它仍不是完整 Xbox LIVE 私服，也不代表当前结果已经
`wire_valid`。

## 真机证据

- [排行榜成功画面](../artifacts/leaderboard-request-trace-expanded-20261121/v14-03-table-candidate-small.jpg)
  SHA-256 `A9EC33685C41D410795D32F4069965262299313CC427031692195C89D746DC3A`
- [完整 trace](../artifacts/leaderboard-request-trace-expanded-20261121/lb-v14.logcat.txt)
  SHA-256 `04CBD52F2C04C6E9DE453C44151DB3484050A13BD491F65812344CFB2A4F8635`
- [测试 APK](../artifacts/leaderboard-request-trace-expanded-20261121/hleig-leaderboard-candidate-success-debug.apk)
  SHA-256 `4F0D0726BA612932F16E6341222A888138139222EA6EEFF79F65E49C0BC059B2`
- [最终清理记录](../artifacts/leaderboard-request-trace-expanded-20261121/final-cleanup-v14.json)

关键日志：

```text
sub_8214CBE8-entry rank=1 rows=10
candidate_response view=13 rows=1 bytes=120
leaderboard_enumerate status=000003E5
  view_count=1 total_rows=1 returned_rows=1
  first_xuid=B13EBABEBABEBABE rank=1 gamertag=Local User
  column_count=2
sub_824B6D18-return r3=00000001
sub_824CC180-entry
```

`997` (`0x3E5`) 在该消费者路径中表示“枚举完成且结果位于缓冲区”，不是失败。
测试 hook 必须保留该状态，只填 guest buffer；把它改成 0 会让
`sub_824B6D18` 返回失败。

## 已确认

- 标题真实调用 ByRank 与 ByXuid stats enumerator。
- 2664 字节 guest buffer 可以承载标题消费的 48/24 布局。
- 标题接受并显示合成的 rank、gamertag 和列数据。
- 候选响应只在 compile gate
  `HLEIG_LEADERBOARD_TRACE_TEST_ONLY` 和 runtime property
  `debug.hleig.leaderboard_candidate_response=1` 同时开启时生效。
- 设备结束后恢复基线 APK；存档哈希不变；进程退出；屏幕熄灭。

## 仍未确认

- `wire_valid=false`：candidate 与最新 provider 结果都不是由标题真实
  `XSessionWriteStats` 写入生成。
- 标题仍静态请求 `view=13`、`columns=0`；最新 provider 能在 seed 记录存在时
  推导出两列并返回 `required=120`，但真实写入、flush、冷启动复读及四类 UI
  到 selector/view/column 的映射仍未闭环。
- Time 列最初显示异常值；后续两行实验已证明 double 按毫秒投影为
  `clock=60 × 128` ticks/秒，并在默认关闭的 test-only override 下正确显示
  `00:00:01.000` / `00:01:00.000`。生产 tick 字段同步仍未接入。
- Friends 过滤仍走标题占位提示；本地合成用户不等于好友关系。
- 完整 Xbox LIVE 认证、证书、token、presence、matchmaking 和在线对战不在
  可实施范围。

## 测试夹具

新增：

- `private-server/hleig_private/provider_store.py`：本地 test-only provider
  store 序列化器；
- `private-server/tools/seed_provider_store.py`：生成单 view 或 view 范围夹具；
- `private-server/tests/test_provider_store.py`：格式、边界和 double-bit 回归。

这些工具只生成合成 XUID 的本地数据，不接触真实账号、证书或 LIVE 服务。

