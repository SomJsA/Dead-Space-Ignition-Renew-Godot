# Android Godot 同进程原版运行时

在宿主变体中，Godot 启动场景先连接原生状态库，再通过 Android 插件启动原版运行时线程。JNI 入口检查 Godot 已连接的会话。启动后，Godot 读取状态和运行阶段，触控按键经整合到原版输入系统的虚拟手柄交给原版。停止按钮请求原版退出，Godot 保持运行并显示退出状态。

宿主使用独立应用 ID `com.hleig.godot.client.hosted`。这个阶段配置原版使用 Null Xenos，旧应用窗口与音频输出关闭。Godot 照常使用系统的原厂显卡驱动。宿主包不包含原版 Vulkan 模块。SDL3 基础库保留为旧联机代码的链接依赖，宿主选择自己的手柄驱动。原版旧启动路径仍由默认构建提供。

## 本机组装

用本地 ReXGlue SDK 和已有的原版生成产物编译 Android ARM64 原版目标，开启 `HLEIG_GODOT_STATE_BRIDGE`。将相同 ABI 的状态库和扩展放在 Godot 原生目录。将含原版入口 `libmain.so`、SDK 库和 Null Xenos 模块的本地目录传给宿主构建。

```powershell
.\android-app\gradlew.bat -p android-app :godot-host:assembleDebug '-PhleigGodotHost=true' '-Pandroid.useAndroidX=true' "-PhleigGodotNative=$AndroidNativeBin" "-PhleigHostedTitleNative=$HostedRuntimeDirectory"
```

宿主在自己的私有或外部文件目录查找 `x360rs_verified/58410A7B/default.xex`。本轮使用本机已导入的原版文件和独立存档副本。APK 只带宿主代码和库，目录和原版文件均留在本机。

## 真机证据

Adreno 610 上，Godot 附着会话、原版标题启动、Godot 显示运行中、原版读取 Start 与 A 的按下和释放、原版正常退出，以及 Godot 显示已停止，都来自同一个进程。停止时原版返回 0。入口在同一共享状态库中看到有效会话才开始启动。

第一次加载发现旧电影桥找不到 Java 类时留下 JNI 异常，已修复可选桥的缺席处理。宿主的原版启动和退出、输入读取及状态界面已真机复验。当前真实游戏启动点尚未进入 Act 13，实况光路发布、系统电影播放和完整画面实显 30 FPS 仍待验收。

本机回执位于 `out/host-engine/physical-hosted-original-1124-c`。Android APK 仅用于本机调试。测试结束后平板熄屏并停止了宿主进程。
