# Android plan: 2026-11-15

The PC path is now code-generated and built. Android remains a separate runtime-port milestone.

## 2026-11-18 status update

The original black-surface bring-up milestone is complete. The Android build
now reaches the product launcher, EA/Dead Space/Visceral intro, title screen,
comic gameplay and Hardware Crack. Virtual XInput and the English/Simplified
Chinese launcher are active.

The current blockers are:

- host Bink completion does not establish the next guest scene;
- the tested tablet remains far below the required 30 FPS in active gameplay;
- real save/cold-relaunch load, suspend/resume and end-to-end play remain
  unvalidated;
- Packet Attack, System Override and action-based touch layouts remain open;
- guest-text localization has a read-only STZ inventory but no writer, font
  binding or reviewed zh-CN runtime replacement.

The remaining Android performance gate is stable 30 FPS on the declared tablet,
with PC retaining the 60 FPS target.

## Current evidence

- A foreground black-frame baseline was captured through ADB on 2026-11-16.
  Vulkan surface/swapchain creation, image acquisition, `LaunchTitle`, audio,
  and the present loop all succeed, while the centered game area remains
  black. See [`ANDROID_RENDER_PROBE_20261116.md`](ANDROID_RENDER_PROBE_20261116.md).
- The same ADB build now reaches visible Vulkan-rendered EA, Dead Space
  Ignition, and Visceral Games intro frames. A visible frame follows the first
  guest swap after a long cold-start interval; guest output is 1280x720 and is
  presented into a 1920x1112 surface. See
  [`android_visible_intro_20261116.json`](../analysis/android_visible_intro_20261116.json).
- ADB must use `KEYCODE_SPACE` for the default ReXGlue A binding. Android
  `KEYCODE_BUTTON_A` is not translated by SDL's injected keyboard path.
- The Android launcher now passes `--hid.mnk_mode=true`; without it the keyboard
  reaches SDL but is not exposed as a virtual gamepad. With the option enabled,
  `KEYCODE_ENTER` advances from the title screen into the post-start intro.
- A transparent virtual Xbox 360 controller now supplies both analog sticks,
  A/B/X/Y, Start, and Back through the SDL Android gamepad JNI path. See
  [`ANDROID_VIRTUAL_XINPUT_20261116.md`](ANDROID_VIRTUAL_XINPUT_20261116.md).
- Compute and graphics gamma paths both render visible intro content. The
  remaining render defects are repeated `VK_SUBOPTIMAL_KHR` presentation and
  an observed intro rate near 1.8 FPS.
- Vulkan acquire/submit/present take only 1-3 ms. Guest CPU and synchronization
  dominate frame time, so no 30 FPS claim is valid yet. See
  [`ANDROID_PERFORMANCE_20261116.md`](ANDROID_PERFORMANCE_20261116.md).
- A source-level ReXGlue Android probe now configures successfully for `android-arm64` with the NDK 29.0.14206865 toolchain, API 26, SDL3 Android backends, and Vulkan.
- The probe builds `rexbase`, `rexkernel`, `rexgpu-xenos-vulkan`, `rexxam`, `rexhid`, `rexui`, and `rexapu-sdl3`. The exact artifact list and hashes are recorded in [`analysis/android_runtime_probe_20261115.json`](../analysis/android_runtime_probe_20261115.json).
- The generated `ds_ignition` title itself now cross-compiles as an AArch64 ELF/PIE against that runtime. The title build evidence is recorded in [`analysis/android_title_build_probe_20261115.json`](../analysis/android_title_build_probe_20261115.json).
- An SDL3 Android shell now packages the title as `libmain.so` with the ReXGlue shared libraries; the debug APK build passed. The APK evidence is recorded in [`analysis/android_apk_shell_build_20261115.json`](../analysis/android_apk_shell_build_20261115.json).
- The shell was rebuilt after the portable C resource layer landed. The current
  arm64 debug APK is 23,193,784 bytes with SHA-256
  `843C74EBC4A3F900978887908D2B73CE10AC2A03A95159F827D690CEF79AC3F1`
  after a clean revalidation with Android SDK Platform 35, Build Tools 35.0.0,
  and NDK 29.0.14206865 installed outside the repository.
- The launcher now checks the app-specific external files directory for
  `x360rs_verified/58410A7B` before falling back to private app files, so the
  1.7GB game tree can remain outside the APK.
- A physical Android 14 / arm64 device now loads the shell, creates the Adreno Vulkan device and Android surface, maps the 4.8 GB guest memory, reaches `LaunchTitle`, and keeps an audio track alive. The device probe is recorded in [`analysis/android_device_probe_20261115.json`](../analysis/android_device_probe_20261115.json).
- The probe uses external Android roots for libiconv, libucontext, Vulkan-Headers, and VulkanMemoryAllocator. Those changes are not yet vendored into this project, so this is a runtime bring-up milestone rather than an Android deliverable.
- The downloaded SDK package is Windows `win-amd64`; it cannot be copied into an Android APK.

## Required Android work

1. Build the lifted guest code for `aarch64-linux-android` with the Android NDK. **Complete for the title ELF; device execution is still open.**
2. Port or replace the remaining ReXGlue host/runtime modules that assume desktop process lifecycle and packaging.
3. **Complete the initial SDL3 Activity/APK shell;** the first physical-device launch and Vulkan surface bring-up are complete. The remaining gate is visible title rendering and input.
4. Use the Xenos Vulkan backend; D3D12 is PC-only.
5. Package the native libraries and keep game data external/local-only.
6. Validate the same title screen, three minigames, movies, audio, saves, and suspend/resume behavior.
7. Measure 60 FPS on the declared Android device and resolution after the black-surface issue is resolved.

The Android target is therefore still active, but it must follow the PC runtime bring-up rather than being claimed by the successful PC codegen step.
