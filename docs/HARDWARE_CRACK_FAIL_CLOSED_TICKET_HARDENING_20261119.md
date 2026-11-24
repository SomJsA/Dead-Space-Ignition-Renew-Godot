# Hardware Crack fail-closed ticket hardening and memory decision (2026-11-19)

## Result

The memory hypothesis is not the primary explanation for the Android frame
rate. The current process is large, but it is not a resident copy of the whole
installed tree. The latest same-PID samples show approximately:

| Component | Observation |
| --- | --- |
| Application PSS | 812-925 MB |
| Application RSS | about 1.0-1.17 GB |
| Anonymous / native heap | roughly 252-328 MB |
| Graphics / Ashmem / EGL | roughly 408-545 MB |
| File-backed PSS | about 54 MB |
| Swap PSS | below 600 kB |
| Physical reads | about 14-16 MB |
| Cumulative `rchar` | about 119-123 MB |

Low system `MemFree` is mostly reclaimable page cache. It is not evidence that
the application copied the roughly 1.6-1.75 GB installation into its heap.

Whole-file residency remains possible only on explicit paths. The Android title
mount is a `kHostDirectory`; its recursive index stores names, paths, sizes,
timestamps, attributes and inode/device metadata, while `HostList()` only uses
`opendir`/`readdir`/`stat`. Normal reads use `pread`. `HostStream::View()` and
container mounts can map complete files, but the observed process had no
whole-tree payload mapping. The XEX loader's whole-file view is temporary and is
released after the decoded image is copied into guest memory. Texture,
render-target, pipeline and guest TLSF caches can still retain memory across
scenes and require a repeated entry/exit experiment.

See:

- `ANDROID_MEMORY_RESIDENCY_AUDIT_20261119.md`
- `ANDROID_MEMORY_RESIDENCY_SAME_PID_20261119.md`
- `ANDROID_MEMORY_AND_SCRIPT_PATH_RECHECK_20261119.md`

## Fail-closed changes

The Hardware Crack probe still has no production activation or render
suppression. This checkpoint only hardens the evidence and ticket boundary.

- A path-word read failure, invalid path or empty path now resets probe identity
  and publishes a revocation tombstone.
- Scene capture failure, scene relation rejection and level-link mismatch now
  invalidate the lifecycle and publish a revocation tombstone.
- Path, level, scene, draw-family and completion epochs are not reset to zero by
  state reset. Level/scene epochs advance only through explicit guest identity
  transitions.
- A live `SHADOW`/`ACTIVE` lease is moved through `REVOKING` when a new path,
  level or scene is observed. It cannot silently jump back to `CANDIDATE` until
  guest fallback is completed.
- Ticket ABI and schema are now version 2. Word 14 carries a 64-bit monotonic
  lease instance.
- `BuildHardwareCrackShadowTicket()` no longer commits lifecycle proof by
  itself. A ticket becomes authoritative only after the publisher returns a
  `publication_receipt` and `CommitHardwareCrackTicketPublication()` verifies
  the identity, path hash, epochs, validity and lease instance.
- The publisher keeps a revocation watermark instead of a finite identity
  denylist. Repeated revokes cannot age a stale lease back into acceptance.
- `Publish()` rejects expired tickets, non-increasing publish timestamps, lease
  instance reuse even without a revoke, completion-epoch regression, stale
  revoked leases and `ACTIVE` tickets without a nonzero audited draw-family
  epoch.
- Publication timestamp and completion epoch high-water marks survive revokes;
  revocation cannot reset them by invalidating the last ticket.
- `TryRead()` serializes with the writer and checks expiry, schema, identity and
  the active draw-family gate. It rejects a ticket whose lease instance is not
  the publisher's current instance.
- Activation now requires both the caller's observed ticket sequence and lease
  instance, plus the draw-family epoch matching the current and last committed
  ticket. An expired or unpublished ticket cannot activate.
- Completion and save revokes advance `completion_epoch` once per transition,
  including when the lifecycle is already `OFF`, and reset preserves it.

The production activation call remains absent. `ACTIVE`, draw suppression,
transfer suppression and present ownership are still unauthorized.

## Verification

Host test command:

```text
clang++ -std=c++23 -Wall -Wextra -Wpedantic -Werror \
  projects/ds_ignition/tests/test_host_scene_hardware_crack.cpp \
  projects/ds_ignition/src/host_scene_hardware_crack.cpp \
  -Iprojects/ds_ignition/src
```

Result: all Hardware Crack shadow tests passed. Coverage now includes repeated
revokes beyond the old 16-entry window, stale lease rejection, non-increasing
publish time, lease reuse without a revoke, timestamp and completion high-water
persistence across revokes, off-state completion events, unpublished-ticket
commit rejection, invalid publication identity, expired publish, expired
activation, draw-family mismatch, monotonic level epochs and completion-epoch
preservation.

Android and application checks:

```text
cmake --build projects/ds_ignition/out/build/android-arm64-hwc-phase-20261119 \
  --target ds_ignition -j 16

android-app/gradlew.bat testDebugUnitTest assembleDebug --rerun-tasks
```

Both passed. The native library was byte-identical between the CMake output,
the Android `jniLibs` staging path and Gradle's merged native-library directory.
The Windows `ds_ignition` target was also attempted. It is still blocked before
this patch by an external SDK warning-as-error in
`_tmp_rexglue_sdk_combo_20261118/src/xam/saved_game_host_contract.cpp:99`:
`unused function 'NativeOpenRead'`. This is not a failure in the four patched
Hardware Crack files.

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `libmain.so` | 19,554,272 | `A369C46D1D3F36B1107F4AAD6393D4A8793709E29EBB4AAB71DAD9385F7A0C84` |
| `app-debug.apk` | 15,657,715 | `FD699F875CD9EDB90FC9F326B549B58CEB32A0A9539D77C40E351168480FA908` |
| packaged stripped `libmain.so` entry | 17,218,216 | `856E18AB32907C5E965706C7FB408BADC1BF87ED834F0C572D2B37CABF871CB1` |

The artifact was not launched during this documentation step. The device was
left asleep with no game process. Gradle reported only the existing Java
source/target 8 deprecation warnings.

## Remaining blockers

- Completion, exit and save-write hooks still need production RE and wiring.
- No audited production draw-family key/epoch source exists yet.
- `source_update_monotonic_ns` remains zero because no reliable guest source
  clock has been established.
- No production call site invokes activation, and no draw/present suppression
  is connected.
- `Revoking -> Fallback` is still lifecycle bookkeeping. No production proof
  currently demonstrates that GPU suppression was removed and the guest first
  frame was restored; that proof is required before rearming an `ACTIVE` lease.
- Runtime HWC work must first observe a real `HardwareCrack\\Hack_*.crack`
  level path. `SoftwareHack\\Hack_1_1.hack` cannot authorize HWC shadow state.

`game/` was not modified.
