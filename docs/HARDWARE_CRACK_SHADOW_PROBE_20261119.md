# Hardware Crack read-only SHADOW probe: 2026-11-19

## Status

A default-off, read-only Hardware Crack snapshot path is implemented.

Property:

```text
debug.hleig.hardware_crack_probe=0
```

The property is sampled once at process start. The normal value is `0`.

This change does not suppress or alter:

```text
draw
render-target transfer
resolve
present
input
save writes
```

The probe does not write guest gameplay memory.

## Correct object boundary

The previous `sub_82481288` probe treated its `r3` as a scene wrapper and then
read `r3+0x24` as the Hardware Crack board owner. Static evidence proves that
`sub_82481288` already receives `board_owner`.

The corrected capture path is:

```text
pre sub_82481618:
  input_context = r3
  scene         = [input_context+0x0C]
  board_owner   = [scene+0x24]

post sub_8247F4A8:
  update argument must equal board_owner
  read the bounded board snapshot
  publish only after all identity checks pass
```

The old `sub_82481288` snapshot hook has been removed. Rendering remains the
guest's responsibility.

## Identity hooks

The probe uses four default-off observation hooks:

| Hook | Purpose |
| --- | --- |
| pre `sub_824CAC38` | copy the script-supplied current-level path |
| post `sub_82477D38` | bind the owned path to manager/container/level object |
| pre `sub_82481618` | capture the current `scene -> board_owner` relation |
| post `sub_8247F4A8` | publish an immutable snapshot for the same owner |

Level-generation identity requires:

```text
level_container+0x440 == manager
manager+0x71C0 == level_container
[level_container+0x474] != 0 and readable
[level_container+0x574] is a bounded campaign HardwareCrack path
```

The reportable path is the game-owned copy at `level_container+0x574`.

## Path gate

Accepted:

```text
HardwareCrack\Hack_*.crack
```

Slash direction and ASCII case are normalized for comparison. The original
path bytes are retained in the host snapshot.

Rejected:

```text
HardwareCrackSet.zif
HardwareCrackSet.zig
HardwareCrack\*_hint.crack
HardwareCrack\mp_test*.crack
HardwareCrack\ScratchPad*.crack
PacketAttack\*.tur
SoftwareHack\*.hack
*.zif
*.zig
```

An invalid or non-HardwareCrack path clears the pending Hardware Crack identity
instead of reusing the previous level.

## Snapshot validation

The host snapshot contains only copied scalar values and fixed-size arrays:

```text
schema version
level generation
monotonic sequence
scene
owner
path hash
owned path copy
grid width/height
current player
input latch
latch timer
scene timer
guest update count
400 fixed cell records
```

Each cell record contains:

```text
type
owner
flags at +0x80, +0x81, +0x90, +0x91
```

No guest pointer is sent through JNI or retained by the presenter.

Publication requires:

- the current generation equals the path generation;
- the current scene generation equals the path generation;
- the update owner equals the owner captured through `sub_82481618`;
- the path is still a campaign `HardwareCrack\Hack_*.crack`;
- width/height are the audited `10x8` or `12x10`;
- current player and latch are boolean;
- timers are finite;
- every non-null grid cell is readable;
- cell type is in the observed `0..15` range;
- cell owner is `0`, `1`, or no-owner (`0xFFFFFFFF`).

Any failure returns before `HostScenePublishHardwareCrack`.

A failed `sub_82477D38` identity read invalidates the pending level state.
Changing the path, level object, scene, owner, or generation prevents the old
snapshot from being reused.

## Android bridge

The JNI bridge now publishes:

```text
10 integer fields
2 float fields
width*height cell types
width*height cell owners
width*height*4 cell flags
64-bit path hash
owned ASCII path string
```

`HardwareCrackSnapshot` clones all Java arrays before posting to the main
thread. `HardwareCrackOverlayView` remains non-clickable and non-focusable.
It hides itself after 1.5 seconds without a fresh snapshot.

The overlay is diagnostic only. It is not a playable Hardware Crack renderer.

## ACTIVE remains prohibited

The following relation is still unproven:

```text
OWNER_LEVEL_LINK
```

Static evidence proves the input/update owner relation and the
path/container/level-object relation independently. It does not prove a direct
pointer field from the current `level_container+0x474` object to the runtime
`board_owner`.

Therefore:

- SHADOW is allowed with `debug.hleig.hardware_crack_probe=1`;
- draw lease, draw suppression, clear replacement, transfer suppression,
  resolve suppression, and present takeover remain disabled;
- ACTIVE must not be inferred from this probe;
- owner mismatch, stale generation, or unknown state immediately stops
  publishing.

The next device run must establish the same owner across:

```text
one accepted post-82477D38 level generation
  -> pre-82481618 scene/owner capture
  -> post-8247F4A8 update
  -> completion event 26
```

It must repeat across another HWC level and a restart before ACTIVE work.

## Verification

### Passed

Pure Hardware Crack shadow tests:

```text
clang++ -std=c++23 -Wall -Wextra -Wpedantic -Werror
test_host_scene_hardware_crack.cpp
host_scene_hardware_crack.cpp
```

Result:

```text
all Hardware Crack shadow tests passed
74D39AB4F6CF4A8048E609FC1C3462D0D332CC555E3653E35CCA1276D3D0FAD2
```

Coverage includes:

- campaign/case/slash path acceptance;
- `_hint`, `mp_test`, `ScratchPad`, bundle, `.tur`, `.hack`, and wrong suffix
  rejection;
- manager/container/back-reference checks;
- level object and owned-path checks;
- scene/owner capture;
- owner mismatch rejection;
- supported and unsupported grid dimensions;
- player/latch bounds;
- unreadable cell pointers;
- cell type/owner bounds;
- non-finite timers;
- stale generation invalidation;
- immutable cell copying;
- update-count monotonicity.

Android-target syntax checks:

```text
NDK 29 clang++, aarch64-linux-android26
-Wall -Wextra -Wpedantic -Werror
```

Passed for:

```text
projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp
projects/ds_ignition/src/host_scene_bridge.cpp
```

Gradle JVM tests:

```text
android-app> gradlew.bat test assembleDebug
BUILD SUCCESSFUL
```

JVM results:

```text
13 suites
57 tests
0 failures
app-debug.apk SHA-256
D42E7CE146DAF4E715A33FAF297AA11E9C81760D198C3BD9098C35A7A54ED878
```

The new `HardwareCrackSnapshotTest` passes and verifies bounded array copying
and malformed-input rejection.

The merged Android build also completed:

```text
target: ds_ignition
libmain.so bytes: 19381144
libmain.so SHA-256:
D40A89CFA135F9639A23330539E694B148AB790A9534138755AA7ABA841A4C3C
staged arm64-v8a libraries: 19
Gradle build: successful
```

### CMake target status

The Windows test target is registered:

```text
ds_ignition_host_scene_hardware_crack_tests
```

The full project CMake configuration succeeds when using the installed
ReXGlue package:

```text
C:/Users/somjs/Documents/ChatGPT/_tmp_rexglue_pkg_20261115/win-amd64
```

Building the test target in this isolated worktree is currently blocked before
C++ compilation by ReXGlue codegen:

```text
rexglue.exe codegen .../projects/ds_ignition/ds_ignition_manifest.toml
Failed: Entrypoint XEX not found:
C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-hardware-crack-open-re-20261119/
projects/ds_ignition/../../game/unpacked/default.xex
```

The isolated worktree intentionally does not copy or link `game/`. This is an
environment/worktree limitation, not a compile failure in the new target.
The same test source was compiled and executed successfully with the direct
clang command above.

### Runtime gate H0/H1

The merged APK was installed on device `dc6ffe9`.

H0, all probe properties off for 8 seconds:

```text
debug.hleig.hardware_crack_probe=0
HLEIG-HWC-SHADOW records: 0
```

H1, `debug.hleig.hardware_crack_probe=1` for 25 seconds:

```text
HLEIG-HWC-SHADOW records: 0
```

The bounded H1 run reached the normal startup/black-screen regime but did not
reach `sub_824CAC38`, `sub_82477D38`, `sub_82481618`, or `sub_8247F4A8`.
Therefore:

- the default-off property gate is runtime-verified;
- the probe is not yet runtime-verified at a Hardware Crack path or scene;
- H1-H3 object equality remains unproven;
- ACTIVE and draw suppression remain prohibited.

Evidence:

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_hwc_probe_h0_20261119.logcat.txt` | 8631 | `66381694BDF1F0AEE680B674FE7F815816F1CC176C6696A3B785F4D125D593AE` |
| `analysis/android_hwc_probe_h1_20261119.logcat.txt` | 13082 | `7C1C24F8BF30C48A0EE2806DAE3C9994529BD4BB25430FEAFE7360B639D3B857` |
| `analysis/android_hwc_probe_h1_20261119.png` | 110211 | `DC7E739C1C264D54B757DBC6B75B6164D80743D9284D8F344F46C18E145BD313` |

The app was force-stopped, properties were reset, and the device returned to
`mWakefulness=Asleep`. Final readings were 100% battery and about 24.7 C.

## Files

Native probe:

```text
projects/ds_ignition/src/host_scene_hardware_crack.h
projects/ds_ignition/src/host_scene_hardware_crack.cpp
projects/ds_ignition/src/ds_ignition_host_scene_trace.cpp
projects/ds_ignition/src/host_scene_bridge.h
projects/ds_ignition/src/host_scene_bridge.cpp
projects/ds_ignition/tests/test_host_scene_hardware_crack.cpp
projects/ds_ignition/CMakeLists.txt
```

Android snapshot/overlay:

```text
android-app/app/src/main/java/com/hleig/xbox360/HardwareCrackSnapshot.java
android-app/app/src/main/java/com/hleig/xbox360/HostSceneBridge.java
android-app/app/src/main/java/com/hleig/xbox360/HardwareCrackOverlayView.java
android-app/app/src/test/java/com/hleig/xbox360/HardwareCrackSnapshotTest.java
```

No `game/` file and no generated/default source is committed.
