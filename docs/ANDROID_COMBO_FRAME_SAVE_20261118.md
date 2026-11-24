# Android frame diagnostics + saved-game combo build

Date: 2026-11-18

Status: both SDK patches apply cleanly, all requested arm64 libraries build,
save host tests pass, and all 50 Android JVM tests pass.

## Sources

- Repository branch: `codex/android-combo-frame-save`
- Repository base: `ac866712147d8956878835374adce05169540dc2` (`main`)
- Isolated worktree:
  `C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-android-combo`
- Isolated SDK:
  `C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_combo_20261118`

Inputs:

| Patch | SHA-256 | Bytes |
| --- | --- | ---: |
| `patches/rexglue-android-frame-diagnostics.patch` | `7BE20D60D617F6FA97BC70B0FEC9324BA4368D8991BD45A59C588C6CB1D5BC14` | 13,659 |
| `patches/rexglue-android-save-bridge.patch` | `B5848821C174526C7A1A349D817376FBF5EB1690E4D9F3911013DAE40E202DDB` | 51,692 |

Both patches passed `git apply --check` together before application. No patch
conflict occurred and no context repair was needed.

## Build sequence

The SDK was configured for:

```text
Android arm64-v8a
API 26
Release
Clang/NDK 29.0.14206865
C++23
Vulkan enabled
```

Requested SDK targets:

```text
rexxam
rexgpu-xenos-vulkan
```

Title target:

```text
ds_ignition
```

The first `libmain.so` link attempt occurred before the new worktree had
generated `generated/default/sources.cmake`, so that first configure did not
see the recompiled object target. Codegen then completed; re-running configure
against the same build tree admitted `ds_ignition_recompiled`, and the retry
link succeeded. This was a cold-build ordering issue, not a patch conflict.

The worktree does not track the large XEX. The manifest temporarily pointed to
the main checkout's read-only `game/unpacked/default.xex` for codegen, then was
restored. No file under `game/` changed. `android-app/app/src/main/jniLibs` was
not modified.

## Artifacts

Stable ignored copies:

```text
build/combo/arm64-v8a/
```

| Artifact | SHA-256 | Bytes |
| --- | --- | ---: |
| `libmain.so` | `B5F41706478FA47FF551A361EE1E45545C253B4AAA332A7461B2283811F5D3D9` | 18,904,896 |
| `librexxam.so` | `FC2A1DD1FC7A176EAD1066ADAF39E6E6950707AE54560071C11603E593814A49` | 17,607,960 |
| `librexgpu-xenos-vulkan.so` | `AA4AE4D80FE9D4CE477ECCD47CE55465EB5CEAF17CA67BA0CC3B030BB82916EF` | 52,422,296 |

All three are ELF64, little-endian, `DYN`, machine `AArch64`.

## Symbol verification

`libmain.so` exports:

```text
Java_com_hleig_xbox360_FrameStatsBridge_nativeIsAvailable
Java_com_hleig_xbox360_FrameStatsBridge_nativeGetSnapshot
Java_com_hleig_xbox360_FrameStatsBridge_nativeCopyRecentFrames
```

`librexgpu-xenos-vulkan.so` exports:

```text
rexgpu_frame_diagnostics_abi_version
rexgpu_frame_diagnostics_get
rexgpu_frame_diagnostics_copy_frames
```

`librexxam.so` contains defined local symbols for:

```text
rex::xam::save_bridge::Validate
rex::xam::save_bridge::Transaction::Begin
rex::xam::save_bridge::Transaction::Finalize
rex::xam::ContentManager::CreateSavedGameContent
```

Its strings include `.SaveGame.bridge-{}`,
`.SaveGame.header.bridge-{}`, and `vt3_save.bin`.

## Tests

Save host contract tests:

```text
saved-game host contract tests passed
```

Android JVM tests:

```text
BUILD SUCCESSFUL
tests=50 failures=0 errors=0 skipped=0
```

The first JVM invocation stopped during Gradle configuration because
`ANDROID_HOME` was unset. Setting it to the existing Android SDK and rerunning
without code changes passed. The failed invocation log is retained separately.

## Logs

Stable ignored logs:

```text
build/combo/logs/sdk-configure.log
build/combo/logs/sdk-build-rexxam-vulkan.log
build/combo/logs/title-configure.log
build/combo/logs/title-build-libmain.log
build/combo/logs/title-reconfigure-after-codegen.log
build/combo/logs/title-build-libmain-retry.log
build/combo/logs/save-host-configure.log
build/combo/logs/save-host-build.log
build/combo/logs/save-host-run.log
build/combo/logs/android-jvm-tests.log
build/combo/logs/android-jvm-tests-retry.log
build/combo/logs/abi-symbol-check.log
```

`title-build-libmain.log` is the retained cold-order failure;
`title-build-libmain-retry.log` is the successful rebuilt link.

## Constraints

- No ADB command was run.
- No tablet was operated.
- No `game/` file was modified.
- No shared main working tree was switched or relocated.
- No shared SDK source was modified.
- No `jniLibs` file was overwritten.

## Mainline device smoke

The three combined libraries were copied into the ignored mainline
`jniLibs/arm64-v8a` staging directory and packaged into the debug APK. The
resulting APK was installed over ADB and started for a bounded 15-second smoke:

```text
libmain.so
  18904896 bytes
  sha256: B5F41706478FA47FF551A361EE1E45545C253B4AAA332A7461B2283811F5D3D9

librexxam.so
  17607960 bytes
  sha256: FC2A1DD1FC7A176EAD1066ADAF39E6E6950707AE54560071C11603E593814A49

librexgpu-xenos-vulkan.so
  52422296 bytes
  sha256: AA4AE4D80FE9D4CE477ECCD47CE55465EB5CEAF17CA67BA0CC3B030BB82916EF
```

The app reached guest paint/present, the frame diagnostics bridge continued to
populate the overlay, and the save bridge loaded without a crash:

```text
FPS 2.9  low 2.1  avg 7.6
frame 347.8 ms  p95 348.9  max 466.7
present avg 41.08  p95 337.90  max 446.27 ms
seq 97 | 1920x1200 | guest ok/1 | present 0x3B9ACDEB
```

The package/header staged for the preceding save-load probe remained visible
at the expected user root. This smoke run validates ABI coexistence and
startup, not creation through the guest save UI.

Evidence:

- Device overlay:
  [`android_combo_libs_smoke_20261118.png`](../analysis/android_combo_libs_smoke_20261118.png)
  (SHA-256
  `5B232AA11F4D86C8E616FFF149F4EEC896BAB491EE7E9B44CF47C39400829676`)
- Filtered startup/save/GPU log:
  [`android_combo_libs_smoke_20261118.txt`](../analysis/android_combo_libs_smoke_20261118.txt)
  (SHA-256
  `F7F920D2243DE25BA84957AD8800BD269F64834114CC55315F1CEA884F4D7B02`)
- Debug APK:
  `android-app/app/build/outputs/apk/debug/app-debug.apk`
  (25,360,578 bytes, SHA-256
  `BF5D2C1CFA4FE3F00C7B73585E0AB5222F48BD251132FE9EA9E581BFC1DE45F7`)

The app was force-stopped, debug properties were reset, and the tablet returned
to `mWakefulness=Asleep` at 100%, 23.2 C and on AC power.
