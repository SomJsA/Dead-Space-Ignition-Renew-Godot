# Android Frame Diagnostics Bridge

Date: 2026-11-18

## Scope

This change adds the native data path for the Android in-game diagnostic
overlay:

- `librexgpu-xenos-vulkan.so` records every `vkQueuePresentKHR` call.
- A versioned C ABI exposes the latest present data and a 300-frame ring.
- `libmain.so` resolves that ABI from the already loaded Vulkan runtime and
  exposes it through `com.hleig.xbox360.FrameStatsBridge`.
- Pure Java `FrameStats` owns de-duplication, the 300-frame window and
  min/average/p95/max aggregation.
- `FrameDiagnosticsOverlay` is the minimal rendering seam. Activity layout and
  localized overlay text remain a mainline integration task.

No ADB command, device operation, tablet interaction, `game/` write, or build
of the shared `_tmp_rexglue_sdk_20261115` tree was performed.

## Isolation

The existing shared SDK, including its uncommitted Android Vulkan changes, was
copied with:

```powershell
robocopy `
  C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_sdk_20261115 `
  C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_diag_20261118 `
  /E /MT:16 /R:1 /W:1 /XJ /NFL /NDL /NP
```

A Robocopy exit code from 0 through 7 means success. All SDK source edits and
builds below occurred only in `_tmp_rexglue_diag_20261118`.

## C ABI

ABI version: `1`

Ring capacity: `300`

Runtime symbols:

```text
rexgpu_frame_diagnostics_abi_version
rexgpu_frame_diagnostics_get
rexgpu_frame_diagnostics_copy_frames
```

Each frame record contains:

- monotonic guest present sequence;
- present start timestamp;
- start-to-start present interval in microseconds;
- `vkQueuePresentKHR` API duration in microseconds;
- swapchain surface extent;
- exact `VkResult`;
- whether a guest output image was consumed;
- guest mailbox index, or `UINT32_MAX`.

The snapshot contains the same latest values plus recent-window interval and
present-API min/average/p95/max. Percentiles use nearest rank. The first present
has no preceding timestamp and is excluded only from interval statistics.

Ring iteration is explicitly index-wrapped after the ring becomes full; it does
not rely on array contiguity.

## SDK Patch

Apply the runtime portion to an isolated SDK checkout:

```powershell
Set-Location C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_diag_20261118
git apply `
  C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-diag-overlay\patches\rexglue-android-frame-diagnostics.patch
```

The patch changes only:

```text
include/rex/gpu/frame_diagnostics.h
src/gpu/xenos/CMakeLists.txt
src/gpu/xenos/host/frame_diagnostics.cpp
src/gpu/xenos/host/frame_diagnostics.h
src/gpu/xenos/host/vulkan/vulkan_presenter.cpp
```

`vulkan_presenter.cpp` updates surface extent on swapchain connect/disconnect
and records the result after each `vkQueuePresentKHR`. It does not alter clear,
render-pass, acquire, submit, or present behavior.

## Build Commands

Configure the isolated runtime build:

```powershell
& 'E:\CodexBuilds\DSWII-XR-20261102\android-sdk\cmake\3.31.6\bin\cmake.exe' `
  --fresh `
  -S C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_diag_20261118 `
  -B C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_diag_20261118/out/build/android-arm64-diag `
  -G Ninja `
  -DCMAKE_MAKE_PROGRAM=E:/CodexBuilds/DSWII-XR-20261102/android-sdk/cmake/3.31.6/bin/ninja.exe `
  -DCMAKE_TOOLCHAIN_FILE=E:/CodexBuilds/DSWII-XR-20261102/android-sdk/ndk/29.0.14206865/build/cmake/android.toolchain.cmake `
  -DANDROID_ABI=arm64-v8a `
  -DANDROID_PLATFORM=android-26 `
  -DCMAKE_BUILD_TYPE=Release `
  -DREXGLUE_BUILD_TESTS=OFF `
  -DREXGLUE_BUILD_PPC_TESTS=OFF `
  -DREXGLUE_ENABLE_TRACY=OFF `
  -DREXGLUE_ENABLE_PERF_COUNTERS=OFF `
  -DREXGLUE_ANDROID_ICONV_ROOT=E:/CodexBuilds/DSWII-Android-v29-20261114/source/Externals/libiconv `
  -DREXGLUE_ANDROID_LIBUCONTEXT_ROOT=C:/Users/somjs/Documents/ChatGPT/_tmp_libucontext_20261115 `
  -DREXGLUE_VMA_INCLUDE_DIR=E:/CodexBuilds/DSWII-Android-v29-20261114/source/Externals/VulkanMemoryAllocator/include `
  -DVulkan_INCLUDE_DIR=E:/CodexBuilds/DSWII-Android-v29-20261114/source/Externals/Vulkan-Headers/include
```

Build the runtime:

```powershell
& 'E:\CodexBuilds\DSWII-XR-20261102\android-sdk\cmake\3.31.6\bin\cmake.exe' `
  --build C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_diag_20261118/out/build/android-arm64-diag `
  --target rexgpu-xenos-vulkan `
  -j 16
```

Configure `libmain` against the isolated SDK:

```powershell
& 'E:\CodexBuilds\DSWII-XR-20261102\android-sdk\cmake\3.31.6\bin\cmake.exe' `
  --fresh `
  -S C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-diag-overlay/projects/ds_ignition `
  -B C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-diag-overlay/projects/ds_ignition/out/build/android-arm64-diag `
  -G Ninja `
  -DCMAKE_MAKE_PROGRAM=E:/CodexBuilds/DSWII-XR-20261102/android-sdk/cmake/3.31.6/bin/ninja.exe `
  -DCMAKE_TOOLCHAIN_FILE=E:/CodexBuilds/DSWII-XR-20261102/android-sdk/ndk/29.0.14206865/build/cmake/android.toolchain.cmake `
  -DANDROID_ABI=arm64-v8a `
  -DANDROID_PLATFORM=android-26 `
  -DCMAKE_BUILD_TYPE=Release `
  -DREXSDK_DIR=C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_diag_20261118 `
  -DREXGLUE_BUILD_TESTS=OFF `
  -DREXGLUE_BUILD_PPC_TESTS=OFF `
  -DREXGLUE_ENABLE_TRACY=OFF `
  -DREXGLUE_ENABLE_PERF_COUNTERS=OFF `
  -DREXGLUE_ANDROID_ICONV_ROOT=E:/CodexBuilds/DSWII-Android-v29-20261114/source/Externals/libiconv `
  -DREXGLUE_ANDROID_LIBUCONTEXT_ROOT=C:/Users/somjs/Documents/ChatGPT/_tmp_libucontext_20261115 `
  -DREXGLUE_VMA_INCLUDE_DIR=E:/CodexBuilds/DSWII-Android-v29-20261114/source/Externals/VulkanMemoryAllocator/include `
  -DVulkan_INCLUDE_DIR=E:/CodexBuilds/DSWII-Android-v29-20261114/source/Externals/Vulkan-Headers/include `
  -DREXGLUE_CODEGEN_TOOL=C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_sdk_20261115/out/win-amd64/Release/rexglue.exe
```

`REXGLUE_CODEGEN_TOOL` is a read-only host executable used because the Android
cross-build's `rexglue` target is AArch64 and cannot run on the Windows host.
It reads the verified XEX and writes generated sources only under this
worktree. The tracked manifest was restored to its relative game path after
the build; no game file was written.

Build `libmain.so`:

```powershell
& 'E:\CodexBuilds\DSWII-XR-20261102\android-sdk\cmake\3.31.6\bin\cmake.exe' `
  --build C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-diag-overlay/projects/ds_ignition/out/build/android-arm64-diag `
  --target ds_ignition `
  -j 16
```

Run the Java tests:

```powershell
Set-Location C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-diag-overlay\android-app
cmd /c gradlew.bat testDebugUnitTest --no-daemon
```

## Verification

Build results:

| Artifact | SHA-256 | Bytes |
| --- | --- | ---: |
| `librexgpu-xenos-vulkan.so` | `055396c4ab1c458ceca53e2f9be69f389aacd245d3e0a0a51cc0f14ee8e19353` | 52,410,784 |
| `libmain.so` | `e0eb9d7e2e2633d42e084f6b3e5baad1670fe79ea3c012ec353f59b73641d32f` | 18,904,656 |

Stable ignored copies are under:

```text
build/android-frame-stats/librexgpu-xenos-vulkan.so
build/android-frame-stats/libmain.so
```

Both files were checked with `llvm-readelf` as ELF64 `DYN` AArch64 objects.
Required dynamic symbols are present:

```text
rexgpu_frame_diagnostics_abi_version
rexgpu_frame_diagnostics_get
rexgpu_frame_diagnostics_copy_frames
Java_com_hleig_xbox360_FrameStatsBridge_nativeIsAvailable
Java_com_hleig_xbox360_FrameStatsBridge_nativeGetSnapshot
Java_com_hleig_xbox360_FrameStatsBridge_nativeCopyRecentFrames
```

`gradlew testDebugUnitTest` passed. New tests cover sequence de-duplication,
300-frame retention behavior, nearest-rank p95, initial interval exclusion and
JNI frame-array decoding.

Patch SHA-256:

```text
7be20d60d617f6fa97bc70b0fec9324ba4368d8991bd45a59c588c6cb1d5bc14
```

## Mainline integration and device sample

The mainline launcher overlay now consumes `FrameStatsBridge.refresh()` at a
500 ms UI cadence. It uses the native ring instead of treating Android UI
callback cadence as guest FPS. The two rebuilt libraries are staged in
`android-app/app/src/main/jniLibs/arm64-v8a`:

```text
librexgpu-xenos-vulkan.so
  bytes: 52410784
  sha256: 055396C4AB1C458CECA53E2F9BE69F389AACD245D3E0A0A51CC0F14EE8E19353

libmain.so
  bytes: 18904656
  sha256: E0EB9D7E2E2633D42E084F6B3E5BAAD1670FE79EA3C012EC353F59B73641D32F
```

A short physical-device ADB run produced live native values:

```text
FPS 2.7  low 2.2  avg 6.6
frame 365.4 ms  p95 366.0  max 449.4
present avg 65.58  p95 348.80  max 434.01 ms
seq 104 | 1920x1200 | guest ok/0 | present 0x3B9ACDEB
```

The first poll occurred a few milliseconds before the Vulkan module became
visible and logged `Vulkan diagnostics runtime is not loaded`. The bridge
retries lookup; later polls resolved the runtime and populated the overlay.
This is expected startup ordering, not a permanent availability failure.

Evidence:

- Device overlay sample:
  [`android_frame_stats_device_20261118.png`](../analysis/android_frame_stats_device_20261118.png)
  (SHA-256
  `09C28F7ED923F6803F43A074279399ED60ECF2E65A4356221DF1CFEB11CEEBCB`)
- Filtered native metrics log:
  [`android_frame_stats_device_20261118.txt`](../analysis/android_frame_stats_device_20261118.txt)
  (SHA-256
  `A3F6D2CC5531B294EB31FF17E31E328AB62E9436AA9762E988330B8EAA2AA8BC`)
- Debug APK:
  `android-app/app/build/outputs/apk/debug/app-debug.apk`
  (25,361,501 bytes, SHA-256
  `2EACF1D83C4882A1F81D0EBFF8E13D1029C45B32CB7542586AEFEC3AACC7A24A`)

The app was force-stopped after the bounded sample and the display returned to
`mWakefulness=Asleep`. Final battery state was 100%, 24.0 C and on AC power.

## Integration Contract

The mainline UI should:

1. Construct one `FrameStats` for the active title session.
2. Call `FrameStatsBridge.refresh(frameStats)` at a low fixed UI cadence, not
   once per rendered frame.
3. Pass `frameStats.snapshot()` to `FrameDiagnosticsOverlay`.
4. Keep the overlay disabled until `FrameStatsBridge.isAvailable()` or the
   first successful refresh.

The bridge retries runtime lookup until the Vulkan module becomes available.
It first uses `RTLD_NOLOAD`, then resolves the loaded library path from
`/proc/self/maps` because the runtime module may be loaded locally by ReXGlue.

## Remaining Risks

- Per instruction, this work was not installed or executed on a device. The
  binary and symbol path are verified, but live Android values are not yet
  captured.
- No Activity/View layout is connected yet; the overlay text, placement,
  enable switch and localization are intentionally deferred.
- A recursive `std::mutex` is used only for the small record update and
  low-frequency snapshot copy. It is not held across Vulkan API calls.
- The C ABI is fixed to version 1 and validates structure size at the getter
  boundary. Future field changes must increment the version.
- PC remains on its existing renderer path. The runtime patch records present
  data generically, but PC overlay wiring and D3D12 parity are not included.

## Rollback

Reverse the SDK patch:

```powershell
Set-Location C:\Users\somjs\Documents\ChatGPT\_tmp_rexglue_diag_20261118
git apply --reverse `
  C:\Users\somjs\Documents\ChatGPT\HLEIG-Xbox360-diag-overlay\patches\rexglue-android-frame-diagnostics.patch
```

Or revert the independent Android diagnostics commit in the main project.
