# Hardware Crack 输出链联测与 4× 附件同通道清除（2026-11-20）

## Adreno 610 同进程联测

从已验证的启动器冷启动进入 Act 13 的 `Hack_1_3.crack` 棋盘。在同一 Android 进程中先测原路径，再同时开启 2×/4× 直接 resolve、主机最终合成、SPIRV-Tools 优化和已证为零的附件独立清除，最后恢复原路径。三段均为无输入的实际游戏画面。

| 阶段 | 完整 GPU 帧 | GPU p50 / p95 | 棋盘颜色 p50 | 分区 resolve p50 | 最终合成 p50 | 实际呈现 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 原路径 | 27 | 890.63 / 923.69 ms | 421.19 ms | 54.92 ms | 56.87 ms | 1.107 FPS |
| 联合开启 | 32 | 713.27 / 756.47 ms | 359.60 ms | 8.69 ms | 2.84 ms | 1.380 FPS |
| 恢复原路径 | 27 | 886.87 / 917.36 ms | 419.60 ms | 54.53 ms | 56.83 ms | 1.124 FPS |

GPU 中位数下降 174–177 ms。除去分区 resolve 和最终合成后，联合开启时仍需约 701 ms，其中棋盘颜色约 360 ms。这两个输出阶段合计已降到约 12 ms，继续推进 33.3 ms 目标需要替换主要的棋盘绘制与所有权转移工作。

三个窗口的访客包活动一致，每帧中位数为 1,299 次光栅入口、1,309 次附件转移入口、20 次 resolve、9 次提交，入口计数包含被优化路径接管的调用。同一采样区间内，关卡逻辑的更新计数按同一棋盘世代计算，三个窗口分别为 4.44、5.52、4.45 次每秒。后续宿主路径需要同时记录逻辑更新速率和实际呈现间隔。

16 次直接 resolve 对照共检查 7,372,800 个 texel，逐字节一致。原路径、联合路径和十字键输入后的联合路径各取一帧，每帧独立比对该帧的 CPU 合成参考，精确像素占 99.974%–99.981%，最大单通道差值为 1。这覆盖被替换阶段的输入输出关系。同一进程在第 591 帧恢复访客渲染，再次开启后，真实左、上输入依次移动游标 `(5,4) → (4,4) → (4,3)`。用 START 打开暂停菜单，再选 Resume Game 回到同一棋盘，右输入使游标移至 `(5,3)`。本次尚未覆盖实际失败重试、通关或跨关。结束时已恢复原 APK，原存档和头文件 SHA-256 一致，测试进程退出且屏幕已熄灭。 [结构化结果](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-84-hwc-combined-lifecycle/combined-lifecycle.json) · [设备时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-84-hwc-combined-lifecycle/timeline.txt)

## 4× 附件转移范围

检查两帧完整的历史 draw 与 ownership 记录。在每帧中，73 条已合并的 transfer 记录触及棋盘两对附件，24 条使用模板位传输。按日志中的 tile span 计数为 40,384 个主机转移 tile 范围，包含重复使用和不同输出类型，不能按唯一像素流量解释。在单次连续记录中未找到同源、同目标、同模式、同 tile span 的完全重复条目。

每帧有七批 4× 颜色和深度初始化紧接同一对附件上的 draw。两种目标的 tile 范围互不重叠，记录的来源也不需要读取同批的另一张目标附件。其中两批需要先保存自身旧深度。已记录的组需要结合运行时尺寸、附件格式与自读拷贝再判断能否使用同一个 pass。 [附件范围与来源](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-84-hwc-combined-lifecycle/board-transfer-inventory.json) · [逐批合并候选](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-84-hwc-combined-lifecycle/combined-transfer-pass-candidates.json)

## 同通道初始化原型

SDK 原型用 `debug.hleig.zero_transfer=3` 沿用档位 2 的零清除证明，并要求颜色与深度目标各有一条匹配传输、清除矩形相同、帧缓冲包含矩形且没有其他目标附件。通过时在双附件 render pass 中一次清除颜色、深度、模板。颜色与深度仍分别设置访问屏障。条件不足时继续分别清除或走原 transfer。 [原型补丁](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-84-hwc-combined-lifecycle/rexglue-android-hwc-combined-zero-pair.patch)

Run 85 在同一场景和进程对照档位 2、3、2。三个窗口固定其他优化开关，使用输出链原路径。采集脚本首次运行在记录起效日志时退出，修正变量命名后完整重跑。三个窗口覆盖实际准静态棋盘。

| 模式 | 完整 GPU 帧 | 每帧清除调用中位数 | GPU p50 / p95 | 棋盘附件所有权 p50 | 实际呈现 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 独立 | 29 | 6 | 834.08 / 861.22 ms | 97.36 ms | 1.182 FPS |
| 配对 | 27 | 3 | 830.13 / 861.54 ms | 96.79 ms | 1.186 FPS |
| 恢复独立 | 27 | 6 | 836.20 / 867.51 ms | 96.17 ms | 1.179 FPS |

三次配对均为 `640×368` 的 4× 原生附件区域。每帧调用数减半，整帧 GPU p50 下降 4–6 ms，呈现差异不足 1%，附件所有权时间落在两段对照之间。异步棋盘截图比较中，配对与第一对照有 2.62% 像素至少一通道相差超过 16，两段对照之间为 1.41%。截图受取样时点影响，逐样本颜色、深度及模板未用同帧对比。保留独立清除。动态渲染会读取上次更新的附件描述，在复用此原型前需要为该路径传入本轮附件或回退。 [配对结果](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-85-hwc-zero-pair/zero-pair.json) · [设备时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-85-hwc-zero-pair/timeline.txt)

最后重新开启配对，左、上十字键把游标从 `(5,4)` 移到 `(4,4)` 和 `(4,3)`。原型已从 SDK 移除，源文件与试验前哈希相同，Android ARM64 构建及已有宿主场景测试通过。平板恢复原 APK，存档与头文件哈希一致，游戏退出且屏幕已关闭。 [恢复构建记录](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-85-hwc-zero-pair/restore-native.log) · [设备清理记录](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-85-hwc-zero-pair/cleanup.txt)

## Adreno 子通道 resolve 的适用范围

现有直接 resolve 还执行整数 RGBA8 舍入、通道与字节重排，并把结果写入访客 tiled 缓冲。4× 别名还需要读取一个宿主位置的四个样本，把两个样本组合各写到一个访客列。Vulkan input attachment 只能读取同一帧缓冲位置。可测试在原生 2× 源的最后一个子通道完成整数转换和同一份缓冲写入。4× 需要按宿主坐标处理并发出两个结果。若采用片元 storage buffer 写入，需核实 `fragmentStoresAndAtomics` 和缓冲读写屏障，并继续逐字节对照。 [Vulkan render pass 规范](https://docs.vulkan.org/spec/latest/chapters/renderpass.html#renderpass-subpass) · [QCOM shader resolve](https://docs.vulkan.org/refpages/latest/refpages/source/VK_QCOM_render_pass_shader_resolve.html) · [片元存储特性](https://docs.vulkan.org/refpages/latest/refpages/source/VkPhysicalDeviceFeatures.html)

同一子通道内消除多采样写回的潜在节省仍取决于下游读者的寿命。已测联合路径的分区 resolve 为 8.69 ms。单独优化该阶段可节省的时间以此为限。只有在证明后续不再读取原多采样附件、并能实际减少带宽或附件所有权工作的情况下，子通道路由才值得排在棋盘绘制和附件消减之前。 [Khronos 自定义 resolve 提案](https://docs.vulkan.org/features/latest/features/proposals/VK_EXT_custom_resolve.html)

