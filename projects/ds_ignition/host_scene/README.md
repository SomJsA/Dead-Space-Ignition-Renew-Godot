# Host-scene sidecar

This directory is a standalone C11 prototype for the Android Hardware Crack
host-scene bridge. It has no ReXGlue, Android, SDL, or game-data dependency and
is intentionally not part of the main title target yet.

It provides:

- a bounds-checked parser for the audited Xbox 360 `.crack` header and
  conservative node-candidate records;
- a device-neutral `SceneLease` lifecycle;
- semantic `InputAction` values for all three minigame families;
- raw guest control bindings with proven XInput masks and action-table bytes;
- synthetic unit tests;
- a read-only CLI for auditing real resource files.

Build and test:

```powershell
cmake -S projects/ds_ignition/host_scene -B projects/ds_ignition/out/host_scene-sidecar -G "Visual Studio 17 2022" -A x64
cmake --build projects/ds_ignition/out/host_scene-sidecar --config Release
ctest --test-dir projects/ds_ignition/out/host_scene-sidecar -C Release --output-on-failure
```

Audit one resource without modifying it:

```powershell
projects/ds_ignition/out/host_scene-sidecar/Release/ds_crack_scene_cli.exe --nodes "game/x360rs_verified/58410A7B/HardwareCrack/Hack_1_3.crack"
```

The parser currently exposes node candidates, not a complete playable board.
Connection, material, object-type, and result-state semantics remain unresolved
and must be established by a guest callback/scene trace before rendering.
