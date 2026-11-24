# Xbox 360 排行榜与联机私服技术审计

日期：2026-11-21

## 结论

当前可以成立的最小范围是：

```text
Dead Space Ignition guest
  -> ReXGlue 进程内 XAM stats 边界
  -> 本地排行榜数据语义与持久化
```

不能把现状表述为“完整 Xbox LIVE 私服已经可用”。准确状态是：

- 已在 ReXGlue 进程内打通 test-only 单行：标题真实到达 ByRank/ByXuid
  stats enumerator 和 `XamEnumerate`，并消费了合成
  `rank=1 / gamertag / Time` 的 48/24 candidate 行。
- 标题仍静态请求 `view=13`、`requested_columns=0`。最新 seeded-store run
  已证明 provider 能从已有的 view-13 本地记录推导两列，返回
  `required=120`，并产生被标题消费的一行 48/24 结果；该 run 未使用
  candidate hook。
- 真实 `XSessionWriteStats`、flush、真正由标题写入产生的本地记录和冷启动
  复读仍未闭环，因此 `wire_valid=false`。
- 四个 UI 分类到 selector/view/column 的完整映射未完成。
- Best Time 的 double 已由受控两行实验证明按毫秒解释，并可投影为
  `00:00:01.000` / `00:01:00.000`；生产 provider 仍需同步 title formatter
  使用的整数 tick 字段。
- 成就本地持久化已有基础；在线成就同步未实现。
- 多人联机、presence、matchmaking 没有足够标题证据，不建议立项。
- 完整 Xbox LIVE 替代需要伪造证书、签名、token 和服务信任链，不实施。

本任务没有新增 `tools/xbox360-live-lab/`。仓库内 `private-server/` 已经覆盖
SQLite/JSON、24/28 字节 XAM ABI、136/48 字节 stats record、安全适配器和
HTTP 无头 E2E，重复骨架只会增加维护面。

## 审计边界

本轮只读审计和测试覆盖了：

- `docs/HANDOFF_20261119.md` 与 `GOALS.md` 中的排行榜、XAM、联机状态；
- `projects/ds_ignition/generated/default/` 中的 stats 请求、枚举和消费者；
- `game/unpacked/ArcadeInfo.xml` 与 frontend leaderboard 资源；
- `private-server/`、`docs/PRIVATE_SERVER_*.md` 和相关 analysis/artifact；
- 隔离 SDK
  `C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_observe_20261121`
  中的 XAM、XNet、XSession、achievement 和 stub 实现。

没有访问设备、安装 APK、连接 Xbox LIVE、读取或生成真实凭据、修改游戏文件、
修改模拟器生产代码或默认 SDK 行为。

## 证据等级

| 等级 | 含义 | 本轮用途 |
| --- | --- | --- |
| A | 真机运行、同进程消费、独立反汇编或可重放测试直接证明 | 仅用于“已实现”表述 |
| B | 生成代码、SDK 源码、资源清单直接证明 | 当前实现状态与 ABI |
| C | 多条证据支持但仍缺一次运行闭环 | UI 映射候选、单位候选 |
| D | 尚未确认 | 不用于实现 |

“API 返回成功”“看到 997”“本地 HTTP 200”“candidate 行可显示”都不是完整
wire 兼容证明。

## 当前实现状态

### 本地私有排行榜服务

已实现并有测试：

- SQLite 默认存储；
- 内存索引加原子 JSON 快照；
- 严格的 `XUserReadStats` 28 字节解析；
- 严格的 `XSessionWriteStats` / `XSessionFlushStats` 自然对齐 24 字节解析；
- 136 字节 stats spec、12 字节 write view、48 字节 input column；
- ByRank/ByXuid pivot、全局 rank 保留和空 pivot fail-closed；
- view 64 使用 ArcadeInfo 已证明的 column 2 升序排序；
- 仅保留更优值、同值幂等、重启恢复；
- 默认 loopback、可选 Bearer、非 loopback 显式开关；
- candidate 48/24 结果编码默认关闭，始终报告 `wire_valid=false`；
- 默认关闭的 C++ observe hook，只观察，不替换默认 XAM 行为；
- SQLite/JSON → ReXGlue provider `stats.bin` 的确定性导出器，支持
  XUID/view 过滤和 FILETIME 转换。

这些是“离线语义服务和测试适配器已实现”，不是“标题生产路径已接入”。

### 标题内 test-only 消费链

已有的设备证据表明：

```text
UI leaderboard selection
  -> local selection builder
  -> XamUserCreateStatsEnumerator
  -> XamEnumerate
  -> title consumer
```

test-only 结果被显示为：

```text
Pos 1 | Local User | non-empty Time
```

这条证据证明 2664 字节 guest buffer 能承载一条 48/24 candidate 行，也证明标题
消费者能读取该方向的结构。它不证明 XAM producer 的真实非空字节、
四类分类映射或 formatter 字段来源。

### 为什么 `view=13 / columns=0`

早期无 view-13 本地记录的日志为：

```text
event=size by_rank=1 pivot=1 view=13 columns=0 required=8
```

此后先由 candidate hook 证明消费者可显示一行：

```text
view=13 rows=1 bytes=120
column_count=2
```

最新 v17 又证明 provider 自身可从 seeded local store 推导列并返回：

```text
event=store_read xuid=B13EBABEBABEBABE bytes=8768
event=size by_rank=1 view=13 requested_columns=0 required=120
event=leaderboard_enumerate status=000003E5
  view_id=13 total_rows=1 returned_rows=1
  first_xuid=B13EBABEBABEBABE rank=1 gamertag=Local User
  column_count=2
```

这三条证据不是同一次结果：

- 无本地记录时，`required=8` 等于 results header；
- 有本地记录时，provider 推导出 `required=120` 的一行两列结果；
- 136 字节 spec 的 template index 0 对应 view 13；
- 静态表中 view 13 的 column count 为 0；
- candidate hook 在 provider 返回后额外构造了两列。

因此不能把 `columns=0` 归因于大小端、字段偏移或 spec 指针读错。它是当前标题
实际发出的零列投影。也不能把 candidate 的 120 字节结果反写成为生产 provider
已经应返回的数据。

隔离 SDK 的 `LeaderboardStatsCore::BuildSnapshots` 在零列时只在
`derive_missing_columns=true` 下扫描同一 view 的已持久化 entries。没有记录时
snapshot 被跳过，只剩 8 字节空 header；加入测试 profile 的 view-13 entry 后，
同一 provider 生成了 `required=120` 的一行结果。剩余待区分的问题是：

1. 标题 spec 明确请求 0 列；
2. 当前成功依赖 seed 的本地记录，不是标题 `XSessionWriteStats` 写入。

没有真实写入捕获时，不能把 seeded projection 升级成生产 wire 兼容证明，也不
能判断应该长期修请求构造还是保留 provider derivation。

### selector/template 与当前 UI 路径

静态 selector 表已经确认：

```text
selector enum 5
  -> template index 0
  -> view id 13
```

同一次 Trace Route 运行日志在相邻调用中带有 `r5=00000005`，随后 manager
选择 template 0/view 13。这个结果支持
`Trace Route -> selector 5 -> view 13` 的候选对应关系。

但仍不能把它扩展成四类映射：

- 四类 UI 标签的 selector 顺序没有逐项运行配对；
- selector 5 与 Trace Route 标签还缺同一 capture record 的机器可读关联；
- 每类最终 column vector 没有与 UI 表头同时捕获；
- `ArcadeInfo view=64 / column=2` 与内部 `view 13..63` 的业务关系未闭环。

任何 `0..3 -> Ignition/Trace/Override/Crack` 或
`13..16 -> four categories` 的直接推导都缺少证据。

### Best Time double

`ArcadeInfo.xml` 直接证明：

```text
view        64
column      2
type        Double
sort        Ascending
decimals    4
```

后续受控两行实验进一步证明：

```text
1000.0  -> 7680 formatter ticks   -> 00:00:01.000
60000.0 -> 460800 formatter ticks -> 00:01:00.000
clock = 60, ticks = milliseconds * clock * 128 / 1000
```

该实验使用默认关闭的 test-only tick 覆盖完成。服务保存和排序原始毫秒
double；生产接入仍必须把对应整数 tick 同步到 title formatter 状态。

### 其他 XAM/网络接口

| 能力 | 当前实现或观察 | 结论 |
| --- | --- | --- |
| 本地 sign-in/XUID | 合成用户 `B13EBABEBABEBABE`，`SignedInLocally=1` | 可做离线 profile，不是 LIVE 身份 |
| LIVE privilege | baseline out 值为 0；test-only gate 只允许窄范围 251/252 | 仅测试资格门，不能当认证 |
| stats read message | baseline log-only；隔离 SDK 有 test-only provider | 生产语义未闭环 |
| stats write/flush | 24 字节 parser 和本地持久化有测试 | 标题写入与冷启动未闭环 |
| stats enumerator | ByRank/ByXuid 已到达；candidate 单行被消费 | 生产非空结果未闭环 |
| achievements | 本地 manager/记录可持久化；菜单仍为系统 UI stub | 无在线成就同步 |
| friends | `XamUserAreUsersFriends` 返回成功但布尔值固定 0 | 只有 UI 占位路径 |
| session handles | 4 字节虚拟对象；多类 XGI handler 空成功 | 没有真实会话状态机 |
| XNet | loopback/static XnAddr；QoS listen 返回失败 | 没有可玩 LAN 证据 |
| presence/matchmaking | 标题没有已证实的运行时入口 | 不建议实现 |
| 完整 LIVE HTTP/TLS | 需要证书、签名、token、服务信任 | 不实施 |

## 游戏特有的数据面与控制面

### 数据面

排行榜数据面可以独立于 LIVE：

- board/view/column 选择；
- player identity 使用本地合成 XUID；
- 分数或 Best Time；
- rank、排序、分页和好友过滤输入；
- 本地持久化、幂等写和冷启动。

当前真实缺口不在 SQL 或 HTTP，而在标题语义到 view/column 的映射，以及
producer 行的最终字节闭环。

### 控制面

控制面包括 sign-in、online privilege、session search/join、matchmaking、
presence 和服务信任。当前只对 sign-in/privilege 做了窄范围 test-only 覆盖；
没有建立 LIVE 认证、会话托管或网络同步。

`ArcadeInfo.xml` 声明 `MinPlayers=1 / MaxPlayers=1`，且没有多人模式入口证据。
因此排行榜控制面不应被扩张成多人联机项目。

## 为什么暂不直接修生产 provider

可见的安全修正只有两类：

1. 当 spec 为零列时，继续返回空 view header，保持真实请求语义；
2. 在明确的 test-only mapping 表中注入列，仅用于采集与 UI 对照。

直接在生产 provider 中把 view 13 改成 `[1,2]` 或 `[2,1]` 会越过证据边界：

- 可能让四类 board 显示同一投影；
- 可能把 view 64 的 Best Time 错贴到内部 view 13；
- 无法说明初始化、friends/global filter 和 refresh 的语义；
- 只返回 double 而不提供 formatter tick，会让 Time 保持
  `99:59:59.999`，UI 看似“有数据”但时间无效。

这不属于安全的兼容修正，只是把未知语义藏到硬编码后面。

## 精确接入方案

### Phase A：只读配对采集

继续使用隔离 SDK 和默认关闭的双门禁：

```text
compile: HLEIG_XAM_OBSERVE_TEST_ONLY
runtime: debug.hleig.xam_profile_online=1
         debug.hleig.leaderboard_trace=1
candidate: debug.hleig.leaderboard_candidate_response=0
```

必须一次采集以下字段：

- UI 标签和截图；
- `sub_8248E268` 输入 selector、输出 template index；
- `sub_824B69A0` 的 manager table/record 输入与选择状态；
- `sub_824B6DD0` 的 selector、record index 和完整 136 字节 spec；
- `XamUserCreateStatsEnumerator` 的 `by_rank`、pivot、row count、spec count；
- `XamEnumerate` 请求长度、completion result 和完整 2664 字节 buffer；
- UI 列头、排序方向、显示值。

对 Ignition、Trace Route、System Override、Hardware Crack 各运行一次。Capture
记录必须包含 `category_label`，不能只靠文件命名或人工记忆。

### Phase B：最小只读映射表

仅当 Phase A 四类记录都满足
`label + selector + template index + view + columns + UI header` 同时一致后，
在隔离 SDK 增加映射表：

```text
category_id
selector_enum
template_index
view_id
column_ids
sort_column_id
sort_order
unit_status
evidence_sha256
```

映射表默认只用于诊断，不直接替换 provider。若证据表明零列是标题请求构造的
问题，应修标题侧 spec 选择；若证据表明零列合法且 provider 必须补齐 projection，
才在单独 gate 下实现 provider fallback。

### Phase C：生产 provider 闭环

写入链路必须补：

- `XSessionWriteStats` 24 字节自然对齐；
- 12 字节 view header 与 48 字节 input column；
- 本地 best-only 替换；
- `XSessionFlushStats` 持久化屏障；
- 写后 ByRank/ByXuid 读取；
- 进程重启后复读；
- 存档 owner/hash 不变。

只有 non-empty production bytes、UI 语义和冷启动同时成立，才允许
`wire_valid=true`。

### Phase D：Best Time formatter 投影

受控测试已经记录：

- 写入 column 2 的原始 64-bit double；
- UI 显示的 rank、gamertag 和 Time；
- `decimals=4` 的格式输出；
- ByRank/ByXuid 排序结果；
- 重启后是否保持同一值和顺序。

结果显示 double 按毫秒输入，`clock=60`，每 tick 组包含 128 个子 tick。
剩余工作是把该投影从默认关闭的 test-only override 迁移到有证据约束的
provider/title 契约，而不是在 UI 层永久硬编码。

## 验收门槛

最低可接受的 production 证据应同时包含：

1. 四类分类各自出现正确的 label/selector/view/column 配对；
2. 至少两行、两列的 provider 结果，以区分 48/24 与 52/28；
3. 每行 XUID、global rank、NUL 结尾 gamertag、column count 和 pointer 可验证；
4. UI 显示值与 capture bytes 一致；
5. 真实写入后 ByRank/ByXuid 都返回对应行；
6. flush 后进程重启仍可读取；
7. `vt3_save.bin` 和 `SaveGame.header` 哈希不变；
8. 通用画面门禁通过；
9. 测试 APK 恢复到 baseline、进程退出、测试属性清零；
10. 设备熄屏，且遵守 5% 电量 / 45 C 高负载停止条件。

只看到 `997`、空 header、candidate 行、HTTP 200 或警告消失都不满足。

## 法律与安全边界

- 只使用自己持有的游戏、存档和隔离模拟器环境；
- 只使用合成 XUID 和明确标记的本地 gamertag；
- 不导入、截获、生成或复用真实 Xbox LIVE 凭据；
- 不伪造证书、签名、token、账号、presence 或微软服务信任；
- 不绕过 DRM、付费内容、反作弊或所有权检查；
- 默认只监听 loopback；远程实验需用户控制的隔离网络、访问控制和隧道；
- 不扫描公网、不接触生产 Xbox LIVE、不上传真实玩家数据；
- 公开分发前应另行检查游戏 EULA、商标、隐私、数据保留和当地法律要求。

## 本轮测试证据

实际运行：

```powershell
python -m unittest discover -s private-server/tests -v
python private-server/tools/audit_leaderboard_gaps.py
python private-server/tools/audit_evidence.py
python private-server/tools/audit_historical_provider_patch.py
python private-server/tools/check_online_scope_evidence.py
ctest --test-dir private-server/native-hook/build -C Release --output-on-failure
ctest --test-dir C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_observe_20261121\out\build\leaderboard-core-observe -C Release --output-on-failure
```

关键结果：

- Python：新增缺口审计、provider 导出、严格二进制校验和身份安全门后
  共 119 tests，全部通过；
- 缺口审计：9 个 PASS、4 个 BLOCKED，证明早期空 provider、最新 seeded
  provider 非空行和真实写入缺口可以被同时区分；
- 证据审计：静态/ABI 审计保持保守并保留 `wire_valid=false`；动态 v17 trace
  已补上标题真实消费非空 provider 行，不能再引用旧 `title_reachable=false`
  作为最新结论；
- historical provider patch：正反向 apply check 均为 0，candidate 仍默认关闭；
- online scope：12/12 PASS；
- native observe CTest：1/1 Passed；
- leaderboard core CTest：1/1 Passed。

历史 v17 真机运行提供了非空 provider 行和画面证据；本轮新增了异步修复、
缺口审计和设备清理复核，但没有新增真实标题写入或冷启动证据。

## 仍然阻塞

1. 四类 UI label 到 selector/template/view/column 的完整机器关联；
2. 零列 spec 的长期归属：标题应换 spec，还是 provider 始终补齐 projection；
3. 四类各自期望的 column ids、列头和排序键；
4. production double-to-tick 字段同步；
5. `XSessionWriteStats` 真机请求、completion、best-only 和 flush；
6. 真实标题写入产生的 provider 非空 48/24 bytes 和完整 post-enumerate 捕获；
7. 冷启动后生产 provider 的读取与 UI；
8. 多人模式的真实产品入口；当前没有，且资源声明为单人。

## 建议

继续做窄范围本地排行榜，不扩展到多人联机或完整 LIVE 私服。下一步只投入
Phase A 的四类配对采集和 production tick 投影；在映射与契约没有证据前，
不修改生产 provider 的列选择逻辑。
