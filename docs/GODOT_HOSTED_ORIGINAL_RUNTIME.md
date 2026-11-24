# Android Godot 同进程原版运行时

在宿主变体中，Godot 启动场景先连接原生状态库，再通过 Android 插件启动原版运行时线程。JNI 入口检查 Godot 已连接的会话。启动后，Godot 读取状态和运行阶段，触控按键经整合到原版输入系统的虚拟手柄交给原版。停止按钮请求原版退出，Godot 保持运行并显示退出状态。

宿主使用独立应用 ID `com.hleig.godot.client.hosted`。这个阶段配置原版使用 Null Xenos，旧应用窗口与音频输出关闭。Godot 照常使用系统的原厂显卡驱动。宿主包不包含原版 Vulkan 模块。SDL3 基础库保留为旧联机代码的链接依赖，宿主选择自己的手柄驱动。原版旧启动路径仍由默认构建提供。

## 本机组装

用独立的本地 ReXGlue SDK 副本和已有的原版生成产物编译 Android ARM64 原版目标。先在 SDK 副本应用存档修复补丁，再开启 `HLEIG_GODOT_STATE_BRIDGE` 编译标题及 SDK。标题入口 `libmain.so`、`librexkernel.so` 和 `librexxam.so` 应来自同一次构建。将相同 ABI 的状态库和扩展放在 Godot 原生目录。 [SDK 存档修复补丁](../patches/rexglue-android-godot-save-writer.patch)

```powershell
$SavePatch = Join-Path $PWD 'patches/rexglue-android-godot-save-writer.patch'
git -C $HostedSdkSource apply --check $SavePatch
git -C $HostedSdkSource apply $SavePatch
.\android-app\gradlew.bat -p android-app :godot-host:assembleDebug '-PhleigGodotHost=true' '-Pandroid.useAndroidX=true' "-PhleigGodotNative=$AndroidNativeBin" "-PhleigHostedTitleNative=$HostedRuntimeDirectory"
```

宿主沿用 Android 客户端的数据查找与存档准备流程。先选已导入的数据包，再查找外部或私有目录中的 `x360rs_verified/58410A7B/default.xex`。已导入数据和现有本地授权记录沿用以前的启动模式。已有存档保存在宿主自己的 `files/user`，数据包的初始存档只在首次创建用户目录时使用。APK 只带宿主代码和库，目录和原版文件均留在本机。

原版报告 2,048 字节的写入及异步完成后，标题钩子在原版准备重开元数据时核对本次文件句柄。SDK 在 Godot 宿主进程中核对标题、用户、设备、正在提交的容器及该句柄对应的可写文件，再归还句柄。原版继续执行自己的容器关闭、同步及发布流程。

## Android 剧情播放

Godot 插件在客户端上方装载 Android 播放层。原版请求固定剧情时，Android 播放桥解析本地文件，给有效请求分配一个编号。Godot 在客户端主循环领取该请求并启动播放。启动时核对编号与当前生命周期，确保旧请求和重复派发无法启动解码。停止原版运行时会取消待处理请求和正在播放的影片。

系统 `MediaPlayer` 从已导入的数据包或宿主自己的 `files/host_movies` 读取 MP4 和同名 SRT。字幕按解码时间轴更新，以当前设备语言选轨，使用文字阴影提高可读性。自然播完和触屏跳过都会把结束状态交回原版。手柄 A 在播放层覆盖客户端时仍交给原版处理。切到后台会暂停系统播放器，返回时继续，宿主销毁时释放播放器和显示层。

触屏跳过剧情时，Android 播放层先登记当前影片的请求。原版通过宿主虚拟手柄接收 A 键，确认输入处理器已经处理按下和释放，再结束系统播放。原版随后仍处理自己的确认界面。开场影片沿用开场完成回调。

原版标题的 `Blood.bik` 按旧版规则保留在原版合成路径。Godot 菜单自己的动态背景还需接入。

## 真机证据

Adreno 610 上，Godot 附着会话、原版标题启动、Godot 显示运行中、原版读取 Start 与 A 的按下和释放、原版正常退出，以及 Godot 显示已停止，都来自同一个进程。停止时原版返回 0。入口在同一共享状态库中看到有效会话才开始启动。

平板通过原厂 `c2.qti.avc.decoder` 播放了原版请求的开场 `EaHd` 和剧情 `Comic1_1`。开场验证了自然完成和触屏跳过，原版继续执行电影完成回调。剧情触屏跳过也回传了原版，真机截图可见中文字幕和文字阴影。启动和剧情测试的日志、截图及设备恢复回执在本机的 `out/host-engine/physical-hosted-movies-1124-a`、`-b` 和 `-c`。

已导入数据包的冷启动中，原版枚举了 `SaveGame`，打开 `vt3_save.bin` 并报告读回成功。原版续玩请求 `Comic1_3` 和 `HCManual1`，随后加载 `HardwareCrack/Hack_1_3.crack` 的 10×8 棋盘。Godot 从同一进程收到第 3 代场景的实时状态。本机证据在 `out/host-engine/physical-hosted-act13-import-c`。

Godot 接管播放启动后，Adreno 610 调试包复验了 `EaHd` 自然播放结束和原版完成回调。另一次从原档继续，只用触屏跳过 `EaHd`、`Comic1_3` 和 `HCManual1`，再用屏幕 A 键执行原版确认。剧情与教程加载了字幕，原版输入处理器均在系统播放器结束前记录到 A 键的按下和释放。进入 Act 13 后由 Godot 绘出原版状态驱动的棋盘。系统硬解器为 `c2.qti.avc.decoder`。本机 `E:/CodexBuilds/HLEIG-Godot-20261124/movie-touch-confirm/verification.json` 记录调试包、请求和结果，`restoration.json` 记录安装、存档及熄屏核对。

原厂 Adreno 610 上，关闭原版 Vulkan 后，连续 8.668 秒内原版 Act 13 更新编号从 264 到 783，约 59.88 次每秒。从原版读到一次方向键输入到 Godot 收到光标由 (5, 4) 移到 (5, 5) 的快照，日志时间差为 3 毫秒。单次输入测量的起点是原版读键，终点是 Godot 收包。完整画面实显帧时间仍待验收。采样回执、截图和诊断界面的 SurfaceFlinger 数据在本机的 `out/host-engine/physical-hosted-act13-cadence-a`。

修复前的宿主在 37 个输入后进入 `State_HWCLevelComplete`，但存档管理器随后进入状态 9，进程结束后文件哈希仍与启动前一致。本机回执在 `out/host-engine/physical-hosted-act13-route-a`。

修复后，真机用同一路线确认了 25 次光标移动、8 次放置镜片和 4 次旋转。原版完成 2,048 字节写入，归还已完成的文件句柄，同步关闭并发布存档。原版成功重开刚发布的存档，随后选择 `HardwareCrack/Hack_1_5.crack`。提交后通过 ADB 停止宿主，存档和头部哈希保持一致。独立冷启动使用相同 APK，原版读回同一份存档，正常选择「继续」后再次选中 `Hack_1_5.crack`，随后正常退出。合并回执在本机 `out/host-engine/godot-act13-save-and-cold-verification.json`，两轮日志和截图分别位于 `physical-hosted-act13-writer-b` 和 `physical-hosted-act13-writer-cold-b`。

原版线程启动和输入回执位于本机的 `out/host-engine/physical-hosted-original-1124-c`。Android APK 仅用于本机调试。测试结束后平板熄屏并停止了宿主进程。
