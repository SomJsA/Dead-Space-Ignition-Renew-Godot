# Android startup visibility timeline: 2026-11-18

## Observation

A bounded cold start was sampled at 20, 60 and 100 seconds while the app
remained the resumed foreground activity:

| Time | Visible state | Native state |
| ---: | --- | --- |
| 20 s | black surface plus input/diagnostic overlays | guest present sequence active, first content is clear-only |
| 60 s | green clear | 1280x720 guest mailbox active, presents continue |
| 100 s | real title background and sign-in warning | title prompt and `OK (A)` are visible |

This reproduces the user-visible "long black startup" and proves the process is
not hung. The first native surface is created much earlier than the first
meaningful title frame, but there are several seconds with no visually useful
guest content.

## Current interpretation

- The black interval is not an Android Surface/Swapchain creation failure.
  Present calls are succeeding throughout.
- It is not yet the later post-movie black/green transition. The green clear
  appears as an intermediate startup state, then the real title appears.
- The expensive path remains guest initialization plus the first scene
  bootstrap at roughly 2.5 to 3 FPS. Vulkan present API time is visible in the
  overlay but is downstream of the guest work.
- The sign-in warning is present as soon as the real title appears and still
  requires A before Start.

## Product impact

The current APK needs a host-side startup presentation layer. A black
`SurfaceView` for nearly a minute looks like a crash even when native work is
progressing. The launcher/native handoff should show one of:

- a stable branded loading frame;
- a stage line updated from the diagnostics bridge;
- a bounded "first guest paint pending" indicator;
- an optional pre-rendered shader/title warm-up sequence.

That layer must not add another full-screen GPU renderer while the guest is
already struggling for CPU. A lightweight Android View or cached bitmap is the
first option. The diagnostic overlay already provides progress data and can
remain non-interactive.

## Measurement

The process was the resumed foreground activity at all three samples. A later
run showed native present intervals of roughly 350 to 400 ms while continuing
to paint. The sample was stopped only after the user-visible progress check;
for interactive inspection the Activity is intentionally allowed to keep the
screen on.

Evidence:

- Three-state startup contact sheet:
  [`android_progress_black_contact_20261118.jpg`](../analysis/android_progress_black_contact_20261118.jpg)
  (SHA-256
  `BB48571DCE1995A31B6DF97D9D5B25F70FF05AD2ACC32624DF58860AEB245466`)
- Filtered lifecycle/present log:
  [`android_startup_visibility_timeline_20261118.txt`](../analysis/android_startup_visibility_timeline_20261118.txt)
  (SHA-256
  `6A9092A88692413E3DA9CC2191CD8F62E1F3F27BE8DCC0241127C841264185CD`)

## Next

1. Add a host loading page before the guest title becomes visible.
2. Feed it the existing `FrameStatsBridge` sequence plus a simple stage enum
   (`native_init`, `surface_ready`, `guest_clear`, `title_visible`).
3. Only hide the host page after a non-black central image sample or an
   explicit title scene marker.
4. Keep the existing power gate and do not keep a hidden background process
   alive after the user leaves.
