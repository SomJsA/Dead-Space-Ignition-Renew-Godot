# 局域网异屏对战

目标是 Windows 和 Android 各运行并渲染一份游戏。Windows 已用两路独立 XInput 在原版 Trace Route Level 1 实际加入并开局。两人先后按 B，黄色和红色道具计数分别从 3 降到 2，确认游戏对两路输入独立处理。

联机对战还需把两路输入接到两端共用的对战时序，固定玩家编号、关卡版本和开局状态，并核对碰撞及结算。联机异常时停止推进对战并显示状态。当前证据来自一台 Windows 机器。

[双人加入](../out/multiplayer-lan-prototype/local-pads-match/guestready.jpg) · [两路道具输入](../out/multiplayer-lan-prototype/local-pads-match/inputcounts.jpg)

## 延迟层原型

右上角显示两端 UDP 往返时间（RTT）。每 500 ms 探测一次，2 秒无应答会收起旧数值。网络 IO 在后台线程执行。未配置对端地址时隐藏，不启动探针。

Windows 本机实验可给两个独立进程设置不同的本地端口。各用自己的存档目录。另一台机器测试时，`lan.bind_address` 填本机局域网 IPv4，`lan.peer` 填对方的 IPv4。

```text
--lan.bind_address=127.0.0.1 --lan.port=27878 --lan.peer=127.0.0.1 --lan.peer_port=27879
--lan.bind_address=127.0.0.1 --lan.port=27879 --lan.peer=127.0.0.1 --lan.peer_port=27878
```

Windows 两个独立渲染的游戏窗口已核验 RTT、退出后超时、单机隐藏。探针的连接、超时和重连另有回环检查。Android ARM64 源码通过交叉编译，仍需真机验证画面、双机链路和启动器接线。当前 UDP 通道只承载延迟测量。

[Windows 窗口验证](../out/multiplayer-lan-prototype/live-overlay-confirmed/verification.json) · [独立运行库来源](../out/multiplayer-lan-prototype/build-r3/manifest.json)

## Windows 高延迟验证

用本机 UDP 转发器给两个独立游戏进程注入延迟。配置 300、900、1,850 ms 往返延迟时，两个窗口均显示对应量级。延迟骤升到 1,850 ms 时出现约半秒的无应答提示，随后稳定显示约 1.86 秒。配置约 2,200 ms 时，双方均收到过期回包且保持无应答。完全丢包会显示无应答，恢复转发后约 0.4 秒重新显示延迟。加入 560–800 ms 的往返抖动和每四个探测请求丢弃一个的模式后，两端都持续显示延迟。

[双窗口读数](../out/multiplayer-lan-prototype/high-latency-windows-r2/corner-matrix.png) · [探测和状态记录](../out/multiplayer-lan-prototype/high-latency-windows-r2/stages.json)

同一台 Windows 机器用两路 XInput 实际进入 Trace Route、System Override、Hardware Crack 的双人 Level 1。每种模式从开局过渡到实战，让探针经历本机回环、约 1,400 ms RTT、恢复回环三个阶段，各用渲染器内部 QPC 采集约 4.5 秒的新帧提交。三个阶段经过不同画面，外部 PresentMon 采样不完整，以下使用原生记录。

| 多人模式 | 基线 FPS | 高延迟 FPS | 恢复 FPS | 基线 → 高延迟 P95 帧间隔 |
| --- | ---: | ---: | ---: | ---: |
| Trace Route | 60.00 | 59.99 | 47.08 | 18.67 → 18.89 ms |
| System Override | 57.77 | 58.80 | 58.23 | 21.94 → 20.27 ms |
| Hardware Crack | 58.87 | 59.21 | 58.78 | 20.58 → 20.62 ms |

Trace Route 在恢复回环后的采样降到 47.08 FPS。使用同一套开局操作重跑、全程维持回环延迟时，对应阶段也降到了 44.37 FPS。两轮该阶段的 P95 帧间隔均约为 34 ms。

该轮仅给探测报文加延迟，双方操作、碰撞和结算仍在同一进程内执行。异屏对战接入后，Trace Route 优先测转向、道具触发、碰撞及胜负判定。持续移动和碰撞判定使其更依赖输入及时送达。

[双人实局和帧时间](../out/multiplayer-lan-prototype/latency-modes-windows-native/gameplay-matrix.jpg) · [原生计时汇总](../out/multiplayer-lan-prototype/latency-modes-windows-native/native-verification.json) · [追逐低延迟对照](../out/multiplayer-lan-prototype/latency-trace-low-control/native-verification.json)

## 异屏联机产品流程

Windows 和 Android 的现有启动器各增加一个「联机大厅」入口，沿用启动器所选服务器。房主须使用服务器已有数字识别码和已绑定设备创建双人房间，然后选择小游戏和关卡。房客输入房主发的邀请码获得槽 2。大厅显示玩家席位、网络状态、版本匹配和准备状态。房主改动对局设定时清除准备状态。

1. 房客加入并确认准备。大厅校验双方版本和关卡一致，房主发起开局，房间为双方分配固定的 P1/P2。
2. 两边启动器分别令本机游戏加载同一模式。Windows 使用 `PreviewLauncher.StartGame` 创建进程的入口，Android 由 `LauncherActivity` 用应用内 Intent 交给 `DeadSpaceIgnitionActivity`，由该 Activity 生成原生启动参数。使用一次性会话信息传递对局编号、固定玩家槽、关卡版本和连接状态。双方报告加载完成后再开始计时。
3. 双方各自运行、渲染并播放声音。共享连接传送按对局帧编号的操作及必要的权威状态。两端按相同顺序应用操作，并核对碰撞、计时、道具和结算。Trace Route 的连续操作首先验证；System Override 核对双方同时使用道具及核心状态；Hardware Crack 核对操作、棋盘状态和判胜。
4. 游戏内叠加层显示对局通道的 RTT 和掉线状态。断线时停在已确认的对局状态，房间保留原席位。能恢复时校验并同步状态后继续，超时结束对局并返回大厅。结算后双方看到同一个结果，可以在原房间再开一局。

房间与输入通道先使用自建服务的 HTTP API，适配同一服务器地址和端口。排行榜识别码用于房主绑定；邀请只授权加入单个房间，后续使用该席位的独立凭据。

第一个可玩的验收交付为两台独立设备从大厅建房、加入并完成一局 Trace Route，证据覆盖双方各自画面、双向操作、障碍碰撞、同一胜负和回房。之后接入另外两个小游戏，最终逐个核验 Windows 与 Android 互为房主、高延迟和断线恢复，再交付可自建的正式服务端包。目前双人房间、帧交换和控制屏障已接入独立私服仓库，启动器及游戏同步接线仍在进行。

### Trace Route 更新边界

Windows 原版双人 Level 1 的测试运行记录到 306 组更新。每组先按 0、1、2、3 顺序读取四个原版控制器槽，然后依次更新两名玩家对象。两名玩家都从 `sub_82459068` 内的 `0x82459150` 返回点调用各自更新，常见组间隔约 16.65 ms，两个对象的组内间隔中位数约 0.034 ms。同步需要把一对输入锁定在第一个控制器槽读入之前，并在两名玩家更新后提交同一帧，不能把两个玩家对象的更新各算一帧。

启动菜单脚本中找到原版 `multiplayer_lobby` 的入口。启动器触发之后仍需核对实际模式、关卡和 P2 连接成功，再发 `loaded`。快进补帧、可重放计时和对局状态摘要需通过两端同一局验证。

[原版更新序列](../out/multiplayer-lan-prototype/trace-ticks-windows/sequence-summary.json) · [私服房间协议](../../HLEIG-Ignition-Private-Server/ROOM_API.md)

两份 Windows 游戏各自回放从房间服务独立取得的 1,504 对输入。只替换原版 XInput 查询时，有 401／373 次模拟更新复用了之前的输入帧。把输入移到原版动作表构建之前，并在两名玩家更新后才推进帧号，两端各执行 1,504 个完整步，复用次数为 0。六次道具扣减的帧号、槽位和扣减后数量全部相同，第一次是 P1 的第 191 帧及 P2 的第 219 帧。

逐帧对照仍发现从第 1,206 帧起 P2 的 X 坐标有差异。首个差值约 0.0043，后段两端还出现不同的 P2 动作更新分支。这轮已经证明完整模拟步是输入同步的接点，局内状态一致性仍需继续处理。测试采用预取回放和模拟加载屏障，正式验收需要用实时网络及原版实际加载状态。

分别设置 30 和 60 FPS 渲染上限复测后，1,504 帧输入仍一一对应，六次道具扣减仍在同一帧。P2 的首个坐标差异仍出现在第 1,206 帧，两个坐标值在两轮的房主与房客进程之间互换。后续从这一帧之前检查运动和碰撞字段，并用预取回放排除网络抖动影响。

[原版输入查询对照](../out/multiplayer-lan-prototype/trace-room-replay-windows/verification.json) · [完整模拟步对照](../out/multiplayer-lan-prototype/trace-room-step-windows/verification.json) · [首个状态差异](../out/multiplayer-lan-prototype/trace-room-step-windows/state-differences.json) · [30／60 帧上限对照](../out/multiplayer-lan-prototype/trace-room-step-30-vs-60-r2/verification.json)

#### 尾迹和尾流判定

细化 Trace Route 的更新采样后，位置差异的实际写入点在第 1,205 帧末。第 1,204 帧，P2 进入该步时的速度和坐标在两端相同，领跑者的当前坐标也相同。领跑者的尾迹缓存分别停在不同的写入索引，尾流判定 `sub_8245CA38` 在一端返回 1、另一端返回 0。P2 的步末速度因而分成约 8.289 和 8.032。采样范围内第一次尾流判定差异在第 1,167 帧，尾迹历史的摘要在第 222 帧已不同。原版尾迹写入发生于 `sub_8245BD30`，本轮捕获的调用都来自返回点 `0x82457B80`。

在两个独立 Windows 进程分别设置 30 和 60 FPS 上限，使用同一份预录房主尾流判定复验。P2 的五次本地判定被统一后，1,504 帧共 3,008 次玩家更新，所比对的 X/Y 坐标、速度、动作状态、赛道阶段以及运动阶段全部一致。本次证实同步尾流判定可消除已观测的漂移。正式接入应以模拟帧为准统一尾迹采样或传递房主的判定，并保留双方状态校验。

服务器同一输入接口现在也支持对端回执。两台 HTTP 测试客户端完成实际往返，在房客额外等待 0、120、350、700 ms 时测得 32、140、407、718 ms，同时配对四帧输入。该结果包含双端轮询等待；游戏内延迟层还需连接这一数据源。

[尾流判定和输入字段](../out/multiplayer-lan-prototype/trace-draft-fields/draft-comparison.json) · [统一判定复验](../out/multiplayer-lan-prototype/trace-draft-authority-proof/authority-audit.json) · [输入通道 RTT 回执实测](../out/multiplayer-room-server/peer-latency-flow.json)

#### Trace Route 实时房间对照

两份独立 Windows 游戏进程分别以房主、房客身份直接调用房间服务器。原生网络线程在每一帧收发手柄输入，房主提交原版尾流判定，房客收到同一帧的输入和判定后才继续。服务器实时配对 1,504 帧，接收 1,504 帧房主判定。两端完成 3,008 次玩家更新，X/Y、速度、动作、赛道阶段和运动阶段的比对值全部相同，P1/P2 六次道具扣减也一致。两进程均正常退出。

右上角读数使用对端沿同一输入通道返回的回执，截图分别显示 12.8 和 18.4 ms。端点为同机回环与真实 HTTP，不含预录输入或预录尾流判定文件。房间、菜单进入和手柄序列由联调脚本驱动，目标为固定帧数，未执行正式对局结算。Windows 原生试验与 Android 传输编译已验证，正式启动器、真实手柄接入、Android 对局及高延迟实战仍待验证。

[实时帧对照](../out/multiplayer-lan-prototype/trace-live-room-hud-proof/motion-network-audit.json) · [房间与进程核对](../out/multiplayer-lan-prototype/trace-live-room-hud-proof/verification.json) · [延迟角标](../out/multiplayer-lan-prototype/trace-live-room-hud-proof/room-rtt-corners.jpg)

### 异屏联机故障与验收

| 场景 | 处理方式 | 验收动作 |
| --- | --- | --- |
| 邀请码被重试或两个房客抢同一个位置 | 服务端原子分配 P2。同客户端重试返回原席位，不同客户端只能有一台占位。入房后使用席位密钥。 | 同时提交两次加入，再分别用原客户端、其他客户端和过期码重试。服务端并发抢位已有回归。 |
| 房主改关卡、准备消息过期、双方游戏版本不同 | 每次选关递增房间修订号并清空双方准备。校验共同游戏数据与同步协议，双方实际进入同一关卡后才报告加载完成。 | 一边准备时改关卡。在双方各自的真实游戏中确认旧消息被拒绝，变更后再开局。 |
| 设备启动速度不同、登录弹窗或存档提示挡住菜单 | 启动器交付本回合选关参数，游戏按照已识别的菜单状态导航。确认 P2 存在、关卡及实际初始状态匹配再开始帧 0。加载失败回房并指出卡住的一侧。 | PC 先启动、Android 慢启动、空档首次启动、已有档、加载中退出各跑一次。验证一边停在菜单时另一边也不会擅自开局。 |
| 系统输入缓存、输入重复或迟到 | 以原版完整模拟步编号，缓存同帧两个槽的输入。在原版动作转换处应用这对输入。移除底层轮询次数对对局帧号的影响。服务端按帧去重并拒绝篡改。 | 让两端刷新率不同；输入长按、点按、两端同时按及快速切换方向。核对两端道具扣减、模拟步与帧号逐一对应。 |
| 抖动、丢包和输入积压 | 可确认的模拟帧按序执行。短抖动用小输入缓冲吸收，缺帧只冻结对局。收到积压帧时限制追赶速度。界面持续绘制，诊断分别报告对端 RTT、缓冲帧数和等待原因。经中继时用对端回执计算 RTT。 | 在 20、60、120、250、400 ms RTT 下分别加入抖动、1% 与 5% 丢包，再插入短时断流。记录输入到本机画面的延迟、暂停次数与最长等待，Trace Route 优先。 |
| 两端轨迹、碰撞或道具状态出现分歧 | 对局时钟随确认帧推进。固定随机初始条件、资源版本和输入顺序。在约定帧对比规范化状态摘要，至少覆盖位置、速度、道具、障碍、随机状态、计时和胜负字段。发生分歧时停在双方能确认的帧，使用同一检查点校验后恢复。恢复失败结束并保留差异证据。 | 两个真机互换房主并做逐帧对照。测试故意改动单端状态以证实能检测分歧，核对恢复后双方摘要一致。浮点跨平台一致性需实测。 |
| 输入提交后响应丢失、按钮在后台被卡住 | 响应丢失时重发完全相同的帧，未派发的新输入才允许更新。只采集本机槽 0，按房间席位映射到 P1 或 P2。手柄拔出、触控取消及失去焦点时清理本地按下状态，并在下一次确认前暂停或提交中性状态。 | 丢弃已提交帧的第一份响应，验证重试不会重复投放道具。分别在转向、按住 A 或拖动触控时断开设备、切后台，再恢复输入。 |
| 25 ms 短按、连续点按、长按松开、摇杆来回拨动遇到延迟 | 独立于网络取样。缓存有序的按钮按下和松开，限制等待队列；持续方向和摇杆使用下一可提交帧的最新值。已经发送的帧保持原样。队列阻塞或断线后以确认帧为界复位，避免恢复时重放过时操作。 | 记录本机采样、提交帧与双方实际应用帧，核对短按、双击、组合键、连续投放、模拟量快速换向以及松开是否被漏采或重复。分别给 P1、P2 注入非对称延迟、抖动和丢包，再验证同时触控与手柄的输入归属。 |
| 双方同时暂停、暂停途中一方退出 | 服务端控制序号确定事件顺序。同一控制序号的两次暂停合并到先接受的边界，恢复后拒绝迟到的旧暂停。暂停在同一逻辑帧生效。恢复须由双方确认该帧，显示同一个服务端 3 秒倒计时，并从下一帧一起继续。房客退出释放 P2，房主退出关闭房间并通知房客回大厅。 | **三个联机小游戏的发布必验项。** Windows 与 Android 均须覆盖任一方及双方同时发起暂停、等待另一端确认、倒计时内摇杆急拨和长按 Start、断流以及一方退出。逐帧核对倒计时前后的位置、输入和续跑帧。 |
| 原版暂停键、换位键和第二只本地手柄 | 联机暂停用房间控制消息确认，按键从模拟输入中剔除，双方在同一逻辑帧打开暂停界面。大厅固定房客槽 2，控制器登录和原版换位不能改变这一绑定。 | 两个客户端分别按暂停及同时按暂停，启动前后接入第二只本地手柄，再尝试原版换位。核对收到远端输入的槽位与暂停边界。 |
| 手机切后台、锁屏、Wi‑Fi 漫游和换地址 | 在短时断连期间保留席位并暂停。重连时用原席位密钥重新认证，从已确认帧补齐。历史不够时走同一检查点。超时双方回房。锁屏及低电高温遵循现有设备保护。 | 服务端已验证掉线时停在缺失帧，原房客恢复槽 2 后两端收到相同缺帧。游戏内断流 2、10、30 秒，并做网络切换和锁屏复入，检查断连期间没有后台高速推进。 |
| 一方先结算、判断胜者不一致、结算消息重试 | 以回合号、结束帧、胜者及状态摘要确认同一结果。首份报告只等待对方。双方一致后才显示正式结算；分歧局单独记录。结算后回到原房，准备状态重置。 | 两边不同步提交比赛结束，模拟迟到、重复结果、一方抢先退出。核对旧场次数据无法覆盖新场次。 |
| 公网 NAT、动态域名、上传下行不对称 | 初版复用玩家配置的 HTTP(S) 入口，经服务器交换帧。把 TCP 队头阻塞纳入测量，优先通过独立网络线程、有限队列和批量帧减少开销。后续若采用 P2P，同一套房间和输入协议仍能走中继。 | 同网段和不同网络各跑一局；在公网 HTTPS 和内测 HTTP 分别核对进房、RTT 和回房，模拟运营商网络变更。 |
| 服务重启、异常请求或房间用尽 | 房间是临时状态，重启会结束并明确告知双方。旧排行榜继续使用持久化数据库。限制房间、帧历史和请求大小。 | 正在加载、比赛和结算三阶段分别重启服务器。核对客户端回房及成绩库能再次读取。 |
| 两端时间设置差异、Android 暂停计时源跳变 | 对局使用相同逻辑帧编号，往返耗时用本机单调时钟。开局和继续由双方确认后放行。设备休眠后清除过期延迟采样，并重新确认当前回合。 | PC 与平板设不同系统时间并在比赛中调时，检查开局、暂停边界、道具计时、RTT 与结算均保持正确。 |
| 重复启动、旧进程仍在发消息、切换自建服务器 | 每个游戏进程绑定一张指定服务器和回合的启动票。大厅用房间修订号拒绝旧准备和旧开局。游戏进程退出后终止上局请求并清除回合数据，房主身份继续沿用该服务器已绑定设备。 | 同一设备连续启动两次并关闭其中一个，结算后立刻重开，切换服务器地址后重放上局请求，核对席位和新回合不受旧消息影响。 |

追逐的端到端验收同时检查双方画面、道具效果、障碍碰撞和相同胜负。网络难以维持时，首版以一致的已确认状态继续或结束；降低可感知延迟的本地输入预测要等状态恢复和可重放测试通过后再启用。System Override 和 Hardware Crack 各验证其原版判定、同步暂停和结算。

冻结时需要同时停住原版对局计时、道具冷却和碰撞推进。只停角色坐标更新会让两端在恢复时带着不同的计时器继续。网络状态与等待提示由宿主叠加层刷新。检查点从已提交的模拟帧采集，用玩家槽位、对象身份和字段值传输，恢复时查找本机对象，不跨设备复制内存地址。

追逐模式的实战延迟取决于输入、房主尾流判定和原版模拟步三个环节。当前原生试验逐帧等 HTTP 回包，公网 RTT 上升后会直接限制模拟速率。后续验收用连贯输入窗口来批量发送，房主在输入配对后推进并提交判定，房客在同帧判定可用后执行。调节缓冲时单独记录输入到显示的时间和画面停顿，避免把流畅的渲染帧率误当作低延迟。断流恢复时清除尚未提交的旧操作。

### 加载失败处理进度

- 开局后 90 秒内，客户端必须报告当前实际加载的模式、关卡和初始状态摘要。错关卡提交被拒绝，两个不同的摘要会结束回合。即使大厅持续轮询，超时仍会结束本回合并报告未确认的席位。
- 两个独立 Windows 原生测试进程通过同一房间服务验证。迟启动的一端未提交时，房主停在加载，已配对帧数为 0。正确关卡和摘要放行第 0 帧，错关卡和摘要不一致均保持 0 帧。这组协议测试的状态值由测试驱动提供。
- 在原版 Trace Route 菜单分别选择第 1、2 关，双人对象首次更新时读到 `softwarehack/mp_1.hack` 和 `softwarehack/mp_2.hack`。关卡路径与两名玩家的槽位、坐标、速度和阶段一起用于加载确认。
- 两份 Windows 游戏通过实际状态确认了第 1 关后开始实时交换输入。首轮在第 312 帧出现 P2 轨道碰撞分歧。把等待边界前移到整组场景更新之前，再用不同的 Windows 渲染上限复测，两端配对 1,504 帧，3,008 次玩家更新的 X/Y、速度、动作和阶段均一致，六次道具扣减也一致。测试使用输入脚本并在预定帧数结束，正式自动导航、实体设备和自然结算仍待验收。
- 私服 50 项测试通过，包括切换关卡时旧准备与开局请求被拒绝。Windows 链接、Android arm64 传输编译及 Android Java 编译通过。

[原生加载与第 0 帧核对](../out/multiplayer-lan-prototype/native-loading-wire-verification.json) · [第 1 关原版加载字段](../out/multiplayer-lan-prototype/trace-native-resource-observation/observed.txt) · [第 2 关原版加载字段](../out/multiplayer-lan-prototype/trace-native-admission-level2/observed.txt) · [实际握手与 1,504 帧复验](../out/multiplayer-lan-prototype/trace-live-actual-load-outer-proof/verification.json)

### 短按和快速拨杆

旧输入通过原版每次查询 XInput 时取样。Windows 回环测试两边各写入两个被确认的短按，实际持续约 16 和 31 毫秒。两边各漏掉一个，虽然已提交的 1,504 帧在两端完全一致。收到相同的帧只说明交换一致，本机输入仍可能在提交前就丢失。

接入独立输入轮询后，从每台机器的本机槽 0 采样。数字按键的按下和松开、扳机与摇杆跨过阈值的变化会顺序入队，连续模拟量同时更新最新值。原版菜单仍按独立的输入路径运行。初步试验参数是每 8 毫秒取样、最多 32 个变化、超过 1 秒没有待提交帧时放弃积压，正在推进时最旧变化最多保留 3 秒。

在两份 Windows 游戏中分别使用 30/60 FPS 渲染上限，每次输入请求额外注入 120 毫秒及非对称抖动。末次测得对端 RTT 为 455 和 470 毫秒。双方各发出的三次短按持续约 31–32 毫秒，全部进入原版对应槽位，按住 B 与正、负摇杆快拨也进入了输入帧。两端 96 帧输入及 192 次玩家更新的核对值一致，均正常退出。此处用的是手柄驱动替身，样本还未覆盖真实 Android 触控、两端物理设备、丢包重连或正式对局的完整时长和流畅度。

[原逐帧采样输入统计](../out/multiplayer-lan-prototype/trace-live-raw-pad-proof-r2/raw-input-delivery.json) · [延迟与抖动下的输入统计](../out/multiplayer-lan-prototype/trace-delayed-edge-capture-proof/raw-input-delivery.json) · [同步状态与 RTT](../out/multiplayer-lan-prototype/trace-delayed-edge-capture-proof/motion-network-audit.json)

### 正式游戏入口的自然结算

常规游戏目标现在编译 Trace Route 房间会话。进程取得有效的 Trace Route 房间票据后，读取原版实际场景、映射双方输入槽位、同步尾流判定，在原版比赛自然结束时交换胜者和最终状态，双方一致后放行原版结算界面。

两份独立 Windows 游戏从第 0 帧开始执行，到第 2,680 帧结束。双方提交的结束帧、胜者和状态字段逐字节一致，原版返回多人大厅后都显示黄色 P1 胜场数 1、红色 P2 胜场数 0，角标显示 `Room | Finished`。两份进程退出码均为 0。进程退出后，测试夹具调用房间重置，服务器保留原房和两个席位，准备状态归零。

另一次验证在房客关闭窗口时已配对 124 帧。房客进程发出离房请求，服务端记录为槽位 2 退出，房主停在待处理的第 124 帧，两份进程均正常退出。

这两组 Windows 试验使用驱动替身和脚本导航来进入原版比赛。接入启动器、只用一只本机设备映射虚拟 P2、自动导航、暂停恢复和断线重连还在联机验收范围。Android arm64 已链接出独立的 `libmain.so`，验证覆盖原生会话、HTTP 传输、SDL3 链接及 Android Java 编译。还需整包启动和跨设备实战。

[双方结算报告](../out/multiplayer-lan-prototype/trace-stock-finish-rematch/server-observed.json) · [房主回房画面](../out/multiplayer-lan-prototype/trace-stock-finish-rematch/host-result.jpg) · [房客回房画面](../out/multiplayer-lan-prototype/trace-stock-finish-rematch/guest-result.jpg) · [同房重置](../out/multiplayer-lan-prototype/trace-stock-finish-rematch/server-back-to-lobby.json) · [房客退出](../out/multiplayer-lan-prototype/trace-stock-guest-exit/server-observed.json) · [Android 链接清单](../out/multiplayer-lan-prototype/build-android-room-lifecycle-r2/manifest.json)

### 随机摇杆和同步暂停

测试在两个独立 Windows 游戏进程的本机输入驱动层送入不同种子的摇杆数据，覆盖左右急拨、斜向、回中和持续方向。逐帧采集两份游戏实际收到的输入、位置、速度、动作、运动阶段、道具和辅助资源状态。第一轮自然结算共 1,571 帧，两边分别应用 143 次和 146 次摇杆变化，两端收到的输入完全一致。实战字段一致，偏移 3412 的辅助状态在三帧有差异。该字段在原版代码中参与资源句柄和轨迹效果状态的更新，仍保留在完整审计里。

双方在正式游戏回合中按 Start 可发起暂停。房间服务器分配同一帧边界，双方提交暂停状态后冻结。任一方再次按 Start 可申请恢复，两份游戏都确认同一状态后，服务器开始统一的 3 秒倒计时。倒计时结束才接收下一帧输入，已积压的旧控制序号和暂停期间的摇杆动作会被丢弃。两端拿齐同一帧的配对输入才继续模拟。若服务器在放行前判定有席位离线，则取消当前倒计时，等两席均重新在线后再给满 3 秒。恢复请求和确认重试沿用原倒计时。

随机摇杆与暂停组合测试设置了 30／60 FPS 渲染上限。房客发起第一次暂停，两端停在第 475 帧，房主发起恢复。双方同时按 Start 发起第二次暂停，两端停在第 802 帧，房客发起恢复。每次暂停超过 4 秒，暂停和倒计时阶段都保持帧号。两边分别从第 476 和 803 帧继续，恢复通知在这两次同机测量中的时间差为 22 和 12 毫秒。第一帧为中性输入，两端在倒计时期间继续显示原版场景与倒计时角标。对局在第 1,570 帧自然结束，逐帧比较的输入和实战字段全部一致，五帧仅出现辅助资源状态差异。

[随机输入逐帧审计](../out/multiplayer-lan-prototype/trace-stock-random-steering/steering-evidence.json) · [组合对局报告](../out/multiplayer-lan-prototype/trace-random-pause-countdown-r2/steering-evidence.json) · [暂停边界与倒计时](../out/multiplayer-lan-prototype/trace-random-pause-countdown-r2/pause-countdown.json) · [房主倒计时](../out/multiplayer-lan-prototype/trace-random-pause-countdown-r2/host-countdown.jpg) · [房客倒计时](../out/multiplayer-lan-prototype/trace-random-pause-countdown-r2/guest-countdown.jpg)

Start 的按下事件已从摇杆队列中独立取样。最新 Windows 复测在快速来回拨杆期间短按 Start，并在第二轮恢复中持续按住 Start 直至倒计时结束。两次恢复均未触发额外暂停。双方分别续跑第 477、801 帧，跨过倒计时后发出首个配对输入的时间为 3.062、3.078 秒。完整比赛共 1,565 帧，两边分别执行了 145、147 次摇杆变化，输入和已比对的实战字段均一致。辅助资源字段仍有五帧差异。

换用另一对随机种子并加入非对称请求延迟时，测试服务端在接收输入、恢复请求和控制确认后总计六次返回临时错误，客户端原样重试。两轮暂停后都从相同逻辑帧恢复，双方在运行时观察到的解锁通知时间差为 89、143 毫秒。测试在预定时长内取得 2,741 帧双方记录，252、256 次实际摇杆变化的输入和全部采样字段一致。该轮达到测试时限时仍在比赛。

Android arm64 构建和应用 Java 编译通过。这几轮输入由同机 Windows 进程的手柄驱动替身生成，外部大厅启动和 Windows／Android 跨设备的同一套验收仍待执行。

[短按优先与倒计时](../out/multiplayer-lan-prototype/trace-random-countdown-priority/pause-countdown.json) · [最新完整对局逐帧审计](../out/multiplayer-lan-prototype/trace-random-countdown-priority/steering-evidence.json) · [非对称延迟逐帧审计](../out/multiplayer-lan-prototype/trace-random-countdown-jitter-retry/steering-evidence.json) · [临时故障注入记录](../out/multiplayer-lan-prototype/trace-random-countdown-jitter-retry/server-observed.json)

服务端 55 项测试通过。新增断线间隔测试验证放行前探测到离线时冻结帧号，双席重新在线后恢复完整倒计时。扩充的恢复测试验证只确认一端时不会开始倒计时，重复提交恢复和确认也不会把计时重置。

更新后的服务端与两个同机 Windows 游戏进程复测了独立随机摇杆、非对称延迟和六次提交后响应丢失。两次都在同一帧恢复，分别从第 476、801 帧继续。服务端从双方确认到首个配对输入耗时 3.19、3.17 秒，倒计时中的摇杆输入没有进入比赛。测试时限前取得 1,225 个可逐帧比对的帧，输入和采样状态均一致，关停时比赛仍在进行。Android arm64 新版运行库链接通过，双端真机暂停验收仍待执行。

[两次暂停与统一倒计时](../out/multiplayer-lan-prototype/trace-shared-countdown-mandatory/pause-countdown.json) · [随机输入逐帧比对](../out/multiplayer-lan-prototype/trace-shared-countdown-mandatory/steering-evidence.json) · [Android arm64 链接清单](../out/multiplayer-lan-prototype/build-android-trace-autonav-r4/manifest.json)

### 启动器大堂、自动进场与回房

Windows 与 Android 启动器沿用排行榜服务器的地址和认证。已绑定设备可建房，房客用邀请码进入槽 2。大堂支持房主改关、双方准备、版本校验、开始比赛、结算显示、同房重开和主动离开。当前出入口为 Trace Route。大堂使用同一套游戏文件分别计算 SHA-256 版本摘要，双端对简中数据得到相同结果。

自动进场利用原版菜单状态确认标题、自动保存提示及多人关卡。对于新存档，游戏保留原版创建确认。模拟玩家按一次确认后，两端自动通过只读成功提示并进入第 3 关。已有存档的第 1 关测试中，两份 Windows 游戏各读取一个本机 XInput 设备，原版槽 2 由房间输入驱动。1,643 帧自然结算，输入和实战字段一致，五帧辅助资源字段有差异。

两个 WinForms 大堂使用真实服务器接口和独立 Windows 游戏进程完成建房、改关、邀请码加入、准备、自动加载及 2,681 帧自然结算。两个进程在结算后退出游戏窗口并返回同一大堂。双方几乎同时准备时遇到房间修订号冲突，客户端刷新后补交准备。测试还丢掉了房客的结算回执，房客关闭游戏后，服务器保留其槽位。房主随后重置原房，两个席位保留且准备状态归零。

[真实大厅到结算及重开](../out/multiplayer-lan-prototype/windows-lobby-native-e2e-r9-confirm-loss/ui-room-wire.json) · [独立随机输入审计](../out/multiplayer-lan-prototype/trace-stock-autonav-chinese-one-pad-r7/steering-evidence.json) · [新存档后进入第 3 关](../out/multiplayer-lan-prototype/trace-stock-chinese-fresh-save-r8/server-observed.json) · [两端版本摘要](../out/multiplayer-lan-prototype/build-android-trace-autonav-r9/cross-platform-fingerprint.json)

自建服务端 ZIP 从新目录解压后通过 55 项回归。解压后的 `run.py` 实际启动，健康检查返回 200，未授权请求返回 401，授权请求返回 200。Docker Compose 配置通过静态校验。Android arm64 测试 APK 构建并签名，68 项自动化测试通过。当前尚无可连接的 Android 设备，Windows 与 Android 真机同局仍待验收。System Override 和 Hardware Crack 的游戏内异屏同步尚待接入。

[自建服务端包](../out/multiplayer-lan-prototype/server-package-r9/HLEIG-Private-Server-Rooms-Test.zip) · [服务端启动验证](../out/multiplayer-lan-prototype/server-package-r9/local-start-verification.json) · [双端联机测试包](../out/multiplayer-lan-prototype/lobby-candidate-r9/README.md)

### 系统接管

原版多人菜单中的系统接管实际加载 `PacketAttack/mp_map1.tur` 至 `mp_map5.tur`。局内更新入口为 `sub_824505F0`，场景类型为 `0x820E7948`。路径追踪仍使用 `SoftwareHack/*.hack` 及其单独的更新入口和尾流同步。

双端启动器已加入系统接管选择。房间版本摘要加入五个棋盘文件，新老测试版之间会触发版本校验。进入实战时按原版路径识别关卡并交换初始状态，然后从第 0 帧开始使用配对输入。系统接管的校验覆盖棋盘占用和格子标记、双方能量及游标、原版计时和结算标记。

Windows 两个独立进程在 30／60 FPS 渲染上限和非对称延迟下测试双摇杆。两边分别应用 146 和 138 次摇杆变化，1,563 个可比对帧的输入及上述状态一致。两次暂停锁在第 474、800 帧，分别从第 475、801 帧恢复。双方确认后到首个配对输入分别经过 3.19、3.17 秒。第二次一直按住 Start 经过倒计时，未触发重复暂停。

[双摇杆逐帧对比](../out/multiplayer-lan-prototype/system-override-native-room-r3/steering-evidence.json) · [同步暂停与倒计时](../out/multiplayer-lan-prototype/system-override-native-room-r3/pause-countdown.json) · [原版棋盘和倒计时](../out/multiplayer-lan-prototype/system-override-native-room-r3/host-countdown.jpg) · [双端版本摘要](../out/multiplayer-lan-prototype/build-android-system-override-room-r3/cross-platform-fingerprint.json)

两个 Windows 大厅从建房、选择系统接管、改关、邀请码加入和准备跑到第 1 关自然结算。原版 240 秒计时结束时，双方在第 14,400 帧确认房客获胜并提交一致的结算状态。房客结算回执被丢弃后，两人仍回到同一房间，房主重开并清除双方准备状态。

Android arm64 运行库和启动器已构建，68 项单元测试通过。当前 Android 设备未连接，跨设备对局待验收。更新后的自建服务端从空目录解包通过 56 项测试，实际启动后健康检查及令牌校验通过。

[Windows 大厅全链路](../out/multiplayer-lan-prototype/windows-system-override-lobby-r3/ui-room-wire.json) · [双端内测包](../out/multiplayer-lan-prototype/lobby-candidate-r10/README.md) · [自建服务端包](../out/multiplayer-lan-prototype/server-package-system-override-r3/HLEIG-Private-Server-Rooms-Test.zip) · [干净安装验证](../out/multiplayer-lan-prototype/server-package-system-override-r3/local-start-verification.json)

第 3 关在给房客每次输入请求增加 130–179 毫秒延迟的条件下，记录到 517 个相同的配对输入和状态。两个席位分别应用 36、35 次摇杆变化，也分别使用 A、B、X、Y、LB、RB。局内棋盘校验值发生了变化。房客画面角标读到 RTT 324.2 毫秒。逻辑推进约为每秒 6 帧，当前逐帧等候配对输入会随网络延迟变慢。该场测试达到预定时长时仍在对局。

[高延迟逐帧对比](../out/multiplayer-lan-prototype/system-override-level3-high-delay/steering-evidence.json) · [房客 RTT 画面](../out/multiplayer-lan-prototype/system-override-level3-high-delay/guest-running.jpg)

同一版运行库复测了路径追踪第 3 关的自动进场和配对开局。双方各使用一个本机手柄槽，房间映射原版玩家 2。

[路径追踪回归](../out/multiplayer-lan-prototype/trace-route-system-override-regression-r3/server-observed.json)

### 硬件破解原版多人入口

Windows 从原版本地多人菜单进入硬件破解第 1 关后，确认资源为 `HardwareCrack/mp_test1.crack`。原版输入入口 `sub_82481618` 的调用者为 `0x82484B08`，实际棋盘更新 `sub_8247F4A8` 的调用者为 `0x824A061C`。记录了棋盘对象类型 `0x820E76F0`、原版局内计时及两组游标字段。Android 已经在这两个函数上有画面采样，接入联机时需要从同一套入口保留这条采样路径。

[硬件破解原版多人日志](../out/multiplayer-lan-prototype/hardware-multiplayer-local-r1/override-game.log) · [第 1 关实战画面](../out/multiplayer-lan-prototype/hardware-multiplayer-local-r1/playing.jpg)

硬件破解已接入双端大厅，版本摘要包含五张原版棋盘。原版每轮先更新两个手柄，再执行输入回调和棋盘更新。联机在两份配对输入均准备好后放行回调，核对计时、库存、当前轮次、两席游标及棋盘组件状态。原版完成事件触发时，用胜场计数的实际变化判定房主胜、房客胜或平局。

Windows 两个大厅完成建房、选硬件破解、邀请码进场和完整计时。第 1 关在第 21,601 帧判平，21,602 个可比对帧的记录相同。两席各有一次已提交输入的回执丢失，房客结算回执也被丢弃。双方回原房，房主重开并清除准备状态。随机摇杆与网络抖动测试另外比对了 1,627 帧，两次暂停分别从第 477、800 帧恢复。

客户端的重连等待已对齐服务端 120 秒席位保留期。原生传输测试模拟 18 秒中断，席位离线时保持帧号，恢复后从同一帧继续。暂停期间的中断测试确认房客回来后才开始完整的 3 秒倒计时。

[硬件破解完整对局](../out/multiplayer-lan-prototype/windows-hardware-lobby-r2/ui-room-wire.json) · [随机输入与暂停](../out/multiplayer-lan-prototype/hardware-room-jitter-pause-r1/pause-countdown.json) · [对局重连](../out/multiplayer-lan-prototype/native-reconnect-proof/verification.json) · [暂停期间重连](../out/multiplayer-lan-prototype/native-reconnect-proof/paused-verification.json)

包含重连修复的 Windows 运行库在硬件破解第 2 关复测。服务端停止接收房客请求 18.06 秒，判定席位离线并保留下一帧 245。恢复连接后同房继续。双方随机摇杆和六种按键的配对输入、以及 783 帧已采样状态一致。样本覆盖两个席位的活动轮次，棋盘校验值变化了 148 次。该验证覆盖运行中的进程恢复连接。同一运行库也完成了路径追踪和系统接管的配对开局回归。

R12 的逐帧配对会随高 RTT 降低对局推进速度。R13 的批量输入与尾流验证见下文。Android 真机联机与不同 GPU 设备测试均待执行。

[实战重连](../out/multiplayer-lan-prototype/hardware-level2-reconnect-r3/reconnect.json) · [重连逐帧比对](../out/multiplayer-lan-prototype/hardware-level2-reconnect-r3/steering-evidence.json) · [路径追踪开局回归](../out/multiplayer-lan-prototype/trace-route-reconnect-build-smoke-r3/server-observed.json) · [系统接管开局回归](../out/multiplayer-lan-prototype/system-override-reconnect-build-smoke-r3/server-observed.json) · [三个小游戏的双端内测包](../out/multiplayer-lan-prototype/lobby-candidate-r12/README.md) · [自建服务端](../out/multiplayer-lan-prototype/server-package-hardware-r2/HLEIG-Private-Server-Rooms-Test.zip)

### 游戏内简体中文机翻 v2

双端内测包默认读取新版简体中文资源。菜单、保存、排行榜、三个小游戏的文字和剧情字幕已进入游戏。联机状态角标显示中文，包括实测延迟、重连、暂停和双方共享的恢复倒计时。安卓安装包版本号为 8，两端升级测试均验证了旧存档保留。v2 沿用 R12 联机传输对象。Android 真机显示与跨设备实战待验收。

[安装包、覆盖率与校验](../out/chinese-in-game/delivery-v2/README.md)

R15 的简中 v3 内测包更新了关卡与支线命名、排行榜、三个小游戏的操作和 RIG 升级提示。双端使用同一份原生文本和剧情字幕数据。Android APK 版本号为 12，继续使用 R15 的联机协议与自建服务器。 [双端简中 v3 内测包](../out/multiplayer-lan-prototype/lobby-candidate-r15-zh-v3/README.md)

### 高延迟批量输入与 R13

Windows 和 Android 的联机运行库现在按顺序采样并成批交换最多 16 帧输入。客户端队列最多暂存领先本地已执行帧的 32 帧。路径追踪仍由房主发布原版尾流判定。房客收到该帧的双端输入和房主判定后才执行，房主须在确认暂停或结算前提交边界帧判定。暂停等待双方执行到服务端选定的同一帧，恢复时清除该边界之后的未执行输入。恢复后角标等待新 RTT 样本，显示「正在测量延迟…」。

系统接管第 3 关在给房客每次输入请求注入 130–179 毫秒延迟时，约 48 秒内完成了 2,765 个原版模拟帧，约为每秒 58 帧。双方输入、计时、棋盘等采样状态完全一致，房主在第 2,764 帧获胜，随后可在同一房间重新准备。原版 `sub_8244CB30` 的偏移 334、335 是本地提示标记，结算摘要保留原版结果和确认标记。两端用新版房间摘要校验该数据格式。

硬件破解第 1 关在同一类延迟条件下显示 323.4 毫秒 RTT。两次暂停分别从第 491 和 805 帧恢复，双方确认到下一帧输入配对耗时 3.437、3.281 秒。正常游戏中采集的 2,611 帧配对输入和采样状态全部一致。

路径追踪第 1 关用双随机摇杆和六种动作按键跑完 2,100 帧，房主在第 2,099 帧获胜。两端配对输入、位置、速度及其他实战采样字段一致。有 53 帧的辅助资源字段不同。两次暂停分别从第 487、803 帧恢复，实际恢复通知时间差为 119 和 68 毫秒。结束后保留同一房间及两席，可以重新准备。

[系统接管完整结算](../out/multiplayer-lan-prototype/system-override-level3-buffered-r2/server-observed.json) · [硬件破解倒计时](../out/multiplayer-lan-prototype/hardware-buffered-high-delay-pause-r2/pause-countdown.json) · [路径追踪逐帧校验](../out/multiplayer-lan-prototype/trace-buffered-high-delay-pause-r3/steering-evidence.json) · [新版自建服务端](../out/multiplayer-lan-prototype/server-package-buffered-r2/HLEIG-Private-Server-Rooms-Test.zip)

R13 默认使用批量输入。路径追踪第 3 关在高延迟下中断房客请求 18.031 秒，服务器判定槽 2 离线并保留席位，下一帧停在 237。恢复后同一局完成真实结算。1,531 帧配对输入及实战采样一致，14 帧存在辅助资源差异。结算确认后可以在同一房间重新准备。新版自建服务端从空目录解包后通过 58 项回归、HTTP 健康与令牌检查和 Compose 配置验证。Android ARM64 包通过 68 项单元测试及签名校验，设备尚未连接。

[断线实测](../out/multiplayer-lan-prototype/trace-level3-buffered-reconnect-r4/reconnect.json) · [结算实测](../out/multiplayer-lan-prototype/trace-level3-buffered-reconnect-r4/server-observed.json) · [R13 双端内测包](../out/multiplayer-lan-prototype/lobby-candidate-r13/README.md)

两个 Windows 启动器大厅使用 R13 运行库，从建房和邀请码加入跑到路径追踪第 2,680 帧结算。测试丢弃了房客的结算回执，两席仍返回原房，房主重开并清除双方准备状态。[大厅实测](../out/multiplayer-lan-prototype/windows-trace-lobby-buffered-r13/ui-room-wire.json)

### R14 断线期间的输入清理

路径追踪第 3 关的 18 秒断线测试在 R13 复现了旧输入回放。恢复网络前约两秒，两个本机手柄均已回中并松键，但复连后仍分别执行了房主 9 帧和房客 12 帧断线期间的输入。已配对状态在两边仍一致，差异在于采样已经过时。

R14 在任一席局内输入中断 2 秒后，以最后已配对帧为重连屏障，保留已配对历史和尾流判定，清除后续待配对输入。双方确认状态后自动开始统一的 3 秒倒计时，结束后重采样。大厅心跳独立于局内输入。再次测试 18 秒断线并丢弃一次确认回执，两端均从第 244 帧恢复，旧输入回放为 0 帧。1,464 帧的输入及实战采样一致，18 帧存在辅助资源字段差异。

硬件破解第 2 关的 4.031 秒断线中，断线期间拨杆并按 START，重连前松开。两端从第 235 帧续跑，没有旧动作回放或额外暂停。恢复后再做两次手动暂停，均通过统一倒计时。2,736 帧的配对输入和采样状态一致。

路径追踪第 3 关还验证了由房主断线 18 秒并丢失一次确认回执的场景。两端都显示恢复倒计时并从第 244 帧继续，旧输入回放为 0 帧。对局在第 1,889 帧结算后返回原房，1,890 帧配对输入与实战采样一致，30 帧的辅助资源字段有差异。[房主重连](../out/multiplayer-lan-prototype/trace-r5-host-outage-fresh-input/reconnect.json) · [倒计时画面](../out/multiplayer-lan-prototype/trace-r5-host-outage-fresh-input/reconnect-countdown-crop.jpg)

[R13 复现](../out/multiplayer-lan-prototype/trace-r13-outage-stale-input/reconnect.json) · [路径追踪修复复测](../out/multiplayer-lan-prototype/trace-r5-outage-fresh-input/reconnect.json) · [硬件破解短断线和暂停](../out/multiplayer-lan-prototype/hardware-r5-short-recovery-then-pause/reconnect.json) · [R14 双端内测包与新版服务端](../out/multiplayer-lan-prototype/lobby-candidate-r14/README.md)

系统接管第 3 关也用 R14 在高延迟下完成了整局。房客断线 4.031 秒，期间按下 START，重连前松开。丢失一次确认回执后，两端从第 245 帧继续，无旧输入或额外暂停。随后两次手动暂停分别从第 494 和 805 帧恢复。两端 2,792 帧配对输入和采样状态一致，第 2,791 帧结算后返回原房。[系统接管断线](../out/multiplayer-lan-prototype/system-override-r14-recovery-and-finish/reconnect.json) · [逐帧校验](../out/multiplayer-lan-prototype/system-override-r14-recovery-and-finish/steering-evidence.json) · [同房重开](../out/multiplayer-lan-prototype/system-override-r14-recovery-and-finish/server-back-to-lobby.json)

在桌面 JVM 中运行 Android 生产 HTTP 适配层，分别作为房主与房客对接 R14 自建服务。16 帧输入及尾流批次、重连标记、3 秒倒计时、迟到请求、HTTP 503 及结算确认均通过协议验证。另用 R13 服务端写入并 flush 测试成绩，冷启动 R14 读取同一数据库。三台测试设备绑定都保留，Windows 与 Android 分榜，ByRank 和 ByXuid 返回的成绩、榜单身份及行元数据与升级前一致。Windows 实际启动器覆盖升级保留已导入游戏数据及存档的原始字节。[Android HTTP 适配层验证](../out/multiplayer-lan-prototype/android-jvm-room-wire-r14/verification.json) · [服务端冷启动数据](../out/multiplayer-lan-prototype/r14-upgrade-audit/server-verification.json) · [Windows 存档升级](../out/multiplayer-lan-prototype/r14-upgrade-audit/windows-verification.json)

### R15 对局退出与返回大厅

R14 房客主动关闭游戏后，房主收到对局结束状态，游戏窗口在观察的 7 秒内继续停留。R15 在收到联机终止后请求正常关闭游戏并回大厅。服务端保持首个退出者及房间终态，后续游戏窗口关闭确认不会覆盖结果。房客退出时房主可以重开原房生成邀请码，房主退出时房客看到房间关闭。

两个 Windows 启动器大厅分别在路径追踪模拟房客退出、在硬件破解模拟房主退出。两组均完成双方返回、原因显示及准确的房间状态，房客退出场景还验证了房主重开。R14 到 R15 的安装覆盖及服务端冷启动实测保留存档、三台设备绑定和分榜成绩。R15 原版离线单机可从主菜单进入第一段剧情。Android 已构建和签名，真机仍未连接。

[房客退出并重开](../out/multiplayer-lan-prototype/windows-r15-guest-exit-lobby/ui-room-wire.json) · [房主退出](../out/multiplayer-lan-prototype/windows-r15-host-exit-lobby/ui-room-wire.json) · [R15 安装包与证据](../out/multiplayer-lan-prototype/lobby-candidate-r15/README.md)

### R15 双端高延迟复测及 Android 真机取证

路径追踪第 3 关在两份 R15 Windows 游戏中加载简中 v3。两个席位各自使用摇杆随机源和六种动作键。两席输入请求各有 130–179 毫秒额外延迟，控制请求各有 100–130 毫秒额外延迟。房客断线 4.016 秒并模拟丢失一次恢复确认回执，断线期间未配对的输入没有回放，双方从第 245 帧继续。两次手动暂停分别从第 487 和 812 帧恢复，从双方确认到放行输入分别耗时 3.469 和 3.515 秒。两个游戏解除暂停的本地日志时差分别为 83 和 100 毫秒。

对局在第 1,803 帧由房主获胜。两端的 1,804 帧输入和实战采样一致，56 帧的辅助资源字段有差异。双方可从原房重新准备。

[实战逐帧记录](../out/multiplayer-lan-prototype/trace-r15-v3-symmetric-jitter/steering-evidence.json) · [暂停验证](../out/multiplayer-lan-prototype/trace-r15-v3-symmetric-jitter/pause-countdown.json) · [跨设备真机验收](LAN_DEVICE_ACCEPTANCE.md)

另开独立测试服务，对两个席位分别注入一次约 700 毫秒的输入请求延迟突增，再中断一个席位的输入约 4 秒。路径追踪第 3 关中断房客，系统接管第 3 关中断房主。两局均重新执行统一恢复倒计时，并分别完成两次手动暂停与恢复。服务端分别提交两席的结算请求，再以 HTTP 503 模拟丢弃首个回执。两席重试得到同一结果，原房可重新准备。

路径追踪 1,227 帧、系统接管 2,777 帧输入和实战采样一致。Android 的生产 HTTP 适配层通过桌面 JVM 连接同一 R15 服务，在房主和房客两种角色均验证了自动暂停、三秒倒计时、旧输入清理和结算重试。跨设备的画面和逐帧状态仍需 Android 真机。

[路径追踪证据](../out/multiplayer-lan-prototype/r15-v3-network-acceptance-trace-route/acceptance-verification.json) · [系统接管证据](../out/multiplayer-lan-prototype/r15-v3-network-acceptance-system-override/acceptance-verification.json) · [Android HTTP 适配层验证](../out/multiplayer-lan-prototype/android-jvm-room-wire-r15-stress/verification.json)

硬件破解第 2 关在同等压力下采集了 9,783 帧。房客输入中断 4.032 秒，双方恢复到第 251 帧。两次手动暂停后分别从 486、811 帧继续。两份记录的输入和实战采样一致。脚本在完成暂停测试后最多再跑 155 秒，到上限时该局仍在进行，两份游戏正常退出。该次记录覆盖开局、暂停、断线和实战状态。硬件破解的自然结算另有 Windows 实测记录。

[硬件破解压力样本](../out/multiplayer-lan-prototype/r15-v3-network-acceptance-hardware-crack/acceptance-verification.json) · [硬件破解正常网络结算](../out/multiplayer-lan-prototype/windows-hardware-lobby-r2/ui-room-wire.json)

延长硬件破解第 2 关的压力复测后，两个 R15 简中 v3 Windows 进程跑到原版第 21,601 帧，双方平局。全程 21,602 帧配对输入和实战采样一致。房客输入中断 4.031 秒后，双方从第 244 帧恢复。两次手动恢复从双方确认到输入放行分别耗时 3.484 和 3.515 秒，两端本地解除暂停日志相差 93 和 110 毫秒。两席首个结算回执均模拟丢失，重试收到同一结果，服务端重新开放原房。

局内两席的 RTT 角标分别实测到 505.7 和 478.8 毫秒。验证记录附有发布运行库、游戏数据和服务端归档的版本核对。

[硬件破解完整压力结算](../out/multiplayer-lan-prototype/r15-v3-network-acceptance-hardware-crack-full/acceptance-verification.json) · [局内 RTT 画面](../out/multiplayer-lan-prototype/r15-v3-network-acceptance-hardware-crack-full/host-live-rtt.jpg) · [自然结算画面](../out/multiplayer-lan-prototype/r15-v3-network-acceptance-hardware-crack-full/host-result.jpg)

### R16 Android 冷启动加载窗口

ADB 恢复后，使用 Windows 与 Android 真机走路径追踪第 1 关。Android 通过 USB 转发连接隔离服务，两端成功准备并自动启动。R15 的两次实测中，Windows 分别在 35.766 秒和 34.906 秒确认加载。Android 使用设备原厂 Vulkan 驱动，启动影片约在游戏启动后 52 秒开始。两局均在约 90 秒因槽 2 尚未确认加载而结束，服务器保持在第 0 帧。第二局临时清空了设备上遗留的测试属性，复现结果一致，测后恢复原属性。 [两局时序](../out/multiplayer-lan-prototype/r15-v3-cross-device-trace-usb/startup-verification.json) · [安卓启动日志](../out/multiplayer-lan-prototype/r15-v3-cross-device-trace-usb/android-default-startup-filtered.log)

R16 将服务端加载窗口延长至 180 秒，冷启动期间保留双方席位并继续校验加载状态。第 0 帧仍需两席在线且提交一致状态才放行。客户端最多等待 185 秒，双方大厅显示明确的进场超时提示。服务端回归覆盖槽 2 静默 130 秒后成功进场、180 秒未进场后结束并重开原房。 [R16 自建服务端候选包](../out/multiplayer-lan-prototype/server-package-r16-http/HLEIG-Private-Server-Rooms-Test.zip)

R16 真机复测超过原来的 90 秒后，安卓已显示原版标题画面。画面和脚本字节均定位到「登录状态已更改，已返回标题画面」的弹窗。该局在 180 秒结束，仍无可比对的实战帧。自动导航已新增对该弹窗的识别和有限次数确认。双端从第 0 帧到结算仍待真机验证。 [弹窗与超时证据](../out/multiplayer-lan-prototype/r16-cross-device-trace-usb/startup-verification.json) · [安卓画面](../out/multiplayer-lan-prototype/r16-cross-device-trace-usb/android-frontend-after-90s.jpg)

R17 的真机只读采样显示，安卓的 titlescreen.smos 位于第 7 个原版脚本槽。R18 不再使用固定脚本槽，改为校验脚本路径、地址范围和当前指令，并在连续方向键之间交付一次松开状态。R18 已在真机自动清除登录警告，走到原版的已有存档读取成功提示，该局仍未启动实战。R19 为原版登录变化和存档成功提示使用有限次数的确认。保存选择和未知弹窗继续交给玩家。 [R17 脚本采样](../out/multiplayer-lan-prototype/r17-cross-device-trace-usb/android-guest-frontend-snapshots.jsonl) · [R18 真机采样](../out/multiplayer-lan-prototype/r18-cross-device-trace-usb/android-guest-frontend-snapshots.jsonl) · [R18 输入边沿回归](../out/multiplayer-lan-prototype/r18-cross-device-trace-usb/frontend-fixture-result.txt)

### R19 Windows 房主与 Android 房客实机结算

路径追踪第 1 关以 Windows 为房主，Android 使用邀请码进入原版玩家 2。两端自动导航、校验同一初始状态，从第 0 帧开始。Windows 在 35.297 秒确认进场，Android 在 173.578 秒确认进场。使用 USB 转发连接独立 HTTP 服务器，输入请求增加 130–179 毫秒延迟，两席各有一次约 700 毫秒的突增。安卓 HUD 实测显示 402.3 毫秒。 [Android 原版多人画面](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/android-stock-multiplayer.jpg) · [Android RTT](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/android-rtt.jpg)

两个随机输入源分别产生 882 和 611 个不同的非零摇杆位置，两席均记录到 A、B、X、Y、LB、RB。Windows 发起暂停，双方确认停在第 111 帧。Android 发起恢复，双方确认后完成 3 秒倒计时，从第 112 帧继续。房客输入中断 4.031 秒时，双方在第 240 帧冻结，完成同样的倒计时后从第 241 帧继续。 [压力测试摘要](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/cross-device-stress.json) · [服务端时序](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/room-events.jsonl)

第 1253 帧由槽位 1 获胜。两份独立取证记录各含 1254 帧，配对输入和游戏状态逐帧一致，14 帧差异局限于两个辅助字段。两席的首次结算回复均模拟丢弃，重试后取回相同结果。双方回到启动器，原房间恢复到可准备的状态。Android 结果截图留存了结束状态，胜者以双席结算报告与 Windows 大厅结果为证。 [双端逐帧报告](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/acceptance-verification.json) · [安卓回房画面](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/android-lobby-after-rematch.jpg)

正式验收继续覆盖 Android 房主和 Windows 房客、真实 Wi-Fi 环境、系统接管与硬件破解，以及正式包覆盖安装后的单机与排行榜验收。

### 真实 Wi-Fi 交换角色

R19 在无注入延迟的 Wi-Fi 上完成路径追踪第 1 关。Android 通过 WLAN 接口连接自建服务器并用测试识别码建房，Windows 凭邀请码加入槽 2。两端从第 0 帧运行至第 1403 帧，配对输入与实战状态一致，槽位 1 胜。Android 进场耗时 175.922 秒，角标实测 RTT 为 42.8 毫秒。两次暂停分别从第 138 和第 448 帧冻结，在统一 3 秒倒计时后继续。持续按住 Windows START 跨过恢复点时没有新增暂停。 [角色互换逐帧验收](../out/multiplayer-lan-prototype/r19-trace-android-host-wifi/acceptance-verification.json) · [Wi-Fi 与暂停记录](../out/multiplayer-lan-prototype/r19-trace-android-host-wifi/wifi-stress-summary.json)

R19 的安卓系统返回键把独立游戏任务切到后台，后台保护随后才正常结束原生进程，错过本轮回房确认窗口。R20 在一致结算后显示结果 5 秒，再让双端通过正常退出回启动器。Android 在联机游戏中直接承接系统返回，退出时沿用原房间的离开通知。 [R19 安卓关闭日志](../out/multiplayer-lan-prototype/r19-trace-android-host-wifi/android-return-timing.log)

### R21 系统接管与自动回房

系统接管第 1 关通过实际 Wi-Fi 完成 Windows 房主与 Android 房客真机压力局。安卓在 216.688 秒确认进场，两端从第 0 帧开始，并在第 2489 帧共同确认槽位 1 获胜。2,490 帧配对输入和实战状态逐帧一致。手动暂停停在第 111 帧，Windows 房主的输入中断 4 秒时停在第 254 帧。两次都在共同确认后的 3 秒倒计时结束后从下一帧恢复。两端首个结算回执均丢弃，重试后自动回大厅，房主重开原房。 [逐帧验收](../out/multiplayer-lan-prototype/r21-system-override-cross-device-wifi/acceptance-verification.json) · [网络与回房记录](../out/multiplayer-lan-prototype/r21-system-override-cross-device-wifi/cross-device-stress.json) · [安卓倒计时](../out/multiplayer-lan-prototype/r21-system-override-cross-device-wifi/android-countdown.jpg) · [安卓大厅胜者](../out/multiplayer-lan-prototype/r21-system-override-cross-device-wifi/android-result-lobby.jpg)

R21 的服务端冷启动窗口为 240 秒。干净解包通过 62 项服务端测试和 Docker Compose 配置验证。两端候选包保留简中 v3 数据。Windows 用候选包内相同的原生游戏文件读取已有存档副本并进入单机剧情，原始存档副本的来源文件哈希保持一致。 [双端候选包](../out/multiplayer-lan-prototype/lobby-candidate-r21-zh-v3/README.md) · [R21 自建服务端](../out/multiplayer-lan-prototype/server-package-r21-http/HLEIG-Private-Server-Rooms-Test.zip) · [Windows 单机记录](../out/multiplayer-lan-prototype/windows-r21-offline-campaign/verification.json)

服务端最终归档在 Debian Python 3.13.5 解包后通过 62 项测试。R15 到 R21 的独立部署升级覆盖三台已绑定测试设备，冷启动后 ByRank 和 ByXuid 读回同一行，Windows 和 Android 仍使用独立榜单。Windows 压缩包覆盖升级复用已解包的简中数据，保留存档和存档头的 SHA-256。 [Linux 服务端验证](../out/multiplayer-lan-prototype/server-package-r21-http/verification.json) · [服务端迁移](../out/multiplayer-lan-prototype/r21-upgrade-audit/server-verification.json) · [Windows 存档升级](../out/multiplayer-lan-prototype/r21-upgrade-audit/windows-verification.json)

重连后首批输入也已和两台设备的注入日志交叉核对。路径追踪的 Android 房客和系统接管的 Windows 房主在断线恢复的首帧均为中立输入，随后各取的 12 帧只读到了恢复后预期的新摇杆位置。 [路径追踪房客重连输入](../out/multiplayer-lan-prototype/r19-cross-device-trace-usb/recovery-input-verification.json) · [系统接管房主重连输入](../out/multiplayer-lan-prototype/r21-system-override-cross-device-wifi/recovery-input-verification.json)

### R21 硬件破解 Wi-Fi 实机长局

Android 房主与 Windows 房客通过实际 Wi-Fi 在硬件破解第 1 关完成自动进场，Android 在 236.453 秒完成确认，然后双方从第 0 帧开始。安卓角标采样为 30.9 毫秒。两次暂停分别冻结在第 107 和 418 帧，双方确认并经过 3 秒倒计时后从下一帧继续。当前长局的前缀逐帧记录仍在采集，结算以最终报告为准。 [开局与暂停](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/launch-verification.json) · [安卓棋盘画面](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/android-live-rtt.jpg) · [Windows 棋盘画面](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/windows-live.jpg)

硬件破解的 Wi-Fi 长局在第 5344 帧出现棋盘摘要差异。两端配对输入完全相同，时钟、单双席游标与库存摘要相同，前一帧和下一帧一致。该差异需要定位到具体单元格后再评估。R22 取证构建把每帧用于计算棋盘摘要的原始字节写入独立的 .board 文件，保留原有逐帧字段和判定标准。保存了前 5,400 帧的配对输入供两端复现。 [首个差异](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/first-board-difference.json) · [长局观察记录](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/progress.jsonl)

R22 用相同的 5,400 帧输入在两个 Windows 原版进程复放，输入逐帧相同，棋盘在第 5334–5353 帧的唯一差异是坐标 (1, 8) 的 13 类接收器点亮状态。第 5344 帧的两种摘要与 Windows 对 Android 的真机差异完全相同。接收器状态参与原版胜负计算，验收仍按完整棋盘一致处理。 [Windows 双实例逐格复现](../out/multiplayer-lan-prototype/r22-windows-board-replay/board-verification.json)

长局已归档前 8,000 帧的双席配对输入。输入逐帧一致，棋盘摘要分别在第 5344、7695–7698 帧出现差异，已保存两端原始摘要和输入文件的 SHA-256。其他检查点字段保持一致。 [8,000 帧对照](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/paired-input-prefix-8000.json)

R23 在 30 FPS 与 60 FPS 限制的两个 Windows 实例复放了同一输入。接收器更新在配对好的棋盘模拟帧内执行，双方接收器坐标、配对输入和棋盘时钟相同。原版更新 `0x82463688` 依赖模型动画播放查询 `0x82453370`，在第 5336 和 5342 帧分别写入 13 类接收器的激活位，逐格摘要差异与该写入一致。 [接收器状态对照](../out/multiplayer-lan-prototype/r23-windows-receiver-audit/receiver-verification.json)

实际 Wi-Fi 长局中，安卓第 9940 帧、Windows 第 9944 帧分别上报同一个赢家。结算帧和棋盘摘要不同，服务器按 `result_mismatch` 拒绝结算。两端共 9,941 帧配对输入完全一致，完整棋盘共有 7 帧不同。 [真机拒绝结算证据](../out/multiplayer-lan-prototype/r21-hardware-cross-device-wifi/rejected-round-verification.json)

安卓作为房客时，在追逐战首帧后按系统返回键，313 毫秒内回到启动器。Windows 房主显示「房客已离开」，随后在同一个房间准备下一局。测试完成后通过 ADB 确认安卓屏幕已熄灭。 [退出与回房证据](../out/multiplayer-lan-prototype/r21-android-back-cross-device-wifi/exit-verification.json)

R24 直接记录了原版播放查询。两个 Windows 实例在第 5230 帧启动同一个长度为 100 的接收器动画，播放起点分别为 4 和 10，查询分别在第 5353 和 5346 帧返回播放结束。R25 把原版接收器的动画推进放到配对棋盘帧，但仍留下 21 帧差异。R26 在从循环待机切换到一次性点亮时使用统一起点，两个 Windows 实例从第 0 到 9945 帧完整一致，第 9946 帧 (10, 8) 的 14 类接收器仍先于另一端点亮。R26 仍处于复验。 [动画时序记录](../out/multiplayer-lan-prototype/r24-windows-receiver-clock/native-clip-timing.json) · [R25 结算拒绝](../out/multiplayer-lan-prototype/r25-windows-hardware-clock/candidate-failure.json) · [R26 棋盘对照](../out/multiplayer-lan-prototype/r26-windows-hardware-clock/board-verification.json)

R27 在同一输入末局记录了 14 类接收器的原版点亮调用。两端播放起点都为 0，速率位值相同，但分别在第 9827 和 9823 帧收到启动。原版镜面平滑函数在棋盘更新里读取本地时间步长。R28 候选给该镜面更新使用每个配对棋盘帧的固定步长，需验证镜面、完整棋盘和结算。联机兼容版本在双端一起升为 7，打包的服务器已用实际 Windows 两个版本的指纹验证旧客户端被拒、新版本房客能进入槽 2。 [上游启动时序](../out/multiplayer-lan-prototype/r27-windows-hardware-timing-audit/upstream-power-verification.json) · [房间版本校验](../out/multiplayer-lan-prototype/r26-hardware-device-staging/room-fingerprint-check.json)

R28 固定镜面步长后，最后 3 帧的棋盘仍有差异。两端运行中抽查的原版步长均为 60 Hz，这项试验改动已从候选源代码回退。原版接收器进入 `0x82464EE8` 后会调用 `0x82464D88` 检查光束与模型的碰撞。后续直接对照每个配对帧的检查输入、命中结果和碰撞模型数据。 [R28 完整棋盘对照](../out/multiplayer-lan-prototype/r28-windows-hardware-mirror-clock/board-verification.json)

R29 在第 9821 帧捕获镜面 (0, 4) 的碰撞。两端的射线坐标、镜面当前角度和目标角度相同，碰撞函数读到的渲染矩阵旋转部分不同，实际命中也不同。命中端继续检查接收器 (10, 8)，另一端在当帧没有经过该接收器。R30 候选为联机棋盘的镜面射线测试提供单独的碰撞矩阵，旋转取自配对帧的棋盘角度，沿用原版几何和碰撞计算。 [双 Windows 第 9821 帧碰撞记录](../out/multiplayer-lan-prototype/r29-windows-hardware-ray-audit/mirror-collision-verification.json)

R30 的两个 Windows 进程以 30 FPS、60 FPS 上限分别运行，逐帧复放真机长局的 9,945 组原始输入。两端完整记录了 9,947 帧，配对输入和棋盘状态均一致，并在第 9946 帧同时确认槽 1 获胜。服务器接受结算并成功重置同一个房间。 [完整重放对照](../out/multiplayer-lan-prototype/r30-windows-hardware-collision/replay-verification.json) · [回房状态](../out/multiplayer-lan-prototype/r30-windows-hardware-collision/server-back-to-lobby.json)

R31 双 Windows 重放仍在第 9946 帧同一摘要结算，第 9944 帧另出现 14 类接收器 (10, 8) 的单帧差异，逐帧验收保留此失败证据。R30 真机高延迟复验中，Android 房主 239.109 秒、Windows 房客 41.000 秒完成加载。手动暂停冻结边界为 107 和 417，房客输入中断 4.015 秒后在边界 250 冻结。三次恢复分别在双方确认后的 3.063、3.125 和 3.062 秒放行下一帧。 [R31 逐帧差异](../out/multiplayer-lan-prototype/r31-windows-hardware-collision/board-verification.json) · [R30 真机控制记录](../out/multiplayer-lan-prototype/r30-hardware-cross-device-wifi-stress/control-round-progress.json)

这轮真机压力局中，Android 与 Windows 各自渲染。两个独立时刻的局内 RTT 角标分别显示 609.2 和 503.5 毫秒。 [安卓局内画面](../out/multiplayer-lan-prototype/r30-hardware-cross-device-wifi-stress/android-live-rtt.jpg) · [Windows 局内画面](../out/multiplayer-lan-prototype/r30-hardware-cross-device-wifi-stress/windows-live-rtt-wide.jpg) · [逐帧进度记录](../out/multiplayer-lan-prototype/r30-hardware-cross-device-wifi-stress/progress.jsonl)

R32 的 30/60 FPS 诊断回放逐帧通过。同一构建在 20/60 FPS 仍可复现，14 类接收器分别在 9823、9820 帧收到光，两端给原版镜面模型碰撞的角度一致。R33 的原版镜面备用碰撞返回值在末局一致，接收器仍在不同帧收到光，进一步取证扩大到经过的其他棋子和光束分段。 [R32 接收器时序](../out/multiplayer-lan-prototype/r32-hardware-trace-20fps/last-receiver-trace.json) · [R33 备用碰撞对照](../out/multiplayer-lan-prototype/r33-hardware-fallback-audit/fallback-timing-verification.json)

R35 记录了第 9781 和 9809 帧的 3 类固定挡块。两端传给原版测试的光束完全相同，挡块碰撞矩阵仅横纵位置不同，实际命中一真一假。同一真机局的 Windows 进程中，挡块的逻辑位置稳定，而模型横坐标相差最多约 0.000008 游戏单位。R36 保留原版几何和碰撞函数，为这些挡块和镜面使用棋盘逻辑位置，镜面仍按配对棋盘角度计算旋转。 [固定挡块命中证据](../out/multiplayer-lan-prototype/r35-hardware-beam-audit/static-blocker-verification.json)

R36 用原始真机输入和 20/60 FPS 帧率配置重放，两端从 0 到 9886 的 9,887 帧逐帧一致。服务器在第 9886 帧收到同一赢家和棋盘摘要，允许在原房重开。修正挡块坐标后的回合比此前的再现更早自然结算。 [R36 重放证据](../out/multiplayer-lan-prototype/r36-hardware-board-collision-20fps/replay-verification.json)

R30 真机压力局最终记录 9,947 个配对帧，输入全部一致，末局在第 9945、9946 帧出现棋盘差异。Android 第 9946 帧、Windows 第 9948 帧上报同一赢家，服务器拒绝结算。采集两端文件后已确认设备熄屏，再启动 R36 兼容版本 8 的覆盖安装。 [R30 完整失败证据](../out/multiplayer-lan-prototype/r30-hardware-cross-device-wifi-stress/rejected-round-verification.json) · [R36 候选包及 15/60、20/60 FPS 重复验证](../out/multiplayer-lan-prototype/lobby-candidate-r36-zh-v3-v8/README.md)

R36 真机复验由 Android 房主创建硬件破解房间，Windows 房客通过邀请码加入。双方使用各自的随机控制器输入，经同一 Wi-Fi 测试服务传递。测试服务模拟高延迟、尖峰、房客短断线和首个结算响应丢失，比赛全程核对两台设备的原版逐帧输出。 [R36 真机配置](../out/multiplayer-lan-prototype/r36-v8-hardware-cross-device-live-wifi/start-verification.json)

该局在测试进程停止前有 4,380 个完整且一致的配对帧。两席共有 4,305 帧均为不同的非零输入。两次手动暂停在第 107 和 417 帧冻结，房客中断 4.016 秒后在第 250 帧冻结。三次均在两端确认同一状态并等满 3 秒后放行下一帧。这局没有到达结算。截图记录了安卓在延迟标签首次变长时发生截断，R37 改为当帧按文字大小确定角标宽度。 [真机中止记录](../out/multiplayer-lan-prototype/r36-v8-hardware-cross-device-live-wifi/interrupted-round-verification.json) · [暂停和断线](../out/multiplayer-lan-prototype/r36-v8-hardware-cross-device-live-wifi/control-round-progress.json) · [R37 候选包](../out/multiplayer-lan-prototype/lobby-candidate-r37-zh-v3-v8/README.md)

R37 真机截屏确认角标完整显示 Android 房主的 553.3 毫秒和 Windows 房客的 684.3 毫秒。两张图分别采样。该压力局改为中断房主输入，已验证自动恢复倒计时。Windows 验收驱动直接打开大厅时漏掉了正常启动器的准备步骤，导致空测试目录出现原版存档提示。在提示确认后，客户端自动进入了选定关卡。验收驱动已补上正常大厅入口使用的数据准备调用。 [角标及首次启动取证](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/hud-verification.json) · [压力控制记录](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/control-round-progress.json)

房主断线恢复后，第 243 至 274 帧的摇杆取证中，两席各出现 1 个中立输入和 31 个恢复附近新采样的输入。两席均没有复用暂停时记录的 79 个旧样本。 [恢复后的摇杆输入对照](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/resume-input-verification.json)

该局自然结束。Android 与 Windows 从第 0 帧到第 21601 帧的 21,602 条输入和棋盘明细逐帧一致。首次结算响应分别丢失后，两端重试并显示同一平局，自动回到大厅。原房重新进入等待状态，取证完成后 Android 熄屏。 [R37 真机完整证据](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/full-match-verification.json) · [Android 平局显示](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/android-result-lobby-small.jpg) · [原房重新等待](../out/multiplayer-lan-prototype/r37-v8-hardware-cross-device-live-wifi/android-rematch-lobby-small.jpg)

交换角色后，Windows 房主和 Android 房客在主动退出前的 478 个配对帧一致。Android 按返回约 313 毫秒回到启动器，Windows 显示房客离开并重开原房。测试仅断开房客的输入请求，房客在断线期间按出的 START 经命令接口即时收到，服务端在第 242 帧同步暂停。两端准备恢复第 243 帧的本机日志相差约 1.2 秒，这两个日志点记录的是开始等待新输入，首帧实际应用时差另行测量。 [交换角色及主动退出](../out/multiplayer-lan-prototype/r37-hardware-reversed-guest-exit/reverse-role-verification.json) · [双端恢复计时](../out/multiplayer-lan-prototype/r37-hardware-reversed-guest-exit/native-release-timing.json)

R39 在完成共享倒计时后直接消费第一组新配对输入，角标一直显示同步状态，直到首帧实际应用。首帧日志分别记录两端的应用时刻。暂停按键的网络重试限在一秒内，下一轮会同时中断输入和暂停请求，确认断线期间未送达的 START 不会在重新连接后触发额外暂停。 [R39 候选包](../out/multiplayer-lan-prototype/lobby-candidate-r39-zh-v3-v8/README.md)

系统接管在 R37 交换角色后，由 Android 房主和 Windows 房客完成 Wi-Fi 压力整局。两端第 0 至 2548 帧的配对输入与状态一致，均报告槽 1 获胜。两端首个结算响应被丢弃后重试成功，自动回大厅并在原房重开。 [R37 系统接管完整证据](../out/multiplayer-lan-prototype/r37-system-android-host-wifi/full-match-verification.json)

R39 路径追踪由 Windows 房主与 Android 房客用独立随机摇杆在第 1044 帧结算。第 0 至 1044 帧的输入和实战字段一致，19 帧的差异限于辅助字段。两次手动暂停和一次重连均完成共享 3 秒倒计时。计时按两端实际应用恢复首帧的日志计算，三次时差约 346、254、237 毫秒。房客断线期间有 16 次暂停发送被测试服务拒绝，重连后未额外暂停。 [R39 路径追踪完整证据](../out/multiplayer-lan-prototype/r39-trace-full-control-outage/full-match-verification.json) · [首帧实际应用计时](../out/multiplayer-lan-prototype/r39-trace-full-control-outage/native-release-timing.json)

R39 硬件破解交换角色复测中，Android 槽 2 退出前的 475 个配对帧和棋盘明细一致。房客断线期间的 15 次暂停发送均被拒绝，恢复后未额外暂停。三次共享倒计时结束后，两端在相同的第 108、241、420 帧恢复，估计实际应用时差约 49、233、65 毫秒。Android 按返回后，Windows 房主继续使用原房。 [R39 硬件破解复验](../out/multiplayer-lan-prototype/r39-hardware-reversed-timing/reverse-role-verification.json) · [实际应用计时](../out/multiplayer-lan-prototype/r39-hardware-reversed-timing/native-release-timing.json)

R39 系统接管在正常 Wi-Fi 下完成 2,978 个相同配对帧。Android 房主和 Windows 房客在第 2977 帧确认槽 1 获胜，自动回大厅并重置原房。两次暂停都完整等候 3 秒，首帧应用时差估计约 79 和 72 毫秒。 [R39 正常 Wi-Fi 整局](../out/multiplayer-lan-prototype/r39-system-normal-wifi/full-match-verification.json)

R39 路径追踪由 Android 房主启动后主动按返回。退出前的 161 个共同帧完全一致，Android 约 422 毫秒回到大厅，Windows 房客自动返回并收到「房主已离开，房间已关闭」。 [房主退出证据](../out/multiplayer-lan-prototype/r39-trace-android-host-exit/exit-verification.json)

R39 普通包在 Windows 与 Android 均进入原版单机剧情。Android 使用原来的启动器设置与存档进入 `Comic1_3.bik`，画面显示简体中文字幕。覆盖安装前后和单机复测后的存档与启动器设置哈希相同，测试完成后 Android 游戏进程退出、屏幕熄灭，临时启用的 Wi-Fi 恢复关闭。 [Windows 单机](../out/multiplayer-lan-prototype/windows-r39-offline-campaign/verification.json) · [Android 普通包覆盖安装](../out/multiplayer-lan-prototype/r39-android-ordinary-upgrade/install-verification.json) · [Android 单机及清理](../out/multiplayer-lan-prototype/r39-android-ordinary-upgrade/offline-verification.json)

该安卓冷启动距原 240 秒截止仅有 0.891 秒。R33 自建包现允许 300 秒，并保留逾时结束回合及提示待确认席位的逻辑。干净解包测试覆盖 270 秒成功加载、299 秒仍等待、300 秒明确超时。Windows 测试发现两个工作线程首次生成本地身份时的锁竞争，修复后重新验证 63 项通过。Debian 通过 62 项，跳过 1 项 Windows 专用回归，并从归档实际启动服务，验证了健康检查、令牌授权和设备绑定建房。 [R33 服务端 ZIP](../out/multiplayer-lan-prototype/server-package-r33-load-and-identity/HLEIG-Private-Server-Rooms-Test.zip) · [Windows 测试](../out/multiplayer-lan-prototype/server-package-r33-load-and-identity/clean-install-windows.log) · [Debian 启动验证](../out/multiplayer-lan-prototype/server-package-r33-load-and-identity/packaged-cli-smoke.json)
