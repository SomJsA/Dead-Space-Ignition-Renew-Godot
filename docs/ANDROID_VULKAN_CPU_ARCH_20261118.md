# Android Vulkan and CPU execution split: 2026-11-18

## Short answer

The Android build is not pure CPU rendering and is not restricted to CPU0.
The title uses the Adreno Vulkan driver:

```text
Driver Path: /vendor/lib64/hw/vulkan.adreno.so
Driver Version: 0615.72
Vulkan provider created successfully
vkCreateAndroidSurfaceKHR result=0
```

The guest PowerPC code is recompiled to AArch64, so game logic runs on the CPU.
The Xbox 360 Xenos command stream is also interpreted and translated on the CPU
before Vulkan submission. The Adreno GPU executes the translated draws,
transfers, resolves and presentation. The slowdown is the serialized critical
path across those stages, not one CPU core.

## Live thread evidence

The process was allowed on all eight CPUs:

```text
Cpus_allowed_list: 0-7
Threads: 64
```

During the title scene, the busiest sampled threads were:

| Thread | Approximate CPU |
| --- | ---: |
| `SDLThread` | 103% |
| `Thread-7` | 103% |
| guest `XThread67AAACB0` | 46% |
| `GPU Commands` | 3.5% |
| `Audio Worker` | 3.5% |

The process was using roughly 2.5 cores, but the frame cannot be produced
independently by those cores. Guest timing, command processing, render-target
handoff, GPU completion and presentation form an ordered chain.

The matching frame overlay reported:

```text
FPS 2.6
frame 382.5 ms
frame p95 468.7 ms
present avg 366.62 ms
present p95 456.78 ms
```

## Why affinity and more threads do not solve it

- CPU0-only is false; the kernel permits CPUs 0-7.
- Unrestricted all-core scheduling is already active.
- VSync, HIDAPI, ThinLTO, Cortex-A78-specific code and wait/backoff variants
  have already been tested without reaching the target.
- The known 50-sample background shader is expensive, but replacing it alone
  saves only about 28 ms.
- Render-target transfers are a larger cost. Disabling all of them gives only
  about 6.4 FPS and is not a shippable global change.
- Disabling guest draws and transfers still leaves presentation and guest logic
  work. The documented host-scene path is the only measured route with a
  credible 30 FPS ceiling.

## Consequence

Keep the Vulkan runtime and guest logic. Do not switch to a CPU-only renderer.
Move the expensive visual scenes to host-owned renderers while retaining guest
logic, input consumption, outcomes and saves. Movies already use this split:
MediaCodec plays 413/413 frames of `EaHd` with five drops, while the guest
splash state machine continues in parallel.

