# Xbox 360 Android 棋盘着色器优化（2026-11-20）

## Vulkan 常量布局

在 Adreno 610 的 Act 13 `Hack_1_3.crack` 棋盘，针对两组高负载顶点和片元着色器运行 Khronos SPIRV-Tools 的性能优化流程。第一次真机试验加载了优化器。四个目标模块均被校验器拒绝，运行时退回原模块，因此这轮没有纳入计时比较。

启动期审计复现了同一错误。`XeSystemConstants` 的第 7 个成员是 `vec4[6]` 裁剪平面，旧偏移为 28 字节，Vulkan 要求 16 字节对齐。修正后数组从第 32 字节开始。CPU 常量结构和 SPIR-V 生成器共用 `offsetof`，其余向量和数组也按各自要求对齐。离线对实际捕获的六个模块变体执行校验、`-O` 和再次校验，六个均通过。Vulkan 常量布局补丁可独立应用。 [修复前的校验器日志](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/audit/validation.log) · [校验结果](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/layout/offline/report.json) · [布局补丁](../patches/rexglue-spirv-system-constants-layout.patch) · [SPIRV-Tools](https://github.com/KhronosGroup/SPIRV-Tools)

## 真机对照

三段窗口共用修正后的常量布局、同一 APK、同一进程及同一开局。只切换 `debug.hleig.spirv_opt`，按关、开、关各收集 22 秒。诊断开关只匹配已识别的两组着色器，把优化模块和原模块分到不同的内存缓存键，诊断缓存键不写入 guest 管线记录。优化失败时继续创建原模块。计时从四个模块均被驱动接受且经过预热后开始。 [内部测试脚本](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/layout/run-device.ps1) · [优化器源文件](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/optimizer/adapter.cpp) · [实验补丁](../patches/rexglue-android-hwc-spirv-opt.patch)

| 模块 | 原 SPIR-V 字数 | 优化后字数 | 减少 |
| --- | ---: | ---: | ---: |
| `0098C512876ECECD` 顶点 | 5,206 | 4,025 | 22.7% |
| `9C0E10E9D9B88F8B` 片元 | 12,759 | 8,562 | 32.9% |
| `5A0221CF9CEC23AF` 顶点 | 7,777 | 5,479 | 29.5% |
| `4B4FB2519FB3D058` 片元 | 15,620 | 10,949 | 29.9% |

内部 APK 的 SHA-256 为 `3DAA5A8B941817483A7C0BA3FC40BF8F337CC84F3EA3793DEF707E1BE7C4151B`。试验使用独立的调试 APK，汉化预览分发包未重打。

| 窗口 | 完整 GPU 帧 | GPU 帧时间 p50 / p95 | 棋盘颜色 p50 | SurfaceFlinger FPS |
| --- | ---: | ---: | ---: | ---: |
| 关闭 | 21 | 843.04 / 862.37 ms | 375.82 ms | 1.160 |
| 开启 | 23 | 801.72 / 827.27 ms | 330.73 ms | 1.234 |
| 再次关闭 | 23 | 843.97 / 878.06 ms | 375.67 ms | 1.158 |

相比两个关闭窗口，开启后 GPU 帧时间中位数降低 41.3–42.2 ms，约 5%。棋盘颜色阶段降低约 45 ms，约 12%。逐帧扣除棋盘颜色阶段后，剩余 GPU 时间仍有 464–467 ms p50。两类归属转移、拆分 resolve 和最终合成在三段中变化较小。剩余时间标示了后续需要覆盖的工作量，删除一个阶段会改变真实运行的调度和依赖，需要另测。

对异步采样的截图，在棋盘中心区内，开启窗口有 0.98% 的像素至少一个颜色通道相差超过 16，两个关闭窗口之间是 1.77%。这组截图能排查大范围画面异常，完整附件的逐像素等价性和开启时的输入尚待验证。切回关闭后，两次 60 ms 十字键输入将实际光标从 `(5,4)` 移到 `(4,4)` 再到 `(4,3)`。试验前的 APK 已恢复，两个存档文件的 SHA-256 一致。游戏进程已退出，平板屏幕已关闭，电量 100%，电池 25.2°C。 [三个窗口的指标](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/layout/spirv-opt.json) · [测试与复原时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/layout/timeline.txt)

优化器保持可选，常量布局修正单独留档。后续宿主渲染的核算范围需包含棋盘绘制、依赖的 EDRAM 归属转移、resolve 与最终合成。先合测已有的直接 resolve 和宿主合成路径，再用实际游戏过程测量画面、归属链和回退。此次实测只覆盖 Adreno 610 的 Act 13 棋盘，System Override 撞墙与 Windows 帧率没有在本轮测量。


## 保序合批的覆盖范围

复用 Run 70 的 20 帧捕获，每帧各检查上下条带持续最久的实际 Vulkan pass。按管线和画面状态、纹理版本、片元常量、以及除变换矩阵外的顶点常量检查两组主着色器。每个 pass 的 152 次候选绘制没有可合并的相邻同材质组。放宽到只匹配材质、纹理和去掉实测共享变动分量的片元常量后，每个 pass 有 20–22 种材质键，但仍没有相邻同组。该结果只覆盖已捕获的两组主着色器。跨过其他绘制按材质重排需要独立证明深度相等、模板更新和遮挡次序的等价性。 [逐帧统计](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/ordered-material-batches.json) · [统计脚本](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-77-spirv-opt/analyze-ordered-materials.py)

