# Xbox 360 显示模式与提交批处理对照（2026-11-20）

## Adreno 610 低分辨率模式

用同一调试 APK 的试验变体，只把 guest 视频模式改为 960×540，Android Surface 保持 1920×1200。实际游戏的 `XGetVideoMode` 和 `VdQueryVideoMode` 都返回 960×540。在 Act 13 的 Hardware Crack 实玩窗口，记录到的 27 次画面使用 1280×720 呈现纹理，显示宽高比元数据为 960:540。

一个完整的 draw 记录与独立光栅命令计数相符。其 `0x8D` 棋盘渲染通道仍用 1280 像素行宽，上下条带各有 288 个 draw，剪裁边界分别为 `1280×368` 与 `1280×720`。27 个完整 GPU 帧的中位数为 847.61 ms，棋盘颜色阶段为 380.35 ms，SurfaceFlinger 约为 1.21 FPS。这段数据用于验证内部尺寸，包含 draw 诊断的开销。

改变视频 API 返回值未减少这关的棋盘绘制尺寸。试验补丁已归档，SDK 的三个源文件已恢复并重新编译。平板恢复原 APK，存档哈希一致，游戏退出且屏幕关闭。 [真机原始归纳](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-80-guest-video-mode/guest-video-mode.json) · [可复现实验补丁](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-80-guest-video-mode/rexglue-guest-video-mode-probe.patch)

## Windows 1× 批量提交

同一可执行文件、1×、垂直同步和同一初始存档，两轮都走实机 System Override 追逐。第二轮以 `gpu.d3d12.submit_on_primary_buffer_end=false` 延后非必要的主缓冲结束提交。记录按 DXGI 与 DxgKrnl 的共同 ETW 时钟关联。两次 ETL 都报告丢失事件数为零。两次捕获的特效时点有差异，属于两次独立冷启动。

| 追逐窗口 | 默认 | 延后主缓冲结束提交 |
| --- | ---: | ---: |
| 匹配队列及 DMA 完成的渲染包，约 14.5 秒 | 13,036 | 2,597 |
| DXGI 提交 FPS，约 13 秒 | 59.85 | 59.62 |
| 帧间隔 p95 / p99 | 19.88 / 26.64 ms | 19.32 / 24.99 ms |
| 1% low | 29.93 FPS | 24.11 FPS |
| 14–18 ms 帧里，硬件队列区间并集 p50 | 5.93 ms | 4.73 ms |
| 超过 20 ms 帧里，硬件队列区间并集 p50 | 8.48 ms | 7.69 ms |

批量提交让渲染包减少约 80%。单个包从进入硬件队列至完成中断的 p95 由 1.18 ms 增至 4.75 ms。超过 20 ms 的帧中，批量路径存在更长的未匹配游戏包区间。帧间隔 p95 小幅降低，1% low 下降，现有证据支持保留默认设置。

这里的硬件队列区间包含硬件调度等待。对应到真正执行 GPU 指令的起止时刻需要 GPU 时间戳。在默认路径中，13,036 个渲染包均按队列上下文、序列号、提交标识与完成中断匹配。普通帧和长帧从软件提交到进入硬件队列的区间并集 p50 为 1.68 与 2.22 ms，硬件队列内区间为 5.93 与 8.48 ms。此证据可用于把后续热点定位到长帧中额外进入硬件队列的工作。 [默认路径数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/win-1x-dxgkrnl-queues/dma-boundaries.json) · [延后提交数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/win-1x-batch-primary/dma-boundaries.json) · [追逐画面](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/batch-primary-play-check.jpg)


## Windows 1× 垂直同步对照

同一可执行文件、同一初始存档副本、相同输入序列，保留 60 FPS 软件限帧。依次开、关、开垂直同步。ETW 核实 DXGI SyncInterval 为 1、0、1。三个独立窗口均在实际 System Override 追逐中，截取约 11 秒，各次碰撞和特效时点有差异。

| 同步设置 | 提交次数 | 提交 FPS | DXGI 提交间隔 p50 / p95 / p99 | 1% low |
| --- | ---: | ---: | ---: | ---: |
| 开 | 683 | 59.54 | 16.68 / 19.88 / 29.84 ms | 25.06 FPS |
| 关 | 678 | 59.70 | 16.67 / 19.91 / 27.06 ms | 23.56 FPS |
| 再开 | 683 | 59.90 | 16.70 / 20.09 / 25.23 ms | 33.64 FPS |

关闭垂直同步后，p95 仍约 20 ms，长帧仍出现。保留当前默认设置。这组证据验证的是应用提交节奏，未对实际显示撕裂或扫描输出计时。 [ETW 统计](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/vsync-ab.json) · [实玩截图](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/vsync-play-check.jpg)

## Windows 1× Hardware Crack 棋盘

使用冻结的 Windows 简中预览运行库、数据以及启动器的完整内容参数，启动私有检查点副本。检查点的存档和头文件 SHA-256 与 Android Act 13 对照一致。此前用旧诊断运行库和不同启动参数的尝试进入了 System Override，已排除在本次棋盘统计之外。

画面确认同一 10×8 Hardware Crack 棋盘，15 张局内图像的机柜固定区域将实玩采样界定在启动后 51.36–93.86 秒。ETW 配对 2,545 次成功的 DXGI Present，均为同步间隔 1。提交速率为 59.88 FPS，帧间隔 p50 / p95 / p99 为 16.69 / 20.40 / 25.11 ms，1% low 为 30.50 FPS。146 个间隔超过 20 ms，10 个超过 33 ms，最长 51.85 ms。Present API 内部 p95 为 0.28 ms，最长 0.73 ms。这次记录覆盖棋盘局内提交，实际显示节奏、完成、重试和转场仍需单独验收。测试进程已正常退出，源检查点哈希一致。 [ETW 结果](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/win-1x-act13-preview/hardware-crack-dxgi.json) · [棋盘实拍](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/win-1x-act13-preview/window-069.61.jpg)

