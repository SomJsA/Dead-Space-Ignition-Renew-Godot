# Hardware Crack 无符号纹理特化（2026-11-20）

两份主棋盘片元着色器会根据 `XeSystemConstants.texture_swizzled_signs` 选择纹理采样及颜色解释。离线逐条检查了该字段的访问链。两个着色器分别只读取纹理槽 0、1、2、15 与 0、15 的符号位。替代模块将这些已识别字节读出的量设为 unsigned 等价值，其余输入和颜色计算保留。SPIRV-Tools 处理原模块和特化模块，后者分别从 8 条和 4 条静态纹理采样指令减为 4 条和 2 条。原着色器的两类分支可能互斥，指令数量只反映生成的代码，不代表单片元纹理读取数量减半。两个特化模块都通过了 Vulkan 1.1 + SPIR-V 1.4 校验。

运行时仅在 Vulkan 取到实际绑定后检查经审计的槽位。要求当前像素着色器和翻译参数精确命中，当前绑定的这些符号字节全部为 0，并校验原模块的字数和指纹。每一帧记录检查范围和符合条件的 draw 数量。常规优化对照与特化窗口使用相同的顶点着色器、纹理视图、采样器和绘制状态。 [离线检查与统计](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-83-unsigned-shader/specialization.json) · [模块生成器](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-83-unsigned-shader/build-unsigned-shaders.py)


## Act 13 真机对照

| 窗口 | GPU 完整帧 | 整帧 GPU p50 / p95 | 棋盘颜色 p50 | 实际呈现 |
| --- | ---: | ---: | ---: | ---: |
| 常规优化着色器 | 27 | 812.60 / 879.32 ms | 353.45 ms | 1.208 FPS |
| 无符号纹理特化 | 28 | 838.84 / 888.36 ms | 376.43 ms | 1.170 FPS |
| 恢复常规优化着色器 | 29 | 840.55 / 895.40 ms | 377.97 ms | 1.197 FPS |

在特化窗口，真机驱动接纳两份模块，每帧检查的 312 次目标绘制都满足同一套输入证明。所有窗口每帧提交中位数均为 9，CPU 光栅绘制计数中位数均为 1,380。特化的棋盘 GPU p50 比前一段对照慢 23.0 ms，与恢复段的差异仅 1.5 ms。数据未给出稳定的收益。

异时截图以第一个对照为基准，特化窗口中棋盘区域最大通道差超过 16 的像素占 2.72%，恢复窗口占 2.74%。这用于排查肉眼可见的异常，同帧附件逐样本校验未执行。设备回到常规优化后两次十字键各移动一格。实验补丁已归档，SDK 恢复并重新编译，平板恢复原 APK，存档哈希一致，进程退出且屏幕关闭。 [真机数据](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-83-unsigned-shader/unsigned-shader-ab.json) · [SDK 诊断补丁](C:/Users/somjs/Documents/ChatGPT/HLEIG/artifacts/hleig-xbox360-save-trace-20261119/device-cold-run-83-unsigned-shader/rexglue-android-unsigned-texture-probe.patch)

