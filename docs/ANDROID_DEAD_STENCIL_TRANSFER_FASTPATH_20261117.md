# Android dead stencil transfer fast path: 2026-11-17

This change was developed and tested only through ADB on the Xiaomi
`2405CRPFDC`. The tablet was not used and `game/` was not modified.

## Rule

The title repeatedly submits a full-screen rectangle with:

- vertex shader `1E6883FCCDE1F688`;
- rectangle-list topology with three indices;
- no pixel shader;
- no color writes;
- depth writes enabled;
- stencil writes enabled.

The draw fully overwrites the destination depth/stencil data used by the
following pass. Therefore incoming `kColorToStencilBit` and
`kDepthToStencilBit` transfers for that target are dead and can be skipped.

This is not a global transfer switch. Depth transfers for other draws and all
non-stencil transfer modes remain active.

## Implementation

- `IssueDraw` passes an explicit full-screen depth/stencil overwrite flag to the
  Vulkan render-target cache.
- The render-target cache verifies stencil enabled plus at least one non-`Keep`
  stencil operation.
- Only transfer mode bits 4 and 5 are suppressed while handling that draw.
- The reusable SDK patch is
  [`rexglue-android-dead-stencil-transfer.patch`](../patches/rexglue-android-dead-stencil-transfer.patch).

## Measurement

Fixed 10-second title samples:

| Case | Presents | Median present |
| --- | ---: | ---: |
| Before rule | 18-25 | 538-541 ms |
| Rule enabled by default | 33 | 334.7 ms |

The improvement is roughly 38 percent in frame period on this phone. It is not
yet 30 FPS.

## Visual checks

- The Visceral Games logo remained correct without the green scanline produced
  by skipping depth-transfer modes.
- Multiple EA intro frames remained visually consistent.
- A 1.4-second ADB hold on the virtual Start button reached the main menu.
- A 1.2-second hold on virtual A selected `Ignition` and entered its animated
  comic gameplay scene.
- The comic scene rendered correctly and advanced through its skip prompt.
- A second long A hold entered the Hardware Crack minigame with its circuit
  board rendered correctly.
- Save/profile and the other two minigame families still require validation.

At the current approximately 3 FPS rate, a normal short ADB `tap` can start and
end between guest input samples. ADB input validation must use holds long
enough to span at least one guest frame.

## Gameplay measurement

A 12-second sample in the Ignition comic scene produced 33 presents with a
median present time of 353.3 ms. This is roughly 2.8 FPS on the phone. The
optimization therefore remains effective outside the title screen, but the
30 FPS target is still far away.

The Hardware Crack minigame produced 33 presents in 12 seconds with a median
present time of 353.8 ms. It remains responsive enough for slow ADB-driven
input holds and tutorial progression.

## Rejected variants

- Skipping depth-to-depth or color-to-depth transfers produced a green scanline
  at the bottom of the screen.
- Skipping all transfers reached about 156 ms but is too broad for production.
- Skipping stencil clears separately saved only about 41 ms.

## Next

Validate the rule through profile/save and the remaining two minigame
families. Then optimize the remaining approximately 335-355 ms path, primarily
the remaining depth transfers and presentation floor.
