# Xbox 360/XBLA 移植项目技术简报

日期：2026-11-18  
用途：提交给外部指导 AI，用于架构审查和下一步技术决策

## 1. 项目目标

项目目标是把一款 Xbox 360/XBLA 原生游戏移植为可玩的 Windows PC 和 Android
原生版本。当前有两个发布目标：

- PC：稳定 60 FPS，保留 4K 输出能力；
- Android 平板：稳定 30 FPS，同时满足 5% 电量、45°C 和供电安全限制。

Android 当前已经越过“只有 Vulkan surface/swapchain、没有任何游戏画面”的
bring-up 阶段，能够进入启动器、播放宿主影片、进入真实标题和菜单、播放漫画
视频并进入至少一个交互小游戏。但 guest 场景仍只有约 2.6 FPS，尚不具备正常
可玩性。

## 2. 不可违反的工程约束

- `game/` 中的数据只读，不修改、不覆盖原始游戏资源。
- Android 主要通过 ADB 调试，不依赖人工长时间占用平板。
- 空闲、构建或仅看日志时必须熄屏；游戏含自动播放动画时允许程序自身保持亮屏。
- 高负载运行默认在 5% 电量或 45°C 时终止，并必须通过 ADB 验证为
  “未启动 SDL/Vulkan、未产生游戏帧、进程已退出”。
- 纹理问题必须可回滚；禁止因为另一平台页面看起来更清晰就整页覆盖 Xbox
  360 页面。
- 不允许用事先录好的视频冒充交互玩法。非交互动画可以离线预渲染。

## 3. 当前完成度

### PC

- 已可完整启动并进入三个小游戏家族。
- 已验证 3840×2160、60 FPS、点采样、单 mip 过滤的配置。
- 主流程、输入、影片跳过、教程和一个实时小游戏场景均已跑通。
- 仍有一个局部纹理清晰度问题：目标 glyph atlas 已定位到一个 128×128、
  DXT5、八级 mip 的子资源；`0x0BEF5000` 是横向 UI 条，不是目标节点 atlas。
- 下一步是构建外部 ReXGlue D3D12 运行库，利用新增 pitch/endian/mip 元数据
  重新抓取，然后只替换匹配的子资源或程序化重建 glyph。

### Android

已完成：

- AArch64 标题 ELF、SDL3 shell APK、原生启动器；
- 英文/简体中文启动器、独立字幕开关与字幕语言；
- 横屏虚拟 Xbox 控制器、双摇杆、A/B/X/Y/Start/Back；
- 5%/45°C 启动门禁、后台退出、动画期间保持亮屏；
- Vulkan instance/device/surface/swapchain、首帧和 present；
- 真实标题、菜单、漫画视频、至少一个交互小游戏；
- 帧率/最低帧/p95/最大帧耗时/present 时间/分辨率/电源诊断悬浮窗；
- 事务式 Android 存档桥，带 owner/title/device 校验、临时文件和原子替换；
- 45 个预渲染影片的离线转码、校验、设备侧哈希确认。

仍缺失：

- 稳定 30 FPS；
- 三类小游戏的完整 host 渲染接管；
- 存档创建、冷重载和全部结果路径；
- 全部字幕包和 guest 游戏文本本地化；
- 反复冷启动、完整流程和 30 分钟热稳定验收；
- 登录状态弹窗的根因修复。

## 4. 实际执行架构

当前不是“纯 CPU 渲染”，也不是绑在 CPU0。

```text
原始 guest PowerPC 游戏逻辑
    ↓ 已重编译为 AArch64，直接作为 CPU 代码执行
Xbox 360 Xenos PM4 绘制命令
    ↓ ReXGlue 在 CPU 上解析、状态跟踪、着色器翻译
Vulkan 命令
    ↓
Qualcomm Adreno Vulkan 驱动
    ↓
GPU 执行 draw / transfer / resolve
    ↓
present 线程
    ↓
Android SurfaceFlinger
```

真机确认：

```text
Driver Path: /vendor/lib64/hw/vulkan.adreno.so
Driver Version: 0615.72
Cpus_allowed_list: 0-7
Threads: 64
```

标题场景大约使用 2.5 个 CPU 核，但关键路径是串行的：

| 线程 | 近似 CPU 占用 |
| --- | ---: |
| `SDLThread` | 103% |
| `Thread-7` | 103% |
| guest 重编译 `XThread` | 46% |
| `GPU Commands` | 3.5% |
| `Audio Worker` | 3.5% |

因此“放开更多核”“改 CPU 亲和性”不会解决问题。当前帧约 382 ms，
present API 平均约 223–367 ms，p95 可达约 450 ms。实际瓶颈是：

1. guest 逻辑与时间同步；
2. CPU 把 Xenos 命令流翻译为 Vulkan；
3. 每帧大量 render-target/stencil transfer、clear、resolve；
4. Vulkan queue 和 SurfaceFlinger 合成等待。

## 5. 已做过的性能实验

### 已证明不足或应回退

- 强制 CPU0：错误方向，设备本来就允许 CPU 0–7。
- VSync、HIDAPI、线程 affinity：未解决。
- ThinLTO、Cortex-A78 专用编译：未解决。
- 单纯 shader 缓存预热、长时间预渲染启动：未解决稳态。
- 只做单个全屏 shader 优化：50-sample 背景 shader 换单 sample 只省约
  28 ms，且改变画面。
- 全局禁用 render-target transfer：约 2.6 FPS 升到 6.4 FPS，但会破坏画面，
  不可发布。
- 全局禁用 guest draw：约 18.8 FPS 上限，仍不足以达到稳定 30 FPS。
- 纯 CPU 渲染：不可行，工作量、功耗和正确性都不可控。
- 单独增加更多线程：帧链仍被 GPU、transfer 和同步点串行化。
- 用 `SurfaceView` 替代影片 `TextureView`：影片丢帧从 5 增加到
  218–224/约 400 帧，已回退。

### 已经有效的局部优化

- 针对已验证的全屏 depth/stencil overwrite，移除确定无效的
  color-to-stencil 和 depth-to-stencil transfer；
- present 时间中位数从约 538–541 ms 降至约 334.7 ms；
- 该 fast path 已能通过片头、菜单、漫画和小游戏画面检查。

但这仍然只有约 3 FPS，说明不能靠继续修补单个 transfer 达到 30 FPS。

## 6. 影片路线结论

影片不需要再次从 PC 录制。

- 源资源是 45 个 1280×720 的预渲染影片；
- 已用离线 FFmpeg 转为 H.264/AAC，共约 1.4 GB；
- 45/45 已完整解码校验并推送到设备；
- Android 端由 MediaCodec 硬件解码，不经过 guest 实时解码和 Xenos 上传；
- 最终 `TextureView` 基线播放约 14.0 秒，输出 413 帧，仅丢 5 帧。

影片结束后的绿色画面不是解码失败，而是 guest 自身的 splash 状态机需要
推进 31 个 tick；在当前 2.6 FPS 下约需 12 秒，然后才清理并进入标题背景。
已确认正确顺序：

```text
host 影片自然结束
→ guest 观察到完成
→ 仅针对开场 splash 影片执行 F820/F800 relay
→ guest +388 从 1 推进到 31
→ guest cleanup
→ 下一段标题背景影片
→ 标题
```

非 splash 的影片不能伪造 splash relay。

不建议把 1.4 GB 直接塞进 APK。更合理的是独立媒体包、OBB 或首次运行原子导入；
APK 只保留启动器和运行库。

## 7. 输入、本地化和诊断

- 输入统一走虚拟 XInput，不直接把屏幕坐标写进 guest 状态。
- guest 只有约 2.6 FPS 时，普通几毫秒 tap 会被采样漏掉；A/Start 使用
  1200 ms 脉冲，保证至少跨过一个 guest 帧。
- 键盘-as-gamepad 可用，但 warning/OK 等路径仍有 `GetKeystroke` 时序要求。
- 启动器语言、字幕语言和字幕开关相互独立。
- 诊断悬浮窗已显示 guest FPS、最低帧、p95/max、present API、分辨率、
  mailbox、host movie 状态、电量和温度。
- 每隔一段时间会重新出现登录状态变化 warning；这是 profile/sign-in 状态
  世代问题，不是影片完成问题。

## 8. 存档和小游戏

### 存档

- 已实现事务式 host 存档桥：
  - 路径白名单；
  - owner/title/type/device 校验；
  - 临时文件写入、同步、原子替换；
  - 失败恢复和 host 单元测试。
- Android 能持久化已知有效的存档文件。
- 当前 guest 前端尚未可靠地触发可见的 load/validity 调用，冷重载仍需完成。

### 小游戏

三个家族的输入消费者、场景对象、资源入口和只读状态字段已经反编译整理。

Hardware Crack 已确认：

- 渲染入口：`sub_82481288(scene)`；
- owner：`[scene + 0x24]`；
- 宽高：`u8(owner + 0x40C)`、`u8(owner + 0x410)`；
- grid：`[owner + 0x518]`，按 20×20 行主序指针表；
- cell type：`u32(cell + 0x64)`；
- cell owner：`u32(cell + 0x70)`；
- player：`u32(owner + 0xC48)`。

已加入一个默认关闭的只读探针：

- 仅由默认关闭的调试属性启用；
- 从上述字段组成有界快照；
- 通过 JNI 发给 Android 原生 overlay；
- 不写 guest 内存、不改判定、不抑制原渲染；
- 已完成编译，但尚未完成目标小游戏内的画面一致性验证。

其他两个家族也已有输入/状态契约，但结果回调和 host 视觉模型仍未闭环。
guest 必须继续拥有成功、失败、重试、剧情跳转和存档的最终权威。

## 9. 推荐的长期技术路线

长期方案应是混合 host 渲染，而不是把整个 Xenos 模拟器逐项硬优化到 30 FPS。

```text
guest 保留：
  - 游戏逻辑
  - 状态机
  - 输入消费
  - 判定
  - 结果和剧情跳转
  - 存档所有权

host 接管：
  - 非交互影片
  - 固定菜单/UI
  - 三个小游戏的实时视觉呈现
  - 平台原生触摸输入和字幕
```

Host 场景必须满足：

1. 只在真实 per-level 资源打开后建立 lease；
2. 只读快照，不能直接解引用 guest 指针进行绘制；
3. snapshot generation、scene pointer、owner pointer 必须匹配；
4. host 画面和 guest 判定使用同一状态源；
5. 遇到未知状态、结果写入或脚本跳转立即释放 lease；
6. 释放后允许 guest renderer 在下一帧接管；
7. 每个场景都有默认关闭的环境开关和快速回滚。

## 10. 下一步优先级

1. 在真实 Hardware Crack 场景验证只读 snapshot 与 guest 棋盘一致。
2. 明确结果写入和脚本跳转的安全释放条件。
3. 增加仅对该 lease 生效的 guest draw/present 抑制，不能全局关闭。
4. 实现 host Hardware Crack 渲染器，输入仍先喂给 guest 的 XInput 消费者。
5. 用同一方法迁移 Packet Attack 和 System Override。
6. 修复登录状态世代问题，去掉周期性 warning。
7. 完成存档冷重载和全部小游戏结果验证。
8. 最后做 30 FPS、温度、耗电、输入延迟和 30 分钟稳定性验收。

## 11. 希望指导 AI 重点回答的问题

1. 对当前“guest 逻辑 + CPU Xenos 翻译 + Adreno Vulkan”链路，是否还有
   不需要重写整个渲染器、但能显著降低 transfer/resolve 延迟的结构性优化？
2. HostScene lease 应放在 guest 渲染回调、文件资源打开、还是命令处理器层，
   才能最安全地做到“场景级接管、未知状态立即回退”？
3. 小游戏 host renderer 应如何选择状态同步频率，既保持 30 FPS 视觉，又不
   破坏 guest 判定和输入边沿？
4. 在 2.6 FPS guest 下，触摸输入、菜单和自动播放影片应如何统一时钟与动作
   队列，避免 1200 ms 这类兼容脉冲永久进入正式设计？
5. 是否建议先完成一个完整 host 小游戏闭环，再并行做另外两个，还是先抽象
   通用场景协议？
6. 对 Android 上的 Vulkan queue/fence/SurfaceFlinger 串联等待，优先做
   Perfetto、simpleperf，还是针对 render-target cache 做设备内 trace？

## 12. 关键验收标准

- 固定 12 秒小游戏测试中，host 侧 p95 帧时间 ≤ 33.3 ms；
- guest 逻辑仍以 30 tick/s 推进；
- lease 激活时没有该场景的 guest Xenos draw 提交；
- 触摸动作在一个 guest tick 内被消费；
- 成功、失败、重试、退出和返回菜单与 guest 基线一致；
- host renderer 关闭时恢复原 guest 渲染；
- 电池温度始终低于 45°C；
- 运行功耗不能长期超过充电输入；
- 连续 30 分钟或完整通关，二者取更长者，作为性能验收窗口。
