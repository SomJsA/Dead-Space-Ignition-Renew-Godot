# Android render-target transfer probe: 2026-11-17

This probe used only ADB on the Xiaomi `2405CRPFDC`. The tablet was not used
and `game/` was not modified.

## Result

The host render-target transfer path is the first optimization target with a
large enough payoff for the 30 FPS goal.

In a fixed 12-second sample:

- normal title path: 22 presents, median present 542.1 ms;
- all render-target transfers disabled: 70 presents, median present 156.4 ms;
- the disabled-transfer path advanced through the intro and reached the
  interactive title screen.

The sampled title images were identical at the early comparison point, but
gameplay and minigame correctness have not yet been proven with transfers
globally disabled. The global switch is diagnostic only.

## Steady transfer shape

The recurring title-frame transfer probe showed:

- 2 transfers;
- 5 transfer rectangles;
- 2.62M pixels of transfer area;
- 9 transfer draws;
- 1 stencil clear;
- no host-depth-store dispatches.

Transfer modes observed in the steady state:

- two `kDepthToDepth` invocations;
- two `kDepthToStencilBit` invocations.

## Sub-path isolation

Ten-second dynamic-property samples:

| Case | Presents | Median present |
| --- | ---: | ---: |
| Baseline | 18 | 538.3 ms |
| Skip stencil clear only | 19 | 497.0 ms |
| Skip transfer draws only | 51 | 176.3 ms |
| Skip stencil clear and transfer draws | 56 | 163.5 ms |
| Skip all transfers | 56 | 159.8 ms |

Transfer reconfiguration and the draw submission path dominate; the stencil
clear alone accounts for roughly 41 ms.

Mode-mask samples:

| Skipped modes | Median present |
| --- | ---: |
| None | 538.6 ms |
| `kDepthToDepth` | 495.1 ms |
| `kDepthToStencilBit` | 474.5 ms |
| Both depth modes | 443.1 ms |
| `kColorToStencilBit` | 373.3 ms |

The individual mode costs overlap and vary with the current scene, so they must
not be summed. The result does show that mode-aware elimination or
deduplication is more promising than a global transfer skip.

## Next implementation

Add a mode-aware transfer fast path that:

- records the render targets and mode for each transfer invocation;
- removes a transfer only when the source and destination state prove it is
  redundant;
- preserves depth-to-stencil operations required by stencil effects;
- validates title, save/profile menus, cinematic, and all three minigame types;
- uses the same fixed-duration present median measurement after each change.

Do not ship a global "no transfers" switch.
