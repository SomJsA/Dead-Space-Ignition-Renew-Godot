# Android Godot 同进程原版运行时

在宿主变体中，Godot 启动场景先连接原生状态库，再通过 Android 插件启动原版运行时线程。JNI 入口检查 Godot 已连接的会话。启动后，Godot 读取状态和运行阶段，触控按键经整合到原版输入系统的虚拟手柄交给原版。停止按钮请求原版退出，Godot 保持运行并显示退出状态。

宿主使用独立应用 ID `com.hleig.godot.client.hosted`。这个阶段配置原版使用 Null Xenos，旧应用窗口与音频输出关闭。Godot 照常使用系统的原厂显卡驱动。宿主包不包含原版 Vulkan 模块。SDL3 基础库保留为旧联机代码的链接依赖，宿主选择自己的手柄驱动。原版旧启动路径仍由默认构建提供。

## 本机组装

用本地 ReXGlue SDK 和已有的原版生成产物编译 Android ARM64 原版目标，开启 `HLEIG_GODOT_STATE_BRIDGE`。将相同 ABI 的状态库和扩展放在 Godot 原生目录。将含原版入口 `libmain.so`、SDK 库和 Null Xenos 模块的本地目录传给宿主构建。

```powershell
.\android-app\gradlew.bat -p android-app :godot-host:assembleDebug '-PhleigGodotHost=true' '-Pandroid.useAndroidX=true' "-PhleigGodotNative=$AndroidNativeBin" "-PhleigHostedTitleNative=$HostedRuntimeDirectory"
```

宿主沿用 Android 客户端的数据查找与存档准备流程。先选已导入的数据包，再查找外部或私有目录中的 `x360rs_verified/58410A7B/default.xex`。已导入数据和现有本地授权记录沿用以前的启动模式。已有存档保存在宿主自己的 `files/user`，数据包的初始存档只在首次创建用户目录时使用。APK 只带宿主代码和库，目录和原版文件均留在本机。

## Android 剧情播放

Godot 插件在客户端上方装载 Android 播放层。原版请求固定剧情时，现有原生桥把素材名交给系统 `MediaPlayer`。系统从已导入的数据包或宿主自己的 `files/host_movies` 读取 MP4 和同名 SRT。字幕按解码时间轴更新，以当前设备语言选轨，使用文字阴影提高可读性。自然播完和触屏跳过都会把结束状态交回原版。手柄 A 在播放层覆盖客户端时仍交给原版处理。切到后台会暂停系统播放器，返回时继续，宿主销毁时释放播放器和显示层。

原版标题的 `Blood.bik` 按旧版规则保留在原版合成路径。Godot 菜单自己的动态背景还需接入。

## 真机证据

Adreno 610 上，Godot 附着会话、原版标题启动、Godot 显示运行中、原版读取 Start 与 A 的按下和释放、原版正常退出，以及 Godot 显示已停止，都来自同一个进程。停止时原版返回 0。入口在同一共享状态库中看到有效会话才开始启动。

平板通过原厂 `c2.qti.avc.decoder` 播放了原版请求的开场 `EaHd` 和剧情 `Comic1_1`。开场验证了自然完成和触屏跳过，原版继续执行电影完成回调。剧情触屏跳过也回传了原版，真机截图可见中文字幕和文字阴影。启动和剧情测试的日志、截图及设备恢复回执在本机的 `out/host-engine/physical-hosted-movies-1124-a`、`-b` 和 `-c`。

已导入数据包的冷启动中，原版枚举了 `SaveGame`，打开 `vt3_save.bin` 并报告读回成功。原版续玩请求 `Comic1_3` 和 `HCManual1`，随后加载 `HardwareCrack/Hack_1_3.crack` 的 10×8 棋盘。Godot 从同一进程收到第 3 代场景的实时状态。本机证据在 `out/host-engine/physical-hosted-act13-import-c`。

原厂 Adreno 610 上，关闭原版 Vulkan 后，连续 8.668 秒内原版 Act 13 更新编号从 264 到 783，约 59.88 次每秒。从原版读到一次方向键输入到 Godot 收到光标由 (5, 4) 移到 (5, 5) 的快照，日志时间差为 3 毫秒。单次输入测量的起点是原版读键，终点是 Godot 收包。完整画面实显帧时间仍待验收。采样回执、截图和诊断界面的 SurfaceFlinger 数据在本机的 `out/host-engine/physical-hosted-act13-cadence-a`。

独立真机轮次按已验证的同一路线完成 37 个输入，原版确认 25 次光标移动、8 次放置镜片和 4 次旋转，随后进入 `State_HWCLevelComplete`。存档管理器随后进入状态 9，进程结束后存档哈希仍与启动前一致。旧客户端真机验证过的写入句柄修复需要接入宿主构建，再验证持久化及冷启续玩。本机回执在 `out/host-engine/physical-hosted-act13-route-a`。

原版线程启动和输入回执位于本机的 `out/host-engine/physical-hosted-original-1124-c`。Android APK 仅用于本机调试。测试结束后平板熄屏并停止了宿主进程。
