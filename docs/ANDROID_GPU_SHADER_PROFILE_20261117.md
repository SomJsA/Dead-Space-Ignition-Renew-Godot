# Android GPU shader profile: 2026-11-17

This probe used only ADB on the Xiaomi `2405CRPFDC` (Adreno 610). The tablet was
not used and `game/` was not modified.

## Conclusion

Shader and pipeline persistence is not the current frame-rate blocker. The
application already reloads 15 pipeline descriptions and the associated five
vertex / eleven pixel shaders from its private cache. Rebuilding those same
pipelines still leaves the steady title path at about 1.8 FPS.

A queue-specific `vkQueueWaitIdle` probe proves that the guest submission itself
occupies the GPU for roughly 538 ms per frame. Moving presentation to a second
graphics queue removes the CPU mutex stall in `queue_acquire`, but both
`vkQueuePresentKHR` and the guest queue still wait for the same GPU work.

The title background is not a simple texture blit:

- `1E6883FCCDE1F688` is a full-screen rectangle vertex path used for depth-only
  and pixel-shader passes;
- `404BA1D40DB021F9` is the title/background pixel shader;
- its SPIR-V contains about 7,721 instructions, 50 texture samples, 651 float
  multiplies, 405 float adds and 51 conditional branches;
- removing that shader removes the visible title background, so shipping a
  cache or skipping it is not a valid fix.

## Queue probe

The device exposes three queues in one graphics/compute family, but ReXGlue
normally enables only one. An experimental build enabled queue 1 for present
and left guest submission on queue 0.

Results:

- guest `queue_acquire` before the split: roughly 520-545 ms;
- guest `queue_acquire` after the split: no longer a hotspot;
- present after the split: still roughly 520-570 ms;
- queue-0 `vkQueueWaitIdle`: roughly 538 ms.

Thus the queue lock serialized guest and presenter, but it was not generating
the 538 ms workload. Both threads were waiting for GPU execution.

## Shader isolation

Draw allow/deny masks were switched at runtime with system properties. A
queue-specific wait-idle measurement was recorded for 10-12 seconds per case.

| Case | Median queue wait |
| --- | ---: |
| All draws | 538.4 ms |
| Skip all guest draws | 53.3 ms |
| Skip only no-pixel draws | 215.8 ms |
| Skip all `1E6883FCCDE1F688` draws | 55.2 ms |
| Preserve all except `404BA1D40DB021F9` | 447.4 ms |

The numbers are not additive because render-pass resolves and cache state are
shared. They do establish two priorities:

1. Replace the full-screen depth-only rectangle work for
   `1E6883FCCDE1F688` with a native clear/fast path.
2. Replace the 50-sample `404BA1D40DB021F9` background convolution with a
   bounded, locally generated approximation rather than rerunning the full
   translated microcode.

After those changes, the remaining presentation and other-draw floor is still
about 53 ms. That path also needs work before 30 FPS is possible.

## Rejected shortcuts

- Shipping or prewarming the existing `.xsh` / `.xpso` cache: the cache was
  already warm and the steady queue wait remained about 538 ms.
- Presenting from queue 1: removes serialization but does not reduce GPU work.
- Forcing guest `RB_SURFACE_INFO` to 1x MSAA: reduces the wait to about 457 ms,
  but visibly corrupts the title image, so it is not shippable.
- Removing `404BA1D40DB021F9`: the background disappears.
- Removing no-pixel draws: the background visibly changes.

## Next implementation target

Add a narrow runtime fast path keyed by the two shader hashes and their render
target state. It must be reversible, preserve the visible title, and be
measured with the same queue-specific wait-idle probe. Do not modify `game/`
textures or overwrite whole PS3 texture pages.
