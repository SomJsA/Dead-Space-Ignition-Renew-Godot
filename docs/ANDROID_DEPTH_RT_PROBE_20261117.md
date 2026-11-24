# Android depth and render-target probe: 2026-11-17

This probe used only ADB on the Xiaomi `2405CRPFDC`. The tablet was not used
and `game/` was not modified.

## Starting point

The current title path waits about 538-559 ms for guest GPU completion. The
largest isolated group is the `1E6883FCCDE1F688` full-screen rectangle family,
including depth-only draws. A one-tap replacement for the 50-tap
`404BA1D40DB021F9` background shader was also tested to measure how much of the
cost belongs to that shader alone.

## Clear-attachment replacement

The depth-only `1E6883FCCDE1F688` draws were temporarily replaced with
`vkCmdClearAttachments`:

- depth 0;
- depth 1;
- depth 0 plus stencil 0.

The clear rectangle used the active Vulkan scissor. Results:

- no reproducible frame-rate gain was observed;
- depth 0 produced large red horizontal bands;
- depth 1 produced an over-bright cyan image;
- depth and stencil 0 produced a mostly black background.

The guest rectangles are therefore not equivalent to a simple attachment clear.
They carry depth/stencil semantics used by the following passes. This shortcut
is rejected.

## One-sample background shader

Three local replacements for `404BA1D40DB021F9` were compiled:

- sample the unsigned texture alias once;
- sample the signed texture alias once;
- sample and add both aliases.

Queue wait-idle medians for 12-second samples:

| Case | Median |
| --- | ---: |
| Original 50-sample shader | 558.9 ms |
| One sample, unsigned alias | 531.1 ms |
| One sample, signed alias | 532.7 ms |
| Both aliases sampled | 535.4 ms |

The alternate shader compiles and runs, but the visible background changes.
The best wait reduction is only about 28 ms, so the large shader is not the
primary frame-rate blocker.

## Revised diagnosis

The next useful target is the render-target transfer / EDRAM resolve path
surrounding the full-screen depth rectangles. The draw itself only occupies
sub-millisecond command encoding, while several render-target tile extents are
at or near 1,040x2,528 and 640x8,192. The host work is likely dominated by
rendering, transferring, or resolving those EDRAM views rather than one shader.

Do not repeat these rejected shortcuts:

- replacing the depth geometry with `vkCmdClearAttachments`;
- replacing the background convolution with a single texture sample;
- treating shader compilation or prewarming as the 30 FPS fix.

## Next measurement

Instrument the host-render-target path for:

- transfer and resolve-clear rectangle counts and areas;
- number of `vkCmdDispatch` calls used for depth/color stores;
- submission time before and after disabling only the resolve/store operations;
- correctness with a title screenshot after each narrowly scoped change.
