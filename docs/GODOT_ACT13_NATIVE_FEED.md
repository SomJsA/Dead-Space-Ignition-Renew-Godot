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
