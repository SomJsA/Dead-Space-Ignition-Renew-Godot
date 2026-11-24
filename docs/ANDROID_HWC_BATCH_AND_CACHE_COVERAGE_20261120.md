# Hardware Crack 提交批处理与图层缓存覆盖（2026-11-20）

## Adreno 610 Vulkan 提交批处理

从原存档进入 Act 13 的 `Hack_1_3.crack`。在同一进程和棋盘，依次测默认、延后主缓冲结束提交、恢复默认。诊断开关只影响 `OnPrimaryBufferEnd` 中可提前提交的分支。帧结束提交与必须同步读回的路径沿用原行为。其余着色器、直拷、合成和图层优化开关固定。每段采样约 25 秒，GPU 区间统计裁去两端各两秒，并核对起效帧号。

| 路径 | 完整 GPU 帧 | 每帧提交中位数 | GPU p50 / p95 | 棋盘颜色 p50 | SurfaceFlinger FPS |
| --- | ---: | ---: | ---: | ---: | ---: |
| 默认 | 23 | 9 | 929.57 / 964.06 ms | 460.59 ms | 1.069 |
| 延后主缓冲提交 | 24 | 1 | 917.52 / 967.64 ms | 452.14 ms | 1.075 |
| 恢复默认 | 27 | 9 | 925.28 / 967.94 ms | 458.32 ms | 1.068 |

整帧中位数降低 7.8–12.1 ms，呈现吞吐变化不到 1%。延后提交时 SurfaceFlinger p95 为 1,848.90 ms，两段默认对照为 1,191.71 和 1,214.02 ms。常规与棋盘附件归属时间仍分别约 139 和 114 ms。保持延后提交时，左、上十字键各按 60 ms，实际光标从 `(5,4)` 到 `(4,4)` 再到 `(4,3)`。此试验覆盖一个局内场景及两次输入。保留默认行为。诊断补丁随证据归档，SDK 已回退该探针。USB 平板原 APK 与两个存档文件的哈希一致，游戏退出，屏幕已关闭。 [帧计时](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-81-android-primary-batching/primary-batch.json) · [设备时间线](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-81-android-primary-batching/timeline.txt) · [诊断补丁](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-81-android-primary-batching/rexglue-android-primary-batch-probe.patch)

## 棋盘缓存的有效范围

把 Run 70 的 20 帧棋盘捕获对齐上下条带的最长物理渲染通道。按两组主着色器、已记录的顶点和索引指纹、纹理版本、投影和渲染状态生成连续组。只计完整的候选，保持 draw 顺序，组不能跨过其他命令。用此前观察到的组做无重叠覆盖，优先覆盖索引最多的组。这给出基于已记录输入的乐观上限。真实缓存还须检查未记录的状态、资源驻留及色深模板逐样本一致性。

| 连续组尺寸 | 光标静止时每条带覆盖的绘制中位数，无容量上限 | 至多六组时覆盖的绘制中位数 | 移动后匹配原图层 |
| --- | ---: | ---: | ---: |
| 2 draw | 116 | 12 | 0 |
| 4 draw | 80 | 24 | 0 |
| 8 draw | 24 | 24 | 0 |
| 16 draw | 0 | 0 | 0 |

只从离线比较中省略已实测变化的顶点 `c0–c3` 和片元 `c9.xyz / c10.xyz` 时，移动后每条带重新匹配 24 次绘制。省略所有着色器常量的乐观上限为 32 次。保留这些实际参数是图层逐样本正确的前提。对 Run 72 拟合矩阵的数值核对也得到明确的深度依赖。给同一屏幕位置换一个测试深度会改变变换后的 XY，单靠整体移动旧图无法复用该变换。合成点只证明深度依赖，不能用于估计实际部件移动或遮挡的范围。持续可交互的宿主路径需要复用几何材质并读取实时变换与光照，随后用真机比较颜色、深度、模板与回退。 [离线覆盖数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-81-android-primary-batching/cache-coverage.json) · [变换深度依赖](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-81-android-primary-batching/depth-dependent-transform.json)

