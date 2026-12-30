# Dead Space Ignition · godotremake

**R0.8 · Windows B5-W1 · Android v69 · 公开测试 / Public test**

Bug 修复可能需要一周左右。

Bug fixes may take about a week.

[下载与安装 / Downloads](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/tag/lan-test-build-5-w1-a69) · [两版对照 / Choose an edition](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Hub/blob/test-build-5-w1-a69/README.md) · [构建说明](B5/README.zh-CN.md) · [Build instructions](B5/README.md)

以下为上轮基线文档。 The previous baseline notes follow.

# Dead Space Ignition Port · Godot B4

## 变更源码与核验

此目录收录 Windows 启动器、剧情助手、联机组件、Android 应用和相关原生改动。对应程序是 `HLEIG-Godot-Windows-x64-B4.zip` 和 `HLEIG-Godot-Android-arm64-B4.apk`。B4.json 记录版本、程序摘要及构建输入。重编需另备完整 SDK、工程依赖和自有素材。

在本目录使用 Python 3.10 或更新版本执行 `python -B verify.py` 核验源码。把两份程序放到同一目录，再执行 `python -B verify.py --packages <程序目录>` 核验整包摘要和所有成员。程序无需解压。`program.sha256` 相对 Windows ZIP 的唯一顶层目录，`android.sha256` 相对 APK 根目录，`sources.sha256` 相对此目录。每项使用 SHA-256、两个空格、相对路径。`packages.sha256` 记录两个程序文件。

### Windows

用 Windows PowerShell 5.1 和 .NET Framework 4.x x64 编译启动器。联机组件使用同一套 Python 和 PyInstaller 环境，输出到空目录。

~~~powershell
.\windows\build-windows-launcher.ps1 -Online -Output .\out\HLEIG-Online.exe
.\peer\deploy\build-peer-windows.ps1 -Python (Get-Command python).Source -Output .\out\peer-build
python -B -m unittest discover -s peer/tests -p test_lan_room.py
~~~

原生代码需要匹配的 ReXGlue SDK、宿主工程、生成的运行时和原编译选项。将 native/projects/ds_ignition/src 里的变更文件放回原工程。room_frame_link.cpp 包含自建服务的路径前缀处理。

### Android

使用 JDK 21、Gradle 8.12、Android Gradle Plugin 8.7.3、Android SDK 35、NDK 29.0.14206865、Chaquopy 17.2.0 与 Python 3.13。构建目标为 arm64-v8a，最低 API 26。安装包名 `org.somjs.hleig.godot.beta`，版本 0.4.0-beta.4，versionCode 66。

把 native/android/xam_content.cpp 放回对应的原生工程，在编译该文件时定义 `REX_IGNITION_QA_PROCESS="org.somjs.hleig.godot.beta:campaign"`，重新链接 librexxam.so，并放入相应的运行时库目录。先配置本机 SDK 和离线依赖，再在 android/android-app 执行下列命令。尖括号参数需替换为本地路径。另需自备启动器图片、初始空白存档模板及项目所需资源。`android/qa` 内有服务地址单元测试及可选的 Gradle 初始化脚本。签名由发布者独立处理。

~~~text
gradle --offline --no-daemon -Pandroid.useAndroidX=true -PhleigGodotHost=true -PhleigAndroidCampaign=true -PhleigVersionCode=66 -PhleigGodotNative=<hleigGodotNative> -PhleigHostedTitleNative=<hleigHostedTitleNative> -PhleigAct13Camera=<hleigAct13Camera> -PhleigAct13SceneCapture=<hleigAct13SceneCapture> -PhleigHardwareCrackCampaign=<hleigHardwareCrackCampaign> -PhleigMp1BoardCapture=<hleigMp1BoardCapture> -PhleigTraceRouteMaterial=<hleigTraceRouteMaterial> -PhleigSystemOverrideDisplay=<hleigSystemOverrideDisplay> -PhleigCampaignPreviews=<hleigCampaignPreviews> -PhleigCampaignIcons=<hleigCampaignIcons> :godot-host:assembleRelease :godot-host:lintRelease :godot-host:testReleaseUnitTest
~~~

Windows Godot 4.7.2 源码在 windows/godot-host。Android 的 177 份 Godot 脚本、场景、着色器和扩展描述取自该端实际构建输入。Gradle 从 app 复制共享 Java 和 Python，另需本地 ARM64 扩展、原生宿主和各项资源包。

Windows 联机的房间状态、背景、固定反射器和玩家镜片分别由原生宿主与 Null GPU 提供。用匹配的 Win64 SDK 在原生工程根目录应用 native/rexglue/mp1-windows-null.patch，重编两个观测单元并保留手柄、战役及原导出。重编标题、状态桥与 Godot 扩展时采用 native/projects/ds_ignition 下的对应源文件。MP1 视图的独立脚本在 windows/godot-host/mp1_win。

For Windows LAN, apply native/rexglue/mp1-windows-null.patch to the matching Win64 SDK and rebuild the Null GPU. Use the matching native/projects/ds_ignition sources for the title, state bridge and Godot extension. The MP1 scripts in windows/godot-host/mp1_win take live background, fixed reflector and player mirror data from these components.

The Windows Godot 4.7.2 project sources are under windows/godot-host. Android includes 177 Godot source and project files from the matching build inputs. Gradle stages shared Java and Python from app. Supply ARM64 extensions, the hosted runtime and local asset bundles separately.

## Source changes and verification

This kit includes the matching Windows launcher, campaign assistant, LAN peer, Android project and native changes. The matching programs are `HLEIG-Godot-Windows-x64-B4.zip` and `HLEIG-Godot-Android-arm64-B4.apk`. B4.json records the build inputs and program hashes. Rebuilding requires your own game assets, the corresponding native SDK, full host project and dependencies.

Run `python -B verify.py` here using Python 3.10 or later. Put both programs in the same directory and run `python -B verify.py --packages <package-directory>` to verify both archives and their members without extracting them. The paths in program.sha256 are relative to the Windows ZIP's top-level directory. The paths in android.sha256 start at the APK root. The file sources.sha256 covers this directory except itself. The file packages.sha256 covers both programs.

For Windows, use PowerShell 5.1 and .NET Framework 4.x x64 for the launcher. Use Python and PyInstaller for the peer. The commands above build both components and run the peer tests. Apply the native source changes under native/projects/ds_ignition/src to the matching host checkout with its original compiler flags. room_frame_link.cpp handles the optional self-hosted service prefix.

For Android, use JDK 21, Gradle 8.12, Android Gradle Plugin 8.7.3, Android SDK 35, NDK 29.0.14206865, Chaquopy 17.2.0 and Python 3.13. The arm64-v8a application `org.somjs.hleig.godot.beta` targets API 35 with minimum API 26. Compile native/android/xam_content.cpp with `REX_IGNITION_QA_PROCESS="org.somjs.hleig.godot.beta:campaign"` and relink librexxam.so for this edition. Use the Gradle command above in android/android-app with local paths and cached dependencies. Supply launcher graphics, blank seed files, your own assets and native libraries separately. The publisher handles release signing.

