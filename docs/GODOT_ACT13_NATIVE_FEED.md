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

### Windows 原版运行时启动与输入

Windows 通过 `-DHLEIG_GODOT_STATE_BRIDGE=ON` 构建宿主用 `ds_ignition.dll`。默认配置仍生成独立 EXE。将 DLL 和配套 SDK 库放到 Godot 项目的 `bin`，与 GDExtension 共用一份 `hleig_host_state.dll`。测试脚本先挂接状态会话，再在当前 Godot 进程的工作线程启动原版。退出时先清空输入、请求原版退出并等待线程结束，再释放 DLL 和状态会话。

```powershell
& $Godot --headless --path $StagedProject --script res://verify_windows_hosted_bootstrap.gd -- $GameRoot $ClonedUserRoot $CacheRoot $ReportPath
```

Godot 4.7.2 的本机实验运行加载了 Null GPU，原版输入驱动按序读取了 Start、A、右方向和三次松开。运行时退出状态为 0，存档副本与原检查点的两份文件 SHA-256 一致。原版发送退出通知后，Null GPU 记录了一条间接缓冲执行错误，后续需要检查退出阶段剩余的命令。三个现有 Windows 场景测试通过，Android ARM64 重新编译了本轮改动的两个原版源文件。回执位于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/windows-hosted-bootstrap/verification.json`。

### Windows 实时棋盘

Windows 宿主构建复用现有原版场景观察器，使用同一 ABI 发布棋盘、相机、双路光束、光标和工具槽。Android 的队列与绘制命令探针继续单独编译。Windows 保留手柄、键盘和鼠标经过 Godot 转交原版输入的入口。用含现有场景资源和上述 DLL 的项目运行以下命令，`$ClonedUserRoot` 指向独立的检查点副本。

```powershell
& $Godot --path $StagedProject -- --windows-live $GameRoot $ClonedUserRoot $CacheRoot
```

同进程无窗口实测采到 300 份带相机的原版快照。逻辑步从 260 走到 560，耗时 5.001 秒，采样中有一次跳过单个逻辑步。45 份快照的双路光束与同世代、同场景、同逻辑步的原版观察器日志逐字节一致。

Windows OpenGL Compatibility 可见窗口实测通过。通过 Godot 手柄事件移动光标，测到从 `(5,4)` 到 `(7,3)` 的变化，坐标从零计数。Godot 同时绘出了棋盘几何、光束和工具栏。Windows 实时绘制数据仍需覆盖动态粒子、星芒和扫描相位。本轮状态包、窗口截图、日志和复验脚本保存在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/windows-live-state`。三个 Windows 场景测试通过，三个改动的 C++ 编译单元通过 Android ARM64 编译。

另一轮可见窗口运行确认了全部 37 步操作。原版在第 1128 步确认两个接收器都已激活，Godot 先呈现保留的第 1127 步最终帧，再处理退场。这一轮在结算 4 秒后退出，磁盘存档仍和初始副本一致。PresentMon 采集报告 ETW 事件丢失，且没有产出帧时间 CSV，实显帧率继续验收。复验回执为同目录的 `windows-live-verification.json`。

### Windows 原版存档与冷启动

使用现有 Windows SDK 模块再次完成同一组 37 步。设置 `HLEIG_SAVE_TRACE=1` 后，宿主记录原版 2,048 字节写入的成功回执，以及原版重新打开元数据的调用。等到 `vt3_save.bin` 和 `SaveGame.header` 的 SHA-256 都更新并稳定一秒后再请求退出。两份文件在本轮结果画面后约 6.4 秒写齐。

将写完的用户目录复制到独立路径并冷启动了新的 Godot 进程。原版打开 `savedrive:\vt3_save.bin`，读取返回成功并加载 `HardwareCrack\Hack_1_5.crack`。新进程退出后，两份文件的 SHA-256 与通关后存档一致，原始检查点也保持原来的 SHA-256。Windows 探针只观察存档流程。现有 Windows XAM 和 kernel 模块的 SHA-256 与上一轮实时棋盘包一致。两次进程、存档散列和原版日志的回执位于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/windows-save-acceptance/windows-save-verification.json`。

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

## 同帧的原版绘制输入

现有上部绘制输入和旧版上下两段的像素回读来自不同的原版进程。帧号恰巧相同，仍需重新采集。诊断补丁以原版 Android 源码归档 `out/performance-reset-20261121/android-board-segment2-tile-inputs-v2/src` 为基线，沿用该归档的 NDK 编译和链接记录。它只在原版诊断进程同时设置 `debug.hleig.board_paired_input_capture=1`、棋盘种子采集模式 2 和双段回放模式 1 时采集。 [Android 诊断补丁](../patches/rexglue-android-act13-paired-input-capture.patch)

原版 Vulkan 继续绘制两段。两个提交和原版普通 resolve 退役后，一次写出包含两段的 `HPD1`。每笔绘制保留原版物理 viewport、scissor、着色器顺序、输入字节和读取失败原因。下部原版局部行 `[16, 368)` 对应输出行 `[368, 720)`。文件跳过每段用于建立像素回读的种子绘制。先用旧仓库的 `android-wide-strip-verifier/verify-wide-parity.py` 核验同轮原版像素，再检查新文件是否与该回执指向同一进程、帧和提交。

```powershell
python tools/verify_act13_paired_draw_inputs.py $PairedDrawCapture --parity $WideParityReport --analyze-mesh-inputs
```

Adreno 610 真机重新进入 Act 13 后，进程 11277 的第 545 帧在提交 4101 和 4102 中分别退役。上下两段含种子各 351 笔绘制。两段共 921,600 个原版像素的颜色、深度和模板值均与独立原版回读一致。每段 339 笔成功读到输入，另 11 笔未能读取原始输入。339 对成功记录的纹理 fetch 描述符相同，其中 275 对确认顶点和索引流逐字节相同，可以复用网格缓冲。两段仍需各自的视口、裁剪和绘制状态。

原始证据和重放工具留在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-paired-capture`。真机目录 `physical-paired` 含 `paired-verification.json`、`wide-parity.json`、原始文件和恢复回执。测试后原诊断 APK、六份存档及调试属性均通过恢复核对，平板已熄屏。本次取得完整的原版校准参考，Godot 的完整场景呈现与稳定 30 FPS 仍待测量。

## Godot 上下两段合成

由相同的 `HPD1` 和原版像素回执导出本地网格及纹理。导入时用每笔原版 Vulkan 视口与着色器 NDC 参数计算局部窗口坐标，对照原版带 2 像素保护边的裁剪矩形后，再转换到同一个 1280×720 视口。下半屏保留原版裁剪线。网格缓冲按本机素材中的原始顶点、索引和已解码 UV 复用。每段独立保留绘制变换和纹理绑定。两份清单均绑定同一 `HPD1` 哈希及提交编号。

```powershell
python tools/export_act13_host_geometry.py $TitleRoot $PairedDrawCapture $LocalGeometry --paired-parity $WideParityReport
python tools/export_act13_host_textures.py $TitleRoot $PairedDrawCapture $LocalTextures --paired-parity $WideParityReport
```

将两份导出内容合到一个本地目录，用上文的摄像机与 `hleigAct13SceneCapture` 组装宿主。第 545 帧共 550 笔绘制与本机素材字节及原版裁剪边界匹配，合为 79 个网格资源。Windows 和 Adreno 610 都在一次离屏绘制内呈现了可验证基础贴图的上部 67 笔、下部 49 笔，17 个网格在两段间共用。Android 真机确认了原版的前 12 个输入，包括放置和旋转镜片，两束光随原版逻辑更新。三个稳定状态逐段与 Windows 的同一 Godot 导入合成对照，每段有至少 99.99% 的采样像素在 5 个色阶范围内，p95 通道误差均为 0。

在这次基础贴图和实时光路负载下，SurfaceFlinger 的 1,375 个相邻实显间隔覆盖 15.31 秒，约 89.79 FPS，p99 为 11.19 ms。原版逻辑约每秒 60 步。截图中仍能看见缺失的棋盘区域。动态镜片外观、原版混合和辉光、HUD、结算以及完整场景的 30 FPS 尚未验收。

本机证据位于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-paired-import`。其中 `paired-windows.json` 为 PC 投影回执，`physical-composition.json` 为双端像素、实时光路和实显统计，`physical-hosted-act13-paired-import/verification.json` 为 Android 路线回执。宿主和原版 APK、宿主原存档均已核对，平板已熄屏。旧版仅含上部的校准包用新脚本重跑后，输出图像 SHA-256 与原回执一致。

## 同步棋盘状态与原版通关

原版在每次有效逻辑更新中同时发布两束光、光标、库存和 10×8 棋盘。棋盘按行排列，单元格身份由会话、场景世代和格坐标组成。镜片保留原版当前角、目标角、动画标记和所有者。接收器保留原版激活状态。旧原生读取接口仍返回 1,296 字节。新接口在棋盘有效时返回 2,592 字节，暂停、退役和关闭时清除棋盘数据。Windows GDExtension 使用 148 条既有光路记录复核旧格式，并验证了棋盘读回、暂停恢复和退役后拒绝旧包。

Adreno 610 真机复跑了已有的 37 个输入。Godot 收到 `(7,4)` 的镜片以 45° 放置，随后读到 27 个处于旋转中的角度样本，最终停在 135°。接收器 `(1,7)` 在逻辑步 2388 激活，`(3,3)` 在 3667 激活。最后一次棋盘更新显示两个接收器同时激活。原版完成事件 26 触发后，Godot 在同一进程的日志中相隔 5 毫秒收到通关状态。

原版随后完成 2,048 字节写入、同步关闭并重开存档。独立冷启动读取相同存档并继续到 `HardwareCrack/Hack_1_5.crack`。两轮原版进程都正常退出。包含双段基础贴图和实时光路的诊断画面在 50.15 秒的 SurfaceFlinger 有效采样中约为 89.78 FPS，p99 为 11.19 ms，原版逻辑约 60 步每秒。

取证、复跑脚本和验证回执保存在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-board`。其中 `live-board-verification.json` 记录棋盘及完成事件，`godot-act13-save-and-cold-verification.json` 记录原版存档链，`desktop-board-verification.json` 记录 Windows 接口复核。测试后已恢复宿主 APK 和原存档并确认平板熄屏。动态镜片网格、接收器亮起材质和原版 HUD 仍待绑定到新状态，完整场景的 30 FPS 仍待验收。

## 同一进程采集镜片姿态

在既有双段输入诊断补丁上应用重采集补丁。原版观察脚本先核对场景身份和光标，随后读取镜片格的原版类型、所有者、当前角、目标角和动画标志。每个稳定姿态用递增的 `debug.hleig.board_paired_input_capture` 请求采集，原版逻辑继续执行。诊断采集器进入后续帧且此前实际记录的提交均退役后，才复用种子缓冲。每个 `HPD1` 仍需两段与原版普通 resolve 一起完成，并单独核验同帧的颜色、深度和模板。 [重采集补丁](../patches/rexglue-android-act13-paired-input-rearm.patch)

真机诊断的第一轮确认了光标从 `(5,4)` 到 `(7,4)`，随后原版第 575 帧只完成上段读回。采集器拒绝写出缺少下段和普通 resolve 的成对证据。设备已回到原诊断 APK、原存档和默认调试属性。

复测将光标保持在 `(5,4)`。在同一原版进程中取得空格、45° 和 135° 的第 553、604、631 帧。三帧分别通过原版 Vulkan 双段读回的颜色、深度和模板验证。45° 姿态经历两次下段缺失后成功重采。相邻格 `(5,5)` 已确认原版放置成功，但双段取证未完成。

本地 `HardwareCrackSet.zif` 列出了中性、红色和绿色镜片的网格节点。用空格帧排除已有绘制后，45° 和 135° 两帧找到五条共同随镜片转动的原版网格流。五条网格在上下两段的顶点、索引和纹理描述符均通过对应核验。它们绕原版世界 Z 轴共用旋转中心。用 45° 的网格和该旋转中心预测 135° 的原版顶点投影，最大差值低于 0.00007 像素。两种姿态导出的网格库 SHA-256 一致，Windows Godot 已加载并校验库中 86 条原版网格流。

本机目录 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-mirror-capture` 保留诊断构建、真机日志、原版资源索引与本地导入文件。`physical-mirror-third/mirror-capture-verification.json` 记录逐帧验证，`mirror-motion-verification.json` 记录旋转和中心拟合，`mirror-import-bindings.json` 记录网格与纹理对应。设备已恢复原 APK、六份存档和调试属性，并确认熄屏。其他格的位移校准和 Godot 实时呈现仍待验证。

## 原版镜片的实时绘制

`tools/export_act13_host_mirror.py` 从本机原版数据、上述三帧的核验目录、同源相机和已确认的基础贴图目录导出 `mirror/`。将它放入 `hleigAct13SceneCapture` 指向的双段导入目录。导出核对 33 个原版阻挡格的位移，得到世界格距 `(5.545887, -5.545884)`。五条网格流共用同一个相机，45° 和 135° 两个姿态在两段内的顶点投影与原版记录相差不到 0.00007 源像素。该差值衡量顶点投影。

Godot 将五种网格与两张原版基础贴图绑定到五个实例批次。每个玩家 0 镜片的格坐标和当前角来自原版同一逻辑步，镜片姿态变化时刷新棋盘视口。Windows 图形验证确认放置、旋转和退役后清除。Adreno 610 的三张稳定帧与 Windows 用相同姿态得到的 Godot 合成画面对齐后，镜片变化区域至少 99.96% 的抽样像素在每通道 5 个色阶内，p95 差 1 个色阶。

Adreno 610 真机的 37 个原版输入中，118 次 Godot 镜片绘制回执逐条匹配原版逻辑步与姿态。同场最多 8 个镜片，格 `(7,4)` 从 45° 连续旋到 135°，显示了 27 个中间姿态。SurfaceFlinger 的 4,514 个相邻实显间隔覆盖 50.28 秒，约 89.78 FPS，p99 为 11.18 ms。旋转期间相邻逻辑步的 100 个 Godot 绘制回执间隔 p99 为 23 ms。原版逻辑约每秒 60 步。原版 Vulkan 模块未进入该宿主包。

两组接收器由原版激活，原版完成 Act 13 并提交 2,048 字节存档，独立冷启动读回同一存档并续到 `Hack_1_5.crack`。本机回执、脚本和图像在 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-dynamic-mirror`，见 `mirror-presentation-verification.json`、`godot-act13-save-and-cold-verification.json` 和 `device-restoration.json`。已恢复设备上的宿主 APK 和存档，确认熄屏。原版完整材质、辉光、接收器外观、HUD 和结算画面仍待接入，这些性能数据对应当前实装的棋盘负载。

同一代码用 `:godot-host:assembleDebug` 重新构建后，真机复跑也确认了 37 个输入和 111 次匹配原版逻辑步的镜片姿态。三张稳定画面的镜片像素对比结果相同。SurfaceFlinger 记录 4,506 个实显间隔，实显约 89.78 FPS，p99 为 11.18 ms。旋转中相邻逻辑步的绘制回执 p99 为 33.14 ms。Gradle 构建的单独测试回执存放在上述目录的 `gradle-physical`。

## 原版环境背景合成

Act 13 的原版环境在两段棋盘前景绘制之前已经分离。取证目录 `HLEIG-Xbox360/out/performance-reset-20261121/android-act13-background-strips-physical-1124` 中的 `original-backdrop.png` 由原厂 Adreno 610 第 550 帧的两段原版读回组成。对应的 `verified-backdrop-strips.json` 记录提交 4135 和 4136，以及 1280×720 图像的 SHA-256。

将该图像及取证清单放入本机 `hleigAct13SceneCapture` 目录，清单命名为 `backdrop-manifest.json`。Godot 核对摘要和尺寸后，以单张纹理合成在棋盘视口下方，跟随棋盘显示、暂停隐藏和退役。Windows 实际 OpenGL 渲染中，843,331 个未被棋盘遮挡的像素逐通道匹配原版背景，已经导入的 78,269 个不透明前景像素也保持一致。隐藏棋盘后两个图层均清除。

接收器采集另跑了原版路线。第 22 个确认输入后，原版仍报告两边未激活。9 次采集都录到上半段，下半段进入新的 GPU 帧编号，触发原有配对保护。下一轮应从最终棋盘合成追溯它实际采样的两个 resolve，再将原版逻辑激活位与原版像素对应。原版包、测试属性与六份档案哈希已核对恢复。

在 Adreno 610 的 Gradle 调试包中，三张实时镜片状态不同的截图各抽样 204,160 个环境像素。按真机视口对齐后均逐通道匹配原版背景。37 个原版输入覆盖 4,516 个 SurfaceFlinger 相邻实显间隔，约 89.78 FPS，p99 为 11.20 ms。原版逻辑约每秒 60 步。采样负载包括原版环境、当前导入的棋盘前景、实时镜片和光路校准层。通关后原版完成 2,048 字节写入、关闭并重新打开存档。独立冷启动读回同一存档与头部，并续到 `Hack_1_5.crack`。测试后已恢复宿主应用、原档并熄屏。

桌面回执保存在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-receivers/desktop-backdrop-verification.json`，Android 回执在同一目录的 `hosted-backdrop`。原版接收器采集边界记录在 `physical-receivers/receiver-capture-boundary.json`。棋盘柜、接收器亮起材质、原版 HUD 和结算画面仍需继续验证。

## 双端复验原版最终合成

接收器取证改在原版最终合成绘制处读回。每次请求保存该绘制实际采样的五张原版纹理、顶点与像素常量，并等待原版输出 resolve 的提交退役。这样可以直接以最终合成的输入和输出做对照。原版同一进程与场景采得红灯熄灭／亮起的第 788／837 帧、绿灯熄灭／亮起的第 1007／1059 帧。每次采集前后的原版逻辑样本都确认同一个接收器状态。采完红灯后转开一面镜片，再运行绿灯路线，使两种亮起状态可以各自稳定呈现。

`tools/export_act13_compositor_capture.py` 解码原版纹理及采样坐标。Godot 着色器用相同的线性夹边采样、辉光半像素偏移、色调和畸变权重。四帧的畸变遮罩为零且色调系数满足等价条件，实际走棋盘加三张辉光纹理的简化计算。保留畸变与加权色调的分支，并用独立标量计算复验。

```powershell
python -B tools/export_act13_compositor_capture.py $OriginalCapture $LocalFixture
& $Godot --path projects/ds_ignition/host-engine/godot --rendering-method gl_compatibility `
    --script res://act13_composition_replay.gd -- "$LocalFixture/composition.json" $GodotOutput
```

Windows OpenGL 与原厂 Adreno 610 的 Godot OpenGL ES 对相同输入渲染，四帧各比较 921,600 个 RGBA 像素。两端八次比较的最大通道差均为 1。窗口内红、绿接收器点亮前后的棋盘输入像素均有变化，三张辉光纹理也都有变化。原始读回、场景回执、Windows 与 Android 像素对照和安装还原回执保存在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-receiver-composition`，见 `godot-compositor-cross-platform.json`。原版应用、六份原档与调试属性已恢复，独立 Godot 复验包已卸载，设备已熄屏。

这组证据覆盖最终合成。接收器亮起的实时绘制及三层辉光的生成仍需绑定到原版状态，完整画面的 30 FPS 仍需以实战验收。

## 实时光路驱动三层辉光

原厂 Adreno 610 在原版第 557 帧的提交 4177 记录了两次降采样。两笔像素着色器均为 `404BA1D40DB021F9`。第一笔读取最终合成槽 2 的 640×360 纹理并写入槽 3，第二笔读取槽 3 并写入 160×90 的槽 4。两笔 resolve 都先于同次提交的最终合成取样。 [原版采集补丁](../patches/rexglue-android-act13-bloom-trace.patch)

两次降采样都在每隔一个输入像素的中心取样，使用 `[1,4,6,4,1]` 的两个轴权重，归一化除数为 224。Godot 用双线性取样将每轴相邻两对合并，每个输出像素用 9 次纹理取样。5 帧原版输入共 360,000 个中、粗层像素，Windows 实际 GPU 与原版读回逐通道比较的最大差值为 1。原版采集范围与字段对应见本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-emission/verified-kernel/native-bloom-verification.json`。

`tools/export_act13_beam_calibration.py` 从红、绿原版亮起帧及各自对应的原版光路中，取远离发射器、镜片和接收器的直线段，计算最细层的发光颜色和线宽。最初的记录读到绿色、红色峰值 RGB 分别为 `[0,107,0]` 与 `[156,0,0]`。第 2 版清单按下文的余辉分析扣除历史光晕。将导出的 `bloom-manifest.json` 放在本机 `hleigAct13SceneCapture` 目录。Godot 用已校准的最终合成将三层辉光加到当前原版背景和棋盘前景，暂停和退役时随棋盘隐藏。

Android Gradle 调试包在原厂 Adreno 610 上确认了 37 个原版动作及通关写盘。独立冷启动读回同一份存档并续到 `Hack_1_5.crack`。Windows 按真机记录的镜片姿态和同场景光路重放三张截图，分别对应绿色 1、2、3 段光路。辉光区域的通道差 p95 均为 1，至少 99.99% 的抽样像素在 5 个色阶内。SurfaceFlinger 的 4,521 个相邻间隔覆盖约 50.35 秒，实显 89.78 FPS，p99 为 11.18 ms。原版逻辑约每秒 60 步。宿主 APK 不含原版 Vulkan 模块，测试后原 APK、原档与调试属性已恢复，平板熄屏。

同次实战回执在 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-emission/physical-hosted`。当前最细层覆盖根据原版直线段校准的光束。接收器发光网格、反射点与柜体上的局部受光、HUD 和结算画面仍需加入。完整画质的像素与 30 FPS 验收继续进行。

## 接收器点亮时的原版绘制状态

Android 原版诊断构建只在四个明确的采集请求下记录两只接收器附近的原版索引绘制。记录含原版帧号、提交、顶点与像素着色器 ID、常量、纹理、混合状态、顶点和索引流。诊断补丁接在本机 `act13-mirror-capture` 的原版源文件之后，与最终合成回读一起构建。 [接收器绘制采集补丁](../patches/rexglue-android-act13-receiver-draw-trace.patch)

原厂 Adreno 610 同一进程复跑 Act 13。红色接收器熄灭／点亮对应第 787／834 帧，绿色对应第 1005／1057 帧。每次最终合成前后的原版逻辑都报告相同的激活状态。每张最终合成帧当帧分别找到了红色接收器 9 笔、绿色接收器 8 笔可与原版网格数据及投影匹配的可见绘制。接收器附近会重复使用部分原版网格，核验保留了全部吻合的素材偏移。

两种颜色均保留原来的网格、世界矩阵和贴图绑定。使用像素着色器 `FE1E14FF2D84C42B` 的那一笔绘制有一处共通的原版常量变化，从 `1.0` 变为 `-0.96`。原始档、同帧投影核验和设备恢复回执保存在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-receiver-live`，见 `native-receiver-mesh-states.json` 与 `physical-receiver-draws/restoration.json`。已恢复原版 APK、六份存档和调试属性，平板已熄屏。

## 实时接收器中央网格

从原厂 Adreno 610 的原版着色器缓存按 XXH3 摘要找到了该笔绘制的微码。顶点程序 `643C797969A0918E` 用 `c9.z` 改变纵向纹理坐标。红、绿各自的亮起和熄灭区间连续三帧都符合该切换。两块中央网格的顶点颜色均为白色，原版材质常量在参考帧关闭雾混合，网格使用各自的原版 BC1 纹理和三线性采样。

`tools/export_act13_receiver_optics.py` 使用棋盘参考帧 545 的原版绘制输入，核对对应网格、索引、材质常量和采样状态。导出保留红、绿各自从 256×128 到 1×1 的九级原版纹理。九级中最后六级来自原版打包尾部。将导出目录放入 `hleigAct13SceneCapture` 下的 `receivers`。

```powershell
python -B tools/export_act13_receiver_optics.py $OriginalTitle $PairedFrame545 $BoardGeometryManifest $ReceiverDrawStateReceipt $ReceiverOutput
```

Godot 使用原版格 33 和 71 的激活位切换纵向纹理坐标，按原棋盘两个条带投影，并在接收器状态变化时重绘。Windows 验证了初始、分别点亮和退役清除。点亮只改变各自中央网格内的像素，红色 197 个、绿色 177 个。使用四帧各自的原版投影与原版合成输入比对时，当前单笔网格与最终接收器区域仍有明显色差。后续需验证柜体受光、环形材质及其绘制顺序，再对完整接收器做像素验收。本机回执为 `act13-receiver-live/desktop-optics-r1/geometry-and-state-verification.json` 和 `same-frame-optics-comparison.json`。

原厂 Adreno 610 复跑 37 个原版输入。Godot 在同一原版逻辑步确认了红灯变亮。原版通关、持久化写入 2,048 字节、独立冷启动读回同一存档并续到 `Hack_1_5.crack`。SurfaceFlinger 留存的 4,520 个相邻实显间隔合计覆盖 50.34 秒，实显约 89.78 FPS，p99 为 11.18 ms，原版逻辑约每秒 60 步。这些数据对应当前已接入的棋盘层。本机证据在 `act13-receiver-live/hosted-optics-r1` 的 `receiver-optics-route-verification.json` 及 `godot-act13-save-and-cold-verification.json`。

同一 APK 另跑了有一次反向旋转的 38 个输入。Godot 输出的四次接收器状态都对应原版同一逻辑步。原版在步 2984 只点亮红灯，步 3124 熄灭红灯，步 4763 只点亮绿灯。两种稳定亮起状态都有真机截图，原档哈希保持一致。测试结束后恢复了设备上的 APK 和存档并确认熄屏。本机证据在 `act13-receiver-live/held-optics-r2/held-optics-verification.json` 和 `held-optics-roi.jpg`。

## 通关前的最终棋盘帧

原版在棋盘更新函数返回前发出通关事件。真机采样确认两个接收器已亮起，原版在这一步没有重新追踪光路。状态桥同场景同所有者核对完成事件与最后一份完整棋盘，并要求原版步号相同或相邻、两个接收器已亮起。接口按序保留最后一张原版棋盘和原版退场事件。Godot 收到最终棋盘后等待绘制完成回调，然后处理退场。原版存档流程照常执行。

原厂 Adreno 610 的 37 输入复跑中，两个接收器在第 4962 步出图，原版在第 4963 步发出通关事件。Godot 在原版第 4962 步的棋盘完成绘制回调后处理第 4963 步的退场。Windows 原生接口复验覆盖读取延迟、连续两代场景的最终帧与退场顺序、旧场景更新拒绝及会话清理。本机回执在 `act13-terminal-frame-r2/completion-stream-verification.txt`。

同一 Android 调试包完成了原版 2,048 字节写入和存档发布。独立冷启动读取同一存档，再次选择 `HardwareCrack/Hack_1_5.crack`。当前棋盘层的 SurfaceFlinger 4,518 个实显间隔覆盖 50.32 秒，约 89.78 FPS，p99 为 11.18 ms，原版逻辑约每秒 60 步。实际出图、写盘和设备复原回执见同目录下的 `terminal-frame-verification.json`、`godot-act13-save-and-cold-verification.json` 和 `device-restoration.json`。

```powershell
python -B tools/verify_act13_completion_stream.py $WindowsHostStateDll --trace $AndroidCompletionLog
```

## 原版 HUD 绘制来源

第 787 帧的原版棋盘颜色输入已经包含左侧三格工具栏、数字和按钮图标。用参考帧 545 与三次镜片采样的左右边界筛选，每帧得到 70 笔工具栏区域候选绘制，可从原版 FORE 包匹配网格。该区域出现三种像素程序。纹理像素程序 `DA0D1321EB8A6776` 在三格位置各有一笔绘制。第一格的网格在首次放置镜片前后发生变化，另外两格保持一致。原版顶点程序和三个像素程序已从实际着色器缓存按摘要取出。本机证据在 `act13-terminal-frame/hud-native-passes.jpg`、`hud-candidate-draws.json`、`hud-disasm`。完整 HUD 呈现还需核对混合状态、纹理和其余数字的对应关系。

## 同步三格工具栏与库存

原厂 Adreno 610 的原版渲染复跑保留了第 558、609、673、706 帧的颜色输入和同帧绘制记录。第一格依次为 8、7、6、5，另外两格都是 0。14 笔面板绘制使用源 Alpha 加权后与目标相加，3 笔数字使用源 Alpha 混合。每格原版的 0 到 9 共用对应四边形和原版字形图集，只改变 UV 偏移。导入保留原版矩阵、绘制顺序、分段裁剪和五张 BC3 图集的完整 mip 链。

Godot 使用玩家一的原版棋盘事件更新库存。仅当三个数字之一变化时重绘 163 × 388 的工具栏区域，再与棋盘和光路合成。Windows 的 Compatibility 渲染器实际绘出了 8、7、6、5、4、0。相邻库存状态的像素变化集中在第一格数字周围。与同库存的原版采样帧相比，四组完整面板区域的逐像素最大通道差 p95 为 123 至 158，量程为 0 至 255。工具模型、槽位光效和其他 HUD 部件仍待校准。

原厂 Adreno 610 使用原版 Null Xenos 跑完 37 次输入。工具栏出图记录复现原版库存从 0 递增到 8，再随 8 次放置回到 0。SurfaceFlinger 的 4,516 个实显间隔覆盖 50.30 秒，约 89.78 FPS，p99 为 11.19 ms。原版逻辑约每秒 60 步。两个接收器点亮的第 4888 步先出图，随后才处理原版第 4889 步退场。原版成功发布 2,048 字节存档，独立冷启动读回同一份存档并进入 `HardwareCrack/Hack_1_5.crack`。两次原版进程均正常退出。测试结束已恢复原安装和用户存档，确认平板熄屏。

在同一原版绘制诊断基线应用 `patches/rexglue-android-act13-hud-tool-draws.patch` 后，可用原版数据和四份同帧采样重建工具栏。以下命令使用本机导入素材，不需要把原版图集提交到仓库。

```powershell
python -B tools/decode_act13_hud_draws.py $TitleRoot $NativeHudCapture $HudDrawStates
python -B tools/export_act13_hud_tools.py $TitleRoot $BoardGeometryManifest $HudDrawStates $FreshHudOutput
```

重建的七个文件和真机包使用的导入文件逐字节相同。原版采样、桌面像素对照与生成清单位于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-hud`，真机出图、存档和恢复回执位于其 `hosted-hud-r1` 目录下的 `hud-route-verification.json`、`godot-act13-save-and-cold-verification.json` 和 `device-restoration.json`。

## 三格道具图像和阴影

原厂 Adreno 610 的原版第 546、598、660、693 帧确认了三格道具、槽位阴影及跨分段裁剪，共 11 笔。三个看似立体的道具来自各自的原版 BC3 贴图。Godot 用原版四边形、完整 mip 链和源 Alpha 混合绘出这批图像，并使用原版法线、方向光、点光、亮度和透明度。工具栏区域为 174 × 390，随库存变化重绘。旧版 17 笔清单仍可读取。

Windows 逐一使用四份原版采样的同帧相机姿态做像素校准。逐像素取 RGB 最大绝对差后，镜片区域平均差从 54.1 至 58.2 降到 34.7 至 38.5。整块工具栏平均差从 54.8 至 57.1 降到 52.4 至 54.6。四份原版采样中道具模型矩阵一致，同帧可以用一套共同相机矩阵解释八笔上段绘制，投影范围随原版相机最多移动 18 像素。当前真机绘制仍使用第 546 帧的相机姿态。背景遮蔽、扫描线动画和侧边辉光已定位到原版绘制，仍需接入原版相机和动画状态后复验。

Android 真机加载了 28 笔工具栏绘制和 10 张原版图集，使用原版 Null Xenos 跑完 37 次输入。4,519 个 SurfaceFlinger 实显间隔覆盖 50.33 秒，实显约 89.78 FPS，p99 为 11.18 ms，原版逻辑约每秒 60 步。两个接收器已亮的第 4926 步完成出图，再处理第 4927 步退场。原版完成 2,048 字节写入并发布存档，独立冷启动读回同一份存档并再次选择 `HardwareCrack/Hack_1_5.crack`。测试后恢复了 APK 和用户存档，确认平板熄屏及游戏进程已退出。

在工具栏诊断补丁之后应用 `patches/rexglue-android-act13-hud-optics.patch`。扩展采样使用 `tools/decode_act13_hud_draws.py` 的 `--optics` 选项，再用现有导出命令重建 28 笔工具栏。原版采样、像素对照 `same-camera-pixel-verification.json`、相机拟合和扫描线参数样本归档在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-hud-optics`。真机帧时间、存档及设备恢复回执位于其 `hosted-optics` 目录。

## 柜体原版相机与扫描线采样

原厂 Adreno 610 的 Godot 宿主通过 Null Xenos 在 CPU 侧读取原版柜体对应的顶点着色器寄存器。900 条采样的柜体模型矩阵和 UV 系数逐项等于原版第 546 帧的同一绘制，覆盖 359 份相机矩阵、402 种遮罩位移和 826 种扫描线位移。其中 167 份相机矩阵与第 546 帧逐值相同。采样钩子只读寄存器，原版绘制和拷贝仍由 Null Xenos 跳过。诊断包完成 37 次操作、写档和冷启动。实测 50.28 秒约 89.78 FPS，p99 为 11.18 ms。这一帧率对应真机采样包中的当前客户端画面。

Windows Godot 用前述原版输入重放柜体边轨、带顶点 Alpha 的遮蔽层和双纹理扫描线。接入柜体后，第 546 帧柜体区域逐像素取 RGB 最大绝对差的平均值从 41.1 降到 20.8，p95 从 121 降到 82。两份相机矩阵相同、扫描线参数不同的真机样本重放后，柜体区域有 21,409 个像素发生超过两级的变化。当前完成的是原版寄存器采样和桌面回放。客户端还需将采样与同一玩法更新绑定，并处理刻度和辉光，才能做整屏真机像素验收。

Android 采样补丁为 `patches/rexglue-android-act13-null-cabinet-probe.patch`，由 `debug.hleig.hwc_null_camera=1` 临时启用。结束后恢复调试属性、APK 与用户存档。原版采样和证据在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-cabinet`。

```powershell
python -B tools/export_act13_cabinet_calibration.py $TitleRoot $NativeLedger $NativeFrame $CabinetOutput
python -B tools/verify_act13_null_cabinet.py "$CabinetOutput/cabinet.json" $AndroidLog $SampleReport --replay $ReplayJson
& $Godot --path projects/ds_ignition/host-engine/godot --rendering-method gl_compatibility --script res://verify_act13_cabinet_calibration.gd -- $CabinetOutput $BackdropPng $RenderOutput $ReplayJson $HudOutput
```

## 原版相机随同一棋盘更新发布

原版 CPU 绘制代码在图形全局块 `0x8315AD90` 的 `+0x120` 和 `+0x160` 保存视图与投影矩阵。玩法更新线程采集 592 份样本。在与 Null Xenos 柜体绘制重叠的 115 份样本中，两矩阵相乘可匹配附近的原版绘制相机，最大系数差为 0.00001439。这次比对确认了内存来源。相机与棋盘的精确更新身份由新的状态包保证。

Android 原版宿主在棋盘更新的发布边界连续读两次矩阵，检查读数一致，并在读取前后核对原版逻辑步。有效相机随棋盘、光路和库存通过 schema 3 一次发布。原有 schema 1 和 2 读者仍可使用。含相机的最终棋盘在退场事件前保留。Windows 原生接口复验了 3 种包长、旧读者、无效相机拒绝、最终帧及随后场景的相机隔离。Windows Godot 用 4 份原版逻辑步样本核对了矩阵方向和投影坐标。

Adreno 610 实机在原厂驱动与原版 Null Xenos 下核对了 37 次操作。Godot 日志中的 121 条棋盘变化记录均含同包相机，共 14 种姿态。第 4943 步保留相机和两个已点亮的接收器并完成出图，随后处理第 4944 步退场。4,519 个 SurfaceFlinger 实显间隔覆盖 50.33 秒，当前画面约 89.78 FPS，帧时间 p99 为 11.20 ms，原版逻辑约每秒 60 步。首次退出检查早于 Android 进程停止。恢复测试环境后，用同一 APK 和哈希一致的写后存档单独复验冷启动，原版读档并进入 `HardwareCrack/Hack_1_5.crack`。设备最终已恢复原安装、用户存档及调试属性，游戏进程退出并熄屏。

四份原版样本的上下两段都符合相同的半像素修正。在 1280 × 720 的完整画面裁剪坐标系中，`clip.x += clip.w / 1280`，`clip.y -= clip.w / 720`。与采样矩阵的最大系数误差约为 0.00000011，细节见 `raw-camera-to-full-surface.json`。

该轮画面仍采用已有的校准姿态。原版矩阵诊断、原始日志和复验回执位于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-camera-binding`。

```powershell
python -B tools/verify_act13_camera_feed.py $WindowsHostStateDll --source-trace $OriginalCameraProbeLog --trace $HostedCameraFeedLog
```

## Act 13 实时相机进入 Godot 渲染

Godot 在处理同一份棋盘事件时，把原版相机用于光路投影，并更新棋盘、镜片、接收器和工具栏共享的裁剪空间变换。没有随步相机数据时回到校准姿态。校准文件记录各分层清单的哈希，加载失败时保持原有呈现路径。

原版第 545 帧上下段的输入确认了 98 笔独立棋盘绘制。相同网格、索引、纹理、绘制状态和对应相机的上下段复用同一次全幅绘制，棋盘提交由 116 减至 98。工具栏及接收器仍以原版校准坐标应用段边界，实时姿态变化时两段交界随几何一起移动。工具栏的局部视口范围由 14 份真实相机姿态校准，混合时使用同次渲染的棋盘。静态柜体背景仍采用原版截图。扫描线还需要绑定连续的原版参数，整屏逐像素验收仍待完成。

```powershell
python -B tools/export_act13_camera_reference.py $SceneCapture $PairedNativeDraws $WideParityJson $HudCabinetJson $HostedBoardCameraLog
```

上述命令生成 `camera-reference.json`，Android 打包沿用 `-PhleigAct13SceneCapture`。Windows OpenGL Compatibility 用真实相机输入验证了棋盘和工具栏像素随姿态变化，以及 schema 2 回到校准姿态。Windows 探针还通过跨视口颜色采样核对了棋盘在工具栏裁切区域内的合成坐标。样本与命令输出归档在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-reprojection`。

Adreno 610 原厂驱动关闭 Null Xenos 柜体诊断后，37 次操作完成通关和写档。第 5015 步完成出图，再处理第 5016 步退场。SurfaceFlinger 的 4,516 个间隔覆盖 50.30 秒，实显约 89.78 FPS，p99 帧时间 11.20 ms。原版每秒约 60 个逻辑步。25 次方向输入从原版读取到 Godot 光标变化的 p50 为 8 ms，p95 为 11 ms。两次冷启动都读回同一写后存档并请求 `HardwareCrack/Hack_1_5.crack`，关闭时在原版 `XamInputGetState` 的线程停止路径中止。设备已恢复原安装、用户存档和调试属性，进程已退出并熄屏。

## 棋盘线路和道具扫描线

棋盘采用原版的四笔全幅绘制，分别恢复暗色网格、外壳、下沿和 PCB。其网格、索引、UV、分段投影和贴图均来自原版第 545 帧及本地资源包。原版 PCB 线路纹理随棋盘投影移动。当前材质使用原版底色、定向光和高光贴图，环境反射仍使用固定强度。

道具区将原版导轨、遮罩和双纹理扫描线放回工具栏合成视口。Android 的 Null Xenos 以原版着色器身份和索引数识别该笔绘制，从两个寄存器读取遮罩横向相位和扫描线纵向相位，再交给 Godot。旧 GPU 绘制和交换仍由 Null Xenos 跳过。Windows OpenGL Compatibility 的实画测试固定棋盘和相机，仅切换两份原版相位，工具区有 33,141 个像素变化超过两级，区域外未见相同量级的变化。Windows 原版进程接入仍待验收。

```powershell
# 在已导入原版棋盘和 HUD 的资源包中导出 PCB 与外壳。
python -B tools/export_act13_board_surface.py $TitleRoot $PairedNativeDraws $WideParityJson $SceneCapture
# 把已核验的柜体目录放到资源包的 cabinet/，再生成合成范围与绑定。
python -B tools/export_act13_camera_reference.py $SceneCapture $PairedNativeDraws $WideParityJson "$SceneCapture/cabinet/cabinet.json" $HostedBoardCameraLog
```

用于 Android Godot 宿主的 RexGlue Null Xenos 构建应用 `patches/rexglue-android-act13-cabinet-phases.patch`。该补丁提供现场相位，原先的柜体寄存器诊断另用于取样。实画样本和内测构建归档在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-reprojection/tool-scanline`。

合并版在 Adreno 610 原厂驱动上完成 37 步路线、通关写档和正常退出。SurfaceFlinger 的 4,517 个实显间隔覆盖 54.85 秒，实显为 82.35 FPS，p95 为 22.27 ms，p99 为 22.30 ms。原版逻辑为每秒 60.02 步。最终画面在第 5322 步出图，第 5323 步退场。证据和测试 APK 位于 `tool-scanline/combined`。测试结束后恢复了原 APK 和用户存档，测试进程退出，平板熄屏。

## 原版棋盘的三维材质

棋盘由原版的网格、外壳、底板、导光面和棋子模型组成。第 545 帧的外壳顶点在原版世界 Z 轴上跨越约 10.61 单位，导光面跨越约 4.96 单位。Godot 使用原版的三维位置、深度及实时投影更新这些模型。顶部青色导光面使用原版网格与 Alpha 遮罩，恢复其发光、定向光及两盏点光。第 545、553、604、631 帧的棋盘网格、PCB 和顶部导光面采用相同的材质参数。

局部像素验收采用第 545 帧已独立核对的原版颜色附件。对同视角顶灯覆盖范围内的 6,875 个像素，RGB 逐像素最大通道差的均值从 155.25 降到 21.92。原版覆盖范围内的 4,971 个青色像素，Godot 恢复 4,407 个。PCB 原版法线贴图的绿通道和 Alpha 分别存有横向与纵向凹凸细节。恢复原版切线、法线和点光后，在只切换法线取样的桌面复验中，PCB 投影内有 28,534 个像素改变一至两级，环境反射仍是较大的画面差异。

Null Xenos 诊断确认 PCB 和外壳的槽 15 都采用 64 × 64 的六面反射纹理，分别在各自原版绘制时读出 98,304 字节。两份 CPU 物理内存都为零。下一次原版取样需要在正常 GPU 路径上核对纹理绑定并回读实际内容。试验数据位于 `reflection-probe/reflection-texture-evidence.json`。

三维材质版在 Adreno 610 原厂驱动上重跑 37 步并通关写档。4,503 个实显间隔覆盖 61.36 秒，实显为 73.39 FPS，p99 帧时间为 22.31 ms。原版逻辑为每秒 60.01 步。设备退出并恢复原 APK 和用户存档。原版颜色附件、像素回执、Android 构建和恢复回执归档在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-board-material`。

## 棋盘点击、拖放和原版采样

Act 13 指针定位使用实时相机反投影和原版格距。点击棋盘移动原版光标。点击道具后再点棋盘，或从道具区拖到目标格，可发送该道具的原版按钮。右键、Delete 和 Backspace 根据棋子类型转为原版移除动作。镜片和类型 7 使用 B，其余交给原版 Y 分支。空格使用所选道具，默认尝试放置或旋转镜片。屏幕虚拟按键和手柄按键仍通过原版 XInput 兼容输入路径，直接操作让出按键占用。方向步进仅在原版快照确认光标到位后推进，场景中断、退场或失焦会取消排队动作。

Windows 桌面夹具使用四个原版相机姿态，验证 960 个格内采样、边界、右键移除的原版按键序列、左键拖放，以及 Space、Delete 和 Backspace。Android 通过物理屏幕坐标点格、从道具区拖入镜片和键盘删除，原版分别发出 `State_HWCPlaceMirror` 和 `State_HWCDeletePiece`。Windows 完整原版宿主和手柄摇杆联调待验收。

棋盘 3D 视口默认使用 Android 2×、Windows 4× MSAA。可在 `user://client.cfg` 的 `[rendering]` 节写入 `act13_msaa=0`、`2` 或 `4`。Windows 同视角关闭和开启 4× MSAA 对照中，棋盘附件新增 2,969 个部分覆盖边缘像素。

正常 Vulkan 路径在原版第 559、611 帧分别从共享 GPU 缓冲区读出了 PCB 和外壳的六面反射纹理。每种材质的 98,304 字节原始数据在两帧间逐字节相同。Godot 已接入 PCB 纹理，恢复视角相关的线路反光。外壳环境材质和 PCB 整体颜色仍需逐层校准。重新采样时，在已有 Act 13 Vulkan 诊断源上应用 `patches/rexglue-android-act13-pcb-reflection-capture.patch`，保留原版构图模式及 GPU 提交退休验证。

```powershell
python -B tools/export_act13_board_reflectance.py $EmptyPoseCapture $PlacedPoseCapture $SceneCapture
```

Vulkan 回执、PCB 同视角对照存于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-gpu-reflection`。输入夹具与实机录证存于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pointer`。

第 545 帧的固定元器件材质恢复了 19 个原版网格和 83 个绘制实例的顶点色、法线、三路方向光、两路点光、高光和独立环境反射。原版 Vulkan 第 557、609 帧确认元器件的反射立方图与 PCB 和外壳分别绑定，两帧的元器件反射源逐字节相同。Windows 在第 559 帧相机姿态下对比开关前后的画面。在由材质变更影响的 65,467 个棋盘像素中，平均 RGB 误差从 43.45 降到 33.55，平均通道色差从 11.39 提升到 31.46，原版参考为 32.01。整幅图仍受当前棋盘构图、光束及其他材质差异影响。

```powershell
python -B tools/export_act13_component_lighting.py $PairedDrawInputs $PairedDrawParity $SceneCapture
python -B tools/export_act13_board_reflectance.py $EmptyPoseCapture $PlacedPoseCapture $SceneCapture --material component
```

两次导出使用同一棋盘归档目录。材质产物留在本地，Android 构建从该目录读取。接收器和其他道具仍需独立核对。采样、桌面对照及安卓构建存于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-component-lighting`。

Adreno 610 原厂驱动完整复跑含新材质的 37 步路线，验证了点格、拖放、键盘删除、通关和原版存档关闭。在 36 个 SurfaceFlinger 窗口内取得 3,949 个实显间隔，覆盖 66.11 秒，平均 59.73 FPS，p99 为 22.35 ms，最大 33.48 ms，原版逻辑每秒 60.00 次更新。同设备上一轮启用 2× MSAA 和 PCB 反射时测得 69.21 FPS、p99 22.33 ms。两次均为独立实机复跑。该机型完成后恢复原始 APK 和存档，并确认熄屏。回执为上述目录的 `android-component-lighting-presentation.json`，实机测试目录为 `act13-pointer/android/physical-hosted-act13-component-lighting-r1`。

光效恢复保留两个验收项。原版光束末端星芒使用 `B213E64EA6AFCFB7` 及本地 FORE 红绿贴图，原版矩阵随光束姿态变化。粒子通道使用 `E4188C6722825320`，在第 545 帧上下段均出现，且使用与星芒不同的顶点格式。现有棋盘几何归档未覆盖该通道，需要采样其实际顶点、纹理绑定及逐步生命周期，接管后复验光束转向、命中、暂停及结束，同时测量 Android 帧时间。

## 可旋转镜片的材质

原版第 604、631 帧在同一格分别抓到 45°、135° 的镜片。五个可旋转部件的两组材质参数在上下段及两种姿态间相同。导出核对原始顶点、索引和法线基，复用槽 1 的 256 × 256 BC1 六面倒影并保留九级原版 mip，再按材质匹配槽 15 的两份 64 × 64 场景反射。槽 15 的原始内容来自原版 Vulkan 第 557、609 帧的回读。Godot 用原版逻辑发出的实际角度旋转网格与法线，继续用五组 MultiMesh 绘制。旧资源包按原有材质路径加载。

```powershell
python -B tools/export_act13_mirror_material.py $TitleRoot $MirrorPoseEvidence `
  (Join-Path $SceneCapture 'mirror') $EmptyPoseCapture $PlacedPoseCapture
```

Windows Godot 用同一棋盘和相机复跑了两种姿态。Adreno 610 真机在 37 步路线中记录放置、旋转、两束光路、退场与原版存档关闭。36 个实显窗口共 3,909 个间隔，覆盖约 66.07 秒，平均实显 59.16 FPS，p99 为 22.37 ms，最大 33.44 ms，原版逻辑每秒 60.00 次更新。安卓 45° 与 135° 的前后对照、资源摘要、构建 APK 与实显回执均位于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-mirror-material`。

原厂驱动第 582、630 帧中，镜片留在 `(5,4)`，光标已移至 `(6,4)`。原版青色光环与金色扫描带仍覆盖镜片。两种角度的共同镜片内部区域，平均 RGB 误差分别由 51.41 到 52.61、49.80 到 52.29，完整显示仍待校准。原版第 604、631 帧在同一位置各有七笔与镜片重叠的额外绘制，涉及 `00787036EA8BA7A6`、`9ED398F937FEFEC8` 和 `D0B64BF6E55C9CDE`，空场第 553 帧同一区域无此组绘制。光标移开后的对照、遮罩统计和绘制重叠记录均保留在材质证据目录。原版复拍后已核对六份存档、APK 和调试属性并确认熄屏。

## 镜片光环与金色扫描带

在原版第 552、584、632 帧分别核对空格、45° 和 135° 的镜片。第 584、632 帧的光标都在邻格 `(6,4)`。导出复用八笔原版网格及两张贴图的完整 mip 链。青色环的 `2A1D9233CFC38F32` 使用不透明深度写入。承载网格使用原版透明混合，其余五笔贴图光效和扫描带使用加法混合。Godot 在原版格有镜片时显示这一组网格，移除镜片、暂停或退场时隐藏。

```powershell
python -B tools/export_act13_mirror_optics.py $TitleRoot (Join-Path $SceneCapture 'mirror') $OriginalOpticsCapture
```

Android 的 Null 后端在接到原版扫描材质时读取每格扫描相位，在原版交换边界发布当前帧数据。Godot 按原版格坐标更新各实例的相位。更换某一镜片的原版相位样本只改变该处 1,720 个像素，旁边镜片画面保持一致。Windows 同格原版相位回放中，受影响区域平均 RGB 误差在 45° 由 60.80 降到 15.41，在 135° 由 60.76 降到 16.16。Windows 完整原版宿主的实时相位接口及点亮时的原版红绿材质仍待接入。当前镜片使用中性材质，光束星芒和粒子也需独立验收。

原版 Vulkan 取证在既有 PCB 和元器件反射诊断之后应用 `patches/rexglue-android-act13-board-optics-capture.patch`。Android Null 后端在工具扫描线补丁之后应用 `patches/rexglue-android-act13-mirror-scan-phases.patch`。两个原版姿态、混合参数、像素统计和安卓构建分开存于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-board-optics`。

Adreno 610 原厂驱动通过最终包的 37 步路线。原版扫描相位在第 695 步开始更新，Godot 在第 5806 步绘制最终棋盘并于下一步处理结束事件。原版写入并关闭存档，宿主正常退出。36 个采样窗口有 3,637 个相邻实显间隔，覆盖 73.44 秒，平均 49.52 FPS、p99 22.49 ms、最大 33.59 ms，原版逻辑每秒 60.00 次更新。上一轮镜片材质包在独立复跑中为 59.16 FPS。首次试包在原版停止时有一次 `XamInputGetState` 的 `ThreadStop` 中止，最终包复跑没有该异常。两次试跑都恢复原 APK 和存档并确认设备熄屏。

## 光束末端的原版星芒

红、绿光束都通过 `B213E64EA6AFCFB7` 在原版棋盘上加法绘制星芒。每个星芒使用 18 个原版索引及本地 256 × 256 BC3 贴图，保留九级 mip。原版两个条带的绘制矩阵与材质一致。Android 的 Null 后端在原版交换边界发布这两笔绘制的世界矩阵。Godot 在棋盘视口中使用同一实时相机绘制，隐藏和退场时清除。

```powershell
python -B tools/export_act13_beam_flares.py $TitleRoot $SceneCapture $OriginalOpticsCapture
```

原版第 552、677、704、788 帧覆盖空场、绿光两次转向及红光转向。四帧使用相同原版素材。Windows 回放中，红、绿星芒分别跟随原版矩阵移动，退场清除后两处星芒区域恢复到接入前的像素。Adreno 610 原厂驱动实测星芒在逻辑步 260 开始读到原版实时矩阵，并验证了放置、旋转、星芒随绿光转向、37 步通关、原版存档关闭和正常退出。36 个窗口的 3,678 个实显间隔覆盖 74.39 秒，平均 49.44 FPS，p99 为 22.48 ms，原版逻辑每秒约 60 次更新。设备恢复原 APK 和存档后已确认熄屏。

同一次原版抓取中，红光和绿光命中后仍使用同一青色环与镜身贴图。中性金色扫描网格只出现在部分镜片，接下来的目标是从完整原版绘制流水确认红绿发光层及其显示条件。动态粒子和 Windows 原版宿主的实时星芒接口仍需验证。

原版采样在棋盘光效诊断之后应用 `patches/rexglue-android-act13-active-optics-capture.patch`。Android Null 后端在镜片扫描相位补丁之后应用 `patches/rexglue-android-act13-beam-flares.patch`。原版转向回执、桌面对照、发光层调查、真机截图和帧时间存于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-material-effects`。

## 从原版绘制转换元器件

Act 13 冷启后的固定元器件会换型号。原版第 545、553、574 帧中，第 553 和 574 帧各有 29 格的元器件网格组合与第 545 帧不同。支持的元器件绘制都绑定同一张 FORE 图集。网格选择与网格 UV 决定这一格用图集的哪一块。原先宿主的静态表保留了第 545 帧的全部选择。

`tools/export_hardware_crack_components.py` 以着色器对和经过验证的绘制输入选择转换方式。网格、索引和图集必须在本地原版资源包中核对。网格和图集按内容在各帧之间复用。每笔绘制单独保留材质、世界及裁切变换、法线基、有效裁切区和原始反射绑定。绘制序号保留供追查，资源选择来自原版输入。在同帧原版像素回执验证通过后再导出。下面的用法可加入多组 `--capture`。

```powershell
python -B tools/export_hardware_crack_components.py $LocalHardwareCrackPack $FreshOutput `
  --capture $PairedDrawCapture $WideParityReport
& $Godot --path projects/ds_ignition/host-engine/godot `
  --script (Join-Path (Get-Location) 'tools/replay_hardware_crack_components.gd') `
  -- $FreshOutput $ComponentReflectionRgba 0 1 $ExistingImageOutputDirectory
```

Windows Godot 用同一个网格库和图集重放三次原版捕获，分别画出 93、89 和 83 笔元器件绘制。重放共用一份独立采集的原版元器件环境反射。将第 545 帧和第 574 帧的元器件层对照第 574 帧原版 GPU 像素，同样有不透明元器件覆盖且画面变化至少 8 个通道级的区域共 50,398 像素。平均 RGB 通道绝对误差从 44.19 降到 4.36，通道范围为 0–255。两帧的相机矩阵最大差为 0.00000021。转换包、对照图、比对脚本和回执保存在 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-material-effects/portable-components` 及其父目录。

### Android 实时元器件

在 Android Null Xenos 源依次应用镜片扫描、光束星芒补丁，再应用 `patches/rexglue-android-hardware-crack-components.patch`。接管只读取原版命令的数据。用着色器分析返回的绑定读取顶点槽，真机证实这个着色器的顶点槽是 95。贴图槽 0 独立读取。原版上下条带只有在网格、变换和光照记录完全相同时才在交换边界发布。游戏相机和棋盘生命周期继续取自原版状态桥。

生成 Android 包时，先将相同的转换命令加上 `--catalogue-only`，输出到本地 `$SceneCapture/components`。目录内包含元器件网格、图集和按原版资源身份索引的清单，绘制位置和光照由运行时提供。Godot 收到完整且可解析的数据才用实时实例替换参考画面的元器件。若原版数据不符合已知着色器或资源条件，回到相同流程的参考实例。按最新交换版本拉取数据，复用内容一致的绘制实例，只重设变化的网格、变换或光照。

Windows Godot 以三组原版包验证实时字节解码，平均通道误差小于 0.006（0–255），优化前后的三张元器件图像逐字节相同。Android 同一包的两次独立冷启动分别绘制 88 和 99 笔原版元器件，保留了各自的随机布局。首个实时实现跑完 37 步并由原版写档和关闭句柄。从 36 组 SurfaceFlinger 采样计算出 45.72 FPS、p99 33.43 ms 和原版逻辑 60.00 Hz。帧时间处在 33.33 ms 门槛之外。相关 APK、帧时间、截图、原版和宿主日志、存档及设备恢复回执在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-component-draws` 及其指向的实机目录。

缓存优化版从第 260 步接管 95 笔实时元器件，完整复跑 37 步，完成第 5735 步的最终棋盘和下一步退场。原版写入 2048 字节、关闭写入和内容句柄，退出状态为 0。3,559 个实显间隔覆盖 72.15 秒，平均 49.33 FPS，p95 22.31 ms，p99 33.39 ms，最大 44.51 ms，逻辑维持 60.00 Hz。p99 仍略高于 33.33 ms。设备已恢复原 APK 和存档并熄屏。优化版写后存档的独立冷启顺延到 Android 再开放调试时。

兼容同一着色器和输入布局的关卡可复用资源转换方式。Windows 原版宿主的实时接管、其他关卡、动态反射和粒子继续验收。

### Windows 棋盘底板与小格表面

原版第 545 帧的底板着色器输出槽 0 贴图的 Alpha，原版深度控制字关闭深度写入。Windows Godot 的旧底板把它作为不透明材质输出，而且三张 1024 × 1024 贴图只保留最高分辨率。导出现在保留颜色、法线和高光的原始 BC 数据及 11 级 mip，用原版高光贴图调制点光高光。Godot 在深度测试后用原始 Alpha 绘制底板，棋盘和 HUD 两处合成按预乘颜色叠加第 550 帧的已验证原版环境。

在同一第 545 帧已退休的原版 GPU 附件与 Windows Godot 2× MSAA 回放之间，81,588 个避开元器件和光束的半透明底板像素，RGB 通道平均绝对误差由 25.85 降至 4.51，单位为 0–255。整个棋盘的无光束比较范围为 224,492 像素，误差从 18.38 到 6.99。两侧使用同一原版固定元器件布局。Windows 客户端入口另以默认 4× MSAA 跑通棋盘和原版 HUD 合成。

可选转换按原版 `5A0221CF9CEC23AF/4B4FB2519FB3D058` 绘制对导入小格细节。第 545 帧有 60 笔，保留顶点色、法线、高光图、世界矩阵和槽 15 倒影。两个独立 Vulkan 原版回读证实原版倒影数据一致。去掉光束后，在新增绘制改变至少 8 个色阶的 921 像素上，误差从 29.89 降到 13.25。这批实例目前随原版采样场景回放。

```powershell
python -B tools/export_act13_board_surface.py $TitleRoot $PairedNativeDraws $WideParityJson $SceneCapture
python -B tools/export_act13_board_surface.py $TitleRoot $PairedNativeDraws $WideParityJson $SceneCapture `
  --cell-reflection $OriginalReflectionCaptureA $OriginalReflectionCaptureB
```

第二条命令适用于需要小格表面与其本地反射的数据包。已有场景包继续读取原有材质字段。Windows 的重放脚本、像素回执和截图保存在 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pc-pixels`。光束和粒子、其他元器件材质、Windows 原版实时宿主与整屏逐像素验收仍待推进。

### Windows 接收器扫描与符号

第 545 和 574 帧的原版双条带记录各有八笔接收器附加绘制。两个接收器各有一笔带原版光照的底层、一笔加法扫描和两笔图集符号。转换按原版着色器与 FORE 网格辨认绘制，逐笔保留投影、UV、透明度和完整原始 mip。两帧四张纹理的哈希一致，扫描相位随帧变化。编号 552、677、704、788 的原版绘制流水另外验证了底层的 Alpha 混合、扫描的加法混合及每帧的原始相位。符号的普通 Alpha 混合在 Windows 同帧对照中，比加法混合有更低的平均像素误差。

在第 545 帧，使用相同底板、元器件布局和中央接收器网格。绿色接收器 3,835 个变化像素的 RGB 通道平均绝对误差由 41.85 降到 14.51，红色接收器 4,359 个变化像素由 54.53 降到 14.13，单位为 0–255。依次输入四帧原始扫描相位会改变对应接收器的扫描区域。退场后，与旧版本隐藏接收器的回放像素一致。Windows 客户端入口使用默认 4× MSAA 验证了接收器、棋盘与 HUD 合成。定量对照使用 2× MSAA 和留存的原版 GPU 附件。

```powershell
python -B tools/export_act13_receiver_projectors.py $TitleRoot $PairedNativeDraws $WideParityJson `
  $SceneCapture $NativeOpticsEvidence
```

导出命令读取场景根目录的 `geometry-manifest.json`，并将 `receiver-projectors.json`、`receiver-projectors.glb` 和四张本地 DDS 写入 `$SceneCapture/receivers`，与 `receiver-optics.json` 一起加载。回放、截图及报告在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pc-receiver-projectors`。实时读取原版接收器相位和符号变换、整屏光束与粒子仍待验收。

### Windows 光束余辉与发光颜色

原版第 557 帧的提交 4177 中，像素着色器 `91DC8C768B3C03A0` 读尚未被本帧 resolve 覆盖的 160×90 粗层，并乘以 0.125 后叠到 640×360 细层。Godot 按像素中心双线性采样上一帧粗层，使用两组辉光视口轮流写入。每次光路变化后最多再刷新四次，棋盘退场或切代时清空历史。第 1 版清单继续走原有直线发光路径。

第 2 版清单导出时，用同帧粗层近似稳定直线段的上一帧粗层。扣除余辉得到绿色 `[0,105,0]`、红色 `[153,0,0]`，原始画面坐标的估计线宽分别为 1.987 和 2.049 像素。四组留存原版弱发光区域中，每通道 RGB 平均绝对误差由 0.584–0.683 降至 0.034–0.086，单位为 0–255。

Windows Godot 以 Compatibility 渲染器验证了保持、撤掉光束、场景重置和闲置停止刷新。细层 GPU 读回和逐帧算法参考的最大 RGBA 差值为 1。合成回放使用已存的原版光路、棋盘数据、接收器及 HUD，细层的余辉在撤掉光束后的三次更新中峰值为 5、1、0。误差度量覆盖余辉和本地回放的 GPU 算法，光束几何、动态粒子及 PC 实时完整玩法仍需单独验收。安卓真机本轮未使用。

```powershell
python -B tools/export_act13_beam_calibration.py $OriginalCompositions $NativeSurfacePaths `
  "$SceneCapture/bloom-manifest.json"
```

回放脚本、截图、清单和比较报告在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pc-bloom-feedback`。

### Windows 光束边缘取样

从第 552、677、704、788 帧红绿两色的原版星芒绘制分别恢复相机。每帧两组绘制得到同一相机。用相同棋盘布置的原版玩法光路检测对应帧的 640×360 细光缓冲，端点、转角与星芒排除在直线段比较外。棋盘实时相机的半像素校正会使该缓冲额外平移 0.25 个缓冲像素。Godot 在细光绘制时抵消该位移。留存相机的投影已经处于这套取样坐标，继续使用零偏移。

按亮线覆盖比较四组 Windows GPU 回放，错误像素从 393 减至 27，交并比从 61.9% 升至 96.8%。第 704 帧的抽样直线段逐像素一致，其余残差主要集中在第 788 帧的红色反射段。反射端点及动态粒子未纳入这项验收。Windows 客户端入口用留存的第 352 步数据分别回放实时相机包和留存相机回退，验证光束偏移和棋盘、触点反投影所用相机。解出的原版发光层、回放脚本和 `coverage-proof.json` 存于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pc-beam-coverage`。

### Windows 原版粒子采样与资源转换

Windows 原版运行时从独立的检查点副本进入 `HardwareCrack/Hack_1_3.crack`，D3D12 诊断按粒子像素着色器 `E4188C6722825320` 采集两段绘制。记录保留帧号、提交号、原始顶点、相机、着色器常量、裁剪、混合和深度状态。两种顶点布局分别为 12 和 20 字节，每四个隐式顶点编号对应一个四边形。最终的独立采集有 168 帧、3,242 条完整绘制记录，其中 167 帧的两段粒子批次逐字节一致。最后一帧到达采集体积限制，只留有上半段。

转换器从实测纹理地址回查本地 `HardwareCrackSet.zig`，要求每张原始纹理基准层字节有唯一匹配，并核对 `.zif` 的纹理描述符。三次原版运行独立导出的五张 BC3 纹理和完整 mip 链哈希一致。Godot 实测能读回两张 128×128 纹理的 8 级及三张 256×256 纹理的 9 级，五张均通过 Windows GPU 绘制检查。输出清单保留资源偏移、着色器布局和每张纹理的原版混合模式，使用相同布局的关卡可复用这套抓取和转换。

对本地 SDK 用 `git apply --ignore-space-change` 应用 `patches/rexglue-windows-act13-particles.patch` 并重建 Windows D3D12 模块。用单独的运行目录和检查点副本，以 `--gpu.driver=d3d12` 启动，进程环境设为 `HLEIG_CAPTURE_PARTICLES=1`。诊断每 8 帧采样一次，绘制记录以 32 MiB 为限，并为每个首次出现的 BC3 绑定保存基础纹理缓冲。

```powershell
python -B tools/export_act13_particles.py $TitleRoot "$Run/hleig-particles-v1.bin" "$Run/hleig_particle_textures" $Output
```

原版捕获、独立启动和导出验收在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pc-particle-capture`。此次 Windows 验收覆盖原版采集与 Godot 纹理读回。粒子逐帧实例、深度、混合和生命周期的 Godot 渲染仍需接入和对照。安卓设备本轮未使用。

### 双端粒子回放与像素对照

转换器现在输出 `particle-replay.bin`。每帧先核对原版上下两段的绘制顺序、顶点、材质和相机，再合并重复批次。第 4088 帧缺少下半段，回放清单记录了这一帧并省略它。其余 167 帧保留了原版的 1,620 个批次和 44,143 个四边形。Godot 用共享的四边形网格和可复用的 MultiMesh 实例批次读取每一帧，保留原版大小、旋转、UV、顶点色、相机和绘制顺序。

用逐指令执行的原版顶点着色器核对全部四边形，投影顶点最大差值为 0.000153 像素，UV 和顶点色一致。另用同一原版纹理、取样和混合参数做软件栅格参考。Windows GPU 的五帧粒子 RGB 平均绝对误差为 0.50–0.58 个色阶，亮区交并比为 98.33%–99.10%。普通混合的 Alpha 仍有差距，Godot Compatibility 用源 Alpha 本身作为贡献，原版这里用源 Alpha 的平方。五帧的 Alpha 平均误差为 41.74–65.11 个色阶。遮挡通过独立近处不透明表面验证，原版棋盘深度和最终合成仍需同帧复验。

Windows 与 Adreno 610 原厂驱动分别回放了相同的 167 帧，通过近处遮挡、清空、截断包拒绝和恢复。五个抽样帧的双端亮区交并比为 99.47%–99.72%，RGB 平均绝对误差为 0.052–0.122 个色阶。安卓使用独立调试包，验证后已卸载，原有应用保留，平板已熄屏。这轮验证范围是捕获回放，实时粒子源、关卡退场联动与完整玩法帧率需要接入后另测。

```powershell
& $Godot --path projects/ds_ignition/host-engine/godot --rendering-method gl_compatibility --script res://verify_act13_particle_replay.gd -- $AbsoluteBundle $AbsoluteReport
```

双端 GPU 读回、原版着色器指令复核和路径复现脚本存于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-pc-particle-replay`。

### Android 原版运行时的实时粒子

Null GPU 在原版交换帧边界比较上下两段绘制的顺序、顶点、材质和常量。两段匹配后，原生桥将其中一份转换为实例数据。纹理使用原始 BC3 基准层内容的 64 位指纹，与本机原版素材导出的纹理清单匹配，因此 Android 和 Windows 的素材分配地址可以不同。无效批次和空交换帧发布清空状态。

Godot 在棋盘进入、退出或更换代次时丢弃已到达的交换帧。后续批次需要与当前棋盘的相机匹配。没有新批次时，相机变化会清除旧粒子。Windows GPU 回归验证了原生成包的绘制、相机失配清空、退役与下代恢复。以同一 Windows 原版采集比较 C++ 与 Python 转换，167 帧共 44,143 个实例的位置、尺寸、颜色、相机和 UV 一致，正余弦最大差值为 0.000000060。

独立 Android 调试包从原版检查点读档，播放并跳过原版系统视频，进入 Act 13。原厂 Adreno 610 上，原版运行时使用 `gpu=null`，Godot 在代次 3 的逻辑步 631 接收并提交了交换版本 365 的八个真实粒子批次。原版正常退出，复制到测试包的检查点哈希一致。测试包已卸载，平板确认熄屏。此次确认了实机实时批次到达以及宿主棋盘渲染。暂停和通关的同帧粒子证据、原版 Alpha 合成、画面逐像素对照和完整玩法的 30 FPS 仍待验收。

实机包在已有原版元器件采集补丁之后应用 `patches/rexglue-android-act13-particle-feed.patch`。编译 Null GPU 时将 `projects/ds_ignition/host-engine/native` 加入头文件搜索路径，再构建 ARM64 GDExtension。将更新的 `particle-textures.json` 和 DDS 放在场景目录的 `particles` 下。旧场景包可以照常运行，Windows 当前支持原版捕获回放。

编译、原生数据比较、GPU 生命周期检查和实机证据存于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-particle-feed`。

### 实时粒子的 Android 通关、实显与冷启动

完成首次棋盘绘制后，原厂 Adreno 610 上确认了触点定位、拖放、键盘删除和整条 37 步 Act 13 路线。原版通关后，Godot 输出逻辑步 2946 的结算前最终帧，并接收逻辑步 2947 的完成状态。原版写入 2,048 字节，写入句柄和存档内容事务均以 `00000000` 关闭。存档事务在提交前同步暂存文件和目录。原版正常退出后，独立冷启动读回同一存档和头文件，继续到 `HardwareCrack/Hack_1_5.crack`。

演练期间，对同一 Godot SurfaceView 持续轮询 SurfaceFlinger 的实际呈现时间。74 次有效采样互相重叠，共得 33.37 秒和 1,611 个间隔。实显 48.28 FPS，滚动一秒最低 44 FPS，p95 为 22.31 ms，p99 为 33.41 ms，最大间隔为 33.47 ms。原版逻辑为每秒 60.01 步。采样范围从棋盘和触控就绪后至最后一步输入。范围内粒子层发生了 215 次清除和恢复，逐步配对和 Alpha 合成仍需解决。首屏、其他机型和整屏像素一致性需要各自验证。

原版单机暂停时可能停发棋盘状态。断流持续 250 ms 后，Godot 清空实时粒子与其余辉，并在棋盘恢复时等待新的、相机匹配的交换批次。独立真机复测中，Start 暂停后原版逻辑步在连续两秒的观测中停在 592，Godot 清除第 327 批粒子。按 A 继续后，原版推进至逻辑步 756，Godot 从第 330 批开始恢复粒子。这次专项使用同一测试存档起点，未重新跑通关写档。

独立测试包第一次使用了正式包的 XAM 进程名定义，导致已完成写入的句柄返回 `C0000022`。复跑时用 `REX_IGNITION_HOSTED_PROCESS` 编入该测试 APK 的完整进程名。正式构建的默认值仍是 `com.hleig.godot.client.hosted`，所有构建保持单一进程名精确匹配以及句柄、内容事务、标题和路径检查。

复跑、SurfaceFlinger 原始时间戳、冷启动证据和两个已校验的测试存档文件保存在本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-live-particle-route`。

### 运动相机与实时粒子配对

Android 真机探针在点格、拖放和删除的短测中记录了 28 次粒子清除，23 次收到较早相机角度的粒子，5 次在相机变化时尚未收到新的粒子包。捕获矩阵的变化集中在视图旋转部分，投影和相机平移一致。原版逻辑与 Null GPU 交换帧由不同线程发布。

原生桥保留当前场景最近八个含相机的原版快照。收到粒子包时，Godot 在当前代次和最近四个逻辑步内匹配相机，使用同一快照呈现棋盘、相机和光路。匹配不到时，已经配对的画面可留到四步上限。输入继续使用最新的原版逻辑状态。换场、暂停和结算独立处理，完成事件仍保证原版最终帧先于退场。这一阶段的相机配对在姿态重复时无法区分相邻游戏步。

Windows 原生桥、Godot 扩展绑定和 OpenGL 视口回归通过，覆盖历史查找、超龄清除、退场、暂停与恢复。Android 原厂 Adreno 610 跑完相同的 37 步路线，追踪到 1 至 2 步的实际配对延迟。活动采样范围内的清除次数从 215 降到 0，结算后仍清除粒子。33.87 秒的 SurfaceFlinger 时间戳报告显示平均 45.32 FPS，滚动一秒最低 43 FPS，最大间隔 33.45 ms，原版逻辑 60.02 步/秒。同一路线上一次的平均实显为 48.28 FPS。两次实显采样都从棋盘和触控就绪后开始。

原版在逻辑步 2946 送出结算前最终帧，下一步完成退场。2,048 字节存档写入以及句柄、内容事务关闭均成功。同一测试包冷启动读回了这份存档并推进至 `HardwareCrack/Hack_1_5.crack`，存档和头文件的 SHA-256 与通关后的记录一致。测试包已卸载并确认平板熄屏。探针、Android 实显对照、测试 APK、Windows 回归、冷启动回执和存档副本位于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-particle-sync`。

### 粒子批次的原版逻辑步

原版棋盘录制入口读取逻辑步，并在写入延迟命令描述符时核对同一棋盘和逻辑步。GPU 通过原有的命令队列跟踪验证描述符的地址、长度和录制序号。一次交换帧的上下两段粒子绘制都解析到同一会话、代次和逻辑步时，发布第 2 版粒子包。旧模块和无来源记录的批次继续使用第 1 版格式及相机配对。

Godot 根据粒子包中的逻辑步取回同代次的原版棋盘状态，再使用该批次实际提交的相机绘制棋盘和光路。来源来自后续逻辑步的批次将等待对应状态。恢复和换代先排空旧批次。Windows 的原生状态桥、Godot 绑定和 OpenGL 测试覆盖了相机姿态重复、绘制姿态与逻辑快照不同、超龄批次、错误会话、暂停和退场。

原厂 Adreno 610 复跑相同的 37 步路线，计数窗口内 2,040 个已发布的粒子批次中有 2,039 个带原版逻辑步。一个批次沿用相机配对。活动路线内没有粒子清空。SurfaceFlinger 采样 34.63 秒，平均 44.13 FPS，滚动一秒最低 41 FPS，最大间隔 33.74 ms，原版逻辑 60.00 步/秒。采样从棋盘和触控就绪后开始。

通关后原版成功写入 2,048 字节并提交内容事务，随后关闭线程时在 `XamInputGetState` 的 `ThreadStop` 路径收到 SIGABRT。独立冷启动读回并核对了相同的存档及头文件，进入 `HardwareCrack/Hack_1_5.crack`，冷启动这次正常退出。批次、实显、回读、测试包和 Windows 校准记录位于 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-particle-source`。

### Android 运行时的跨库线程退出

崩溃栈中的 `librexxam.so` 地址定位到 `XamInputGetState` 的 `GuestToHostThunk`，当时原版线程已收到停止请求。旧版 `librexxam.so`、`librexkernel.so` 和 `librexbase.so` 各自持有隐藏的 `rex::ThreadStop` 类型信息。Adreno 610 平板上的两个动态库最小复现中，同型捕获失败并转入通配捕获。给该类型使用默认的 RTTI 可见性后，同型捕获返回了抛出时的退出码。

Android Clang SDK 构建应用 `patches/rexglue-android-thread-stop-rtti.patch`，用同一版头文件重建 Base、Kernel 和 XAM 后一起打包。修复包的三库均动态导出同名的 `ThreadStop` 类型信息。相比上一版测试 APK，只有这三个运行库条目的校验值改变。

修复包在 Adreno 610 原厂驱动上再次完成 37 步路线、最终帧、2,048 字节存档写入和内容事务提交。原版线程正常返回 `status=0`。独立冷启动读回同一存档并进入 `HardwareCrack/Hack_1_5.crack`，随后同样正常返回。通关、冷启动及归档副本的存档和头文件 SHA-256 一致。棋盘就绪后的 34.40 秒中，SurfaceFlinger 实显平均 44.50 FPS，滚动一秒最低 42 FPS，原版逻辑每秒 60.00 步，活动路线中无粒子清空。最小复现、SDK 构建输入、修复 APK 和真机证据位于 `E:/CodexBuilds/HLEIG-Godot-20261124/threadstop-android`。临时包已卸载，平板已熄屏。

### 棋盘载入后的首帧预热

Adreno 610 原厂驱动的隔离包在没有程序 shader 缓存时，从原版棋盘载入到 Godot 完成首帧渲染用时 10.64 秒，其中首个渲染帧耗时 6.29 秒。同一个 APK 保留 shader 缓存后，这两项分别为 4.69 秒和 0.34 秒。首次影片期间做一次离屏绘制的探针将 5.26 秒的工作提前，正式候选的触发点设在原版确认 Act 13 棋盘载入之后。

原生桥按当前会话发布棋盘准备通知。Godot 在等待首个可玩状态时离屏绘制一次已有的棋盘、HUD 和泛光视口。输入和台前的棋盘显示继续由正式状态驱动。Windows 原生测试验证了准备通知的会话边界和解除连接时的清除行为。

全新缓存的候选包在棋盘载入 5 ms 后发起预热，离屏准备耗时 5.23 秒，之后首个渲染帧耗时 1.00 秒。棋盘载入到首帧渲染完成合计 6.26 秒，比冷基线缩短 4.38 秒，约 41%。这个口径使用 Godot 的渲染回调。首帧扫描输出时间单独留待验证。日志、计时对照和隔离 APK 在 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-first-presentation`。

候选包在板面就绪后完成点格、拖放、删除及相同的 37 步路线，活动阶段未清空粒子。33.75 秒的 SurfaceFlinger 采样平均实显 46.85 FPS，滚动一秒最低 43 FPS，原版逻辑每秒 60.01 步。通关完成 2,048 字节写入和内容事务提交，原版正常退出。冷启动读回同一存档及头文件后进入 `HardwareCrack/Hack_1_5.crack`，随后正常退出。副本已归档，临时包已卸载，平板已熄屏。

### 透明视口的 RGBA 混合

普通粒子的 RGB 混合已经使用源 Alpha 和其补值。Godot 的默认透明视口混合给源 Alpha 本身乘 1，使覆盖率接近标准 Source Over。这里的原始渲染状态给源 Alpha 再乘一次源 Alpha，目标 Alpha 仍乘其补值。

`patches/godot-4.7.2-spatial-rgba-blend.patch` 以 Godot 4.7.2-stable 的 `ed1daf0bf001` 为基线，提供可选的空间材质模式 `blend_mix_rgba`。GLES3 在透明视口上使用该源 Alpha 因子，RenderingDevice 的 Mobile 和 Forward+ 使用等效的管线配置。粒子材质按实际渲染后端报告的 `spatial_blend_mix_rgba` 能力选择模式。官方 Godot 继续使用 `blend_mix`，加法材质继续使用 `blend_add`。

Adreno 610 原厂驱动的离屏 RGBA8 色块测试覆盖单层、四层交叠及交错加法混合。在透明底上，单层 0.5 Alpha 从 128 改为 64。其余用例的 Alpha 与逐次混合参考值最多相差 1 个 8 位色阶，修正前后的 RGB 完全一致。变更只替换一次混合状态的源 Alpha 因子，无额外绘制。Windows 官方 Godot 的色块基线和现有粒子回归通过。

受影响的八个引擎编译单元已在 Windows x64 和 Android ARM64 分别编译通过。引擎改动和测试位于项目的 `patches/godot-4.7.2-spatial-rgba-blend.patch` 和 `verify_spatial_rgba_blend.gd`。用定制 Godot 运行色块测试时追加 `-- --require-rgba`，以验证确实启用了该能力。色块实验、编译日志和测试输出位于 `E:/CodexBuilds/HLEIG-Godot-20261124/rgba-source-over`。定制引擎的真机整包联调和实显复测见下文。整屏像素仍待核对。

同版本的 Windows 定制模板已经完成链接，从相邻的测试 PCK 运行色块读回。关闭 MSAA 和启用 2× MSAA 时，OpenGL Compatibility 和 Vulkan Forward+ 共通过 16 组新旧混合对照，新旧模式的 RGB 逐字节相同。采用对应后端的色彩转换后，修正模式与参考读回的最大误差分别为 2 和 0 个色阶。用现有 `Particles.configure` 与 `Particles.present` 输入合成白色 DDS 和一个粒子，材料选中 `blend_mix_rgba`，中心 RGBA 读回为 `(64, 32, 0, 63)`。

Forward Mobile 的默认场景附件只有 2 位 Alpha。单层 Alpha 0.6 的 8 位读回由 170 变为 85，关闭和启用 2× MSAA 两次相同。重叠用例也通过了新旧模式的 RGB 比较，Alpha 的量化范围仍受附件格式限制。当前项目的场景配置采用 OpenGL Compatibility。Windows 的分后端读回、测试 PCK 和客户端合成样本归档在同一目录的 `windows-alpha-validation.json` 及相关日志。

Windows OpenGL Compatibility 用同一份定制模板和相同的 167 帧历史粒子采集回放两种混合模式。两次回放均验证遮挡、清空和下一代恢复。第 2752、2760、3416、4072 和 4080 帧的每个 1280×720 RGB 像素一致。相对逐笔软件混合参考，粒子覆盖区的 Alpha 平均绝对误差从 41.739–65.114 降至 0.086–0.139 个 8 位色阶，95 分位从 112–148 降至 1。这项比较覆盖透明粒子层。整屏合成仍待逐像素比较。

回放回执保存粒子清单与输入流的 SHA-256，并保存五张采样图的文件哈希。Windows 两种模式的回执和原始 RGBA8 读回位于 `rgba-source-over` 下的 `windows-receipt-legacy` 与 `windows-receipt-rgba`。通过 `tools/verify_act13_particle_alpha.py` 比较时，校验输入、帧号、绘制次数和采样文件，并将参考图的哈希写入比较报告。该脚本同时读取默认 PNG 和定制瘦模板的 `--raw-rgba` 读回。

```powershell
python tools/verify_act13_particle_alpha.py $LegacyReplay $RgbaReplay $SoftwareReference $OutputReport
```

Windows 的比较结果为 `rgba-source-over/windows-particle-alpha-receipt.json`。官方模板 PNG 与定制模板 RGBA8 的混合格式复跑也通过，主动替换输入摘要的回执被拒绝。

平板重新接入后，用官方 Godot 引擎的现有 `prepare.apk` 重跑原厂 Adreno 610 基线。Act 13 从棋盘就绪开始的 34.22 秒内，SurfaceFlinger 平均实显 48.08 FPS，滚动一秒最低 45 FPS，p95 为 22.30 ms，p99 为 33.41 ms，原版逻辑 60.00 步/秒。37 步均获原版确认，通关后写入 2,048 字节并成功关闭内容事务。独立冷启动读回相同存档和头文件，继续至 `HardwareCrack/Hack_1_5.crack`，两次原版运行时均正常退出。测试包已卸载，原有应用列表匹配，平板已熄屏。该实显区间对应官方引擎基线。回执、SurfaceFlinger 时间戳及存档校验归档在 `rgba-source-over/stock-baseline-recheck`。


### 定制 ARM64 模板的 Android 真机对照

Godot 4.7.2 定制 ARM64 模板完成链接。四份测试 APK 均验证了原 APK 的 71 个 JNI 导出、原生库依赖、签名和 16 KB ZIP 对齐。粒子回放和实玩各有一组对照，两组使用同一份 `libgodot_android.so`，每组的应用内容只在 `act13_particles.gd` 中选择混合模式的一行有差异。引擎 SHA-256 为 `65362d94c623dcf60341cd8f0bcdb08b80015494973a7acc80687147cbdb8232`。

原厂 Adreno 610 的 OpenGL ES 3.2 Compatibility 后端分别用 `blend_mix` 和 `blend_mix_rgba` 绘制相同的 167 帧粒子输入。两次均通过遮挡、退役清空和恢复检查。五张采样图的 RGB 逐像素一致。相对逐笔软件混合参考，覆盖区 Alpha 的平均绝对误差由 41.80–65.38 降至 0.09–0.13 个色阶，修正后的误差 p95 均为 1。与 Windows 同帧的粒子层对照中，五张图的 RGB 最大通道差 p95 均为 1，Alpha 差 p95 均为 0。两端的回放流和纹理文件哈希一致，Windows 清单另外含离线回放用不到的实时纹理键。

两份实玩包读取相同的初始存档和头文件，均确认 37 步输入、通关、写入 2,048 字节以及成功关闭内容事务。修正包独立冷启动读回相同的存档和头文件，进入 `HardwareCrack/Hack_1_5.crack`，两次原版运行时均正常退出。实显范围为棋盘就绪至最后一步输入。

| 混合模式 | 实显采样 | 平均 FPS | 滚动一秒最低 FPS | 帧间隔 p95 | 原版逻辑步/秒 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `blend_mix` | 33.31 秒 | 46.05 | 43 | 26.26 ms | 60.00 |
| `blend_mix_rgba` | 33.26 秒 | 47.78 | 44 | 22.32 ms | 60.00 |

两次实显采样均无时间戳环断点、读取错误或超过 40 ms 的帧间隔。修正包的采样窗口内，1,920 个粒子批次中有 1,919 个带原版逻辑步，活动路线内无粒子清空。像素对照覆盖透明粒子层，整屏同状态校准继续进行。

取证目录为 `E:/CodexBuilds/HLEIG-Godot-20261124/rgba-source-over`。证据包括 `android-test-package-pairs.json`、`android-particle-alpha-receipt.json`、`cross-platform-particle-alpha-receipt.json`、`android-hosted-alpha-comparison.json` 及实玩目录 `android-hosted-rgba-ab`、`android-hosted-legacy-ab` 下的 SurfaceFlinger 原始记录和存档回执。临时测试包均已卸载，原有应用列表已核对，平板已熄屏。


### 原版渲染辅助通道的逻辑步

宿主使用粒子批次对应的原版逻辑步读取棋盘和镜头。镜片及接收器扫描相位、柜体扫描相位、星芒和固定元器件仍经各自的最新发布接口读取，当前的宿主截图无法据此证明整屏每层都属于同一次 GPU 交换。

用 `patches/rexglue-android-act13-aux-source-trace.patch` 对现有的 Null GPU 采样加来源诊断。在原版命令执行处用相同的描述符解析器汇总各通道，然后在同一次交换内与粒子标记比较。通过 `debug.hleig.hwc_aux_source=1` 开启。诊断 APK 在已验收的修正包上仅替换 `librexgpu-xenos-null.so`。诊断按原版绘制时的命令来源计数，尚未改变宿主消费各通道的方式。

原厂 Adreno 610 完成 37 步路线和原版存档关闭。从棋盘就绪至最后一步输入，共采到 1,909 次带粒子的交换，其中 1,908 次可归到不同的原版逻辑步。元器件、星芒、柜体扫描在这 1,908 次全部匹配粒子来源。镜片与接收器扫描在有绘制的 1,468 次匹配，另有 440 次无相应扫描绘制。余下 1 次交换的描述符来源未解析，四个通道曾出现的绘制均计为待确定。

```powershell
python tools/verify_act13_aux_sources.py $PhysicalRoute $OutputReport
```

诊断回执在 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-aux-source-parity/aux-source-receipt.json`。原始日志、存档事务和清理回执位于同一构建根目录的 `rgba-source-over/android-aux-source-route`。已恢复诊断属性，卸载测试包并确认平板熄屏。


### 宿主按同一次 GPU 交换呈现

Android Null GPU 将柜体扫描相位、镜片和接收器扫描相位、星芒矩阵及元器件版本与粒子批次一起发布为第 3 版数据包。各通道记录在同一次交换并匹配带来源的原版逻辑步时才附带这份数据。元器件保留最近八个旧版布局，宿主按包中指定的版本读取。棋盘和相机继续按同一原版逻辑步选择。旧版本客户端及发布端可使用原先的读取接口。

在粒子来源补丁之后应用 `rexglue-android-act13-aux-source-trace.patch` 和 `rexglue-android-act13-coherent-exchange.patch`，按上述头文件路径重建 Null GPU 模块与 GDExtension。测试包还载入对应的 Godot 脚本。Windows 可运行 `verify_act13_exchange_hold.gd`，验证临时来源缺失时保留同一份已匹配交换，超过四步后恢复安全回退，同时覆盖旧数据包的恢复路径。

首轮原厂 Adreno 610 实玩验证 1,596 次宿主提交与原版交换身份及元器件版本一致，活动区间出现两次未配对呈现，关联到一笔无来源的原版交换。加入保留逻辑后，37 步复跑的活动区间验证了 1,535 次同交换提交，实际延迟在一至四个原版逻辑步之间。原版再次有一笔交换缺少来源，宿主沿用已匹配画面，活动区间的未配对呈现为零。

修正包在 33.63 秒的 SurfaceFlinger 实显区间内平均 46.39 FPS，滚动一秒最低 43 FPS，间隔 p95 为 22.34 ms，最大 33.47 ms，原版逻辑 60.01 步/秒。37 步全部确认，完成原版写档，冷启动读回相同存档与头文件并进入 `HardwareCrack/Hack_1_5.crack`。本次证据核对的是宿主提交的各层交换身份及实际呈现节奏，整屏同状态的原版像素对照继续进行。

```powershell
python tools/verify_act13_aux_sources.py $PhysicalRoute $OutputReport --verify-host
```

包内容校验、构建日志及复验结果位于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-coherent-exchange`，见 `apk-hold-proof.json` 和 `coherent-hold-receipt.json`。真机原始日志和冷启动证明保存在相邻的 `rgba-source-over/android-coherent-hold-route`。测试包已卸载，已恢复诊断属性并确认平板熄屏。


### 同状态的整屏合成读回

从 37 步实录留存的 1,169 个同交换状态依序回放棋盘、相机、光路、粒子、元器件和扫描相位，每次等待 Godot 的绘制结束再推进。七份 RGBA8 图均从 1280 × 720 最终合成视口直接读回，包含游戏 HUD，不包含系统界面和测试触控控件。每张记录原版会话和场景代次、逻辑步、GPU 交换编号、元器件版本及截至该帧的状态历史摘要。读取终止位置核对了原版完成事件。末张像素图为最后一个已记录的可见棋盘状态。

Windows 与原厂 Adreno 610 分别完成独立回放。当两端粒子都使用 `blend_mix` 时，七帧整屏 RGB 平均绝对误差为 0.829–0.983 个 8 位色阶，逐像素最大通道差的 p95 为 4–5。峰值为 243，每帧超过 128 的像素最多 32 个。Android 同一设备换用 `blend_mix_rgba` 后，与其普通混合的整屏 RGB 平均绝对差为 0.059–0.115 个色阶。Android 普通混合复跑的七张图逐字节一致。Windows 复跑中三张逐字节一致，其他四张每张最多九个 RGB 像素变化，最大差值为 2。

`verify_act13_composed_output.tscn` 用现有宿主合成器播放本地状态流。Windows 从准备好的项目加载该场景。Android 复验包以该场景作为主场景并关闭原版运行时启动。比较工具先核对整段输入、场景清单、各帧身份、状态历史及图像 SHA-256，再计算整屏误差。故意替换一帧历史摘要的测试在像素比较前被拒绝。

```powershell
& $Godot --path $ReadbackProject res://verify_act13_composed_output.tscn -- $RecordedStates $OutputDirectory
python tools/verify_act13_composed_output.py $WindowsReadbacks $AndroidReadbacks $Comparison --same-blend
```

读回及比较证据位于本机 `E:/CodexBuilds/HLEIG-Godot-20261124/act13-composed-readback`。其中 `shared-compositor-files.json` 核对了两份 Android 诊断包与 Windows 项目所用的合成器和清单。四份留存的原版最终合成采集可通过 GPU 帧号定位其纹理和输出，仍缺少与宿主读回配对所需的原版逻辑步身份。测试包已卸载，平板已熄屏。
