# Android saved-game host bridge

Date: 2026-11-18

Status: implemented in an isolated ReXGlue SDK copy, host-tested, cross-built
for Android arm64, and committed only after the checks below. No ADB command
was run, no tablet surface was used, no file under `game/` was modified, and
the shared `_tmp_rexglue_sdk_20261115` tree was not written.

Repository branch: `codex/android-save-bridge`

Repository base: `7cbb7c63e82af52c02708f981abf9d0d968f71eb`

SDK patch base: ReXGlue `ebac1cf` (`Release v0.11.0`)

## Implemented contract

Only the following request is accepted by the Dead Space Ignition saved-game
bridge:

```text
user:          user 0
owner:         current local XUID
title:         58410A7B
content type:  1 (saved game)
package name:  SaveGame
inner file:    vt3_save.bin
root name:     savedrive
device:        1 (application-private HDD)
header:        exactly 0x148 bytes
```

The resolved paths are:

```text
<user_data_root>/<xuid>/58410A7B/00000001/SaveGame/vt3_save.bin
<user_data_root>/<xuid>/58410A7B/Headers/00000001/SaveGame.header
```

The bridge rejects:

- user indexes other than 0;
- a zero or foreign owner XUID;
- title IDs other than `58410A7B`;
- content types other than saved game;
- ODD/device 2 and every other device;
- package names other than `SaveGame`;
- root names other than `savedrive`;
- `/`, `\`, `:`, and `..` path injection;
- a header whose length is not exactly `0x148`;
- a close with a guest file handle still open;
- a close without a non-empty `vt3_save.bin`;
- partial header or payload writes.

Saving `savedrive:` to ODD is also rejected by both content enumerators.
The ODD remains available for ordinary read-only content lookup.

## Transaction behavior

`src/xam/saved_game_host_contract.h/.cpp` adds a small standalone identity and
transaction layer.

Creation stages both files beside their final paths:

```text
.SaveGame.bridge-<pid>-<ticks>-<serial>
.SaveGame.header.bridge-<pid>-<ticks>-<serial>
```

The package is mounted from the staging directory. The old package remains in
place while the guest writes. `XamContentClose` first verifies that no guest
file handle under `savedrive:` remains, unmounts the staging package, verifies
the `0x148` header and non-empty payload, calls `fsync`/`_commit`, and publishes
with same-directory renames. Replacement backs up the old package and header,
rolls back on rename failure, and removes the backups only after publication.

The integration also changes:

- `FlushFileBuffers` now calls the host file's real `Flush()` instead of
  returning unconditional success;
- `FileObject::Write` returns `X_STATUS_UNSUCCESSFUL` when the host reports a
  short write;
- `XamContentFlush` syncs guest files and the staged save transaction;
- create and mount use the existing deferred queue when the caller supplies an
  overlapped block. The queue returns `997` and publishes the real mount
  result through that block. Synchronous callers receive the completed result;
- close, flush, and delete for the target saved-game root return the completed
  result;
- delete while the staged package is open returns access denied.

## Host tests

Standalone project:

```text
projects/ds_ignition/save_bridge_host_tests
```

Configure and run without the title or game data:

```powershell
cmake -S projects/ds_ignition/save_bridge_host_tests `
  -B projects/ds_ignition/out/save-bridge-host-tests `
  -DREXGLUE_SDK_ROOT=C:/path/to/patched/rexglue
cmake --build projects/ds_ignition/out/save-bridge-host-tests --config Release
projects/ds_ignition/out/save-bridge-host-tests/Release/saved_game_host_contract_tests.exe
```

The test binary uses real temporary files and a mock short writer. It checks:

- valid user/title/type/name/device resolution;
- user, owner, title, type, ODD, root traversal, and package traversal denial;
- exact `0x148` header creation;
- header-only commit failure;
- short writer rejection;
- close with an open handle failure;
- complete payload staging and atomic publication;
- replacement preserving the old package until commit;
- synchronous result versus genuine pending (`997`) dispatch.

Result:

```text
saved-game host contract tests passed
status=pass
```

Evidence: `analysis/android_save_bridge_tests_20261118.txt`.

The SDK patch was checked in both directions:

- reverse apply check against the modified isolated SDK: pass;
- forward apply check against a fresh ReXGlue `ebac1cf` worktree: pass.

## Android build

The isolated SDK contains the current Android diagnostics overlay needed by
the main branch title, plus this save patch. The save patch itself contains
only the nine saved-game files listed by `git apply --stat`.

`librexxam.so` target:

```powershell
cmake --build <isolated-sdk>/out/build/android-arm64-save-bridge --target rexxam -j 16
```

`libmain.so` target:

```powershell
cmake --build <save-bridge-worktree>/projects/ds_ignition/out/build/android-arm64-save-bridge `
  --target ds_ignition -j 16
```

The worktree does not track the large XEX. A temporary manifest path pointed
the codegen tool at the main checkout's read-only `game/unpacked/default.xex`;
the manifest was restored immediately after the build. `game/` was not written.

Artifacts:

| Artifact | SHA-256 | Bytes |
| --- | --- | ---: |
| `librexxam.so` | `C6EA3A360B982B995D8D2402EABE87CB7F773D5FD8C5F874A1B03EF4026A2B3E` | 17,615,776 |
| `libmain.so` | `34AEC3B56EA1A84F48384C0A1768C17813E22B64450D5AC7B30CC26425374A00` | 18,905,032 |
| host test executable | `03A7449585A8B937330D4C2A7CA68E0A41A8D893939E7EB21645E1BD4E36C4A0` | 292,864 |
| SDK patch | `B5848821C174526C7A1A349D817376FBF5EB1690E4D9F3911013DAE40E202DDB` | 51,692 |

Both shared libraries are ELF64 little-endian AArch64 `DYN` objects.

Stable ignored copies are under:

```text
build/android-save-bridge/
```

## Rollback

Apply or reverse the SDK patch from ReXGlue source root:

```powershell
git apply C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-save-bridge/patches/rexglue-android-save-bridge.patch
git apply --reverse C:/Users/somjs/Documents/ChatGPT/HLEIG-Xbox360-save-bridge/patches/rexglue-android-save-bridge.patch
```

Staging directories are hidden siblings and are never mounted after restart.
Removing them is safe when no game process is running; the final package is not
touched until transactional publication succeeds.

## Remaining guest trigger

The exact menu/script edge that invokes save-manager vtable `+0x34` is still
indirect. The useful guest breakpoints remain:

```text
0x8243CA48
0x8243CAD0
0x8249CF90
0x8249E3C0
0x8249D528
0x8249D608
0x8249DA60  package create/mount
0x8249DFA0  payload write
0x8249D968  write completion
0x8249E620  read/open
```

The title's UI label ("New Game", "Continue", or an automatic save prompt)
still has to be mapped to those functions. The bridge should not be forced by
the old sign-in selector workaround.

The `vt3_save.bin` payload schema and checksum are still opaque. The bridge
correctly preserves and stores the guest bytes but does not synthesize a save.

## Minimal device verification

When ADB use is explicitly resumed:

1. Install the APK and the two rebuilt libraries, start normally, and enter the
   normal save/create flow; do not force a guest function.
2. While the save is mounted, confirm `savedrive:` resolves to a hidden
   `.SaveGame.bridge-*` directory and no final `SaveGame` directory has changed.
3. Leave a guest file handle open during a test close and confirm access denied;
   the staged directory must remain and the final package must remain intact.
4. Close normally. Confirm the hidden directory is gone and both final files
   exist with header size 328 and inner size equal to the guest payload.
5. Read both files back, compare their hashes with a second save/load cycle, and
   verify that load returns the same payload.
6. Attempt a saved-game create/enumeration on device 2 and confirm denial while
   ordinary read-only content enumeration remains available.
7. Confirm no staging directory remains after process restart and that no
   low-battery or thermal protection regression occurred.

## Residual risks

- package and header are published by two same-directory renames; rollback is
  best effort because portable filesystems cannot atomically rename two paths;
- stale hidden staging directories are not garbage-collected at startup;
- the Android real-device save/load loop has not run yet;
- the title-specific `1392` error branch and payload schema remain unresolved.
