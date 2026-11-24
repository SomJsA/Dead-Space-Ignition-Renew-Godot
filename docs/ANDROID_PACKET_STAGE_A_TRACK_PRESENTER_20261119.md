# Packet Attack Stage A track presenter (2026-11-19)

## Result

The Packet Attack SHADOW path now publishes the bounded scene trail ring and
draws it over the unchanged guest board. The device reached the verified
Packet Attack scene and kept publishing:

```text
scene        BBA568E0
class        820E81E0
position     -15.927,0.000,300.000
             -> -0.050,0.000,300.000
trail        2/250 -> 37/250 visible records
```

The host Canvas shows a bright track polyline, a diamond at
`scene+0x424/+0x428`, and a bounded diagnostic panel. The guest board,
transfers, resolves, swapchain and present remain untouched.

This is a SHADOW presenter, not a playable replacement renderer.

## Snapshot contract

The native reader now publishes 25 integer fields and 504 floats:

```text
integer fields:
  existing identity/phase/resource fields
  class table
  trail flag + ring index + two gap indices + capacity
  style + packed color
  path active + two lookup candidates + animation tick

float fields:
  0 steering
  1 position x
  2 position y
  3 position z
  4..503 250 interleaved {x,y} trail points
```

The full 4064-byte base scene is not copied as a stable pointer. Every value is
copied into an immutable snapshot. The 250 trail records are read as 8-byte
pairs so a read cannot straddle a guest page boundary.

Validation failure is bounded and diagnostic:

```text
Packet shadow read rejected scene=... class=... reason=...
```

Accepted publication is logged at most once per second:

```text
Packet shadow published sequence=... scene=...
position=... trail=index/capacity
```

## Publication rate

Hardware Crack retains its 100 ms diagnostic interval. Packet Attack now uses a
33 ms publish interval, with a strict `Canvas` redraw only when a newer
snapshot arrives.

The verified run still advanced the native sequence at roughly the guest update
rate, not at 30 Hz. The guest update and present bottleneck therefore remains
the limiting factor. This patch does not claim a playable frame rate.

## Device measurements

The 30-second stable window after host publication:

| Metric | Value |
| --- | ---: |
| Present calls | 48 |
| Effective present Hz | 1.589 |
| Present API p50 | 698,147 us |
| Present API p95 | 755,941 us |
| Present interval p50 | 802 ms |
| Present interval p95 | 833 ms |
| Script rate p50 | 35.44 Hz |
| Script rate p95 | 40.53 Hz |

The host overlay is therefore correct as a shadow view but is not playable at
this performance level. The next measured gate is the draw-lease candidate
evaluation, followed by a precise scene-owned suppression experiment; neither
is enabled by this patch.

## Visual evidence

- Full device capture:
  `analysis/android_packet_stage_a_presenter_v4_20261119.png`
  - 1,914,561 bytes
  - SHA-256 `FC357BE997A082D77C003ABA3240DA144E19361F76452047ECE9F2E15FDED978`
- Review-sized capture:
  `analysis/android_packet_stage_a_presenter_v4_20261119_small.jpg`
  - SHA-256 `16F541FE38843460CDF439DD095D154923820A0E07D413F3812E3F2B991F3800`
- Device log:
  `analysis/android_packet_stage_a_presenter_v4_20261119.logcat.txt`
  - 10,645 bytes
  - SHA-256 `094392AE8037DC4A44238ED151D9325A38C5C2DA46BEE38C9EFEEDFB5E39B9CA`
- Structured summary:
  `analysis/android_packet_stage_a_presenter_v4_20261119.summary.json`

At the end of the run the process was force-stopped and the tablet returned to
`mWakefulness=Asleep` at 98% / 27.2 C.

## Build

| Artifact | SHA-256 |
| --- | --- |
| APK | `788E4420F104EA28EAACBC9E535157D7A3BE987CD4AA79A0AD8DEAACF965C8F5` |
| staged `libmain.so` | `A49390A5B55DC9EFBC0F36C4ED4BEA10E61F173CDC0359F89FC07E8D8F3502E8` |
| `librexgpu-xenos-vulkan.so` | `5A98BBFFEC6C7EE7E5165D2BFECDBBA669D8BA674DA7DFE7B779AD037600741D` |

The APK was installed with `adb install -r`. The installed stripped
`libmain.so` and Vulkan runtime hashes were checked from the package library
directory:

```text
installed libmain.so
  76BDB41D560FADBEDDEA4383D882C52DA6F86835E1185BB8D5700A40F67CF2F6
installed librexgpu-xenos-vulkan.so
  8DFB7023B44A78275BBA86919F212AAC6D587306617E6908F221CAD8D3AA61AC
```

## Verification

```text
native host_scene_shadow test        passed
Android JVM testDebugUnitTest        passed
Gradle assembleDebug                 passed
Device Packet Attack snapshot        passed
Guest board remains visible          passed
Input/stick transition to scene      observed
Draw/transfer/present suppression    disabled
game/ modified                       no
```

The full-screen overlay is non-clickable, non-focusable, returns `false` from
`onTouchEvent()`, and has no native surface. A later touch pass must still
measure passthrough latency on the real virtual controller.

## Rollback

```text
debug.hleig.packet_shadow=0
```

Source rollback is the revert of this change. No game data or save migration is
involved.
