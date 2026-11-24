# Android 电影与字幕的 GPU 调度

在 Adreno 610 平板上，用同一签名测试 APK、同一隔离进度和同一段 94 秒的 `Comic1_2.mp4` 做冷启动对照。两组都用独立的电影 SurfaceView、硬件 AVC 解码和简中字幕，都在电影持有显示时停用游戏的最后一步 Vulkan 输出。处理组每次提交后等该次 GPU fence 完成，再让出 32 ms。游戏的命令顺序、提交和原有完成逻辑均执行，电影释放当前 token 后恢复正常的提交节奏。 [SDK 补丁](../patches/rexglue-android-movie-gpu-yield.patch)

此前的独立播放器在同一设备播放同一片段时接近 24 FPS，已显示帧间隔 p99 为 44.63 ms。旧游戏内对照有 140 次至少 100 ms 的显示间隔，其中 61 次按 SurfaceFlinger 记录已在上一帧显示后的 41.67 ms 内就绪。帧就绪字段与期望显示字段相同，适合检查已报告帧的显示等待，无法单独测量解码器实际用时。 [时间戳对照](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/archived-frame-attribution.json) · [AOSP 字段定义](https://android.googlesource.com/platform/frameworks/native/+/refs/heads/main/services/surfaceflinger/FrameTracker.cpp#169)

## 同包真机结果

| 指标 | 关闭调度 | fence 完成后让出 32 ms |
| --- | ---: | ---: |
| 电影层实际显示帧率 | 10.888 FPS | 22.202 FPS |
| 显示帧间隔 p99 | 813.051 ms | 189.325 ms |
| 已就绪至实际显示 p95 | 651.610 ms | 94.676 ms |
| 解码器报告掉帧 | 259 | 0 |
| 字幕显示延迟 p95 | 500 ms | 90 ms |
| 显示的字幕条数 | 25 | 25 |

两组都走完自然片尾，原逻辑清理已完成的电影并请求 `PacketAttack\Hack_1_2.tur`，游戏恢复 Vulkan 输出。处理组的收尾截图显示六边形棋盘。旧实战计时门槛未取得必要的原生场景状态发布，该截图只证明棋盘显示，实战帧率仍待采集。设备采样温度为 28.5–29.1°C，电量 100%。六份进度文件哈希逐项吻合，原 perflab APK 已装回，测试进程已停止并确认熄屏。 [同包对照](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/comparison.json) · [棋盘截图](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/idle32/latest.jpg) · [设备恢复记录](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/device-restoration.json)

游戏内播放仍有明显长帧。这一版本限定于测试包的电影拥有显示令牌且启用 `debug.hleig.host_movie_gpu_yield=1` 的时段。正式验收待补影片音画同步、跳过与生命周期，以及完整剧情和三个小游戏的持续性能。

字幕文字后面的深色矩形来自 `TextView` 设置的 180/255 不透明度黑底。其下另有一条窄黑线出现在归档的独立 SurfaceView 画面。对照 `Comic1_2.mp4` 同一句字幕时段的对应画面，原片在那几行仍有图像内容。另一张旧 TextureView 播放画面也只显示字幕黑底。当前证据把窄线定位到独立视频层的画面合成，具体绘制层还需逐层验证。 [字幕布局](../android-app/app/src/main/java/com/hleig/xbox360/HostMovieBridge.java#L231) · [SurfaceView 真机截图](../out/performance-reset-20261121/android-system-override-movie-surface-live/direct-natural-playback-observed.jpg) · [TextureView 真机截图](../out/performance-reset-20261121/android-system-override-movie-qoe-live/natural-playback-observed.jpg)

## 同签名包复测 32 和 64 ms

在同一 Adreno 610 平板上，两次冷启动分别设置 fence 退休后让出 32 或 64 ms。两轮使用同一签名包、同一隔离存档、同一 94 秒影片、同一字幕与独立视频层。拆包校验确认相对原片尾适配版只替换一个 Vulkan 渲染模块。64 ms 的实战进程映射到 `/vendor/lib64/hw/vulkan.adreno.so`。

| 指标 | 32 ms | 64 ms |
| --- | ---: | ---: |
| 电影层显示 FPS | 22.419 | 22.627 |
| 显示间隔 p95 | 122.502 ms | 100.214 ms |
| 显示间隔 p99 | 178.224 ms | 200.485 ms |
| 显示间隔最长 | 222.754 ms | 245.013 ms |
| 显示间隔至少 100 ms | 133 | 105 |
| 解码器报告掉帧 | 0 | 0 |
| 字幕延迟 p95 | 86 ms | 90 ms |

按首个采样显示帧后的 5–85 秒复算，64 ms 的 p95 相同方向改善，p99 相同方向变差。保留 32 ms 为后续低长尾对照。两轮均播完全部 25 条字幕，走到原生片尾清理、恢复 Vulkan 输出并请求下一关。六份存档摘要一致，电量保持 100%，最高 26.5°C；测试进程退出，平板已熄屏并装回原 perflab APK。64 ms 的原厂驱动截图仍可见字幕底色下方的窄黑条。 [逐帧对照](../out/performance-reset-20261121/android-movie-gpu-idle-ab-20261122/comparison.json) · [原厂驱动实拍](../out/performance-reset-20261121/android-movie-gpu-idle-ab-20261122/idle64/observed-caption-layout.jpg) · [安装与签名来源](../out/performance-reset-20261121/android-movie-gpu-idle-ab-20261122/physical-admission.json)

## 字幕下方窄黑条的停帧对照

首次在播放中每 2.4 秒切换字幕状态，单次截图约需 1.5–1.6 秒，两张有效画面均来自原字幕状态，因此该轮只计为复现。重试沿用同一原厂 Vulkan 库，在影片约 30.163 和 48.079 秒分别停帧，切换原字幕、零高度、恢复原字幕和全透明。截图以平板时间戳卡在同一状态内。两段的首张还处于影片画面切换，随后零高度、恢复原样和全透明三张的影片主体区域像素逐字节一致。两处黑条在三种状态下都存在，透明组的字幕字形和背景已从画面消失。 [逐图对照](../out/performance-reset-20261121/android-caption-layer-ab-20261122/hold/comparison.json) · [全透明字幕实拍](../out/performance-reset-20261121/android-caption-layer-ab-20261122/hold/playback/caption-layer-samples/sample-0-step-3-pts-30163.jpg)

同一播放过程的 SurfaceFlinger 转储中，影片使用独立全屏层，游戏 Activity 的不透明区域是 `[60, 1039, 1860, 1193]`。缩至 960×600 后，这个区域的横向边界和底部与黑条对齐。已校验哈希的原片在对应两帧底部，目标行内近黑像素比例最高分别为 7.94% 和 11.92%，真机黑条目标行接近 100%。当前证据把问题缩小到游戏 Activity 的窗口合成区域，具体绘制节点仍待隔离。影片仍走到原生片尾清理；本轮的停帧用于画面归因，后续小游戏画面未获确认。原测试包、六份存档摘要及熄屏状态均已复核。 [原片取帧](../out/performance-reset-20261121/android-caption-layer-ab-20261122/hold/source-video-stripe-check.json) · [设备恢复](../out/performance-reset-20261121/android-caption-layer-ab-20261122/hold/device-restoration.json)

## 从创建时取消字幕高度

新的签名冷启动包从字幕控件创建起就使用零高度。约 30.14 秒和 48 秒的字幕实拍与前一轮影片主体区域逐像素一致，两处黑条均消失，字幕正文与半透明底色均可见。停帧中暂时移除字幕后，硬件合成列表中的游戏 Activity 窗口层也消失；重挂字幕后，该层以字幕矩形返回。不透明裁切范围从 `[60, 1039, 1860, 1193]` 收缩为 `[74, 1053, 1846, 1151]`，均以平板的 1920×1200 坐标计。 [同帧及裁切证据](../out/performance-reset-20261121/android-caption-layer-ab-20261122/cold-flat/crop-fix-proof.json) · [真机对照](../out/performance-reset-20261121/android-caption-layer-ab-20261122/cold-flat/comparison.json)

PixelCopy 分开读取影片 SurfaceView 与 Activity 的窗口缓冲区。缩至 960×600 后，该缓冲区的第 586–595 行仍有不透明黑像素；影片缓冲区没有对应连续黑行。零高度使硬件合成裁切不再覆盖这些行，因此整屏不再显示黑条。应用源码已移除字幕控件的高度设置，保留原背景、文字和前置顺序。Android JVM 测试 66 项全部通过。 [应用源码](../android-app/app/src/main/java/com/hleig/xbox360/HostMovieBridge.java#L232) · [Android PixelCopy 接口](https://developer.android.com/reference/android/view/PixelCopy)

只移除这一行的同签名测试包在原厂 Vulkan 下完成连续播放。两处黑条复现位置均保留字幕和半透明底色，画面通过黑条检查。影片自然播完 94 秒，25 条字幕均触发，解码器报告 2,257 帧和零丢帧，随后验证原生片尾清理与 Vulkan 输出恢复。电影层实测 22.311 FPS、p99 178.223 ms。平板电量保持 100%、最高 27.6°C，六份存档摘要与原 APK 已核对，设备已熄屏。应用 Debug 构建通过。这一连续播放样本覆盖影片与交接，下一关实战、音画同步与天玑验证仍开放。 [连续播放验收证据](../out/performance-reset-20261121/android-caption-layer-ab-20261122/flat-playback/verification.json) · [无黑条真机截图](../out/performance-reset-20261121/android-caption-layer-ab-20261122/flat-playback/playback/caption-layer-samples/cue-46567-continuous.jpg)

## 启动器冷启动设置

图形设置加入独立的「电影播放时的 GPU 调度」。支持该功能的构建在 SDL 启动前读取 Auto、Off 或 On when supported。Vulkan 核对实际显卡和驱动，仅在已测的 Adreno 610 原厂驱动上允许 32 ms 调度，并记录请求、有效状态和回退原因。调度限于当前电影持有显示令牌的区间。 [启动器配置](../android-app/app/src/main/java/com/hleig/xbox360/LauncherPreferences.java) · [Vulkan 补丁](../patches/rexglue-android-movie-launcher-policy.patch)

同一个签名测试包在两个冷进程分别读取 Auto 和 Off。两次都从相同的隔离档播放 94.037 秒的 `Comic1_2.mp4`，驱动映射同时包含系统 Vulkan 加载器和 `/vendor/lib64/hw/vulkan.adreno.so`。

| 指标 | Off | Auto |
| --- | ---: | ---: |
| 电影层实呈现 FPS | 11.875 | 22.138 |
| 帧间隔 p99 | 779.614 ms | 189.340 ms |
| 解码器报告掉帧 | 133 | 0 |
| 字幕延迟 p95 | 386 ms | 97 ms |

两轮均显示全部 25 条字幕，完成原版片尾步骤并恢复 Vulkan 输出。采样电量保持 100%，最高 26.1°C。恢复后复核本地设置、六份存档、原 APK 和熄屏状态。策略夹具还覆盖了不支持的 GPU 和驱动，天玑真机功能验证及音画同步仍待测。 [逐帧对照](../out/performance-reset-20261121/android-movie-launcher-policy/comparison.json) · [策略测试矩阵](../out/performance-reset-20261121/android-movie-launcher-policy/policy-matrix.json) · [设备恢复](../out/performance-reset-20261121/android-movie-launcher-policy/restoration.json)

另一个加入功能资源门槛的签名包使用相同 Vulkan 模块。实际从中文启动器选择「支持时开启」，结束启动器进程后重新启动游戏，Java 请求与原厂驱动的 32 ms 生效记录属于同一个新 PID。这一轮验证选项持久化和冷读。完整影片数据来自上面的 Auto、Off 对照。 [真机设置验证](../out/performance-reset-20261121/android-movie-launcher-policy/capability-gated-build/physical-launcher-ui.json) · [签名构建](../out/performance-reset-20261121/android-movie-launcher-policy/capability-gated-build/physical-admission.json)

## 片尾后的 System Override 实战

同一签名包再次冷启动并自然播完影片。原游戏回调清理电影，向下请求 `PacketAttack\Hack_1_2.tur`。平板上触控 A 后，红色病毒从右侧投放口进入棋盘。九张实战截图之间记录的红色区域质心最大相距 103.8 像素。以首尾两张活动截图对应的同一游戏层为界，42.246 秒内记录 73 个实际显示帧，平均 **1.704 FPS**，p99 **935.568 ms**，1% low **1.069 FPS**。 [实战窗口](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-active-board-1122/active-system-override.json) · [病毒进入棋盘的实拍](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-active-board-1122/battle-06.jpg)

同一批帧从期望显示到缓冲就绪的中位数为 1,159.233 ms，就绪到实际显示的 p95 为 16.683 ms。主要延迟发生在缓冲就绪前。后续用 `-CollectRenderTiming` 的独立跑程分解游戏 CPU、GPU 和队列等待。这次旧观察器在写完部分截图后触发截止，精确触控时间戳缺失。帧率和活动区间从已保存的照片及 SurfaceFlinger 原始行复算，采样结束恢复原 APK 并确认熄屏。 [双端验收审计](../out/performance-reset-20261121/current-acceptance-audit.json)

## 实战重测的 CPU 和 GPU 阶段

修正场景默认值覆盖 `phase_trace` 的顺序后，同一签名包实测 35.574 秒、63 个显示帧，平均 1.743 FPS，p99 634.865 ms。两次触控有各自的设备时间记录。将复杂阶段计时限定在实战取样窗口，得到 60 个 guest CPU 帧、63 次 presenter paint 和 8 个完整 Vulkan GPU 帧。GPU 帧中位数 **609.741 ms**，两项附件所有权转移按帧合计 **239.380 ms**，扣除两项后的中位数仍为 **370.222 ms**。GPU 的普通绘制和棋盘颜色阶段中位数分别为 128.986 和 93.998 ms。 [Android 实战阶段证据](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-phase-timing-r2-1122/system-override-phase-attribution.json)

Presenter 的图像获取和最后提交中位数各约 0.08 ms，`vkQueuePresentKHR` 的 CPU 作用域中位数为 548.625 ms。该调用耗时与 guest CPU 提交阶段存在交叠。63 次 present 都记录到 `VK_SUBOPTIMAL_KHR`，这批数据同时存在约 610 ms 的实际 GPU 工作。30 FPS 的主要优化对象是 guest 画面生产链，包括附件转移、绘制与合成。 [原始 Vulkan 阶段归档](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-phase-timing-r2-1122/monotonic-timing.logcat.txt)

Windows 同场景的 D3D12 1× 短跑使用游戏原采样器，实际 59.897 FPS，p99 24.993 ms。参与混音的音频流在 19 个采样点之间累计欠载增量为零。各场景持续帧时间和影片音画同步仍待独立验收。 [Windows 原采样器与音频证据](../out/performance-reset-20261121/windows-native-sampler-with-audio-1122.json)

## System Override 直接 resolve 真机试验

用同一签名 APK 和隔离存档再冷启动一次，沿原影片片尾进入病毒棋盘。先用游戏原 resolve 校验两组目标像素。原生 2× 的 12 次和别名 4× 的 4 次校验均覆盖上下条带，每个比较像素一致。启用后，触控 A 驱动红色病毒移动。实战窗内同一 PID 记录到两种直接 resolve，最后恢复原测试包、设备属性和六份存档校验值，平板停止游戏并熄屏。 [像素校验](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-1122/direct-resolve-gate.log) · [实战归因](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-1122/system-override-phase-attribution.json) · [设备恢复](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-1122-restoration.json)

| 实战指标 | 原 resolve | 直接 resolve |
| --- | ---: | ---: |
| 显示采样时长 | 35.574 秒 | 36.833 秒 |
| 实际显示帧率 | 1.743 FPS | 1.846 FPS |
| 显示帧间隔中位数 | 601.434 ms | 556.872 ms |
| 显示帧间隔 p99 | 634.865 ms | 790.767 ms |
| 1% low | 1.575 FPS | 1.265 FPS |
| 完整 GPU 帧 | 8 | 8 |
| GPU 帧中位数 | 609.741 ms | 569.491 ms |
| 条带颜色 resolve 中位数 | 54.232 ms | 8.782 ms |
| 附件所有权转移合计中位数 | 239.380 ms | 241.840 ms |

条带 resolve 中位数减少 45.450 ms，整帧 GPU 中位数减少 40.250 ms。两轮采用独立冷启动和实际触控，显示尾部仍需同局重复 A/B/A。试验入口保留实际像素校验和默认关闭的配置。当前剩余开销主要在附件所有权、绘制与最终合成。 [原 resolve 对照](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-phase-timing-r2-1122/system-override-phase-attribution.json) · [真机采集脚本](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/measure-active-board.py)

直接 resolve 轮次最长的 790.767 ms 显示间隔中，相邻缓冲区就绪相隔 557.916 ms。后一个缓冲区就绪至实际显示耗时比前一个多 232.852 ms。这一处长尾与平稳的 GPU 中位数收益同时存在。 [原始显示时间戳及归因](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-1122/system-override-phase-attribution.json)

### 同局关闭、开启、再关闭对照

同一签名 APK 冷启动一次，原影片片尾回调进入原病毒棋盘。两种 resolve 均通过该进程的像素校验后，按关闭、开启、再关闭顺序测量。三段使用同一游戏进程及 SurfaceFlinger 图层，两次触控与病毒移动均逐段核验。开启段的原生日志确认两种快路径实际执行。首轮只完成关闭和开启两个窗口。重跑延长片尾后的观察时限，并在战斗采集接手后停掉重复截图。 [同局报告](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-aba-r2-1122/same-process-resolve-aba.json) · [首轮中断与恢复](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-aba-1122-restoration.json)

| 指标 | 关闭 | 开启 | 再关闭 |
| --- | ---: | ---: | ---: |
| 实战显示窗口 | 29.716 秒 | 28.023 秒 | 29.727 秒 |
| 实际显示帧率 | 1.750 FPS | 1.891 FPS | 1.682 FPS |
| 实际显示帧间隔 p99 | 902.136 ms | 568.084 ms | 634.864 ms |
| 完整采样 GPU 帧 | 6 | 6 | 6 |
| GPU 帧中位数 | 608.142 ms | 552.192 ms | 600.563 ms |
| 条带颜色 resolve 中位数 | 55.263 ms | 8.559 ms | 54.893 ms |
| 附件所有权转移合计中位数 | 240.577 ms | 237.853 ms | 238.958 ms |

条带 resolve 的收益在同局中复现，恢复原模式后回到约 55 ms。第一段关闭对照的最长间隔为 902.136 ms，相邻缓冲区就绪相隔 586.068 ms，后一个缓冲区就绪至显示耗时 325.082 ms。稀疏计时的三段短窗可用于阶段归因。30 FPS、长流程与跨场景画面验收仍未达到。 [完整采集与还原回执](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/gameplay-direct-resolve-aba-r2-1122-restoration.json)

### Turnip 真机能力探测

用已校验的官方 Mesa 26.3.1 和 NDK r29 在隔离 WSL 目录构建 Android arm64 KGSL 驱动。平板上的独立探针分别加载原驱动和 Turnip。两次均枚举到同一 Adreno 610，并成功建立 Vulkan 逻辑设备。原驱动未公布 `VK_EXT_shader_stencil_export`，Turnip 公布且成功启用该扩展。ReXGlue 的 Vulkan 转移实现可据此使用着色器输出模板值，现有原驱动路径使用逐位绘制。探针只创建逻辑设备，游戏内渲染正确性、兼容性和速度仍需实测。 [真机探测](../out/performance-reset-20261121/android-turnip-source-preflight-1122/physical-driver-capabilities.json) · [Mesa 构建脚本](../out/performance-reset-20261121/android-turnip-source-preflight-1122/build-turnip-wsl.sh) · [Mesa 官方源码校验值](https://docs.mesa3d.org/relnotes/26.3.1.html) · [Mesa Android 构建指引](https://docs.mesa3d.org/android.html)

## 重现

`build.py` 用归档的编译和链接参数逐字节重现父版 Vulkan 库，再编译该试验。候选与父版的 Vulkan ABI 一致，重新 strip 的模块与签名包中的字节一致。相对 V6 的签名 APK 仅 Vulkan 库一个条目变化。 [原生构建来源](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/native-verification.json) · [签名与打包清单](../out/performance-reset-20261121/android-movie-gpu-breathing-20261122/physical-admission.json)

```powershell
$trial = 'out/performance-reset-20261121/android-movie-gpu-breathing-20261122'
python -B "$trial/build.py" --verify-only
python -B "$trial/reduce-pair.py"
python -B "$trial/measure-active-board.py" "$trial/gameplay-active-board-1122" --verify-only
python -B "$trial/attribute-battle-phases.py" "$trial/gameplay-phase-timing-r2-1122"
python -B "$trial/attribute-battle-phases.py" "$trial/gameplay-direct-resolve-1122"
python -B "$trial/compare-direct-resolve.py" "$trial/gameplay-direct-resolve-aba-r2-1122"
```

重新实测时，`run-pair.ps1` 要求新的证据目录，按已验证的检查点冷启动并测量两个模式。运行结束恢复原 perflab 安装包和系统属性，逐项比对三个隔离进度的六份文件。

使用新的 `-GameplayEvidenceLabel` 并传入 `-CollectRenderTiming -ResolveAba` 可重跑同局对照。采集器先核对片尾交接、触控和实际像素一致性，再写入模式切换与采样时间戳。
