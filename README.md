# Dead Space Ignition · GodotRemake

### [0.97 公开测试版 / Public test build](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/tag/v0.97)

[Windows x64](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/download/v0.97/somjs-dead-space-ignition-godotremake-windows-x64-0.97.zip) · [Android arm64](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/download/v0.97/somjs-dead-space-ignition-godotremake-android-arm64-0.97.apk) · [iOS 16.3+ arm64](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/download/v0.97/somjs-dead-space-ignition-godotremake-ios-arm64-0.97-unsigned.ipa)

[获取数据 / Get Franco.marker](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Franco-Tools/blob/main/HOW_TO_GET_FRANCO.md) · [iOS 自签与导入 / Installation](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/download/v0.97/INSTALL-iOS-0.97.md) · [SHA-256](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/download/v0.97/0.97-SHA256SUMS.txt) · [0.97 源码增量 / Source overlay](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Godot/releases/download/v0.97/godotremake-0.97-source-overlay.zip)

**检查更新**　Windows 在启动器右上角，Android 和 iOS 在启动器设置中。点击后才会查询 GitHub，下载与安装由你决定。本版修复了部分中文 Windows 环境下战役无法启动、硬件破解点格后道具操作、剧情跳转和部分画面缺失问题。

**Check for updates** in the top-right corner of the Windows launcher or in launcher settings on Android and iOS. Checks run on request. You choose when to download and install. This build fixes campaign startup on some Chinese Windows installations, tool input in Hardware Crack, Story Tree jumps and missing visual effects.

本版提供三个存档槽、剧情树升级补齐、触控和语言设置。01 使用原存档目录。三端共用单独的游戏数据。Windows 和 Android 可选服务器 T，也支持离线战役和局域网。iOS 提供未签 IPA，无需 JIT，联机仅限局域网。

Slot 01 uses your original campaign folder. Two extra slots, chapter-aware RIG upgrades, touch controls and language settings are included. Import the same separate game data on all platforms. Windows and Android offer optional Server T pairing through [Account Center](https://49.235.178.131/accounts/#en). iOS uses an unsigned IPA and supports LAN play without JIT.

[全部项目 / Project hub](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Hub) · [问题反馈 / Report a bug](https://github.com/SomJsA/Dead-Space-Ignition-Renew-Hub/issues)

## Earlier development notes

This repository develops the Godot-led Windows and Android client. The original
runtime remains the authority for gameplay, synchronized updates and saves.
[Client architecture and stock checkpoint](docs/GODOT_CLIENT_ARCHITECTURE.md)

## Native reference during the migration

This repository is an independent feasibility and implementation branch for a native PC/Android port of **Dead Space Ignition** from the Xbox 360/XBLA release.

The active product goal is a playable Windows build at a stable 60 FPS and a playable Android build at a stable 30 FPS on the declared test configurations. [Acceptance criteria](GOALS.md)

The Android release targets supported Qualcomm Snapdragon and MediaTek Dimensity devices through their stock Vulkan drivers. [Android compatibility requirements](GOALS.md#android-distribution-and-gpu-compatibility)

The [build and acceptance index](docs/BUILD_AND_EVIDENCE_INDEX.md) identifies the Android and Windows baselines, the ReXGlue inputs, and the evidence for each acceptance step.

For Windows at 1280×720 and 1× internal resolution, run `.\scripts\run-pc.ps1 -Profile native` from this repository. This profile uses the game's texture filtering, which reduces stair-stepping along the cyan hexagons in System Override. [Same-board comparison](docs/PC_SINGLE_MIP_SHARPNESS_20261115.md#system-override-at-1)

The existing PS3 recompilation project remains separate. This repository contains only tooling, notes, analysis, and reproducible metadata. The acquired game package and extracted LIVE payload stay local and are ignored by Git.

## Source intake

- Archive: `D:\DW\Dead Space - Ignition (World) (XBLA).7z`
- Archive SHA-256: `C1DA2B57B5ACDA4A8B61B6513F84DA1102E384A8A99842610986F4E595318F6B`
- Archive size: `1,573,312,063` bytes
- Container signature: `LIVE` at offset `0`
- Extracted payload size: `1,756,344,320` bytes
- Extracted payload SHA-256: `DA6B7B184957CBF8DCC6E5A0C4B07EA48AD8748C4CF95E0D50EBFBB37A656324`

The payload is an Xbox 360 LIVE/STFS-style container under `game/`. It has been unpacked into 333 local files, including `default.xex`, movies, localized STZ resources, minigame data, and shader caches.

## Initial decision

This is a feasibility branch, not a replacement for the PS3 project. The first milestone is to identify the LIVE package layout and recover the executable metadata, then test whether the title is a practical ReXGlue/XenonRecomp candidate.

## Planned milestones

The release-oriented milestones and acceptance gates are in [GOALS.md](GOALS.md). The immediate technical sequence is:

1. Parse the LIVE/STFS container and inventory its files without committing game data.
2. Locate and identify the XEX, title ID, media ID, and executable sections.
3. Build a minimal ReXGlue/XenonRecomp analysis harness.
4. Reach the title screen or obtain a concrete blocker.
5. Compare the effort and runtime coverage against the existing PS3 route before deciding whether to continue.

## Legal boundary

Use only game files that you legally own. Do not commit the archive, extracted payload, XEX, decrypted code, or generated game code to this repository.
