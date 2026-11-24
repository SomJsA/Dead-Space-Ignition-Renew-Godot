# Android render probe: 2026-11-16

The first repeatable black-frame baseline was captured on the phone through ADB.
No PC foreground process and no tablet was used.

## Device and launch state

- Xiaomi `2405CRPFDC` (`dizi`), Android 14, arm64-v8a, Adreno 610.
- Physical display is 1200x1920 at 90 Hz; the active Vulkan surface was
  1920x1112.
- The game root remained app-private at
  `/data/user/0/com.hleig.xbox360/files/x360rs_verified/58410A7B`.
- Three seconds after launch, `DeadSpaceIgnitionActivity` was still the top
  resumed activity.
- The Vulkan provider created a usable swapchain, `LaunchTitle` succeeded,
  audio stayed active, and the first twelve acquisitions all returned
  `VK_SUCCESS`.
- After 83 seconds, the presenter had reached paint 240 without an observed
  present error.

## Visual result

`analysis/android_foreground_probe_20261116.png` is 1920x1200 and only 11,956
bytes. Sampling every second pixel found 45 non-black samples out of 576,000,
all outside the central game area. The central area had zero non-black samples.
The foreground frame is therefore genuinely black, not a stale launcher
capture.

The complete machine-readable record is
`analysis/android_black_reproduction_20261116.json`.

## Current boundary

The Android failure is downstream of surface creation and swapchain present.
The next diagnostic must distinguish these cases:

1. No guest output reaches the presenter mailbox.
2. Guest output reaches the mailbox but no paint flow or pipeline is selected.
3. A final guest-output draw is issued with an invalid or empty source image.
4. Submission and present succeed but the image transition or sampler result is
   still black.

The immediate next change is Android-only instrumentation around
`ConsumeGuestOutput`, mailbox readiness, guest-output properties, selected paint
flow, final draw, submit result, and present result.

## Visible intro result

The instrumentation run now reaches visible Vulkan-rendered content:

- presenter mailbox is inactive and the surface is black until `LaunchTitle`;
- the first guest swap arrives about 6.5 seconds after activity creation;
- guest output is `1280x720` and is painted to `1920x1080` at `(0,60)` inside
  the `1920x1112` surface;
- EA, Dead Space Ignition, and Visceral Games intro frames were captured;
- the first visible intro frame appears after roughly 100 seconds of cold boot
  on the current build and cache state.

The machine-readable evidence is
`analysis/android_visible_intro_20261116.json`.

The earlier black captures were not a failed clear/present path. They occurred
before guest output existed or while the slow intro was still black. A temporary
256x256 magenta `vkCmdClearAttachments` proved that the final render pass,
submit, present, and SurfaceView path all reach the phone. The marker was removed
after that check.

## Input and gamma findings

- ADB `KEYCODE_BUTTON_A` is Android keycode 96. SDL's injected
  `source=SOURCE_UNKNOWN, deviceId=-1` path treats it as keyboard input and logs
  `Unknown keycode 96`, so it does not reach ReXGlue.
- ReXGlue's default A binding uses `Semicolon` or `Space`; ADB
  `KEYCODE_SPACE` is the correct synthetic A input.
- A controlled 120-second comparison showed both the Vulkan compute gamma path
  and the graphics gamma fallback can display visible intro content. Android
  therefore does not currently force one path.
- ReXGlue's `hid.mnk_mode` defaults to false. Keyboard events reached SDL but
  were not exposed as a virtual gamepad. The Android launcher now passes
  `--hid.mnk_mode=true`.
- With that argument, `KEYCODE_ENTER` (Start) advances from the
  `PRESS START BUTTON TO BEGIN` title screen into the post-start intro.
  `KEYCODE_SPACE` is the synthetic A input.

## Remaining render defects

The presenter returns `VK_SUBOPTIMAL_KHR` (`1000001003`) repeatedly. It does not
prevent visible output, but it causes unnecessary swapchain churn and must be
fixed.

Guest output currently advances at about 1.8 FPS in the captured intro
(approximately 555 ms between paint observations). The game is visible but not
playable at the 60 FPS target yet.

The external runtime change is saved as
`patches/rexglue-android-vulkan-render-probe.patch`.
