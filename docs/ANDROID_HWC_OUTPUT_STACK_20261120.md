# Hardware Crack 直接 resolve 与宿主合成联测（2026-11-20）

Adreno 610 从同一存档进入 Act 13 的 `Hack_1_3.crack`。四段采样使用同一 Android 进程、棋盘、修正后常量布局及 1× 内部渲染。依次使用原路径、只开直接 resolve、同时开启直接 resolve 和宿主合成、恢复原路径。每段约 25 秒，计时两端再裁去两秒后统计完整 GPU 帧。保留 guest 模拟、深度、模板、资源归属和输出 resolve。着色器优化处于关闭状态，以便单独归因。

直接 resolve 从原多采样附件读取样本，写入原 guest tiled 地址，并通过已有的资源失效通知让 Vulkan 纹理读取写入后的内容。宿主合成沿用相同的五个纹理输入及其采样器，输出至原颜色附件。直接路径需要当前进程通过字节比较，宿主合成遇到资源、采样器、附件或绘制状态不符时返回原路径。原设备 APK、存档和显示状态的复原由执行脚本验证。 [执行脚本](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-78-hwc-output-stack/run-device.ps1) · [统计及独立合成复现脚本](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-78-hwc-output-stack/summarize-output-stack.py)

## 真机结果

| 模式 | 完整 GPU 帧 | GPU p50 / p95 | 分条 resolve p50 | 最终合成 p50 | 实际呈现 FPS |
| --- | ---: | ---: | ---: | ---: | ---: |
| 原路径 | 27 | 851.65 / 876.27 ms | 53.86 ms | 56.53 ms | 1.166 |
| 直接 resolve | 28 | 814.75 / 874.91 ms | 20.24 ms | 56.16 ms | 1.206 |
| 直接 resolve ＋ 宿主合成 | 30 | 760.75 / 788.25 ms | 20.14 ms | 2.84 ms | 1.308 |
| 恢复原路径 | 27 | 847.39 / 878.74 ms | 53.94 ms | 56.30 ms | 1.166 |

同开将 GPU p50 降低 86.6–90.9 ms，约 10%。计时区间的帧号与 Vulkan 路径日志对齐。两个基线表明帧率在恢复后回到 1.166 FPS。合用时棋盘颜色仍需 379.35 ms。常规归属转移为 140.80 ms，棋盘附件归属转移为 110.84 ms。逐帧扣掉两个输出阶段后，剩余 GPU 时间 p50 为 737.71 ms。30 FPS 预算需要宿主渲染覆盖棋盘绘制和它引发的附件归属转移。

直接 resolve 的 12 次配对覆盖 5,529,600 个 texel，输出完全一致。取得原路径一帧、宿主合成一帧和两次按键后的各一帧，核对设备和本机捕获文件的 SHA-256。四帧逐像素对比各自的同帧 CPU 参考，原路径精确一致率 99.9774%，宿主三帧为 99.9722%、99.9725%、99.9750%，每通道最大相差 1。合用时两次 60 ms 十字键输入将真实 guest 光标从 `(5,4)` 依次移至 `(4,4)` 和 `(4,3)`。关卡成功、失败和转场还需独立对照。试验结束后恢复原 APK，两份存档哈希一致，进程退出，Adreno 610 平板熄屏。 [计时、路径和像素数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-78-hwc-output-stack/output-stack.json) · [设备时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-78-hwc-output-stack/timeline.txt)


## 仍可调查的搬运

对 Run 50 的两个完整帧，按目标地址、精确写入矩形、目标格式、行步长和布局核对。每帧有四次向 `07913000` 和 `07ACB000` 写入的候选在第一次记录到纹理读取前被同范围写入覆盖。其中两个来源是原生 2×，另外两个来源实际是 4×。最后一对写入属于合成器的 slot 0。另一对面向 `08713000` 和 `088CB000` 的写入在棋盘绘制时有四个可能的纹理读取者。此结论覆盖已记录的纹理绑定。运行时需要验证其他 GPU 与 CPU 读取、别名、提交边界及清屏副作用，再决定能否省掉前四次的数据拷贝。 [逐帧覆盖关系](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-78-hwc-output-stack/overwritten-resolve-candidates.json)

## Windows 1× 性能归因

对已有的 DXGI ETW 记录按线程连接成功的 `Present` 开始与返回。1× 的追逐加重试窗口有 1,762 次提交，提交间隔 p95 18.91 ms，`Present` 调用内耗时 p95 0.33 ms，返回至下一次调用 p95 18.66 ms。大于 20 ms 的 41 个提交间隔中，调用内耗时均低于该间隔的一半。撞墙片段 186 次提交，三项 p95 分别为 18.68、0.34、18.41 ms。该归因把后续测量范围缩到调用外的帧等待、限帧、提交准备和 GPU 工作。当前样本使用 60 FPS 限帧及同步间隔 1。ETW 记录测量的是 DXGI 提交节奏，需与实际显示和 guest 游戏推进的节奏交叉核对。 [Windows 提交时间统计](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/windows-android-route-evaluation-20261120/dxgi-present-time-audit.json)

