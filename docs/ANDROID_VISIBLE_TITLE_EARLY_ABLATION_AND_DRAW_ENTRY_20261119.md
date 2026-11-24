# Android visible-title early ablation and draw-entry identity: 2026-11-19

## Scope

This record closes two loose ends from the visible-title investigation:

- what the `early` draw ablation proves about the title frame floor;
- why a frame reports roughly 160 draw entries but the draw-identity probe
  records only four successful raster-draw identities.

The probe is diagnostic-only and does not authorize scene suppression.

## Early ablation

Setup:

```text
debug.hleig.phase_trace=1
debug.hleig.draw_ablation=early
debug.hleig.android_present_mode=inline
debug.hleig.vulkan_black_frame=0
debug.hleig.hardware_crack_probe=0
```

The captured phase log contains 985 frame records. The frame counter advances
984 times over 16.4 seconds, corresponding to approximately 60 FPS in the
ablation condition.

| Metric | p50 | p95 |
| --- | ---: | ---: |
| Frame interval | 17 ms | 18 ms |
| PM4 phase | 15,673 us | 18,008 us |
| Draw entry | small | small |
| Present API | 492 us | 1,139 us |
| Draw entries | 159 | 161 |

In `early` mode, every `IssueDraw` returns before render-target update,
transfer, resolve, pipeline setup and the final Vulkan draw. The log therefore
shows zero RT updates, zero transfer calls and zero resolve calls for these
frames.

Interpretation:

- final raster draws plus their attached render-target update/transfer/resolve
  work account for the difference between the normal visible-title cadence and
  this ablation;
- the CPU present API is not the title floor;
- this result cannot be used as proof that a production renderer can simply
  delete all draws, because it also removes GPU-side state materialization that
  normal rendering depends on.

## Draw-entry count versus successful identities

The normal title capture reports:

| Field | p50 / observed |
| --- | ---: |
| Frame interval | approximately 388-399 ms |
| PM4 | approximately 388-399 ms |
| Draw entry | approximately 5-13 ms |
| Draw entries | 160-162 |
| RT updates | 142-144 |
| Transfers | 150-152 |
| Resolves | 16 |
| Present API | approximately 357-381 ms |

The draw-identity probe captured 4 successful raster identities in the
four-second logging window. All four use:

```text
vs=65F1B25C42E5FE1E
ps=4DD3D4116220DB6A
prim=13
cm=0000000F
ds=00708760
rp=00000008
rt1=00008000,0,16,0,0,0
```

The index counts were 12, 16, 300 and 36. One successful identity was recorded
for each index count.

The `draw_entries` counter increments at `IssueDraw` entry. A later
frame-scoped classifier measured the stable title as 141 raster draws, 16 EDRAM
copies and 2 no-raster-output entries per frame. All 141 raster calls reached
render-target update, but they reused only four unique identity tuples.

The earlier inference that most entries were early EDRAM copies was therefore
incorrect. The draw-identity probe deduplicates identities and is not a count of
total raster draws. See
[`ANDROID_DRAW_TRANSFER_CLASSIFICATION_20261119.md`](ANDROID_DRAW_TRANSFER_CLASSIFICATION_20261119.md).

The Vulkan command processor can return before the identity probe for several
normal paths, including:

- `RB_MODECONTROL.edram_mode == kCopy`, which dispatches to `IssueCopy`;
- zero surface pitch during rasterization;
- no rasterization and no memexport;
- rasterization that resolves to no pixel work and no memexport.

The same capture contains 1,023 transfer identities and 264 resolve identities.
The stable-frame classification separately counts roughly 149 transfer calls
and 16 resolves per frame. Excluding one identity tuple would not remove the
other three raster families or the ownership-transfer workload.

## Transfer-mode inventory

The four-second draw-family capture observed:

| Transfer mode | Records |
| ---: | ---: |
| 0 | 77 |
| 1 | 143 |
| 2 | 187 |
| 3 | 187 |
| 4 | 88 |
| 5 | 242 |
| 6 | 11 |
| 7 | 66 |
| 9 | 22 |

Resolve records were 88 clears and 176 copies.

This supports the next experiment: a default-off diagnostic classification of
copy/materialization paths and a single-mode transfer ablation that preserves
the normal final draw, fallback state and resolve/readback semantics.

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_visible_title_early_20261119.logcat.txt` | 697728 | `12B5970FE31AC5815A57FE9E310612C56E0AF2AA758468957BE3491F445CD0AF` |
| `analysis/android_visible_title_early_20261119.png` | 112213 | `4491C02D64863319142BB1236833886C413510244AE04FAFA458615C0D8923E0` |
| `analysis/android_visible_title_draw_families_20261119.logcat.txt` | 251285 | `D13F07325B55EF94ADCD73242C30953B76511E5D4432F1BB88E200BF86A94E37` |
| `analysis/android_visible_title_draw_families2_20261119.logcat.txt` | 239410 | `4F921A3F6FB73779F6AE77733F10E74D051F9E3E0634618F4006C3DA8D038282` |
| `analysis/android_visible_title_draw_families2_20261119.json` | 3988 | `823CB78C783ECE1C97EE0CA5A1EB34E90066B41C82EC1F0E13959006F2519AEB` |
| `analysis/android_visible_title_draw_families2_20261119.png` | 1271028 | `7415750BF4C4768925275CE02404CB42AB9534FEDE28963202D7DC4061EA7EAC` |

The first draw-family log did not contain a successful `HLEIG-DRAWID` draw
record and is retained only as a failed-capture datapoint. The second log is the
authoritative draw-family capture.

The device was force-stopped and the screen returned to asleep after each run.
