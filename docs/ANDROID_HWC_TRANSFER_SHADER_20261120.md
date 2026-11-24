# Hardware Crack 附件转移着色器对照（2026-11-20）

## 全帧附件范围

重新解析 Act 13 的两帧完整记录，计入所有渲染目标。两帧分别有 1,243 和 1,286 条光栅记录，各有 132 组附件转换，转换范围累计为 96,132 个 EDRAM tile。计数包含重复的生命周期和深度、模板的分开记录。不同模式的样本数、片元执行数和实际带宽需要另测。

| 转换类型 | 每帧组数 | 每帧累计 tile |
| --- | ---: | ---: |
| 深度源到模板 | 36 | 28,780 |
| 深度到深度 | 28 | 25,028 |
| 颜色到颜色 | 19 | 10,168 |
| 颜色源到模板 | 9 | 9,468 |
| 深度到颜色 | 18 | 9,468 |
| 颜色到深度 | 8 | 8,748 |
| 保留宿主深度精度的转换 | 14 | 4,472 |

两类模板合计覆盖 38,248 个 tile，占累计范围的 39.8%。深度源到模板中，只有三组共 3,124 个 tile 的源和目的具有相同样本数与访客深度格式。三组仍涉及 pitch 或行起点差异。颜色到颜色中只有两组共 368 个 tile 同时满足样本数、访客格式和行布局相同。原生同格式拷贝的规模有限。涉及跨采样或者颜色位重解释的大段仍需要保留精确转换。 [逐模式及样本形状数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-86-transfer-spirv/ownership-mode-inventory.json)

## 运行时原型

为生成的 Vulkan ownership 片元着色器增加默认关闭的 SPIRV-Tools 变体。原和优化变体使用各自的着色器及管线缓存键。驱动拒绝模块或管线时回到原实现。变体沿用原 render pass、采样数、模板写入、输入绑定与命令顺序。Android ARM64 编译、APK 签名和对齐检查通过。 [原型补丁](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-86-transfer-spirv/rexglue-android-transfer-spirv-probe.patch)

## Adreno 610 真机对照

使用同一进程和 Act 13 局内场景采集三个约 25 秒的窗口，固定零附件清除为档位 2，固定棋盘着色器优化、直接 resolve、宿主最终合成和图层缓存为关。独立用 SurfaceFlinger 取得实际呈现。附加 GPU 时间戳筛选完整帧并剔除边缘各两秒，逐帧核实当前开关和优化管线实际调用数。

| 模式 | 完整 GPU 帧 | GPU p50 / p95 | 全部附件所有权 p50 | 实际呈现 |
| --- | ---: | ---: | ---: | ---: |
| 原始 | 27 | 840.32 / 859.89 ms | 236.06 ms | 1.180 FPS |
| 优化 | 27 | 840.06 / 859.85 ms | 233.70 ms | 1.177 FPS |
| 恢复原始 | 28 | 840.96 / 887.33 ms | 236.34 ms | 1.171 FPS |

驱动接纳全部 48 个模块及 48 个管线。SPIR-V 总字数由 28,125 减至 22,782。优化窗口每帧中位数为 110 个优化批次，采样内零回退。附件所有权中位数下降约 2.4–2.6 ms，整帧中位数变化不足 1 ms，呈现速率落在两个对照之间。这个结果支持保持原转换管线，把进一步工作放在减少必须转换的附件范围和跨通道搬运上。

优化开启时左、上两次实机十字键输入使游标从 `(5,4)` 到 `(4,4)` 再到 `(4,3)`。异步棋盘截图差值受动画时点影响，未比对同帧逐样本颜色、深度和模板。已恢复原 APK，两个存档文件哈希一致，游戏进程退出，平板屏幕已关闭。SDK 原型已撤回，四个文件与测前 SHA-256 一致。还原后 Android ARM64 构建和宿主场景测试通过。 [完整结构化数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-86-transfer-spirv/transfer-spirv.json) · [设备时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-86-transfer-spirv/timeline.txt)
