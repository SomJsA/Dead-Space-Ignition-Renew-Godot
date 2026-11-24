# Dead Space Ignition 私服可行性与协议能力矩阵

日期：2026-11-21

范围：只读整理当前工作区中的标题资源、生成的 XAM 调用、ReXGlue provider、
`private-server/` 适配器与测试、已有真机 capture。本文不执行 ADB，不修改代码，
也不把测试夹具、candidate 编码或本地 HTTP 成功写成“完整私服”证据。

## 结论

当前真机路径为 ReXGlue 进程内榜单。四类默认榜单的 ByRank 和 ByXuid 请求映射已核验。独立 Python HTTP 服务具备本地提交、排序、分页和重启恢复，125 项本地测试通过。v5 在真实胜局后将发榜停点定位到返回 `0x80004005` 的前置请求。v6 已通过构建、打包和 16 项解析断言，于棋盘第 26/37 步暂停。本地真实写入、flush、冷启动双路径复读及正常时间显示仍待验收。 [榜单采集](LEADERBOARD_CATEGORY_CAPTURE_20261121.md) · [v6 暂停点](LEADERBOARD_CATEGORY_CAPTURE_20261121.md#v6-真机暂停点) · [独立服务说明](../private-server/README.zh-CN.md)

当前可以成立、也最适合继续投入的范围是：

```text
Dead Space Ignition (58410A7B) guest
  -> ReXGlue 进程内 XAM stats/provider
  -> 本地排行榜语义、持久化和只读标题 UI
  -> 合成 XUID 与测试 profile
```

不能把现状表述为“完整 Xbox LIVE 私服”：

- `ArcadeInfo.xml` 明确声明 `MinPlayers=1 / MaxPlayers=1`，没有可玩多人模式的
  产品证据。
- 标题确实导入 session、XNet、QoS 和 socket API，但现有 handler 大量是空成功，
  QoS listen 返回失败；这些导入不等于存在可玩的 LAN、System Link、co-op 或
  matchmaking。
- 标题真实到达过 ByRank/ByXuid stats enumerator，并消费过 test-only candidate
  行及 seeded provider 行；但还没有由真实游戏过程产生 `XSessionWriteStats`，
  也没有完成 flush 后冷启动复读，所以 `wire_valid=false`。
- 独立 `private-server/` 的 `/v1/info` 仍应报告：

```text
title_reachable=false
live_compatible=false
xbox_live_auth=false
```

这里的 `title_reachable=false` 指标题不能在未接入 XAM adapter 时直接调用本地
HTTP 路由；不要和 test-only 进程内 provider 已到达标题 enumerator 的证据混为一谈。

### 公网部署文件

独立 HTTP 服务已提供 Linux Docker Compose 部署包，支持公网 IPv4、IPv6 和随地址更新的域名。包内包含 Caddy HTTPS、Bearer 密钥挂载与 SQLite 持久化卷。本机以可信测试 CA 验证了 HTTPS、鉴权和重建容器后读回成绩。公网证书签发和 APK 对远程服务的联通需在选定部署地址后验证。 [部署包](../artifacts/private-server-deploy-20261121/hleig-private-server-20261121.zip) · [部署说明](../private-server/deploy/README.zh-CN.md) · [校验清单](../artifacts/private-server-deploy-20261121/verification.json)

## 证据等级

| 等级 | 含义 | 本文使用规则 |
| --- | --- | --- |
| A | 真机同进程消费、完整 capture、独立反汇编或可重放字节直接证明 | 只用于“已成立”表述 |
| B | 生成代码、标题资源、SDK/provider 源码、serializer 和 focused tests 直接证明 | 可用于“已实现”或 ABI 状态 |
| C | 多条证据支持，但缺一次生产语义闭环 | 只能写“候选”或“需真机证据” |
| D | 未确认 | 不能作为实现依据 |

“API 返回成功”“看到 997”“本地 HTTP 200”“candidate 行能显示”都不是完整
wire 兼容证明。

## 标题范围核对

| 事实 | 证据 | 结论 |
| --- | --- | --- |
| Title ID 为 `58410A7B` | `game/unpacked/ArcadeInfo.xml:2`；十进制 `1480657531 = 0x58410A7B` | A/B，已确认 |
| `MinPlayers=1`、`MaxPlayers=1` | `game/unpacked/ArcadeInfo.xml:2` | A/B，已确认 |
| 产品级排行榜定义是 view 64 / column 2 / Double / Ascending / 4 decimals | `game/unpacked/ArcadeInfo.xml:16` | A/B，已确认 |
| 标题导入本地 profile、stats、session、XNet 和 marketplace API | `projects/ds_ignition/generated/default/ds_ignition_init.cpp:13866-14000` | B，已确认“有入口”，不证明可用 |
| 四个排行榜分类均有 UI | `analysis/leaderboard_consumer_re_20261121.json` 中的 Ignition、Trace Route、System Override、Hardware Crack 字符串和图 | B，分类名称已确认 |
| 当前已配对分类 | 四类默认榜单 ByRank/ByXuid 请求均已验证。Ignition 为 `0 → 3 → 16`，Trace Route 为 `5 → 0 → 13`，System Override 为 `35 → 1 → 14`，Hardware Crack 为 `20 → 2 → 15`。 | Ignition 请求列 `[1]`，其余为空。每类本轮均无成绩行，非空数据仍待验收。 [采集证据](LEADERBOARD_CATEGORY_CAPTURE_20261121.md) |
| 当前标题静态 stats spec | `view=13`、`columns=0`，静态 spec 地址 `0x820DACE8` | A，真机与 ROM 字节一致 |
| 多人可玩性 | 没有运行时 session search/join、双端握手、状态同步或产品入口证据 | D，不能宣称 |

`ArcadeInfo.xml` 的 view 64 是产品排行榜元数据；内部模板表包含 view 13..63，
index 51 再对应 view 64。不能把 view 64 直接等同为 view 13..20 中的某一个。

## 协议与 ABI 矩阵

| 协议面 | 已确认格式/行为 | 当前证据等级 | 现在能做什么 | 不能据此宣称什么 |
| --- | --- | --- | --- | --- |
| XAM stats app/message | app `0x000000FB`；read `0x000B0021`；write `0x000B0025`；flush `0x000B0026` | A/B | 严格分派和本地语义转发 | 不证明真实 LIVE HTTP/TLS |
| `XUserReadStats` | 28 字节大端请求。字段包含 title、XUID count/ptr、spec count/ptr、result size/ptr | A/B。v5 真机在 Hardware Crack 1 赛后捕获了 view 15、零列的 `0xB0021` 旧成绩查询。 [真实捕获](../artifacts/leaderboard-genuine-write-20261121/device-hardware-crack-native-v5/xam-observe-033c3a63011f45c9.jsonl) | 可解析、可调用本地 backend | 真实非空成绩的写回与复读待验收 |
| `XSessionWriteStats` | 自然对齐 24 字节：session ptr、padding、XUID、view count、views ptr | B；真机写入次数为 0 | 可做本地 best-only 持久化 | 不能声称游戏已经提交过真实成绩 |
| `XSessionFlushStats` | 与 write 共用的 24 字节请求 | B；真机未观测 | 可做同步持久化屏障/no-op | 不能声称 flush 后冷启动已经通过 |
| stats spec | 136 字节；view id、column count、最多 64 个 big-endian `u16` column | A/B | 可严格解析，缺列时 fail-closed 或诊断推导 | 不证明四类 UI 的 column 语义 |
| write view / property | 标题的 12 字节 view 头指向 24 字节步长的输入属性，含原始 property tag、type、value。v6 原生写入候选按 24 字节步长解析。 | B，组包与转发静态核对 | 以真机属性捕获验证本地 store 解析 | 真实写入请求和属性值待采集。 [写入边界](LEADERBOARD_CATEGORY_CAPTURE_20261121.md#真实写入与持久化边界) |
| 标题结果容量 | `2664` 字节；生成代码算术为 `8 + 16*views + 52*rows + 28*columns*rows` | A/B | 用作标题容量上界 | 52/28 不是已证明的 consumer stride |
| consumer result layout | 结果 header 8、view 16、row 48、column 24；大端；guest pointer 基于结果 buffer | A | 可编码被标题消费的 48/24 行 | 不能写自造 tail，不能把 52/28 当实际字段 |
| row 字段 | `+0 XUID`、`+8 rank`、`+12 padding`、`+16 i64 rating`、`+24 char[16]`、`+40 count`、`+44 pColumns` | A | 只写已证字段 | 不写 `row+12` 为 flags，不重解释 `row+16`，不加第三列携带 tick |
| column 字段 | `+0 u16 id`、`+8 u8 type`、`+16 8-byte value bits`，下一列 `+24` | A | 可编码 INT32/DOUBLE | 不写 `column+24` tail |
| `XamEnumerate` | `997` 在 stats 枚举路径可表示 pending；结果 buffer 必须在返回前可读，deferred completion 随后成功 | A | 可由 provider 返回非空结果 | 只看到 `997`、空 header 或 success log 不等于完成 |
| ByRank / ByXuid | ByRank pivot 是全局 rank 起点；ByXuid pivot 是 XUID；缺失 ByXuid pivot 返回空 | A | 本地排序、分页、保留全局 rank | 不证明好友或真实全局玩家图 |
| Best Time double | candidate 受控两行证明 `1000.0 ms -> 00:00:01.000`、`60000.0 -> 00:01:00.000` | A（test override） | 服务保存原始毫秒 double 并可投影 tick | production formatter tick 同步尚未接入 |
| formatter tick | `ticks = milliseconds * clock * 128 / 1000`，实测 `clock=60`；默认 sentinel `FFFFFFFF` 显示 `99:59:59.999` | A（受控） | 用于 sidecar 校验和诊断 | tick 不是 48 字节 row 的新字段 |
| gamertag | 16 字节 inline `char[16]`，当前 candidate 使用 ASCII 15 bytes + NUL | A（consumer），D（完整编码） | 只使用明确标记的 ASCII 本地名 | UTF-8/ANSI/其它 8-bit 编码不能宣称已解决 |
| 四类 selector/view/column | 四类默认榜单双路径请求已配对 | A，默认榜单读请求映射 | 可按实测 selector 与模板定位首张榜单 | 其他关卡和真实成绩列语义继续验证 |

关键源码：

- `private-server/hleig_private/xam_compat.py:17-46,74-172`
- `private-server/hleig_private/adapter/candidate_results.py:32-95,287-428`
- `private-server/hleig_private/adapter/dispatcher.py:122-563`
- `projects/ds_ignition/src/leaderboard_candidate_encoding.h:19-132`
- `projects/ds_ignition/tests/test_leaderboard_candidate_encoding.cpp:41-142`

## 可做

“可做”表示在当前安全边界内可实现或已经实现；不等于所有生产语义都已闭环。

| 能力 | 当前状态 | 证据 | 执行边界 | 最小验收 |
| --- | --- | --- | --- | --- |
| ReXGlue in-process provider | 已实现 test-only provider；真实 provider 可由本地 view-13 记录推导两列并产生 120-byte 行 | `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/app/xgi_app.cpp:468-706`；`.../src/xam/leaderboard_stats_core.cpp:246-487`；`docs/LEADERBOARD_PROVIDER_ASYNC_20261121.md` | compile guard + runtime guard；精确 title/id/view/XUID allowlist；默认失败回退 guest 原路径 | provider 只替换已允许的 stats 分支，其他 XAM 行为不变 |
| 本地排行榜数据面 | SQLite/JSON、提交、排序、分页、全局 rank、best-only、重启恢复均有实现和 focused tests | `private-server/hleig_private/db.py:241-584`；`private-server/tests/test_service_enumerator_e2e.py:168-315`；`private-server/tests/test_private_server.py:189-492` | 默认 loopback；非 loopback 必须显式 opt-in；Bearer 只是本地访问控制 | 两用户分数排序、分页、重复提交、重启后一致 |
| ByRank / ByXuid 语义 | 已在标题侧到达；本地 service 和 provider 都有 pivot 处理 | `docs/PRIVATE_SERVER_LEADERBOARD_CANDIDATE_20261121.md`；`private-server/tests/test_private_server.py:276-324` | 不伪造真实好友或全局玩家；只使用合成/本地数据 | 同一记录通过 ByRank 和 ByXuid 返回一致 rank |
| 合成 XUID / 本地 profile | 固定 `B13EBABEBABEBABE`；标题已有本地 profile 路径 | `projects/ds_ignition/xam_profile_compat/src/xam_profile_compat.cpp`；`projects/ds_ignition/xam_profile_compat/tests/test_xam_profile_compat.cpp` | 不导入真实微软账号、证书、token 或生产身份 | user 0 本地登录、启动、存档和退出稳定 |
| 本地持久化 | HTTP service 有 SQLite/JSON 和原子 JSON 快照；provider 有 per-XUID `stats.bin` | `private-server/hleig_private/db.py`; `private-server/hleig_private/json_store.py`; `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/leaderboard_store.cpp:25-138` | 只写测试 profile；测试 seed 结束删除；不修改真实用户存档 owner | write、kill、relaunch 后记录还在；save/header hash 不变 |
| `stats.bin` 导出 | SQLite/JSON -> ReXGlue provider 格式；支持 XUID/view 过滤、FILETIME、原子写 | `private-server/hleig_private/provider_store.py:1-175`; `private-server/tools/export_provider_store.py`; `private-server/tests/test_export_provider_store.py`; `artifacts/private-server-smoke-20261121/provider-from-service.bin` | 文件只落到明确 test profile 的 leaderboard 目录；不得扩散到真实 XUID | 导出字节可被 provider 读取，过滤前后行集合符合预期 |
| 标题内只读排行榜 UI | candidate 和 seeded provider 都被标题显示过 rank、gamertag、Time；v21i 两行显示正确时间 | `artifacts/leaderboard-request-trace-expanded-20261121/v14-03-table-candidate-small.jpg`; `artifacts/leaderboard-request-trace-expanded-20261121/v17-03-provider-async-small.jpg`; `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/trace-route-table-2-small.jpg` | 只能展示本地/合成行；不得冒充官方 LIVE 结果 | 独立 UI 或标题表内显示与 guest bytes 一致，画面门禁通过 |
| 本地 achievement 状态 | SDK achievement manager 可本地解锁、列时间和持久化 | `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/achievement_manager.cpp`; `.../src/xam/app/xgi_app.cpp` | 本地副本 only；不用于绕过付费、DRM 或在线成就校验 | 冷启动后解锁状态保持；UI 明确本地来源 |
| 本地只读管理接口 | `/v1/leaderboard`、`/v1/stats/*`、`/v1/achievements/*` 等 loopback JSON 接口 | `private-server/README.zh-CN.md`; `private-server/hleig_private/http_server.py` | 直接 HTTP 不是 LIVE 协议；无 TLS 不应远程裸用 | 本机读取、鉴权、413/401 关闭连接、重启恢复均通过 |

### 可做范围的实现前置条件

1. provider 不能只因为 `profile_online` 为真就自动武装。最终 gate 至少同时检查：
   Title ID `58410A7B`、合成 XUID、明确允许的 view、compile guard 和 runtime gate。
2. 所有测试 property 应在进程启动时冻结一次；不能在请求中途改变后继续消费旧队列。
3. candidate response、time override 和 provider 必须默认关闭；只读 observe 与写入
   provider 分开控制。
4. 48/24 row 保持现有语义；tick 使用带 origin/generation 的 formatter sidecar，
   不通过 `row+12`、`row+16` 或第三列夹带。
5. `0 ms` 是合法值并映射为 `0` tick；非有限、负值、无效 clock 必须 fail-closed。
6. 所有结果写入先验证 guest 地址范围、容量和 32 位地址溢出；失败时保留 guest
   原返回路径。

## 需证据

“需证据”表示可能有产品入口，但当前不能安全实现或不能宣称已完成。

| 能力 | 当前已知 | 缺什么 | 最小真机验证 | 通过后才允许的结论 |
| --- | --- | --- | --- | --- |
| 标题内真实比赛结果 | 标题有 Best Time/view 64 元数据，也有 write ABI 解析，但真机 write 次数为 0 | 真实游戏过程产生的 24-byte `XSessionWriteStats`、view bytes、value bits、completion | 完成一局，捕获 title write；记录 view/column/value、时间和 guest buffer | 可称“标题产生的本地成绩已接入” |
| 四类排行榜映射 | 四类默认榜单首张页面均有同轮 UI 和两条读请求证据 | 各子榜单和非空结果的实际列值、排序语义 | 用真实比赛数据验证同一榜单写、读与 UI 结果 | 可把首张榜单的请求映射推进到正式成绩验收 |
| production provider 非空读取 | seeded view-13 记录已通过真实 provider 产生 120-byte 行并被标题消费 | 不是 seed，而是由标题写入/真实本地服务导出的同源记录 | 真实 write 后 ByRank、ByXuid 各读一次；至少两行两列；UI 值与 bytes 一致 | 可从“test-only/seed 可显示”升级为“production data path” |
| write / flush / 冷启动 | service 和 provider 有本地持久化测试；真机 write/flush 未观测 | 标题 side 的 write、flush、进程终止、重启复读 | write -> flush -> kill/relaunch -> ByRank/ByXuid 复读；更快/更慢/相同值各一次 | 可称本地排行榜写回和耐久性闭环 |
| Best Time production tick | 正常 Time 经 `~i64Rating.low32` 得到 ticks。受控双行测试使用毫秒输入和 time override。 | 保存并读回真实 rating，验证每个实际玩法的原始字段及正常显示。Timed Ignition 的 view 64 列 2 另有小数分钟值。 | 关闭覆盖，从真实成绩捕获原始 rating、返回行、UI ticks 和有限显示时间 | 可称 production Time formatter 已接入。 [时间字段证据](LEADERBOARD_CATEGORY_CAPTURE_20261121.md#正常时间字段) |
| gamertag 编码 | ASCII 15-byte + NUL 在 candidate 中可显示 | 真实 consumer 对非 ASCII/本地 8-bit 编码的要求 | 只使用标记为 synthetic 的本地名测试 ASCII 与一个受控非 ASCII 样本 | 可确定 UI 名编码；否则仅限 ASCII |
| Friends 过滤 | `XamUserAreUsersFriends` 有调用，当前结果固定 0；没有好友枚举器证据 | 本地好友图或真实调用/UI 消费 | Friends 过滤页出现明确 synthetic 行，并伴随调用和 UI 对照 | 可称“本地好友过滤测试”，不能称 LIVE friends |
| 云存档 | 有本地 `XamContentCreateEx` save/content 路径；没有云端上传/下载 API、端点或 replay | 标题实际发起的云存储调用、身份、同步冲突和恢复语义 | 先观测是否存在 remote content/storage 消息；若没有，保持不做 | 只有捕获后才能讨论本地云存档替身 |
| 标题更新 | 当前只有本地文件/内容；游戏包内文件名不能证明在线 title update | 更新发现、下载、版本校验和冷启动替换证据 | 捕获更新请求/端点或确认标题没有该路径 | 不能把现有本地资源称为“更新私服” |
| DLC / 内容下载 | 现有 SDK 对标准 XBLA trial-to-full unlock offer 做本地 marker（`PC_XBLA_UNLOCK_20261115.md`），这不是 DLC catalog/download | 非 unlock 的 content request、catalog、包下载、安装与授权语义 | 捕获 `XamShowMarketplaceUI` 的非 unlock 请求或内容枚举/下载 | 只能先保留“本地 entitlement/unlock”，不能称 DLC 私服 |
| LAN / System Link / session | 标题导入 XNet/session；SDK session handler 多为 not-filled success，QoS listen 失败 | 真实 session search/join UI、消息、双端握手、成员/断线语义 | 双端隔离 LAN：search、join、leave、reconnect、画面和保存 | 只有双端闭环后，才可讨论 LAN 私服 |

### 云存档、更新、DLC 的严格区分

- 本地 save/content 成功不是云存档。
- `Update/Resource/*.xpac` 一类包内文件不是在线更新服务。
- XBLA trial-to-full unlock marker 是本地 entitlement 模拟，不是 DLC 商店、
  内容下载或微软授权链。
- 在这三项各自出现真实标题消息和消费者前，应保持“需证据”，不得预先设计
  伪造服务端点。

## 不做

以下项目不是“再逆向一点就能做”，而是当前项目的明确安全边界：

| 不做项 | 原因 | 明确禁止的实现方式 |
| --- | --- | --- |
| 伪造 Xbox LIVE 证书、签名或 token | 会冒充生产服务信任链 | 生成/复制证书、签名、TICKET、XSTS 或 token |
| 使用真实账号或真实身份凭据 | 涉及账号、隐私和授权 | 导入真实 XUID、账号密码、设备凭据或生产 profile |
| Presence | 标题没有已证实的 Presence 消费者 | 伪造他人在线状态、好友卡或社交授权 |
| Matchmaking | 标题没有已证实的可玩多人入口，资源为单人 | 伪造匹配结果、会话列表或所谓在线对战 |
| 写真实 XUID | 会把本地测试数据混入真实账号语义 | 用真实 XUID 作为 provider seed、HTTP 提交或 stats row |
| 全局限放 online privilege | state 2/251/252 是窄范围测试门，不是认证 | 让所有用户、所有 mask 或所有 title 都看似在线 |
| 修改 `MaxPlayers` 伪装多人产品 | 元数据不是玩法入口 | 改 ArcadeInfo、伪造 session details 或强制联网 UI |
| 绕过 DRM、付费内容、反作弊或所有权 | 超出兼容层职责 | 修改 license、签名或服务校验来实现付费内容 |

## 完整私服的验收门槛

只有以下条件分别满足，才可以按能力名称升级结论；不能用一个成功跳过其它项。

### A. 环境与身份

- 精确标题 `58410A7B`。
- 仅使用合成 XUID，例如 `B13EBABEBABEBABE`；多用户测试必须逐个标记 synthetic。
- provider、candidate、time override、HTTP remote access 默认关闭。
- compile gate 和 runtime gate 必须同时成立；provider allowlist 不能只由
  profile-online 推导。

### B. 读取与画面

- 同一 capture 包含 UI 分类、selector、136-byte spec、ByRank/ByXuid pivot、
  `XamEnumerate` 返回 bytes、UI 排名/名字/Time。
- 至少两行两列，足以区分 consumer 48/24 和容量 52/28。
- 行 XUID、global rank、NUL 结尾 gamertag、column count、pColumns 范围全部有效。
- 时间有限且不显示 sentinel `99:59:59.999`。
- `tools/check_game_frame.py` 或对应 frame gate 通过；黑屏、整屏绿色、过曝、
  画面扁平、HUD 遮挡误通过都算失败。

### C. 写入与冷启动

- 捕获标题真实 `XSessionWriteStats` 24 字节请求、12 字节 view 头和每条 24 字节输入属性。
- 只保留更快 Best Time；更慢值不覆盖；相同值幂等；0 ms 与 invalid 分开。
- 捕获 `XSessionFlushStats`，随后终止进程并冷启动。
- 冷启动后 ByRank 和 ByXuid 都返回同一条本地记录，UI 值与 bytes 一致。

### D. 存档与清理

- `vt3_save.bin` 和 `SaveGame.header` 前后 SHA-256 一致。
- 恢复 baseline APK，结束游戏进程，删除测试 seed 和测试属性。
- 设备最终熄屏；遵守 5% 电量、45 C 高负载停止线和后台时限。

### E. 分面能力

- 云存档、更新、DLC 分别提交自己的标题消息、端点、消费者和冷启动证据。
- LAN/System Link 另做双端 capture；在此之前不能把 session handler 的成功返回
  当联机证据。
- Presence、matchmaking、真实账号和 LIVE 信任链不进入验收队列。

## 推荐的下一步最小验证

按顺序做，任一步失败就停止后续升级：

1. **冻结 provider gate**：确认只要 title、合成 XUID、允许 view 和双 gate 不匹配，
   guest 原路径完全不变；检查 property 只冻结一次。
2. **四类只读配对**：每类一次独立 run，采集 label、selector、template、136-byte
   spec、ByRank/ByXuid、UI header 和截图。重点是拿到可机器关联的同一 capture，
   不是凭文件名猜映射。
3. **两行两列生产读取**：先由本地 service 导出明确 synthetic 的 `stats.bin`，再验证
   provider 非空行、48/24 pointer 范围和 UI；此阶段仍保持 `wire_valid=false`。
4. **真实比赛写入**：完成一局，捕获 title-originated 24-byte write；确认 view、
   column、double bits 和 Best Time。
5. **flush + 冷启动**：flush 后杀进程重启，ByRank/ByXuid 同源复读；同时核对存档
   哈希和画面门禁。
6. **Time formatter production 化**：关闭 test override，原样保存和返回标题的有符号
   `i64Rating`，并实测正常 UI 对低 32 位取反后的 tick 和显示时间。
7. **只对已观测能力继续**：云存档、更新、DLC、LAN 各自重新立项；没有消息和消费者
   就保持不做。

## 当前结论等级

| 结论 | 等级 | 说明 |
| --- | --- | --- |
| 本地 HTTP/SQLite/JSON 排行榜语义 | B | 代码和 focused tests 支持；尚无标题真实写入 |
| test-only candidate 被标题消费 | A | 真机显示 rank/gamertag/Time，但 `wire_valid=false` |
| seeded provider 返回非空 48/24 行 | A（运行）/C（来源） | 真实 provider 消费成立；records 是 synthetic seed |
| production 标题 write -> flush -> cold restart | D | 尚未成立 |
| 四类 UI 到 selector/view/column 映射 | A，默认首张榜单 | 四类同轮 UI 与双路径请求已关联，空结果范围之外继续验证 |
| 本地 `stats.bin` 导出 | B | serializer、CLI、路径与测试存在 |
| 完整 Xbox LIVE 私服 | D/不做 | 需要伪造生产信任链，安全边界禁止 |
| 可玩 LAN/多人与 matchmaking | D/不做 | 资源为单人；没有产品入口和双端证据 |
| 云存档、更新、DLC 私服 | D | 没有标题侧协议与消费者证据 |

## 证据索引

| 文件 | 用途 |
| --- | --- |
| `game/unpacked/ArcadeInfo.xml` | 单人人数、成就数、view 64 Best Time |
| `docs/ONLINE_LEADERBOARD_PRIVATE_SERVER_RESEARCH_20261121.md` | 联机范围、阶段和真机边界 |
| `docs/PRIVATE_SERVER_LEADERBOARD_CANDIDATE_20261121.md` | candidate 行真机消费 |
| `docs/LEADERBOARD_PROVIDER_ASYNC_20261121.md` | seeded provider 120-byte 行、997 与时序 |
| `artifacts/leaderboard-provider-formatter-20261121/device-run-v21i/acceptance.json` | v21i registry、two-row、XAM、frame gate 与清理总验 |
| `docs/PRIVATE_SERVER_ONLINE_SCOPE_20261121.md` | session、XNet、friends、完整 LIVE 边界 |
| `docs/PRIVATE_SERVER_MENU_GATE_20261121.md` | 基线 LIVE 警告与画面证据 |
| `docs/HANDOFF_20261121.md` | provider、画面门禁、Time formatter 和清理状态 |
| `private-server/README.zh-CN.md` | 本地 service、REST、身份、provider 导出 |
| `private-server/hleig_private/xam_compat.py` | 28/24 请求、136/12/48 ABI |
| `private-server/hleig_private/adapter/candidate_results.py` | 2664 capacity、48/24 candidate、`wire_valid=false` |
| `private-server/hleig_private/adapter/dispatcher.py` | fail-closed 适配器、write/flush/read |
| `private-server/hleig_private/db.py` | SQLite 排行榜、排序、持久化 |
| `private-server/hleig_private/provider_store.py` | ReXGlue `stats.bin` test fixture serializer |
| `private-server/tools/export_provider_store.py` | SQLite/JSON -> provider store |
| `private-server/tests/test_xam_adapter.py` | ABI、candidate、fail-closed、HTTP adapter |
| `private-server/tests/test_service_enumerator_e2e.py` | write/read/ByXuid/重启 E2E |
| `private-server/tests/test_private_server.py` | HTTP、排序、持久化、view 64、鉴权 |
| `projects/ds_ignition/tests/test_leaderboard_candidate_encoding.cpp` | 48/24 编码和 tick 边界 |
| `analysis/private_server_leaderboard_candidate_20261121.json` | `wire_valid=false` 与缺口 |
| `analysis/leaderboard_time_formatter_20261121.json` | 毫秒 -> tick -> UI 证据 |
| `analysis/leaderboard_consumer_re_20261121.json` | 四类字符串、row/column offsets |
| `tools/check_game_frame.py` | 非空、对比度、结构、稳定态画面门禁 |
| `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/app/xgi_app.cpp` | stats provider/write/flush 分支 |
| `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/leaderboard_stats_core.cpp` | 本地 entries、排序、48/24 EncodeResults |
| `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/leaderboard_store.cpp` | per-XUID `stats.bin` 路径与加载 |
| `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/xam_net.cpp` | loopback XNet、QoS listen 失败 |
| `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_observe_20261121/src/xam/xam_ui.cpp` | 仅 XBLA unlock 的本地 marketplace 行为 |

本文没有新增 ADB run，没有修改任何源码、存档、测试 APK 或设备状态。
