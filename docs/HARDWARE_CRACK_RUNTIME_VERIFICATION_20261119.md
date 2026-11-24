# Hardware Crack runtime verification addendum

Date: 2026-11-19 (Asia/Hong_Kong)

Validated against `main` revision `69a3046`; the identity-hardening addendum
below was prepared on top of `29be78d`.

Authority for the Hardware Crack guest boundary remains:

```text
docs/HARDWARE_CRACK_HOST_BOUNDARY_RE_20261119.md
```

This is not a second Hardware Crack design document. It only records the
runtime verification work that is still missing from that boundary: no-draw
measurement semantics, phase-trace attribution, and the object-level equality
needed before a lease can bind a guest owner to a level generation.

No ADB command was run and no device was operated for this note. No file under
`game/` was read or modified. The existing unrelated worktree changes were not
reset, reverted, or overwritten.

## 1. Status statements

- The historical no-draw result is a diagnostic queue-time floor, not an
  end-to-end Hardware Crack frame time.
- The historical `53.3 ms` queue wait must not be quoted as a current `18.8 FPS`
  ceiling. The current reproducible `early` ablation reached about 60 FPS, but
  it also produced no valid game image and is not a playable result.
- The 53.3 ms value cannot certify 30 FPS and cannot authorize draw
  suppression.
- Hardware Crack `ACTIVE` remains unauthorized until the runtime equality
  between the level build, scene, and update owner is observed.
- The current phase trace can separate PM4, draw translation, render-target
  update, transfer, resolve, submission, swap refresh, and present API time.
  It does not by itself prove that guest logic and presentation have been
  decoupled.
- No conclusion here is copied into Packet Attack identity policy. Packet
  Attack observations are used only to demonstrate the object-role mistake
  that the Hardware Crack probe must avoid.

## 0. Identity-hardening addendum

The read-only snapshot schema is now version `2`. Before publishing a board,
the probe requires all of the following in one copy window:

- `[scene+0x434] == level_container`, so the captured scene is related to the
  level built by `82477D38`;
- `[scene+0x24] == owner_input == owner_update`; no alternate scene pointer is
  accepted as a container fallback;
- `owner+0xC60` guest update epoch is unchanged from the start to the end of
  the bounded grid copy.

The published fields include `level_container`, `guest_update_epoch`, and an
identity flag mask. `owner_update_matched` is promoted only after the complete
grid, relation re-read, and epoch re-read succeed. A failed copy therefore
cannot leave a false-positive proof in probe state.

Checks completed for this addendum:

```text
clang++ -std=c++23 -Wall -Wextra -Werror Hardware Crack tests: passed
Android arm64 Release libmain.so build: passed
Gradle testDebugUnitTest: 57 tests, 0 failures
Gradle assembleDebug: passed
```

Artifacts from this build:

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `libmain.so` | 19,494,920 | `B91DDD1D61C07CC9B9EF3C92D30F132D11C416103797B3088A2D19E9D6408826` |
| `librexgpu-xenos-vulkan.so` | 53,214,192 | `5A83843FA4A8B707B7B6445784EBB5D9C50087AAB8ED6E30492CCFCD76A5D6C3` |
| `app-debug.apk` | 23,938,533 | `49E9C44E45DAECAEC8F169911181B8EF9CF505BBE3324C354597DCF8DE1A4675` |

This is still SHADOW authorization only. It does not authorize draw,
transfer, resolve, swap, or present suppression.

## 2. no-draw evidence: exact layer and limits

The authoritative static audit is:

```text
docs/ANDROID_NO_DRAW_BOTTLENECK_RE_20261119.md
```

Its key fact is that the historical `draw_ablation=early` return occurs at the
entry to `VulkanCommandProcessor::IssueDraw`:

```text
guest PM4 draw packet
  -> ExecutePacketType3Draw parses VGT_DRAW_INITIATOR
  -> indexed source packets are parsed and registers are written
  -> IssueDraw is entered
  -> early ablation returns true
  -> shader translation, primitive processing, texture requests,
     RenderTargetCache::Update, transfers/resolves, pipeline setup,
     and CmdVkDraw/CmdVkDrawIndexed are all skipped
```

Therefore the old "all guest draws disabled" run was not a
"draws-only disabled, transfers retained" run. It also bypassed the per-draw
render-target update that would generate transfer and resolve work.

The ordinary `late` mode is materially different: it reaches
`RenderTargetCache::Update`, transfers, resolves, and pipeline setup, and only
returns before `CmdVkDraw` / `CmdVkDrawIndexed`. Do not compare an `early`
number with a `late` result as if they isolated one variable.

The historical values remain:

| Probe | Median | Meaning |
| --- | ---: | --- |
| Normal title path | 353.8 ms present | End-to-end present interval sample |
| All render-target transfers disabled | 156.4 ms present | Transfer ablation, gameplay not proven |
| All guest draws disabled (`early`) | 53.3 ms queue wait | Queue-drain floor after also bypassing per-draw RT work |

The historical table is not the current `early` floor. A later same-boundary
capture recorded 985 frame records in 16.4 seconds, with a 17 ms p50 frame
interval and 492 us p50 present API. That approximately 60 FPS result still had
zero render-target updates, transfers and resolves, and it did not produce a
valid game image. It proves the old `1000 / 53.3` conversion is not an
end-to-end limit; it does not authorize suppressing the draw/RT chain in
production.

The 53.3 ms value is from a queue-specific `vkQueueWaitIdle` diagnostic. It
does not include the guest CPU tick, script VM work, PM4 parsing as CPU time,
or draw translation that was removed before submission. It can include
guest-output copy/gamma work, presenter submission, swapchain acquire or
compositor backpressure, and the delayed submission-fence tail. The exact
location of that historical wait relative to inline `vkQueuePresentKHR` was
not preserved.

Current static source provenance:

| File | SHA-256 |
| --- | --- |
| `include/rex/gpu/android_present_phase_trace.h` | `826C29C20AAB01C8AE80C2F6CA6F08E65E59104D9BDD118F823F6B46696B4E99` |
| `src/gpu/xenos/host/android_present_phase_trace.cpp` | `44C4AC0C3E7055094150DEF31F360C2A212588C421F412D803FB4DD9A3601D5A` |
| `src/gpu/xenos/vulkan/command_processor.cpp` | `5CECD83B5953CA46B74D1EAFDF07C5326770C088260AFA44B87200EEAB7BA6D8` |
| `src/gpu/xenos/command_processor.cpp` | `B5F74CB4370852B5C72F84B22115BC9FC38135FA0059EB6FFADC0C8377C13905` |
| `src/gpu/xenos/host/presenter.cpp` | `DCFD4D0C6FFB08AC9279FCBC0B1DE503A39E54B28522166E9B4CDCDF22AAB96C` |
| `src/gpu/xenos/host/vulkan/vulkan_presenter.cpp` | `68118F7F9AC9255CD48ED331B1F90A650F2D3373DB09CAD08C934612AC3BB2EE` |

These hashes identify the inspected SDK snapshot, not the APK installed on the
device.

The current source also caches the phase-trace and draw-ablation settings once
in `BuildConfig()`. The older caveat about calling `__system_property_get` on
every `IssueDraw` no longer applies to this snapshot. A property change now
requires a fresh process.

## 3. Phase trace: what is measurable and how to attribute it

The default-off property is:

```text
debug.hleig.phase_trace=0
```

The one-line frame record is tagged `HLEIG-PHASE`. The current implementation
emits one bounded line from `diagnostics::EndFrame()`, which is called by
`XenosGraphicsDriverBase::NotifySwap()`.

The implemented fields are:

```text
frame
present_mode
draw_ablation
pm4_us / pm4_calls
draw_parse_us / draw_parse_skips
draw_entry_us / draw_entries
draw_early_us / draw_early_skips
draw_late_us / draw_late_skips
rt_update_us / rt_updates
transfer_us / transfer_calls
resolve_us / resolve_calls
submit_wait_us / submit_wait_calls
submit_us / submit_calls
swap_refresh_us / swap_refreshes
guest_output_submit_us / guest_output_submit_calls
present_submit_us / present_submit_calls
present_api_us / present_api_calls
present_total_us / present_calls
notify_us / notify_calls
```

Static mark points in the inspected SDK:

| Mark | Location | Purpose |
| --- | --- | --- |
| `kPm4` | `CommandProcessor::ExecutePrimaryBuffer` entry | PM4 dispatch interval |
| `kDrawParse` | `ExecutePacketType3Draw` parse-ablation path | PM4 packet parse cost |
| `kDrawEntry` | `VulkanCommandProcessor::IssueDraw` entry | Whole draw translation interval |
| `kDrawEarly` | `early` return | Work bypassed before translation |
| `kDrawLate` | final pre-`CmdVkDraw` return | Translation retained, Vulkan draw skipped |
| `kRenderTargetUpdate` | render-target update | Resolve/transfer predecessor |
| `kTransfer` | `PerformTransfers` | Transfer generation/copy interval |
| `kResolve` | resolve-clear path | Resolve-clear interval |
| `kSubmitWait` | submission-fence wait | Three-slot submission dependency |
| `kSubmit` | guest `vkQueueSubmit` | Guest queue submission API |
| `kSwapRefresh` | `IssueSwap` refresh scope | Swap-source resolution/copy interval |
| `kGuestOutputSubmit` | guest-output refresher | Copy/gamma/final refresh submission |
| `kPresentSubmit` | swapchain paint submission | UI-thread final composition submission |
| `kPresentApi` | `vkQueuePresentKHR` | Compositor/present API interval |
| `kPresentTotal` | `DriverPaintAndPresent` | Whole final paint/present path |
| `kNotify` | `NotifySwap` | Frame signal and phase flush interval |

The `HLEIG-PHASE` line is a per-frame aggregate, not a queue timestamp. It is
valid for default inline present and for identifying the dominant phase group.
It is not sufficient for per-frame attribution when
`debug.hleig.android_present_mode=ui`: `Present::RefreshGuestOutput` requests a
UI paint, returns to the command thread, and `NotifySwap` flushes the current
frame before the UI-thread `DriverPaintAndPresent` may run. The UI
`present_api_us` and `present_total_us` can therefore land in the next phase
bucket or interleave with another guest interval.

Use the existing `HLEIG-FRAMESTATS` ring for UI-mode present latency, and use
`HLEIG-PHASE` only for command-thread phase attribution until the phase record
carries an explicit guest-frame id through the UI handoff. Do not treat
`HLEIG-PHASE.frame` as a guest tick id.

### Required phase A/B

The smallest useful run is one baseline and one diagnostic variant in fresh
processes, with the same level, camera/animation position, and input script:

```text
run A: phase_trace=1, draw_ablation=off, android_present_mode=inline
run B: phase_trace=1, draw_ablation=off, android_present_mode=ui
```

The bounded log set should be:

```text
HLEIG-PHASE
HLEIG-FRAMESTATS
HLEIG-SCRIPT
HLEIG-VK
HLEIG-INPUT
HLEIG-HOSTSCENE
```

For each run record:

- `HLEIG-SCRIPT` dispatch rate and the exact logcat wall-clock window;
- `HLEIG-PHASE` per-frame phase totals and call counts;
- `HLEIG-FRAMESTATS` present interval and present-api p50/p95/max;
- whether PM4/read-pointer progress continues while `present_api` is long;
- draw, transfer, and resolve counts to prove the trace did not change output;
- the first and last present sequence and image index.

Do not run global draw or transfer ablation on Hardware Crack for this A/B.
The no-draw values are historical title-path evidence, not a Hardware Crack
performance test. A later Hardware Crack experiment must suppress one exact,
audited draw family while retaining transfer, resolve, depth/stencil, and
present, and it still requires a fallback proof.

## 4. Object-level runtime validation

The current Hardware Crack snapshot producer is still wrong at the object
boundary. `REX_HOOK_RAW(sub_82481288)` passes `ctx.r3` to
`PublishHardwareCrack(reader, ctx.r3.u32)`, and `PublishHardwareCrack()` then
reads:

```text
owner = [ctx.r3 + 0x24]
```

But `sub_82481288` receives `board_owner` in `r3`; it is not a scene wrapper.
`sub_82481618` is the place where:

```text
input_context = r3
scene         = [input_context + 0x0C]
owner         = [scene + 0x24]
```

The first read-only probe should therefore capture `(input_context, scene,
owner)` at pre-`82481618`, and use post-`8247F4A8` for the stable board snapshot.
It must not infer the hierarchy from post-`82481288`.

The object-role check must distinguish these roles:

| Role | Address | Verified use |
| --- | --- | --- |
| scene/input owner | `input_context+0x0C` | `82481618` input consumer |
| board owner | `scene+0x24` | `82481618`, `8247F4A8`, and `82481288` r3 |
| shared child / actor owner | `scene+0x434` | Candidate relation to the `82477D38` object |
| parent/reverse link | `[shared_child+0x71C0]` | Must not be treated as the level object without proof |
| level container candidate | `82477D38` r3 (`level_container`) | Owner of `+0x474` and `+0x574` |
| level build parent candidate | `[level_container+0x440]` | Candidate `manager`; reverse must point back to `level_container` |
| parsed level object | `[level_container+0x474]` | Must be bounded-readable after the level build |
| owned path | `[level_container+0x574]` | Bounded ASCII copy; exact campaign `.crack` path |

This distinction matters. The current Packet Attack observation records:

```text
scene+0x434                         BBA4A400  shared child
[scene+0x434+0x71C0]                BB76B260  parent
[parent+0x440]                      BBA4A400  shared child
[parent+0x474]                      3F800000  scalar at parent layout
[parent+0x574]                      0         no parent staged path
```

`3F800000` is the IEEE-754 representation of `1.0f`; it is not a mapped guest
pointer. The fact that the old Packet Attack parser called the parent
`container` and then read `parent+0x474` does not transfer to Hardware Crack.
For the level build, the `82477D38` r3 object is the one whose `+0x474` and
`+0x574` are consumed. If a future read returns `0x3F800000` or any other
non-readable value at `level_container+0x474`, the lease must reject it and
must not dereference it.

### Runtime equality to prove

Capture one immutable trace epoch with these records:

```text
path_epoch
level_build_epoch
scene_epoch
update_epoch
completion_epoch

path_copy
level_container
level_build_parent
level_build_parent_backref
level_object
scene
owner
```

The required runtime relations are:

```text
level_build_parent             = [level_container + 0x440]
level_build_parent_backref     = [level_build_parent + 0x71C0]
level_build_parent_backref    == level_container

input_context                 = r3 of pre-82481618
scene                         = [input_context + 0x0C]
owner                         = [scene + 0x24]

owner_input                  == owner_update
owner_update                 == owner_present

level_container              == [scene + 0x434]      candidate, observe once
level_object                 != 0 and bounded-readable
path_copy                    is a bounded campaign HardwareCrack\Hack_*.crack
```

The third equality is the current missing proof. The callback relation is
strong evidence, but no static pointer field from `level_container+0x474` to
`owner` was established. Do not mark `OWNER_LEVEL_LINK=proven` from callback
name alone, scene class, or a path string alone. It becomes proven only after
the same epoch shows the level build, `scene+0x434` relation, all three owner
observations, and at least one complete update crossing.

If `level_container != [scene+0x434]`, record the mismatch and keep the lease
in `CANDIDATE`; do not follow `[scene+0x434+0x71C0]` and call that object the
level container.

### Snapshot boundary

Publish only from post-`8247F4A8`, after copying into host memory:

```text
sequence, path_epoch, level_build_epoch, scene_epoch, update_epoch
path hash and bounded path copy
level_container, level_build_parent, level_build_parent_backref
scene, owner
owner+0xC48 current player
owner+0xC44 local activity/player gate
owner+0xC4C input latch timer
owner+0xC50 input latch
owner+0xC60 update counter
owner+0xB6C scene timer
owner+0x40C grid width
owner+0x410 grid height
20x20 bounded cell pointer table at owner+0x518
cell+0x64 type and cell+0x70 owner
completion_epoch
```

The field list above intentionally separates `owner+0xC60` (the update counter
incremented at the start of `8247F4A8`) from the latch/timer fields. Do not
reuse a single "phase" word for the local activity gate, the level build, and
the update counter.

Before publishing, re-read the epoch fields and discard the snapshot if any
epoch changed during the copy. The snapshot must contain copied values only;
the host presenter must never dereference a guest pointer.

## 5. Restart and transition matrix

These are runtime checks, not claims that the events have already been seen.

| Case | Required observation | Reject / fallback |
| --- | --- | --- |
| Initial Hardware Crack load | Exact `HardwareCrack\Hack_1_3.crack`; one new `level_build_epoch`; readable `+0x474`; parent/backref cycle passes | Any path, pointer, or cycle mismatch |
| Same level restart | New `level_build_epoch` even if the path bytes are unchanged; old owner epoch invalid | Reusing the previous snapshot generation |
| Next Hardware Crack level | Exact next campaign `.crack` path; new level build; old scene/owner epoch invalid | Inheriting the previous lease |
| Scene owner changes | `scene` or `owner` change increments `scene_epoch`; input/update/present do not mix epochs | Using a render callback pointer as identity |
| Completion event | Pre-event `event=26`; revoke before `8246C680` or `82485050` | Host present after completion epoch changed |
| Exit to menu | Path/level/scene loss increments the invalidating epoch and restores guest rendering | Retaining a host board after the guest scene is gone |
| Save write | No save write while lease is `ACTIVE`; any write records an invariant failure and revokes | Treating save write as the primary completion signal |

A reused guest address after restart is not proof that the old generation is
still valid. Generation, sequence, and epoch checks take precedence over
pointer equality.

## 6. Future ADB evidence matrix

No ADB was used for this note. This matrix is for a later explicitly
authorized device run and only refines the boundary document's H2/H3/H8
evidence; it does not replace H0-H12.

| Case | Properties | Minimum evidence |
| --- | --- | --- |
| V0 | all diagnostic properties `0` | No HWC probe, phase, suppression, or behavior change |
| V1 | `phase_trace=1`, `draw_ablation=off`, present inline | `HLEIG-PHASE` and `HLEIG-SCRIPT` in one logcat window; no draw skip |
| V2 | V1 plus `hardware_crack_probe=1` | Pre-`82481618` `(input_context, scene, owner)` record |
| V3 | V2 | Post-`82477D38` `(level_container, parent, backref, level_object, path)` record |
| V4 | V2 | `owner_input == owner_update == owner_present` across at least one full update |
| V5 | V2 | `[scene+0x434] == level_container` or explicit mismatch; no fallback to parent |
| V6 | V2 | Same path generation, monotonic update sequence; no stale snapshot after a rejected read |
| V7 | V2 after restart | New level build epoch with the same path; old snapshot rejected |
| V8 | V2 on `HardwareCrack\Hack_1_5.crack` | New path and level epoch; old owner/scene epoch invalid |
| V9 | V2 plus completion probe | Event `26` pre-hook revokes before guest event submission |
| V10 | V2 plus save probe | No save write while `ACTIVE`; save path remains guest-authoritative |
| V11 | V1 with UI present | `HLEIG-FRAMESTATS` remains the present metric source; do not assign UI present latency to `HLEIG-PHASE.frame` |
| V12 | V1 with no-draw disabled | `transfer_calls`, `resolve_calls`, and present sequence remain nonzero; no visual A/B claim until separately authorized |

Minimum collection per case:

```text
battery level and temperature
logcat with threadtime and process id
first/last HLEIG-PHASE frame
first/last HLEIG-VK present sequence
HLEIG-SCRIPT rate windows
level path and path_epoch
level_build_epoch
scene_epoch
owner_input/update/present
snapshot sequence and rejected reason
screen state and final power state
```

## 7. Landing gate

The order is fixed:

```text
phase trace baseline
  -> object-level read-only equality
  -> immutable post-8247F4A8 snapshot
  -> SHADOW content comparison
  -> exact draw-family lease in a separate change
  -> transfer/resolve/present remain untouched
  -> completion/restart/next-level fallback proof
  -> ACTIVE
```

The phase trace by itself does not satisfy this gate. The 53.3 ms historical
queue floor by itself does not satisfy it. The current `sub_82481288` snapshot
producer does not satisfy it because it starts with the owner and reads
`owner+0x24` as if it were a scene.

## 8. Still unverified

- A live Hardware Crack capture of `82477D38` r3 following the first
  `Hack_1_3.crack` load.
- The exact runtime equality between `scene+0x434` and the `82477D38` object.
- Whether `owner_input`, `owner_update`, and `owner_present` are pointer-equal
  in one epoch on the first Hardware Crack level.
- Whether the first Hardware Crack load, same-level restart, and
  `Hack_1_5.crack` transition allocate different, reused, or overlapping
  object addresses.
- The exact relationship between event `26`, the outer script return, and the
  next save write.
- The dominant component of the historical 53.3 ms queue floor.
- Whether UI-thread presentation improves guest PM4 progress without changing
  the oldest/newest mailbox semantics.
- Whether an exact Hardware Crack draw allowlist can preserve transfer,
  resolve, depth/stencil, and final presentation for a complete board cycle.

Until those are observed, keep the lease default-off, `SHADOW`-only, and
non-suppressing.

## 9. Lifecycle and ticket implementation checkpoint

This checkpoint adds the smallest identity-safe publication layer for a future
Hardware Crack presenter. It does not authorize a draw lease and does not alter
guest rendering.

### Implemented state

- `HostHardwareCrackPhase` now makes `OFF`, `CANDIDATE`, `SHADOW`, `ACTIVE`,
  `REVOKING`, and `FALLBACK` explicit. `SHADOW` evidence is required before the
  only activation helper can succeed.
- Every successful level build advances `level_build_epoch`, including a
  restart that reuses the same guest address. A same-path restart also clears
  ticket proof and advances `path_epoch`.
- A failed snapshot clears the last-good ticket proof and moves the lifecycle
  toward failure closed. It does not keep publishing stale content.
- `HostHardwareCrackFrameTicket` is a fixed-size identity record. It contains
  no guest pointers, grid cells, or mutable scene objects.
- `HostHardwareCrackTicketPublisher` uses a fixed 16-word atomic record and a
  seqlock-style read. A torn or revoked record returns no ticket.
- The publisher owns the authoritative global ticket sequence and writes the
  assigned value back into the ticket. The hook stores that same value in the
  lifecycle before any activation consumer can observe it.
- Path, level, and scene transitions revoke the published ticket. The
  pre-`82481618` relation still cannot authorize `ACTIVE` by itself.
- No production call sites invoke `TryActivateHardwareCrackLease`. The helper is
  exercised only by unit tests in this checkpoint. `ACTIVE` and draw/present
  suppression therefore remain unauthorized.

The post-`8247F4A8` hook publishes `HostHardwareCrackFrameTicket` after each
successful snapshot, while retaining the existing 100 ms overlay/log throttle.
The publisher itself is not throttled by that overlay interval. A rejected read
publishes a fail-closed tombstone with the current completion epoch. Lifecycle
fields used by throttled logs are copied under `g_hardware_crack_mutex`; no
lifecycle state is read after releasing the lock.

### Verification

```text
clang++ C++23 Hardware Crack tests passed
Android arm64 ds_ignition incremental build passed
gradlew testDebugUnitTest assembleDebug --rerun-tasks passed
```

Build artifacts:

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| built `libmain.so` | 19,541,368 | `2E2490FD21DC0972EFEC7914ACDEC928EE2F65643E88F502ACAEBA1E2761D9A5` |
| staged `libmain.so` | 19,541,368 | `2E2490FD21DC0972EFEC7914ACDEC928EE2F65643E88F502ACAEBA1E2761D9A5` |
| `app-debug.apk` | 15,671,527 | `4A11A63C5B437F96982D842B1214767E8E8679195DA83F614CDDB17AEC99901D` |
| packaged stripped APK entry `lib/arm64-v8a/libmain.so` | 17,215,464 | `602F89431055DA419FF96E8C5389C35904D9579C18E415694BC6CB9A448D4523` |

The staged native library was verified byte-identical to the CMake output before
Gradle packaged and stripped it. This checkpoint was not installed or launched
on the tablet, so there is no new runtime Hardware Crack authorization evidence.

### Memory residency correction

The same-PID Android audit in
[`ANDROID_MEMORY_RESIDENCY_SAME_PID_20261119.md`](ANDROID_MEMORY_RESIDENCY_SAME_PID_20261119.md)
also rules out whole-game residency as the primary frame-time explanation. The
installed tree is about 1.6 GiB, but the observed process read only about
119-123 MB cumulatively (`rchar`) and about 14-16 MB physically at that point.
Only `Resource/Audio.xpac` plus shader/FBO cache files were open; no game payload
mapping was present.

The active scene still used about 1.15 GB RSS, including roughly 545 MB of
graphics/shmem PSS and 306-328 MB of anonymous PSS. `MemAvailable` remained
about 1.24 GB and `SwapPss` stayed below 600 kB. This is an active graphics
working-set and transfer/bandwidth problem, not evidence that unused campaign
or minigame assets were copied wholesale into memory. A cross-scene cache leak
remains unproven and requires repeated scene-entry sampling before any eviction
policy is introduced.

The next discriminating device check remains unchanged: cold-start with
`hardware_crack_probe=1` and `packet_level_identity=1`, keep `packet_shadow=0`,
and first prove the script path is `HardwareCrack\Hack_*.crack`. Do not treat the
invalid Packet object observed earlier as evidence that Hardware Crack was
entered.
