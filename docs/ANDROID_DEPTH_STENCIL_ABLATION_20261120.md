# Xbox 360 Android 深度与模板消融（2026-11-20）

在 Adreno 610 的 `Hack_1_3.crack` 关卡，用同一进程和存档跑了 `0 → 1 → 2 → 0` 四个窗口。诊断档位在每个 guest 帧开始时锁定。档位 1 关闭 Vulkan 深度比较和写入。档位 2 同时关闭模板测试和写入。guest 的清除、拷贝和 resolve 仍按原路径执行，正在进行遮挡查询和 GPU 内存导出的 draw 沿用原状态。

| 窗口 | 完整 GPU 帧 | GPU 帧时间中位数 | Guest FPS | Guest 帧时间中位数 |
| --- | ---: | ---: | ---: | ---: |
| 原设置 | 16 | 937.19 ms | 1.050 | 951.04 ms |
| 关闭深度 | 15 | 1,105.32 ms | 0.890 | 1,131.48 ms |
| 关闭深度和模板 | 22 | 699.02 ms | 1.409 | 715.65 ms |
| 恢复原设置 | 19 | 943.96 ms | 1.057 | 950.11 ms |

关深度后，通用 EDRAM ownership 阶段从 140.11 ms 增至 278.96 ms，棋盘颜色绘制从 468.00 ms 增至 518.87 ms。棋盘被大面积青色条纹遮住。深度和模板一起关后，通用 ownership 降至 19.00 ms，棋盘附件专属 ownership 从 114.54 ms 降至 44.62 ms。棋盘因条纹和过曝进一步丢失。此档位的棋盘绘制归入通用 guest draw 桶，该桶中位数为 487.28 ms。拆分颜色 resolve 约 55 ms，最终合成约 57 ms，两项在四个窗口内基本稳定。各阶段取各自的中位数，GPU 总时间用提交区间并集计算。

相对首个原设置窗口，两个消融窗口的中心区域各有约 98% 像素至少一个通道相差超过 16。恢复窗口的相同比例为 1.86%。恢复后两次 60 ms 十字键输入使实际光标依次从 `(5,4)` 移至 `(4,4)` 和 `(4,3)`。试验前的 APK 已恢复并核对 SHA-256。两个存档文件哈希一致，应用进程已退出，平板屏幕已关闭。

两种关闭方案都不适合作为可玩配置。同时关闭深度和模板后仍需约 699 ms GPU 时间。优先减少保留原遮挡语义的附件跨 pass 搬运，并将棋盘颜色绘制的重复工作从 guest 路径移出。对后续有效范围明确的深度或模板附件，可验证整面 clear 折叠到 `loadOp=CLEAR`，以及没有后续读取时省掉 store。其余附件沿用现有生命周期。 [Khronos 移动端附件样例](https://docs.vulkan.org/samples/latest/samples/performance/render_passes/README.html)

[测量与像素比较 JSON](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-76-depth-stencil-ablation/depth-stencil-ablation.json) · [四组原机画面对照](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-76-depth-stencil-ablation/depth-stencil-comparison.jpg) · [诊断开关补丁](../patches/rexglue-android-depth-stencil-ablation.patch)
