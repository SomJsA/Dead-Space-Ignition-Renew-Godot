# Android prewarm and scale probes: 2026-11-17

This probe used only ADB on the Xiaomi `2405CRPFDC` (Adreno 610). The tablet
was not used and `game/` was not modified.

## Conclusion

Shipping a precompiled shader cache, or adding a long shader warm-up before
gameplay, is not a 30 FPS fix.

The warm-cache steady state in the title scene produced 32 presents in a fixed
12-second sample, with a median `vkQueuePresentKHR` duration of 363.8 ms. That
is about 2.7 FPS. The same cost remains after a second launch with
`shaders/shareable/58410A7B.xsh` and `58410A7B.fbo.vk.xpso` already present.

A long startup phase can hide one-time pipeline and asset work, but it cannot
remove the recurring transfer, resolve, full-screen draw, and presentation work
that occupies the GPU on every frame.

## Rejected variants

### Guest video mode 960x540

Passing `--ui.video_mode_width=960` and `--ui.video_mode_height=540` changed
the reported aspect ratio, but the guest paint remained 1280x720:

```text
HLEIG-GUEST: paint ... properties=1280x720 aspect=960:540
```

The observed sample had a 332.2 ms median present duration and a 351.0 ms
median frame period. The difference from the current baseline is run variance,
not a reduction in guest pixels. The launcher arguments were rolled back.

### Host display 1280x800

`wm size 1280x800` left the guest paint at 1280x720 and produced a 343.8 ms
median present duration with a 368.0 ms median frame period. The display was
immediately restored with `wm size reset`. SurfaceFlinger/compositor scaling
is therefore not the primary limiter.

### Scoped depth-to-depth transfer removal

Extending the verified full-screen depth/stencil fast path to suppress the
incoming `kDepthToDepth` transfer was unsafe. After 90 seconds the app was
still stuck on the EA frame, and the observed frame period worsened to roughly
650-750 ms. This variant was reverted.

### Early stencil invocation and clear removal

Removing dead stencil-transfer invocations at table construction time also
removed their stencil clears. The title remained visually present, but the
sample median rose to 348.4 ms present with a 366.0 ms median frame period.
The likely cause is stale stencil state changing rejection behavior in later
passes. This variant was reverted.

## Production state

The production runtime keeps the narrower previously validated rule:

- identify the verified full-screen depth/stencil overwrite draw;
- suppress only its incoming color-to-stencil and depth-to-stencil transfer
  draws;
- preserve all depth transfers and stencil clears.

The reusable SDK patch now uses contextual hunks instead of zero-context
offsets. `git apply --check --reverse` succeeds against the modified SDK tree,
and the Android Vulkan target builds successfully.

## Next

To approach 30 FPS, the next useful work is:

1. reduce the guest render-target working set rather than only the final
   display buffer;
2. replace or restructure the remaining depth/stencil transfer path with
   equivalent native copies or resolves;
3. reduce the 50-sample background convolution only with a visual A/B;
4. keep cache/warm-up work separate from steady-state performance claims.

Machine-readable evidence is in
[`android_prewarm_scale_probe_20261117.json`](../analysis/android_prewarm_scale_probe_20261117.json).
