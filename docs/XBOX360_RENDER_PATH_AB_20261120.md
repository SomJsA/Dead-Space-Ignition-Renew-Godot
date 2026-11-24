# Xbox 360 性能对照（2026-11-20）

## Android 4× 附件直拷

Act 13 棋盘每帧有八次符合受测分条 resolve 布局的拷贝。六次实际拥有者是原生 2×，两次是 4×。旧直拷仅覆盖前六次。新增 Vulkan 路径只接受完整、单一、同格式的附件归属，沿用旧路径的颜色通道转换、舍入、tiled 目标和资源失效通知。4× 路径把 guest 2× 中相邻的两列映射到同一 4× 宿主像素，以列奇偶选横向样本，以 0 和 2 的间距选两个纵向样本。映射来自通用 EDRAM 导出器。拷贝后的颜色与深度清除仍走原流程。

两种来源各自拥有校验结果。档位 2 验证原生 2×，档位 4 同时验证两种来源。在同一进程中，档位 1 可启用通过校验的原生 2×，档位 3 还允许通过校验的 4×。改动默认关闭。两个 SPIR-V 模块均通过 Vulkan 1.1 校验，Android ARM64 Vulkan 库编译通过。 [SDK 补丁](../patches/rexglue-android-hwc-aliased-4x-resolve.patch) · [真机复现脚本](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-79-aliased-4x-resolve/run-device.ps1)

| 路径 | 完整 GPU 帧 | GPU p50 / p95 | 分条 resolve p50 | 实际呈现 |
| --- | ---: | ---: | ---: | ---: |
| 原路径 | 28 | 861.39 / 874.91 ms | 53.66 ms | 1.154 FPS |
| 仅原生 2× 直拷 | 28 | 823.20 / 860.25 ms | 20.09 ms | 1.196 FPS |
| 原生 2× 和 4× 来源直拷 | 27 | 811.48 / 846.85 ms | 8.58 ms | 1.214 FPS |
| 恢复原路径 | 27 | 860.28 / 886.79 ms | 53.52 ms | 1.185 FPS |

四段采样在同一 Adreno 610 进程和棋盘中完成，着色器优化和宿主合成关闭。新增 4× 路径在原生 2× 直拷的基础上，再省 11.5 ms 的分条 resolve 和 11.7 ms 的整帧 GPU 时间。原生 2× 的 12 次比较核对 5,529,600 个 texel。实际 4× 的四次比较核对 1,843,200 个 texel。两组输出均逐字节一致，覆盖上下条带。保持档位 3 时，两次 60 ms 十字键将实机光标从 `(5,4)` 移至 `(4,4)` 再到 `(4,3)`。原 APK 已恢复并验哈希，存档文件校验一致，平板退出游戏并熄屏。此实验覆盖 Act 13，合用宿主合成、完整通关与转场需要另测。 [GPU 计时和逐字节对照](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-79-aliased-4x-resolve/aliased-4x-resolve.json) · [时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-79-aliased-4x-resolve/timeline.txt)


## Windows 1× 软件限帧对照

以相同 Windows 可执行文件、1280×720、1× 内部渲染、同一初始存档的独立副本和同一条输入轨迹依次运行 60、0、60 三轮。三个追逐窗口均由进程内截图确认，采样约 11 秒，同步间隔均为 1。DXGI 计数反映提交节奏，三个窗口的碰撞特效发生时刻各有差异。

| 软件限帧 | DXGI 提交 | 提交 FPS | 帧间隔 p50 / p95 / p99 | 1% low | Present API p95 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 60 | 680 | 59.82 | 16.70 / 19.41 / 24.41 ms | 32.07 FPS | 0.30 ms |
| 关闭 | 681 | 59.90 | 16.69 / 20.02 / 25.38 ms | 35.22 FPS | 0.35 ms |
| 60 | 682 | 59.77 | 16.70 / 20.11 / 26.59 ms | 27.75 FPS | 0.33 ms |

关闭软件限帧后，多数长帧指标仍在两轮对照的范围内。本组测试尚未覆盖持续 60 FPS 验收，也未单独切换垂直同步。每轮程序正常退出，原存档与解锁文件校验一致。 [逐窗数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/pacing-ab.json) · [实机画面板](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/pacing-gameplay-check.jpg)


## Windows 1× 提交队列时间

WPR 的 `GPU.Light.File` 被系统性能分析策略拒绝，错误码 `0xc5585011`。随后用独立 ETW 会话同时采集 DXGI 和 DxgKrnl，以游戏 PID、队列上下文、序号和包指针关联提交与完成。xperf 报告丢失事件数为零。约 14.5 秒的窗口匹配到 867 次成功的 DXGI Present，以及 13,903 条游戏渲染或呈现队列包从提交到完成的区间。

| 帧间隔分组 | 样本 | 帧间隔 p50 | 游戏包占用的区间并集 p50 | 未匹配游戏包的最长间隔 p50 | Present API p50 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 14–18 ms | 642 | 16.66 ms | 6.02 ms | 7.07 ms | 0.206 ms |
| 超过 20 ms | 37 | 21.73 ms | 8.72 ms | 8.08 ms | 0.235 ms |

队列包的区间由提交至完成，包含排队等待。它不能用作 GPU 执行时间，也不能单凭无匹配包间隔判定 GPU 空闲。长帧样本同时出现更长的游戏包占用和更长的间隔，需要继续分别量 CPU 提交、调度和 GPU 执行阶段。窗口是独立诊断运行，包含同样的脚本输入和定期截图。 [逐帧分组数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/win-1x-dxgkrnl-queues/queue-packet-audit.json) · [DxgKrnl 关联实现参考](https://github.com/GameTechDev/PresentMon/blob/main/PresentData/PresentMonTraceConsumer.cpp) · [Microsoft GPU 队列说明](https://learn.microsoft.com/en-us/windows-hardware/drivers/display/gpu-hardware-queue)

