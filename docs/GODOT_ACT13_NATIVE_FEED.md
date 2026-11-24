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

Android ARM64 扩展、状态库和已接线的原版发布钩子均已编译。原版运行时与 Android Godot 同进程联跑、旧绘制接管、实显帧时间和 Android 30 FPS 仍需真机验收。回放、编译记录与游戏数据留在本机的 `out`。
