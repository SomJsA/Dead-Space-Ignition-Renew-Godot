# Android draw hotspot: 2026-11-17

This probe was run on the Xiaomi `2405CRPFDC` through ADB only. The tablet was
not used and `game/` was not modified.

## Result

The main-menu and title scenes remain at roughly 1.8 FPS. The dominant
wall-clock cost is the guest draw path, not Vulkan acquire/clear/present:

- one `PM4_DRAW_INDX_2` draw (`opcode 0x36`) takes about 0.54 s;
- its parent `PM4_INDIRECT_BUFFER` (`opcode 0x3F`) takes about the same time;
- the command processor's `ExecutePrimaryBuffer` takes about 0.55 s per frame;
- `vkQueueSubmit` and present are downstream symptoms of that GPU work.

The Vulkan submission probes showed:

- command-buffer encoding: roughly 0.05-2 ms;
- queue acquisition: mostly below 2 ms until the GPU queue is busy;
- draw submissions: about 0.3-0.8 s during the slow frames;
- `PM4_WAIT_REG_MEM`: effectively zero in these samples.

The device reports one graphics/compute queue family with three queues. Moving
present to queue 1 was tested and did not change the 1.8 FPS result; the same
draw still blocks the GPU queue.

## Cache experiment

`app.cache_root` now points at the app-private `cache/rexglue` directory. A
first run created:

- `shaders/shareable/58410A7B.xsh`;
- `shaders/shareable/58410A7B.fbo.vk.xpso`.

A second launch with the cache present had the same approximately 0.54 s draw
cost. Shipping a precompiled cache or adding a long startup warm-up can reduce
cold-start shader work, but it does not address this steady-state draw cost.

The following were also tested and rejected for this bottleneck:

- disabling native 2x MSAA;
- disabling host occlusion queries;
- disabling page-state refresh and memexport readback;
- batching primary-buffer submissions;
- disabling FIFO/implicit VSync;
- forcing the fragment-shader-interlock render-target path.

## Next target

Identify the shader and render target used by the `0x36` draw. The next useful
change is a narrow, reversible replacement or fast path for that specific
full-screen/menu effect, followed by frame-time measurements on the same ADB
device. Do not promote a whole-page texture replacement or treat a prewarmed
cache as a 30 FPS fix.
