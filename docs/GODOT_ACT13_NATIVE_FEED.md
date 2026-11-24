# Act 13 原生状态接口

Android 原版玩法仍在自己的逻辑线程上运行。启用实验构建选项 `HLEIG_GODOT_STATE_BRIDGE` 后，已连接的 Godot 消费者可读取一次原版更新中的两束光、两组计时、光标和六个工具槽。字段由现有原版钩子读取，原版玩法保持输入、规则、物理和结算的决定权。

`hleig_host_state` 是原版运行时和 GDExtension 共用的原生库。每个状态包是一个完整快照，带连接编号、接管状态、场景世代和原版逻辑步。重复、旧场景和缺少任一光路的更新会被拒绝。窗口失焦会隐藏画面，同一场景可在下一次有效更新恢复。场景退役后只能从新的世代或连接恢复。

场景库保留最近一次完整更新。Godot 每次调用 `poll()` 最多读到一份新状态。玩法输入、联机同步和必须逐条处理的剧情事件要走各自可靠的接口。

## 构建和复验

使用 Godot 4.7.2、CMake、Visual Studio x64 或 Android NDK。Godot C++ 绑定使用官方 `godot-4.5-stable` 标签，当前核对提交为 `e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77`。

```powershell
cmake -S projects/ds_ignition/host-engine/native -B out/host-engine/win64 -G "Visual Studio 17 2022" -A x64 "-DHLEIG_GODOT_CPP_DIR=$GodotCpp" -DHLEIG_HOST_STATE_TEST_SUPPORT=ON
cmake --build out/host-engine/win64 --config Release
cmake --install out/host-engine/win64 --config Release --prefix out/host-engine/godot-win64-project
Copy-Item projects/ds_ignition/host-engine/godot/project.godot,projects/ds_ignition/host-engine/godot/*.gd out/host-engine/godot-win64-project
& $Godot --headless --path out/host-engine/godot-win64-project --script res://verify_native_act13_feed.gd -- $AbsoluteReplayPath $AbsoluteReportPath
```

Android 用同一个原生 CMake 项目配置 NDK 工具链，设置 `ANDROID_ABI=arm64-v8a` 和 `ANDROID_PLATFORM=android-26`，保留测试发布入口关闭。安装产物包含同进程共用的状态库和 Godot 扩展。

Windows Godot 4.7.2 实际加载了扩展并通过 DLL 回放来自 Adreno 610 原版运行时的 148 次双光路更新，共 302 段。读回与输入包逐字节一致，端点相对同一相机的标量参考最大误差为 0.000063 像素。计时、光标和工具槽在这轮以可识别测试值核对了 ABI。旧的 84 次稀疏记录回放也通过回归。

## Android 客户端和真机复验

`android-app` 在传入 `hleigGodotHost` 时包含 `:godot-host`。它使用官方 Godot Android 库，独立安装，Godot 启动场景等待原版运行时连接。校准包用本机记录替换启动场景，应用 ID 加 `.calibration`。 [Godot Android 库](https://docs.godotengine.org/en/stable/tutorials/platform/android/android_library.html)

在 Android NDK 构建原生库后，把其安装目录下的 `bin` 传给 Gradle。校准时用 `HLEIG_HOST_STATE_TEST_SUPPORT=ON` 单独构建库，并给 Gradle 传入本机的完整双光路记录。

```powershell
.\android-app\gradlew.bat -p android-app :godot-host:assembleDebug '-PhleigGodotHost=true' '-Pandroid.useAndroidX=true' "-PhleigGodotNative=$AndroidNativeBin" "-PhleigAct13Fixture=$AbsoluteReplayPath"
python tools/verify_android_godot_host.py --adb $AdbPath --serial $Serial --apk android-app/godot-host/build/outputs/apk/debug/godot-host-debug.apk --out out/host-engine/android-godot-device
```

原厂 Adreno 610 的 OpenGL ES 3.2 驱动上，校准 APK 读回并绘制了 148 次完整双光路更新、共 302 段。日志记录 148 次绘制完成回调和 148 帧引擎计数，真机截图可见两束光。低电量通过测试参数触发，启动器在 Godot 入口前拒绝并退出。另一次启动在绘制过程中熄屏，进程由锁屏计时器结束。证据留在本机 `out/host-engine/physical-android-godot-1124-c`。

校准包以 30 FPS 上限回放已有原版状态。独立宿主已在 Adreno 610 同进程冷启动、读取原版存档并收到实时 Act 13 状态。完整棋盘的绘制接管、实显帧时间和稳定 30 FPS 仍需验收。编译记录与游戏数据留在本机的 `out`。 [Android 宿主运行与真机证据](GODOT_HOSTED_ORIGINAL_RUNTIME.md)

## 实时光路对照

用两次原版绘制归档恢复相机，再把相机校准文件传给 Android 宿主。校准文件仅含相机和投影参数。光路端点由同进程的原版逻辑实时生成。Godot 在实际执行绘制后记录端点；同场景中端点不变时复用上一轮绘制命令，场景隐藏或退役后清除画面。

```powershell
python tools/export_act13_world_replay.py $OriginalDrawCapture $ReplayFixture --paired-log $OriginalRayLog --archive-root $CaptureArchive --camera-output $CameraFile
.\android-app\gradlew.bat -p android-app :godot-host:assembleDebug '-PhleigGodotHost=true' '-Pandroid.useAndroidX=true' "-PhleigGodotNative=$AndroidNativeBin" "-PhleigHostedTitleNative=$HostedRuntimeDirectory" "-PhleigAct13Camera=$CameraFile"
python tools/verify_act13_live_rays.py $LiveRouteEvidence $CameraFile $ComparisonReport --original-initial $OriginalInitialScreenshot
```

原厂 Adreno 610 实测的三处稳定画面分别为初始状态、旋转前和旋转后。原版确认了前 12 个输入，包括镜片旋转。两束光的分段数从 1 和 1，经过 2 和 1，变为 3 和 1。Godot 端点和同场景的原版投影参考误差小于 0.001 个源像素。三张截图中的两束诊断线都落在投影线 1.51 个设备像素以内。旧客户端初始截图中，两束光的中心线采样点全数落在 3 像素的检查范围内。三组使用同一稳定光路状态，原版和 Godot 的更新编号间隔分别为 3、0 和 5 步。

本机对照回执在 `out/host-engine/live-ray-calibration/physical-ray-comparison.json`。原始截图和日志在 `out/host-engine/physical-hosted-act13-live-rays-b`。测试后恢复了原先的宿主 APK 和已通关闭环的存档，原版 APK 的哈希一致，平板已熄屏。原版光束材质、辉光、棋盘、HUD 与结算画面还需在完整呈现路径一起核对。

## 原版纹理网格与实时光路合成

用同一帧的网格与纹理清单构建第 537 帧上部裁剪段。网格、顶点 UV、纹理哈希和投影信息取自本地原版归档。Godot 按该段的裁剪范围呈现，兼容模式下先解压所用的原版 BC 纹理，再上传三张基础贴图。进入 Act 13 后，离屏视口绘制一次并保存颜色层，由 Godot 在后续更新中复用。原版逻辑仍逐步更新光路。

将 `act13-original-geometry.glb`、`geometry-manifest.json`、`texture-manifest.json` 及清单中的 DDS 文件放在同一个本地目录。用桌面 Godot 的 `verify_geometry.gd` 生成该段的基础贴图参考图和回执，再用真机抓取初始、旋转前和旋转后画面。

```powershell
.\android-app\gradlew.bat -p android-app :godot-host:assembleDebug '-PhleigGodotHost=true' '-Pandroid.useAndroidX=true' "-PhleigGodotNative=$AndroidNativeBin" "-PhleigHostedTitleNative=$HostedRuntimeDirectory" "-PhleigAct13Camera=$CameraFile" "-PhleigAct13SceneCapture=$CapturedDrawSegment"
python tools/verify_act13_imported_geometry.py $LiveRouteEvidence $CameraFile $DesktopImage $DesktopGeometryReport $PhysicalCompositionReport
```

Adreno 610 真机在同一进程呈现了 24 次已核对的导入绘制及两束原版实时光路。初始与旋转前后的三张截图各采样了 12,050 个纹理像素，与 Windows 上同一导入片段的对应颜色比较，最大逐像素通道误差均在验收的 5 个色阶内，p95 为 0。SurfaceFlinger 保留的 1,373 个相邻实显间隔覆盖 15.29 秒，实显约 89.78 FPS，p99 为 11.18 ms，原版逻辑约 60.00 步每秒。统计覆盖该上部片段和诊断光路。完整棋盘、HUD、辉光、结算合成和 30 FPS 验收继续进行。

本机像素与帧时间回执为 `out/host-engine/act13-imported-capture/physical-composition.json`，真机逐帧和截图归档为 `out/host-engine/physical-hosted-act13-geometry-b`。验证结束后恢复了宿主 APK 和已通关存档，并核对了原版 APK 哈希与熄屏状态。
