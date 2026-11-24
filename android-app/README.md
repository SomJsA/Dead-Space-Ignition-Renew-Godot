# Android launcher probe

This is the Android product shell for the ReXGlue title. The app starts through
`LauncherActivity`, which owns language, subtitle, graphics, virtual-controller and
experimental playback options. The native title is loaded as `libmain.so` by
`DeadSpaceIgnitionActivity`.

The APK does not include the Xbox game data. Stage the verified `58410A7B` tree under:

```text
<app files>/game/x360rs_verified/58410A7B
```

The launcher first checks the app-specific external files directory:

```text
Android/data/com.hleig.xbox360/files/x360rs_verified/58410A7B
```

and falls back to the private files directory. The tree is accepted when it
contains `default.xex`; the launcher does not copy or modify the game data.

The current source-probe build is staged with:

```powershell
.\scripts\stage-android.ps1
Push-Location android-app
.\gradlew.bat assembleDebug
Pop-Location
```

This produces an APK shell and validates packaging. Device launch still requires the local game root to be staged before the title can render.

Settings are stored in the `launcher` SharedPreferences file. The selected UI
language is applied to both the launcher and SDL Activity. Movie subtitles have
an independent enable switch and subtitle-language preference. Follow System
subtitles use a separately captured device locale, and external SRT lookup
tries language-specific and parent-language names before bare
`host_movies/<Movie>.srt`; see `localization/README.md`.

In **Graphics**, asynchronous shader compilation and native 2× MSAA can be
set independently to Auto, On or Off. The launcher saves the choices locally
and the game reads them at startup. Auto uses the engine defaults. Vulkan still
checks the device's capabilities when a setting is explicitly enabled.

Builds that include the host-movie Vulkan output lease and scheduling patch
also expose **GPU scheduling during host movies**. The game reads its
independent setting during SDL startup. Auto and On when supported use the
32 ms post-fence yield on the qualified stock Adreno 610 driver while the
movie owns the display. The `HLEIG-GFX` startup log records the effective
setting and fallback reason. Set `has_host_movie_gpu_yield` only when packaging
a native runtime and host-movie bridge that support the feature.

The internal build with embedded game data loads the Chinese game text by
default. `guest_text_language_tag` remains reserved for switching game-text
packs. Embedded builds use the included font for the Chinese in-game room
status.

The launcher also provides a single "restore default settings" action. It
clears all launcher preferences and recreates the UI with Follow System
language, subtitles off, default overlay opacity, host movies off and graphics
choices set to Auto.

The game is opened through `LauncherActivity` only; the SDL title Activity is
non-exported. The launcher blocks startup at 5% battery or 45 C before the SDL
Activity can load native libraries, while the title Activity repeats the check
for lifecycle recovery. A resumed game keeps the screen on for non-interactive
animation sequences. Pausing clears that flag and schedules task shutdown after
five seconds with the screen off or thirty seconds in ordinary background.

Run the host-side launcher tests and APK build with:

```powershell
Push-Location android-app
.\gradlew.bat testDebugUnitTest assembleDebug
Pop-Location
```
