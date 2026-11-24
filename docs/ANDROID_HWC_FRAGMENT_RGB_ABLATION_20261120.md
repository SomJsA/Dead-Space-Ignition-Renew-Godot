# Hardware Crack 片元 RGB 消融（2026-11-20）

## 对照方法

在 Adreno 610 的 Act 13 `Hack_1_3.crack` 局内基于同一进程依次测量常规 SPIRV-Tools 优化、常量 RGB、恢复常规优化。三个窗口的顶点着色器、几何、深度、模板、附件归属与 resolve 路径采用同一设置。片元替代只允许两个已标识的着色器及其精确的翻译参数。运行时核对原 SPIR-V 的字数和指纹，驱动接纳后才启用。其他参数或模块不符时走原始着色器。

片元替代将输出的 RGB 改为常量，保留原 alpha，并对结果运行与对照相同的性能优化。工具检查两份模块都只有一个颜色输出、无片元深度输出，保留 EarlyFragmentTests，且没有增删丢弃、图像写或原子操作。修改前后均通过 Vulkan 1.1 + SPIR-V 1.4 校验。修改后的两个模块分别移除了 8 条和 4 条纹理采样指令。离线输入已与当前设备实际翻译出的着色器逐字核对，比较排除 SPIR-V 生成器标识。

Run 70 的独立 20 帧记录中，这两个着色器对每条带占 152 / 351 次棋盘绘制中位数，约 81% 的提交索引。索引数说明覆盖范围，片元密度、遮挡和附件流量仍需独立测量。消融会改变可见颜色，也可能改变颜色压缩与后续使用该颜色的负载。结果衡量这两份诊断替代在该场景的净效应。 [离线校验与指令统计](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-82-fragment-rgb-ablation/shader-review.json) · [绘制覆盖](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-82-fragment-rgb-ablation/selected-draw-coverage.json)


## 真机结果

| 窗口 | 完整 GPU 帧 | GPU p50 / p95 | 棋盘颜色 p50 | SurfaceFlinger FPS |
| --- | ---: | ---: | ---: | ---: |
| 常规优化 SPIR-V | 27 | 811.86 / 838.63 ms | 343.60 ms | 1.258 |
| 常量 RGB | 32 | 699.30 / 750.68 ms | 234.10 ms | 1.399 |
| 恢复常规优化 | 28 | 802.05 / 828.60 ms | 335.52 ms | 1.267 |

两份消融着色器均被真机 Vulkan 驱动接纳。在三个窗口，每帧提交中位数均为 9，光栅 draw 为 1,402 次，附件转移调用为 1,412 次。相对两个常规优化对照，常量 RGB 节省整帧 GPU 时间 102.8–112.6 ms，棋盘颜色阶段节省 101.4–109.5 ms。逐帧扣掉棋盘颜色后，其他 GPU 工作中位数为 464.3–466.7 ms，两个常规对照与消融窗口接近。

相对第一窗口，在异步截图的棋盘区域内，常量 RGB 有 24.43% 像素至少一个通道相差超过 16。两段常规优化截图的同指标差异为 2.08%。这验证了诊断替代有可见输出，效果受动画时点影响。恢复常规优化后两次 60 ms 十字键输入让光标从 `(5,4)` 依次移至 `(4,4)`、`(4,3)`。原 APK 已恢复，存档哈希一致，设备退出游戏并熄屏。SDK 探针已回退并重新编译。 [完整数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-82-fragment-rgb-ablation/fragment-rgb-ablation.json) · [设备时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-82-fragment-rgb-ablation/timeline.txt) · [诊断补丁](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-82-fragment-rgb-ablation/rexglue-android-fragment-rgb-probe.patch)

候选宿主绘制应保留材质颜色，并优先对测得的片元分支与实际纹理格式做特化。现有正常 SPIR-V 已把有符号和无符号纹理采样放在条件分支中，静态指令数包含互斥路径。用实际绑定验证每个分支是否需要，再用同帧颜色与附件内容验收。即使本次颜色计算完全移除，棋盘阶段仍需约 234 ms，连同其余附件和输出路径远超过 33.3 ms，因此还要减少实际绘制及转移工作。

