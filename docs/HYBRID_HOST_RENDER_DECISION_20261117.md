# Dead Space Ignition：PC/Android 混合 host 渲染决策

日期：2026-11-17（Asia/Hong_Kong）

状态：设计决策记录。本文不是已实现或已通过真机验收的证据，主会话应自行复核并决定何时提交。

## 决策

PC 与 Android 的长期路线改为“混合 host 渲染”，而不是继续把通用
Xenos/Vulkan 模拟器逐项硬优化到 30/60 FPS，也不是完整重写游戏。

目标是：

- guest 代码继续负责游戏逻辑、状态机、剧情推进、判定和存档；
- host 接管高频且适合平台原生实现的播片、菜单和三类小游戏画面；
- PC 与 Android 共享场景模型和输入动作，分别使用 D3D12 与 Vulkan/Android UI；
- 未识别或尚未迁移的场景继续走原模拟器渲染，保证可回滚。

## 选择原因

当前 Android 稳态约为 2.7-3 FPS。即使禁用全部 render-target transfer，
历史测量也只能到约 6.4 FPS（中位 present 约 156 ms）。这说明仅修复单个
transfer、clear 或 shader 不可能达到 30 FPS。

播片又是另一类问题：45 个 `.bik` 全部是预渲染的 1280×720 Bink 视频，
合计约 46 分 24 秒。它们适合直接交给 Android 硬件视频解码，不应继续通过
guest Bink 解码和模拟 GPU 上传。

因此继续走“通用模拟器全量提速”需要同时解决 transfer、EDRAM resolve、
stencil、全屏 shader、guest CPU 同步和 present 地板，风险和工期都显著高于
替换真正高开销、可识别的画面模块。

## 边界

| 模块 | 所有权 |
| --- | --- |
| 游戏逻辑、剧情推进、判定、完成/失败回调 | guest 保留 |
| 存档与 profile | 初期继续由 guest 拥有，host 只观察和记录 |
| Bink 片头、漫画、教程 | host 视频后端 |
| 主菜单和固定 UI | 可迁移到 host 原生 UI |
| Hardware Crack、Packet Attack、System Override | host 原生场景渲染，复用 guest 状态 |
| 未知场景与回退路径 | 原模拟器渲染 |

## 目标架构

```text
Guest game code
      |
      v
HostSceneBridge
  - 场景识别
  - 状态快照
  - 输入动作
  - 完成/失败回调
      |
      +--> HostMovieBackend
      |      MediaCodec / AudioTrack / Surface
      |
      +--> HostSceneModel
             PC D3D12 Renderer
             Android Vulkan/UI Renderer
      |
      +--> InputAction
             keyboard / gamepad / touch -> 统一动作
```

关键原则：

- 输入必须映射为“动作”，不能继续依赖屏幕坐标模拟鼠标或摇杆；
- host 渲染必须由 guest 状态驱动，不能用固定截图或录制视频冒充实时游戏；
- host 画面与 guest 判定必须能在相同状态下 A/B 对齐；
- 每个 host 场景都必须有环境开关和快速回退到原模拟器路径。

## 实施阶段

### 阶段 1：Bink 影片后端

目标：

- 以 `sub_824AE9B8` 作为首个影片启动 hook 候选；
- 旁路 `sub_824E45B8`、`sub_824ED738` 的 guest Bink 解码；
- MediaCodec 直接输出到 Surface；
- 保留 A 键跳过、影片时钟、音频同步和结束回调；
- 先覆盖 `EaHd.bik`，再覆盖 Comic 和教程影片。

预估：单个 POC 3-7 个工作日；45 个影片和回调稳定性再 1-2 周。

2026-11-17 POC 进展：`EaHd.bik` 已可旁路 guest Bink，并由 Android host
Surface 播放 H.264/AAC；已验证可见画面、13.78 秒自然结束、A/触摸跳过和
缺失 MP4 回退。但影片结束后 `sub_823F0E68` 脚本解释器没有继续下一状态，
因此该路径默认关闭，不能视为阶段 1 完成。详见
[`ANDROID_HOST_MOVIE_POC_20261117.md`](ANDROID_HOST_MOVIE_POC_20261117.md)。

### 阶段 2：Hardware Crack host 渲染 POC

选择原因：

- 已经通过 ADB 进入并验证右摇杆输入；
- `.crack` 数据可解析；
- 棋盘、节点和连线适合 host 原生绘制；
- guest 完成/失败和存档逻辑可保留为判定源。

验收：

1. 同一 guest 状态下，host 节点图与原画面布局一致；
2. host 输入产生与 guest 相同的状态转移；
3. 成功、失败、重试、退出和返回菜单回调一致；
4. host 渲染关闭时可无缝回退；
5. Android 设备稳定达到 30 FPS，功耗不再触发持续满载告警。

预估：2-3 周。

### 阶段 3：其余两个小游戏

在 Hardware Crack 闭环成立后，分别迁移：

- Packet Attack：使用 `.tur` 数据和已定位的运行时状态；
- System Override：先完成状态和规则审计，再迁移渲染；
- 三个小游戏共用场景、输入、动画和结算接口。

预估：6-10 周，取决于反编译状态提取和触摸操作重构。

### 阶段 4：菜单、存档和全流程

- 主菜单与固定 UI 逐步迁移；
- 对 guest 存档目录和写入事件做观察，不改变存档格式所有权；
- 触摸控件按动作布局，不再按场景坐标堆按钮；
- 完成冷启动、退出重启、小游戏完成和失败路径验证。

预估：2-4 周，与阶段 2/3 可部分并行。

### 阶段 5：性能与发布

- Android：720p guest 源、host 原生场景、硬件视频解码；
- PC：保留 4K 渲染能力，但复用同一 host 场景模型；
- 以主动画游戏场景做 30 FPS 验收；
- 60 FPS 作为设备特定增强目标，不对 Adreno 610 作必然承诺。

总体估算：一名资深图形/模拟器工程师全职约 8-14 周；60 FPS 仍取决于设备。

## 风险

- recompiled guest 没有稳定符号，场景状态提取可能需要生成代码 hook 或反编译；
- 影片启动、跳过和结束回调若接错，会造成剧情卡死或跳过状态不同步；
- host 渲染和 guest 判定必须使用同一状态源，否则会出现“画面显示成功、guest 却判失败”；
- 触摸需要按小游戏动作重构，不能只复用当前虚拟手柄；
- Packet Attack 的 tri-lobe glyph 尚未完成实际 atlas/draw 绑定定位，必须继续通过运行时抓取确认；
- Android 供电与散热约束会限制连续测试时间。

## 明确不做

- 不修改 `game/` 游戏数据；
- 不把整段实时玩法预先录成视频来替代游戏逻辑；
- 不在 guest 仍在解码 Bink 时只叠加一个 MP4 播放器，因为这不减少原开销；
- 不因某个 PS3 页面看起来更清晰就覆盖整张 Xbox 页面；
- 不把 host 渲染 POC 当作完整可玩验收。

## 参考证据

- [`PREBAKED_BINK_MOVIE_PLAN_20261117.md`](PREBAKED_BINK_MOVIE_PLAN_20261117.md)
- [`ANDROID_MOVIE_OPEN_TRACE_20261117.md`](ANDROID_MOVIE_OPEN_TRACE_20261117.md)
- [`ANDROID_TRANSFER_COMMAND_PROFILE_20261117.md`](ANDROID_TRANSFER_COMMAND_PROFILE_20261117.md)
- [`ANDROID_VIRTUAL_XINPUT_ORIENTATION_20261117.md`](ANDROID_VIRTUAL_XINPUT_ORIENTATION_20261117.md)
- [`ANDROID_POWER_SAFETY_20261117.md`](ANDROID_POWER_SAFETY_20261117.md)
- [`PAASSETS_GLYPH_ATLAS_SEARCH_20261117.md`](PAASSETS_GLYPH_ATLAS_SEARCH_20261117.md)
