# HLEIG Android 渲染优化参考

## 当前证据

- System Override 的 Act 11 真机追逐样本。Adreno 830 平均 30.23 FPS，撞墙警告段降到 22.84 FPS，采样帧的光栅绘制数从 1,199 增到 2,593。警告段缺完整 GPU 帧，场景几何也在变化，因此要分别测量 CPU 提交、GPU 绘制和附件复制。约 7 FPS 是用户报告，当前捕获中最慢帧 83.0 ms。
- Hardware Crack 的 Act 13 真机样本。Adreno 610 主棋盘颜色阶段约 380–422 ms，每帧 30 FPS 的总预算是 33.3 ms。已有 351 对上下条带绘制共享记录到的渲染状态与输入，两段之间有实际 resolve、清屏、4× 绘制和 EDRAM 归属切换。
- 已有实验独立减少最终合成约 54 ms、棋盘 resolve 约 33 ms。两项数字来自不同运行。具体数据见 [Android 渲染审计](ANDROID_PRESENT_253MS_AUDIT_20261119.md)。

## 立即可用的参考

| 来源 | 在 HLEIG 里怎么用 | 验证 |
| --- | --- | --- |
| [Android Performance Analyzer 的 GPU 帧时分析](https://developer.android.com/android-performance-analyzer/analyze/frame-times) | 在同一局将正常追逐、撞墙、警告消退分别打时间标记。优先调查 GPU queue slices，再利用设备实际暴露的计数器。把 CPU 渲染线程、GPU 队列和呈现帧对齐。 | 独立统计 SurfaceFlinger 帧间隔。完整 GPU 时间仅采用提交边界可验证的帧。 |
| [Perfetto FrameTimeline](https://perfetto.dev/docs/data-sources/frametimeline) 和 [GPU 数据源](https://perfetto.dev/docs/data-sources/gpu) | 查询实际可用的 FrameTimeline、GPU render stages、GPU counter 数据源。用短 trace 区分应用错过截止时间和系统合成延后。 | 核对 SDL Vulkan SurfaceView 的实际轨迹，按设备报告支持情况，保留现有 SurfaceFlinger 时间戳交叉验证。 |
| [Android GPU Inspector 单帧剖析](https://developer.android.com/agi/frame-trace/frame-profiler) 和 [最昂贵的 render pass](https://developer.android.com/agi/frame-trace/renderpasses) | 分别抓一帧普通追逐和一帧警告，按 pass、管线、着色器、混合状态、scissor 和附件组合找新增 draw 家族。 | 单帧抓取用于分析内容和归因，帧率以独立实玩运行衡量。 |
| [Qualcomm Adreno 图形与低功耗实践](https://www.qualcomm.com/developer/blog/2025/08/optimize-performance-and-graphics-for-adreno-gpu-low-power-gaming) 和 [Snapdragon Profiler](https://www.qualcomm.com/developer/software/snapdragon-profiler) | 比较警告期的片元负载、重复覆盖、纹理读与外存带宽。结合 CPU draw 准备时间判断应减少提交还是减少像素工作。 | 计数器需以该机型、驱动和工具实际提供的名称与单位为准。记录温度和时钟变化。 |
| [Xenia 作者的 EDRAM 渲染目标缓存复盘](https://xenia.jp/updates/2021/04/27/leaving-no-pixel-behind-new-render-target-cache-3x3-resolution-scaling.html) 和 [Xenia 图形硬件文档](https://github.com/xenia-project/xenia/blob/master/docs/gpu.md) | 对照 Xbox 360 通过同一 EDRAM 区域切换格式与采样数的清屏方式。对紧跟清屏、输入已知为零的复制，优先验证可否直接初始化目标附件。 | 逐张核对 EDRAM tile 覆盖、色彩格式、2×/4× 样本布局、深度和模板、别名以及中间消费者。只对已证明的范围启用替换。 |
| [Khronos render pass 附件指南](https://docs.vulkan.org/samples/latest/samples/performance/render_passes/README.html) 和 [subpasses 示例](https://docs.vulkan.org/samples/latest/samples/performance/subpasses/README.html) | 证明旧内容没有读取者之后，才尝试在 pass 起点清除或丢弃旧内容。证明附件在 pass 后不再被消费之后，才省掉存储。 | 用完整图像、深度与模板依赖、实际移动端 GPU 时间和带宽验证。已知上下条带有中间读写，合并时必须复现依赖。 |
| [Khronos Vulkan 时间戳示例](https://docs.vulkan.org/samples/latest/samples/api/timestamp_queries/README.html) 和 [Qualcomm elapsed timer 提案](https://docs.vulkan.org/features/latest/features/proposals/VK_QCOM_elapsed_timer_query.html) | Hardware Crack 先在现有 Vulkan render pass 外侧测整段 GPU 时间。Adreno 610 的实测中，追加 pass 内时间戳后，紧邻的 240 次绘制合计只推进约 17 µs，无法用来估算单组绘制成本。 | 两台 USB 机的 Vulkan 扩展清单都没有 `VK_QCOM_elapsed_timer_query`。局部收益用独立重放和实际帧 A/B 交叉验证，核对附件输出。 |

## 两台 USB 机的能力实查

查询用的是现有系统服务，结果属于当时的系统和驱动环境。

| 设备 | Perfetto 现有数据源 | Vulkan 驱动公布的相关扩展 |
| --- | --- | --- |
| Adreno 610，SM6225，Android 14 | SurfaceFlinger FrameTimeline、linux.ftrace | VK_QCOM_render_pass_shader_resolve rev. 4、VK_EXT_pipeline_creation_feedback rev. 1、VK_GOOGLE_display_timing rev. 1 |
| Adreno 650，SM8250，Android 13 | SurfaceFlinger FrameTimeline、linux.ftrace | VK_QCOM_render_pass_shader_resolve rev. 4、VK_EXT_pipeline_creation_feedback rev. 1、VK_GOOGLE_display_timing rev. 1 |

- 两台设备的普通 Perfetto 查询都未列出 gpu.renderstages 或 gpu.counters。优先用已有 Vulkan 时间戳取得 GPU 数据，同时用 Perfetto 看 CPU 调度和呈现时间。APA、AGI 或 Snapdragon Profiler 接入后再验证可用的 GPU producer。
- 驱动公布的设备扩展列表均无 VK_EXT_multi_draw、VK_EXT_graphics_pipeline_library、VK_EXT_fragment_shader_interlock 或 VK_QCOM_tile_memory_heap。后续原型以这批设备的公开能力为边界。
- 查询的原始数据保存在 HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-57-alioth-system-override，含两份 Vulkan JSON 和 Perfetto 数据源清单。

## 按测量结果选择实现

### System Override 撞墙

1. 录制正常追逐、首次碰撞、同局重复碰撞和恢复四段。分别量呈现间隔、PM4 处理、draw 准备、GPU guest draws、ownership、resolve、最终输出。对照窗口尽量复用相同路线和屏幕区域。已有 SDK 采样原型在 16 帧内连续记录 3 帧，首帧提供提交边界，后两帧可用于完整计时。原型尚待真机验证记录是否完整。可以用 Vulkan 对象命名把警告、归属复制和合成关联到 API trace。 [APA 帧时间与 Vulkan 标记](https://developer.android.com/android-performance-analyzer/analyze/frame-times)
2. 若 CPU draw 准备上升，先数相邻 draw 的状态变化与耗时。当前 Vulkan 后端已有 shader storage、管线缓存与绑定逻辑，检查现有路径命中和每帧 descriptor 更新次数。只有在管线、附件、索引源、常量、纹理和动态状态兼容时，才研究保序批处理或重用描述符。保留透明片元的混合顺序。 [Khronos descriptor 与 buffer 管理](https://docs.vulkan.org/samples/latest/samples/performance/descriptor_management/README.html) · [Vulkan 片元与混合顺序](https://docs.vulkan.org/spec/latest/chapters/primsrast.html) · [多绘制 API 的状态约束](https://docs.vulkan.org/refpages/latest/refpages/source/vkCmdDrawMultiIndexedEXT.html)
3. 若首次触发坏帧远重于后续，测 pipeline 配置、shader 翻译、创建时间和缓存命中。驱动反馈可标识是否使用应用缓存。按命中的候选管线预热，并用冷启动和重复碰撞对照。 [管线缓存示例](https://docs.vulkan.org/samples/latest/samples/performance/pipeline_cache/README.html) · [管线创建反馈](https://docs.vulkan.org/refpages/latest/refpages/source/VkPipelineCreationFeedbackFlagBits.html)
4. 若 GPU guest draws 上升，先用单帧和可用硬件计数分辨是顶点／binning、片元混合与 overdraw，还是 GMEM load/store。逐组检查 shader、纹理采样和覆盖矩形。优先缩小已证明无输出的区域，保持小球、火花和警告的显示、顺序与计时。 [Adreno 的 render pass 分析](https://developer.android.com/agi/frame-trace/renderpasses) · [AGI 着色器分析](https://developer.android.com/agi/frame-trace/shader-performance)
5. 若主要差异在 GPU 空档或提交等待，逐个核对 Vulkan barrier 的生产者、消费者、访问掩码与 stage。按已证明的单个依赖调整。帧节奏调节留给计算量下降之后的验证，当前警告段的 present API p50 约 0.2 ms。 [Khronos pipeline barriers 示例](https://docs.vulkan.org/samples/latest/samples/performance/pipeline_barriers/README.html) · [Android Frame Pacing](https://developer.android.com/games/sdk/frame-pacing)

### Hardware Crack 主棋盘与 EDRAM

- 优先对照实际 inter-strip 时间线，检查紧跟零清屏的 2×→4× 颜色、深度与模板复制能否缩成一次目标初始化。帧 515 有四组候选。只有清屏覆盖整段输入且中间没有写入、所有别名消费者与差异格式都已经核对时才有可用证明。通用 load-op clear、缩小 transfer render area 和单独跳过零模板拷贝此前均无稳定帧率收益，因此新试验需要直接量这四组实际复制。 [Xenia EDRAM ownership 设计与多采样别名](https://xenia.jp/updates/2021/04/27/leaving-no-pixel-behind-new-render-target-cache-3x3-resolution-scaling.html) · [已有 A/B](ANDROID_PRESENT_253MS_AUDIT_20261119.md)
- 两台 USB 机都公布了 Adreno 的 shader resolve 扩展，可以用已验证的 native 2× 棋盘 resolve 做小规模子通道试验。扩展允许在依赖链最后的 subpass 定制样本过滤。先验证同一输入的样本选择、RGBA 结果、范围和实际 GPU 时间，再考察能否减少多采样附件写回。Xenos resolve 的 guest tiled 内存写入和之后的纹理读取仍需要逐个保留或证明等价。普通平均 resolve 仍值得作为同设备基线。 [VK_QCOM_render_pass_shader_resolve](https://docs.vulkan.org/refpages/latest/refpages/source/VK_QCOM_render_pass_shader_resolve.html) · [VK_EXT_custom_resolve 提案的 tile 写回分析](https://docs.vulkan.org/features/latest/features/proposals/VK_EXT_custom_resolve.html)
- 条带主绘制仍是 Adreno 610 的最大成本。351 对共享输入用于寻找可以复用的顶点、覆盖或图层，保留每段之间真实的 4× 写入、清屏和 resolve。先做原帧与候选路径的逐像素、深度、模板和保存行为对照，再扩展宿主绘制替换范围。 [Vulkan render pass 依赖和生命周期](https://docs.vulkan.org/spec/latest/chapters/renderpass.html) · [Xenia Canary 的 Vulkan resolve 实现](https://github.com/xenia-canary/xenia-canary/blob/canary_experimental/src/xenia/gpu/vulkan/vulkan_render_target_cache.cc)

## 参考运行与验收

- Mesa 的 Freedreno 文档说明了 Adreno 的 tile、系统内存和低分辨率深度缓冲路径。必要时可用独立的应用内 Vulkan loader 对照同一条真机路线，检查驱动对着色器和附件写回的成本差异。先查明精确 GPU ID、候选构建的支持表和应用枚举结果，再做性能与画面对照。目前只记录参考资料，尚未在这两台设备试装其他驱动。 [Mesa Freedreno 与 Turnip](https://docs.mesa3d.org/drivers/freedreno.html) · [libadrenotools 应用内驱动 API](https://github.com/bylaws/libadrenotools/blob/master/include/adrenotools/driver.h)
- 捕获玩法通常选用运行中的轻量时间戳及短系统 trace。需要隔离具体 API 序列时，再用 GFXReconstruct 按帧范围或触发器截取，并在同一设备及驱动上做重放。以游戏正常运行中的 p50、p95、p99、1% low 和温度作为最终指标。 [LunarG Android capture / replay](https://github.com/LunarG/gfxreconstruct/blob/dev/USAGE_android.md) · [Android Vulkan 工具与跨设备重放限制](https://developer.android.com/games/develop/vulkan/tools-and-advanced-features)
- Adreno 650 用于快速复现与候选 A/B。Adreno 610 保留原目标的 30 FPS 验收。PC 继续按之前的 60 FPS 路径核验。最终比较包含校验画面范围、输入、成功与失败、重试、转场、冷重启和存档，连续实玩覆盖目标要求的较长验收窗口。
