# Dead Space Ignition 联机内容与私服边界

日期：2026-11-21

范围：只读检查当前工作区中的 `game/unpacked`、生成的标题代码、现有 XAM
观察证据、隔离 ReXGlue SDK 和 `private-server/`。本任务没有访问设备、安装
APK、连接 Xbox LIVE、使用真实账号、证书或 token，也没有修改实现代码。

> 最新落地复核：标题仍静态请求 `view=13 / requested_columns=0`。没有本地
> 记录时 provider 只返回 `required=8` 的空 header；最新 seeded-store v17
> run 已由真实 provider 推导两列、返回 `required=120` 并产生被消费的
> 48/24 行，且没有启用 candidate hook。真实标题写入、flush 和冷启动仍未
> 闭环，所以 `wire_valid=false`。当前标题的资源声明仍为
> `MinPlayers=1 / MaxPlayers=1`，会话 handler 多为空成功，XNet QoS 不可用。
> 因此本阶段不建议投入多人联机或完整 LIVE 私服；唯一合理的最小路径仍是
> 本地排行榜 provider、精确分类映射和受控写回/冷启动验证。
> 详见
> [`ONLINE_LEADERBOARD_PRIVATE_SERVER_RESEARCH_20261121.md`](ONLINE_LEADERBOARD_PRIVATE_SERVER_RESEARCH_20261121.md)
> 和 [`LEADERBOARD_PROVIDER_ASYNC_20261121.md`](LEADERBOARD_PROVIDER_ASYNC_20261121.md)。

## 结论

一句话：这个标题适合做“ReXGlue 进程内的本地排行榜数据替代”，不适合做
“完整 Xbox LIVE 私服”；排行榜以外的联机能力目前没有足够的标题侧入口证据。

更具体地说：

1. 本地单机私有排行榜服务在数据面和 ABI 层已经可运行；真机已经到达
   `XamUserCreateStatsEnumerator` / `XamEnumerate`。候选 48/24 结果也已被标题
   消费者显示，但生产 provider 的 view/column 映射尚未闭环，`wire_valid=false`。
2. 成就可以本地持久化，也可以做本地成就页；在线成就同步没有实现，当前标题的
   Achievements 菜单调用仍落在系统 UI stub 上。
3. `ArcadeInfo.xml` 明确声明 `MinPlayers=1`、`MaxPlayers=1`，没有证据表明
   这个产品存在可玩的在线对战、合作、匹配或 System Link 模式。
4. 标题导入了会话句柄和基础网络 API，当前运行时也有若干 `0xFB` 会话消息
   处理器，但主要是“返回成功、不建立会话、不返回搜索结果”的空壳。不能把
   这些成功返回解释成 LAN 或 LIVE 联机已经可用。
5. `/xstats/*.ashx`、证书、签名和 token 校验属于系统 LIVE 客户端层。直接冒充
   这一层不仅工程范围大，而且越过本项目的安全边界。

## 证据等级

| 等级 | 含义 | 本文用法 |
| --- | --- | --- |
| A | 真机日志、画面或同进程捕获直接证明 | 只用于已经实际观测的行为 |
| B | 标题静态调用、资源清单、SDK 实现可直接确认 | 用于入口和当前实现状态 |
| C | 调用图或字符串支持，但缺运行时闭环 | 只能写“高可信候选” |
| D | 尚未确认 | 不作为实现依据 |

“有导入”“有调用点”“调用返回成功”“真机消费了数据”是四件不同的事。
本文不会把 UI 占位文案、空成功或 `997` pending 当成协议成功。

## 能力矩阵

| 能力面 | 标题实际入口或证据 | 本地伪造/语义替代 | 所需协议或 ABI | 当前状态 | 验证门槛 | 法律与安全边界 |
| --- | --- | --- | --- | --- | --- | --- |
| 本地 profile / sign-in | 导入 `XamUserGetSigninState`、`XamUserGetXUID`、`XamUserGetName`；`ds_ignition_init.cpp:13882-13884` | 可以，仅限合成本地用户 | 单 seat、`SignedInLocally=1`、固定合成 XUID | 已实现本地 profile；默认不是 LIVE | 真机仍能启动、存档、退出 | 不导入真实账号；不把本地用户伪装成微软账号 |
| LIVE privilege / online ready | 导入 `XamUserCheckPrivilege`；`sub_824BBB68` 检查 state 2 后探测 mask 252/251 | 可以做窄范围测试覆盖，不能成为生产认证 | state 2 + privilege 251/252，标题专用窄门 | 基线 privilege 输出 0；最新 trace 中 privilege 调用 0 | native 1→effective 2、native 0→effective 1、警告消失、随后出现真实 stats 请求 | 只允许 user 0、合成 XUID、251/252；不能全局放开权限或伪造 LIVE 身份 |
| 排行榜读取 `XUserReadStats` | `sub_8214CB10` 发 app `0xFB`、message `0x000B0021`、28 字节；`ds_ignition_recomp.23.cpp:1791-1871` | 可以，在 XAM 边界返回本地数据 | 28 字节大端请求；结果 header 8、view 16、consumer row 48、column 24 | 本地 provider 与 HTTP 服务已实现；标题已走枚举路径，`XUserReadStats` 消息路径尚未命中 | 真机出现 `0x000B0021`，非空结果被消费，UI 显示 rank/gamertag/time | 只读本地数据；不接受真实 LIVE token；结果编码未 wire-valid 前默认关闭 |
| 排行榜写入 `XSessionWriteStats` | message `0x000B0025`，自然对齐 24 字节；标题选择记录链路已定位 | 可以，仅保存本地最佳成绩 | 24 字节请求；12 字节 view header；48 字节 input column | 服务、JSON/SQLite 持久化和 test-only provider 已实现；真机写入 0 | 观测 24 字节请求、字段边界正确、重启后恢复、重复提交语义稳定 | 只用合成 XUID；gamertag 限界；不允许把伪造数据上报到真实 LIVE |
| 排行榜 flush `XSessionFlushStats` | message `0x000B0026`，24 字节 | 可以做同步持久化兼容 no-op | 与 write 共用请求布局 | 服务提供兼容 flush；标题请求未观测 | flush 后立即重启仍能读到已提交记录 | 不把它当作远端发布成功；不得暗示微软服务已确认 |
| 排行榜枚举 | `XamUserCreateStatsEnumerator` + `XamEnumerate`；`sub_824B6D18` 选择 ByRank/ByXuid | 可以，本地多行结果 | 136 字节 stats spec；pivot 按 ByRank/ByXuid 解释；主路径 2664 字节 buffer；consumer 48/24 | ByRank/ByXuid 已在真机命中；test-only candidate 1 行已显示 rank/gamertag/time；生产 provider 当前 spec 得到 columns=0 | 非空 2 行以上 production result，48/24 stride 与 UI 同时成立 | 不按真实 XUID 前缀猜账号格式；不伪造真实好友或全局玩家 |
| 成就菜单 | 导入 `XamShowAchievementsUI`；标题 wrapper `sub_8214A5B0`；`ds_ignition_recomp.56.cpp:1887-1892` | 可以做本地成就页或 overlay | 当前入口无复杂参数；若要自绘，需从本地 achievement manager 取 metadata/unlock | 菜单入口存在；离线 SDK 将该 API 导出为系统 UI stub | 点击菜单后出现稳定本地成就页，返回/转场正常 | 不声称是官方 Achievements UI；不向真实服务写在线解锁 |
| 成就写入与持久化 | `ArcadeInfo.xml` 声明 12 个成就；SDK 有 `XGIUserWriteAchievements` 和本地 manager | 可以本地解锁、记录时间和列表 | XGI 消息 `0x000B0008` 的 8 字节 header 加 entry；本地 TOML 状态 | manager 已持久化；标题对 `0x000B0008` 的运行时调用未在本任务证实 | 观测写入或明确测试路径；冷启动后解锁状态保持；UI 可列出 | 只写本地副本；解锁条件不能用于绕过付费/DRM；多用户需明确隔离 |
| 成就枚举 | SDK 支持 `XamUserCreateAchievementEnumerator` | 可以本地语义替代 | `X_ACHIEVEMENT_DETAILS`、字符串 flags、unlock time | 该 API 未被标题直接导入；当前菜单不依赖它 | 若未来接入，需真机枚举和本地页显示 | 不把本地解锁标记冒充在线成就；不写真实账号 |
| Presence | 未发现标题导入的 Presence API；LIVE base 只有无状态初始化日志 | 可以做本地“当前状态”展示，但不是 LIVE presence | 当前无已证实标题 ABI | `XPresenceInitialize` 返回成功但没有在线状态机 | 必须先观测真实标题调用和消费者 | 不收集或上传真实玩家状态；不做欺骗性的官方在线展示 |
| Friends | 导入并调用 `XamUserAreUsersFriends`；`sub_8233AED0` 内调用；SDK 当前输出 0 | 可以本地合成好友图，供排行榜过滤做测试 | 当前调用只需结果布尔；完整好友列表需要额外枚举协议 | 当前运行时固定 `are_friends=0`；好友枚举器未被标题导入 | 好友过滤页出现真实行并伴随调用/capture，而不是占位文案 | 不导入真实好友关系；不伪造社交授权；UI 必须标明本地/合成 |
| Game invite / messaging | 无标题导入证据；LIVE base 的邀请读取返回失败 | 不建议做 | 当前无可实现 ABI | 不可用 | 先发现真实入口 | 不冒充微软消息服务；不处理真实邀请 |
| Session handle / lobby search | 导入 `XamSessionCreateHandle`、`XamSessionRefObjByHandle`；XGI 处理 session create/join/search 消息 | 技术上可做本地/局域网语义层，但不能因成功返回就宣称为联机 | XGI `0x000B0010/11/12/14/15/16/18/1A/1B/1C/1D/1E/1F` 等消息 | 句柄只是 4 字节虚拟对象；多个 handler 返回成功但不填搜索/详情结果 | 需先有菜单到 session search/join 的运行时调用图、结果 ABI 和双机测试 | 不伪造 LIVE session 信任；LAN 仅限合成账号和用户自建数据 |
| Matchmaking / 在线对战 | 未发现标题导入的专用 Matchmaking/Presence API；资源声明 `MaxPlayers=1` | 目前没有产品级替代对象 | 无可证实协议 | 不应按当前标题立项 | 必须先证明存在可进入的多人玩法，再讨论 | 不通过改元数据伪造联网模式；不绕过反作弊或授权 |
| LAN / System Link | 标题导入 `XNetStartup`、QoS、地址转换和 socket；SDK 有 socket 实现 | 只能在有真实 socket/session 使用路径时做适配 | XNet 初始化、QNAddr、QoS、UDP/TCP socket | XNet 地址写 loopback；QoS listen 返回 `X_FUNCTION_FAILED`；无真机 LAN 流量证据 | 双端 capture、握手包、会话建立、断线恢复、画面稳定 | 只在受控局域网；不扫描公网；不伪造 Xbox LIVE 网络身份 |
| 完整 Xbox LIVE | `/xstats/*.ashx`、`/xsig/*`、token/cert 校验属于系统层 | 当前技术路径下不可以，且本项目禁止 | HTTPS、证书链、签名、token、服务信任、服务发现 | 明确不支持 | 不存在合规的最小验收；不应实施 | 不伪造证书、签名、token、生产身份或微软服务；不绕过 DRM/反作弊 |

## 关键区分

### 本地单机私有排行榜服务

可以做，而且已经具备大部分数据面：

- 本地提交、排序、分页、持久化；
- ByRank 与 ByXuid pivot；
- view 64 的 Best Time 使用 column 2、升序；
- SQLite 和 JSON 两种本地存储；
- loopback 优先，远程访问必须显式开启并提示风险；
- 结果编码默认关闭，`wire_valid=false`。

它替代的是标题与 XAM stats 边界之间的数据语义，不是微软 LIVE 服务本身。
当前服务在 `private-server/hleig_private/app.py:65-73` 仍然明确报告：

```text
title_reachable = false
live_compatible = false
xbox_live_auth = false
```

### 完整 Xbox LIVE 私服

不是“再写一个 HTTP 排行榜接口”就能完成。需要同时处理：

- TLS 和服务端点；
- 证书链、签名、token 和服务信任；
- 账号、登录、TICKET、XSTS 等身份链；
- LIVE 服务发现、错误码、超时和重试；
- 反作弊、授权、内容和成就的所有权；
- 生产账号隐私与保留策略。

本项目的安全边界明确禁止伪造上述凭据或冒充微软生产服务。因此完整 LIVE
私服应标记为“不实施”，而不是等待更多逆向工作后偷偷实现。

## 逐面证据

### 1. Sign-in 与 privilege

标题的资源化警告来自 `FrontEndScripts.sbn` 的 leaderboard 分支，静态条件是
先看到 `XamUserGetSigninState(user 0) == 2`，再探测 privilege 252/251。
基线本地 profile 是 state 1，因此警告在 stats 请求之前出现。

现有真机证据：

- `docs/PRIVATE_SERVER_MENU_GATE_20261121.md` 记录了基线警告和截图；
- `docs/XAM_ONLINE_GATE_RE_20261121.md` 给出了 `sub_824BBB68` 和
  `sub_8214CA80` 的门禁链；
- `analysis/xam_online_gate_re_20261121.json` 锁定了 stats 门禁的顺序。

最小测试覆盖只允许 user 0、原生 state 1、合成 XUID、原生 privilege 0、
mask 251/252。即便警告消失，也必须继续等待真实 stats 请求和结果消费。

法律与安全边界：不能改 XUID 为“真实格式”、不能导入真实账号、不能全局限
放开 privilege，也不能把 state 2 当成生产 LIVE 认证。

### 2. XUserReadStats、XSessionWriteStats、flush

已确认的标题 ABI：

```text
app 0xFB
XUserReadStats       0x000B0021, 28 bytes
XSessionWriteStats   0x000B0025, 24 bytes
XSessionFlushStats   0x000B0026, 24 bytes
stats spec           136 bytes
write view header    12 bytes
write column         48 bytes
```

`XUserReadStats` 的调用点证据在
`projects/ds_ignition/generated/default/ds_ignition_recomp.23.cpp:1791-1871`：

- 用 `52 * rows + 28 * columns * rows + 8 + 16 * views` 计算容量；
- 发 28 字节 app `0xFB` 请求；
- `997` 只表示 I/O pending。

真正的结果消费者使用 48 字节 row 和 24 字节 column，以及 inline 16 字节
`char[16]` gamertag。容量算术和 consumer stride 的差异仍未被运行时字节完全
解释。

本地写入和读取服务已实现，严格解析 24/28 字节请求、136 字节 spec、12 字节
view header 和 48 字节 write column。当前缺的是标题侧真实请求、真实非空结果
和 UI 消费。

法律与安全边界：服务只接受合成身份和本地数据；Bearer token 只是本地访问
控制，不是 Xbox LIVE 认证；远程开放必须显式、带访问控制和网络隔离。

### 3. 枚举器与 XamEnumerate

标题侧枚举调用链已定位：

```text
sub_824B6DD0
  -> sub_824B6D18
     -> XamUserCreateStatsEnumerator
     -> XamEnumerate
```

现有 provider 已支持：

- ByRank pivot 解释为全局 rank 起点；
- ByXuid pivot 解释为 XUID；
- 缺失 ByXuid pivot 返回空结果，不倒回 rank 1；
- 保留全局 rank；
- view 64 排序键与 payload 列顺序分离。

已经成立：

- ByRank 与 ByXuid 都在真机到达，并调用 `XamEnumerate`；
- default-off candidate 结果被消费者显示为 `rank=1`、合成 gamertag、非空 Time。

尚未成立：

- 48/24 的 producer bytes 没有 wire-valid；
- gamertag 的 UTF-8、ANSI 或其它 8-bit 编码没有区分；
- 四个 UI 分类到 selector/view 的映射仍未建立；
- Best Time 的 candidate double 已由受控两行实验按毫秒投影验证；
  production formatter 的整数 tick 字段同步仍未接入。

法律与安全边界：不能因为消费者“能读结构”就注入任意真实玩家数据；测试数据
必须使用合成 XUID 和明确标记的本地 gamertag。

### 4. Achievements

标题有两条不同证据：

1. 菜单入口：`XamShowAchievementsUI` 的 wrapper `sub_8214A5B0` 在
   `ds_ignition_recomp.56.cpp:1887-1892`。
2. 本地解锁：离线 SDK 的 `AchievementManager` 支持 metadata、id、unlock
   filetime 和本地 TOML 持久化；`XGIUserWriteAchievements` 在 SDK 的
   `xgi_app.cpp` 中有本地解锁处理。

但当前离线 SDK 的 `XamShowAchievementsUI` 仍是系统 UI stub
（`../_tmp_rexglue_sdk_observe_20261121/src/kernel/xam/xam_stub.cpp:1353`），
标题也没有直接导入 `XamUserCreateAchievementEnumerator`。所以：

- 本地成就状态可以实现并持久化；
- 本地成就展示可以自绘；
- 不能声称当前 APK 已通过官方 Achievements UI 显示；
- 不能声称在线成就已同步。

`private-server/` 的 `/v1/achievements/*` 是兼容记录，不是 `IAchievementManager`
的自动镜像，也未接上线。

法律与安全边界：只在本地解锁自己拥有的内容；不得把解锁接口用于绕过付费内容、
DRM 或在线成就校验。

### 5. Friends 与 presence

标题导入了 `XamUserAreUsersFriends`，并在 `sub_8233AED0` 内调用。当前 SDK 的
实现是：本地 user 0 已登录时返回成功，但布尔结果固定为 0。

排行榜里的 “Your friends are not yet ranked” 只是 UI 占位路径。没有捕获到
好友列表枚举、在线 presence、好友游戏卡或社交数据消费者。

可以做的最小本地替代：

- 为测试提供一个显式的本地好友图；
- 只影响排行榜 friends 过滤；
- 在 UI 和日志中明确标记 synthetic/local。

不能做：

- 从真实 LIVE 导入好友；
- 把本地好友图包装成官方社交状态；
- 因为 `XamUserAreUsersFriends` 返回成功就认为好友列表已实现。

法律与安全边界：不采集真实好友关系，不伪造他人 presence，不冒充社交授权。

### 6. Session、matchmaking 与 LAN

资源清单是最强的产品范围证据：

```text
game/unpacked/ArcadeInfo.xml:3
MinPlayers="1" MaxPlayers="1"
```

标题确实导入了会话和网络原语，包括：

- `XamSessionCreateHandle`
- `XamSessionRefObjByHandle`
- `XNetLogonGetTitleID`
- `NetDll_XNetStartup`、QoS、地址转换和基础 socket

当前离线 SDK 中：

- `XamSessionCreateHandle` 只分配一个 4 字节虚拟对象；
- XGI 的 session create/delete/join/start/end/search/details 等 handler
  多数直接返回成功，未填真实搜索结果或会话详情；
- `NetDll_XNetStartup` 保存参数；
- `XNetGetTitleXnAddr` 写 loopback/static 地址；
- `XNetQosListen` 返回失败；
- `XNetLogonGetTitleID` 是 stub。

这说明“有网络 API 导入”不等于“有可玩的网络模式”。在 `MaxPlayers=1`、没有
运行时 session search/join 证据、没有双端握手或状态同步证据之前，LAN/System
Link 私服不应进入实现阶段。

未来若发现真实入口，最小可行性顺序应是：

1. 捕获 session search/join 的实际消息和 guest 结构；
2. 在双端 loopback 上建立只含合成玩家的会话；
3. 验证会话列表、加入、离开、断线、重连和存档；
4. 最后才讨论网络同步。

法律与安全边界：只在用户控制的隔离局域网测试；不扫描公网、不伪造 LIVE
身份、不绕过反作弊、不把改过的 `MaxPlayers` 元数据当作合法的多人产品。

## 推荐分阶段路线

### Phase 0：冻结边界与证据

交付：

- 本文能力矩阵；
- `private-server/tools/check_online_scope_evidence.py`；
- HTTP 服务边界的 `live_compatible=false` 保持不变；
- 动态证据记录 `title_reachable=true`，但 `wire_valid=false`。

验收：所有静态入口、最新真机计数和保守声明一致。

### Phase 1：本地排行榜数据面

目标：完成本地 SQLite/JSON 服务和独立协议 fixture。

已完成：

- 24/28 ABI；
- 136-byte spec；
- ByRank/ByXuid；
- view 64 column 2 排序；
- 持久化、并发、鉴权、空 pivot；
- 结果编码默认关闭。

验收命令和断言必须保持现有测试通过，且不得把 candidate encoder 默认打开。

### Phase 2：标题侧非空消费

目标：证明标题真正发出并消费本地结果。

最小实验：

- 隔离 SDK，compile guard + runtime guard；
- 只观察，不改默认行为；
- 使用合成 XUID；
- 至少 2 个非空 row 和 2 个 column，以区分 48/24 和 52/28；
- 记录 `XamUserCreateStatsEnumerator`、`XamEnumerate`、overlapped completion
  和 2664 字节 buffer；
- 对照 UI 中的 rank、gamertag、value。

放行条件：

```text
request observed
completion success
non-empty validated row
UI renders the same semantic row
generic frame gate passes
save hashes unchanged
screen off and process stopped
```

### Phase 3：写回与冷启动

目标：验证 `XSessionWriteStats`、`XSessionFlushStats` 和本地最佳成绩。

必须覆盖：

- 更快成绩替换；
- 更慢成绩不覆盖；
- 相同成绩幂等；
- 不同 view/column 隔离；
- flush 后冷启动；
- 多进程/多请求串行化；
- 不修改存档 owner XUID。

### Phase 4：本地成就页

目标：把本地 `IAchievementManager` 状态接到稳定 UI。

可从自绘 overlay 或独立本地页开始，但必须：

- 与 12 个 ArcadeInfo 成就 id 对齐；
- 显示本地解锁时间；
- 不冒充官方在线成就；
- 返回菜单后不发生黑屏、重排或状态振荡。

### Phase 5：会话能力只在出现新证据后评估

启动条件：

- 发现真实 session search/join UI 或消息；
- 有可复现双端 capture；
- 证明不是 `MaxPlayers=1` 的单人产品误走引擎网络初始化；
- 定义会话状态、成员、host migration、重连和存档契约。

若不满足这些条件，LAN 私服不应占用排行榜 MVP 的资源。

### 不实施：完整 Xbox LIVE 替代

不实施伪造证书、签名、token、真实账号或生产服务信任链。该路线不能作为
本项目“下一步工程任务”。

## 明确阻塞点

1. 标题在请求构造前停下。最新 trace 中本地选择记录构造器
   `sub_82494358` 调用了 2 次并返回成功，但
   `sub_8248F158`、`sub_8248EFC8`、`sub_82470908`、
   `sub_824706B8`、`sub_824B69A0` 均未命中。
2. 最新真机 capture 为 127 次 sign-in、0 次 privilege、0 个 stats request、
   0 个 `XamEnumerate` result。
3. 当前 UI 仍是 `Your friends are not yet ranked` 和
   `You are not yet ranked` 占位状态，没有真实 row。
4. 48/24 consumer 布局已确认，但 producer 非空 bytes 尚未捕获，
   `wire_valid=false`。
5. 四个 UI 分类到 selector/view 的映射未确认。
6. Best Time 的 production double-to-tick 字段同步和 column 1 的业务含义未确认。
7. Achievements 菜单仍接系统 UI stub，没有本地成就页。
8. 会话 handler 大多为空成功；XNet QoS 不工作，不能证明 LAN 会话可用。
9. 资源声明 `MinPlayers=1 / MaxPlayers=1`，没有多人模式产品证据。

## 只读验收

在仓库根目录执行：

```powershell
python private-server/tools/check_online_scope_evidence.py
python -m unittest discover -s private-server/tests -v
python private-server/tools/audit_evidence.py
python private-server/tools/audit_historical_provider_patch.py
python tools/check_leaderboard_consumer_evidence.py --require-image
python tools/test_verify_xam_online_gate_re.py -v
python tools/verify_xam_online_gate_re.py
git diff --check
```

预期结果：

- scope checker 全部 PASS；
- `private-server` 测试全绿；
- consumer 证据检查除下述既有 hash 漂移外应通过；
- XAM online gate 检查 PASS；
- `git diff --check` 无输出。

本日运行发现一个既有证据漂移：

```text
tools/check_leaderboard_consumer_evidence.py --require-image
FAIL: hash mismatch for
private-server/hleig_private/adapter/candidate_results.py
actual:   ED35AF22B6C9E0C847A81A6B4ACB1836085FB862AB0D1C757AF4D7A216A3E130
expected: 481D57C2B6D76D4D8386C1E7C5E82823D68C7B908D432470ED6FF71F5BF0D959
```

`candidate_results.py`、consumer evidence JSON 和该 checker 在当前仓库中都还是
未提交文件，无法用 git history 判断哪一边代表经独立复核的版本。因此本任务
不盲改 expected hash，也不更新证据 JSON。应由后续评审确认差异来源后，再一次性
更新实现文件、fixture、检查器和证据 JSON，不能只把 hash 改到“测试变绿”。

当前真机 capture 还不应宣称成功。下面命令应继续失败，直到出现 privilege、
request 和非空 consumable result：

```powershell
python private-server/tools/validate_observe_capture.py `
  artifacts/xam-observe-20261121/final-device-lazy-fix/xam-observe.jsonl `
  --require-profile-gate --require-result --require-consumable-result
```

这条失败是证据完整性的一部分，不是测试环境故障。

## 真机验收门禁

若后续另行授权真机实验，必须同时满足：

- 电量高于 5%，温度低于 45 C；
- 只在截图、注入输入或观察画面时亮屏；
- 构建、读日志、分析时熄屏；
- 稳定画面通过 `generic` 或对应玩法门禁；
- 记录 APK hash；
- 记录 `vt3_save.bin` 与 `SaveGame.header` 前后 hash；
- 测试结束恢复基线 APK、停止进程、清除测试属性并熄屏；
- 成功判据同时包含 request、completion、non-empty result、UI consume 和
  画面/存档无异常。

不能把以下现象判为成功：

- 只看到警告消失；
- 只看到 `997`；
- 只看到 `X_E_SUCCESS`；
- 只看到 UI 占位文案；
- 只看到空 view header；
- 只看到内存布局符合推断但没有 producer bytes；
- 只看到本地 HTTP 服务返回 200。

## 现有证据索引

| 证据 | 作用 |
| --- | --- |
| `game/unpacked/ArcadeInfo.xml` | 单人人数、12 个成就、view 64 Best Time |
| `projects/ds_ignition/generated/default/ds_ignition_init.cpp:13873-13999` | 标题导入表 |
| `projects/ds_ignition/generated/default/ds_ignition_recomp.23.cpp:1791-1871` | 28-byte stats message 和 `XamEnumerate` |
| `projects/ds_ignition/generated/default/ds_ignition_recomp.11.cpp:32988-33090` | stats enumerator 调用链 |
| `projects/ds_ignition/generated/default/ds_ignition_recomp.56.cpp:1887-1892` | Achievements UI wrapper |
| `projects/ds_ignition/generated/default/ds_ignition_recomp.3.cpp:18906-19031` | `XamUserAreUsersFriends` 调用 |
| `docs/XAM_ONLINE_GATE_RE_20261121.md` | sign-in/privilege 门禁 |
| `docs/LEADERBOARD_CONSUMER_RE_20261121.md` | 48/24 consumer ABI |
| `docs/LEADERBOARD_REQUEST_TRACE_20261121.md` | 最新请求登录前阻断证据 |
| `docs/XAM_OBSERVE_DEVICE_RUN_20261121.md` | 真机 UI、capture 和恢复 |
| `docs/PRIVATE_SERVER_LEADERBOARD_20261120.md` | 本地服务与接口 |
| `docs/PRIVATE_SERVER_XAM_ADAPTER_20261120.md` | test-only adapter 边界 |
| `private-server/hleig_private/app.py:57-76` | 保守服务声明 |
| `private-server/hleig_private/adapter/` | 28/24 请求和 candidate result 层 |
| `private-server/tools/validate_observe_capture.py` | gate/result/consumable 三类捕获门禁 |
| `analysis/leaderboard_request_trace_20261121.json` | 127/0/0/0 最新计数和 hook counts |
| `analysis/xam_online_gate_re_20261121.json` | 门禁先于 stats 的机器可读证据 |
| `../_tmp_rexglue_sdk_observe_20261121/src/xam/xam_user.cpp` | 当前 sign-in、friends、成就枚举和 session handle 实现 |
| `../_tmp_rexglue_sdk_observe_20261121/src/xam/app/xgi_app.cpp` | 当前 achievements 和 session 消息分发 |
| `../_tmp_rexglue_sdk_observe_20261121/src/xam/xam_net.cpp` | 当前 XNet 和 socket 兼容层 |
| `../_tmp_rexglue_sdk_observe_20261121/src/kernel/xam/xam_stub.cpp` | 系统 UI、friends 和 matchmaking 类 stub |

## 本次改动

- `docs/PRIVATE_SERVER_ONLINE_SCOPE_20261121.md`
- `private-server/tools/check_online_scope_evidence.py`

未修改：

- `game/`
- Android 实现代码
- 默认 SDK 行为
- 真机、APK、存档
- 真实 Xbox LIVE、账号、证书或 token
