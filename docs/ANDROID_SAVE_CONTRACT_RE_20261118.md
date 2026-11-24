# Android saved-game contract: static reverse engineering

Date: 2026-11-18

Status: static analysis complete for the save-package path. No ADB command was
run for this note, no file under `game/` was modified, and no Android
production source was changed.

Analysis base:

- requested checkpoint: `2defdd6565e79c37e47e12bbf7550071d3cf3e89`
- source checkout inspected: `27e2f45135ffee92817047386c6e3b1ee054bdc6`
  (a descendant of the checkpoint; no reset was performed)
- repository commit: `27e2f45135ffee92817047386c6e3b1ee054bdc6`
- input XEX: `game/unpacked/default.xex`
- input XEX SHA-256:
  `65fba1740271fe12d72ae5675b88bf333a994a1db19b9512898df7c305fae674`
- guest image base: `0x82000000`
- guest image extent: `0x82000000..0x831A0000`
- generated source: `projects/ds_ignition/generated/default/`

The XEX was decoded into a temporary guest image for address and string
lookups. The decoded image was not added to the repository. Its SHA-256 was
`573d65a90befd03795f8629913f4795a6eea5eddac458dea3703475c306d89be`.
Capstone PPC32 big-endian disassembly was cross-checked against the generated
source. The temporary image and save backups were read only.

## Bottom line

The title uses one fixed saved-game package and one fixed inner save file:

```text
content root:       savedrive
content type:       0x00000001 (saved game)
package file name:  SaveGame
inner file name:    savedrive:\vt3_save.bin
storage device:     1 (the private/HDD device selected by the title)
title id:           58410A7B
```

The package path is therefore:

```text
<user_root>/<xuid>/58410A7B/00000001/SaveGame
```

The package header is:

```text
<user_root>/<xuid>/58410A7B/Headers/00000001/SaveGame.header
```

For the current local profile this is:

```text
<user_root>/B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin
<user_root>/B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header
```

The game does not ask the host for a user-entered save name. It mounts
`savedrive:` to the package directory and then opens `vt3_save.bin` through
the generic Xbox file helpers. The two names must remain distinct:
`SaveGame` is the package/file identity, while `vt3_save.bin` is the file
inside the mounted package.

## Guest manager and vtable

The save manager is a singleton, not a UI widget and not the sign-in table at
`0x8267CA5C`.

| Item | Address | Evidence |
| --- | --- | --- |
| manager singleton | `0x83082C00` | `sub_8249E798` constructs `0x83082C00` |
| manager constructor | `0x8249E798` | generated `ds_ignition_recomp.23.cpp:30782` |
| constructor caller | `0x824DECF0` | generated `ds_ignition_recomp.4.cpp` calls `sub_8249E798` |
| vtable base | `0x82001710` | installed by `sub_8249E798` |
| content-data scratch | `0x8315ECB8` | zeroed with length `0x134` by `sub_8249DA60` |
| display-name pointer | `0x8267CE18` | installed by `sub_8249D2E0`; copied by `sub_8249DA60` |
| package-name pointer | `0x8267CD54` | installed as `0x820E63FC` by `sub_8249D2E0` |

`sub_8249D2E0` installs the package name and display-name pointer:

```text
0x8267CD54 = 0x820E63FC  // "SaveGame"
0x8267CE18 = caller-supplied display-name pointer
```

The static data strings around this area are:

```text
0x820E63E0  UTF-16 " - Save Data"
0x820E63FC  "SaveGame"
0x820E6408  "savedrive:\vt3_save.bin"
0x820E6420  "savedrive"
```

The vtable slots relevant to the save path are:

| Slot | Function | Proven role |
| --- | --- | --- |
| `+0x14` | `sub_8249D6B8` | content inventory/enumerator poll |
| `+0x18` | `sub_8249D380` | device data/name/state polling |
| `+0x34` | `sub_8249DA60` | create/mount the saved-game package |
| `+0x38` | `sub_8249DFA0` | begin asynchronous `NtWriteFile` of the payload |
| `+0x3C` | `sub_8249E620` | open/read the inner save file |
| `+0x40` | `sub_8249D870` | delete the saved-game package |
| `+0x48` | `sub_8249D608` | device/busy readiness and state latch |
| `+0x4C` | `sub_8249D2A8` | completion/status checks |

These are virtual methods. A direct call to `sub_8249DA60` does not appear in
the generated source because it is reached through the manager vtable and
the surrounding game/front-end state machine.

## Exact create/mount chain

`sub_8249DA60` builds an `XCONTENT_DATA` record and calls the title's
`XamContentCreateEx` wrapper. Its flow is:

```text
if manager+8 != 0:
    poll the existing overlapped operation and finish it
else:
    zero 0x134 bytes at 0x8315ECB8
    copy manager display-name pointer from 0x8267CE18 to +0x08
    copy package name from 0x8267CD54 to +0x108
    copy manager+0x40 to device_id
    write content_type = 1
    call 0x8214A560(... overlapped = manager+0x98)
```

The wrapper chain is:

```text
0x8249DA60
  -> 0x8214A560
     -> 0x8214A428
        -> __imp__XamContentCreateEx
```

The wrapper `0x8214A428` rejects a null content pointer, device ID zero,
flags with the invalid `0x90` mask, and malformed saved-game flag
combinations before reaching XAM. Its invalid-argument return is `87`
(`X_ERROR_INVALID_PARAMETER`). The title treats `997` as
`X_ERROR_IO_PENDING` and retains the overlapped object for a later poll.

The title specifically compares the XAM return with `1392` (`0x570`) and
then with its own hashed error paths. `1392` is not a current ReXGlue
`X_RESULT` constant and should not be invented as a generic host error. It
must be preserved as the game-specific content-create failure branch until
the corresponding host condition is instrumented.

After the asynchronous create completes, `sub_8249DA60` calls
`sub_8249D218`, which opens `savedrive:\vt3_save.bin` through the generic
file helper `0x821495F8` with the observed arguments
`r4=0, r5=1, r6=0, r7=3, r8=0x80, r9=0`. The successful file handle is
stored at manager `+0xE4`. The manager then swaps its state fields at
`+0x24/+0x28` and enters the file read/write phase.

The critical state fields observed in this path are:

| Manager offset | Meaning supported by this path |
| --- | --- |
| `+0x08` | asynchronous operation active flag |
| `+0x18` | `XamContentCreateEx` flags passed to the wrapper |
| `+0x24/+0x28` | save operation state and previous state |
| `+0x40` | selected device ID |
| `+0x44` | device/state mode |
| `+0x4C` | write/read overlapped status/result area |
| `+0x60` | payload/context object supplied by the caller |
| `+0x64` | cached/current device ID |
| `+0x68` | previous device ID |
| `+0x98` | overlapped object used by `XamContentCreateEx` |
| `+0xE4` | inner-file handle |

The exact code for the create function is in
`ds_ignition_recomp.42.cpp:32803`; the low-level helper is in
`ds_ignition_recomp.51.cpp:1767`; the `XamContentCreateEx` wrapper is in
`ds_ignition_recomp.2.cpp:1662`.

## Write and read chain

The payload write is the virtual method at `+0x38`:

```text
0x8249DFA0
  -> 0x82149DD8
     -> __imp__NtWriteFile
```

`sub_8249DFA0` obtains the payload/context at manager `+0x60`, uses the
inner handle at `+0xE4`, and passes the manager's overlapped state around
`+0x4C` / `+0x76`. It clears the byte count before starting the write. On
completion it compares the completed byte count with the requested length;
a short write is not accepted as success.

The read-side counterpart is:

```text
0x8249E620
  -> 0x821497F0
     -> the guest read/overlapped helper
```

The file helper wrappers are:

| Address | Role |
| --- | --- |
| `0x821495F8` | open/create through the Xbox file object layer |
| `0x821497F0` | read/overlapped read helper |
| `0x82149DD8` | `NtWriteFile` wrapper |
| `0x82149D30` | wait/complete check for the overlapped operation |
| `0x82149970` | close file handle |
| `0x8214C7F0` | overlapped completion query |

`sub_8249D968` waits for an operation, opens the inner file for the
post-operation metadata/read work, advances the manager's vtable state/status
slot (`+0x24`), and clears the asynchronous busy flag. It is therefore part
of the completion transaction, not a separate save UI action.

## Menu/front-end glue

The front-end code exposes several save-related state callbacks, but the
title's script/UI dispatch is indirect. The following functions are useful
hooks for a later trace:

| Guest function | Observed behavior | Evidence |
| --- | --- | --- |
| `sub_8243C0A0` | reads manager `+7` and the selected-user/device context; writes a boolean result | generated `ds_ignition_recomp.29.cpp:27515` |
| `sub_8243C548` | reads manager `+14` and `+6`; writes a UI/state result | generated `ds_ignition_recomp.14.cpp:28879` |
| `sub_8243C7C0` | script/collection walk with `0x823EDFB8` and `0x823F0560` | generated `ds_ignition_recomp.20.cpp:27513` |
| `sub_8243CA48` | starts a `500`-tick front-end path, calls `sub_8249DEF0`, then `sub_8243C7C0` | generated `ds_ignition_recomp.36.cpp:29194` |
| `sub_8243CAD0` | reads manager `+6`; calls `sub_8249CF90`, `sub_8249E3C0`, `sub_8249C0B8` | generated `ds_ignition_recomp.44.cpp:28937` |
| `sub_8249E3C0` | sign-in/profile gate and save-manager state pump | generated `ds_ignition_recomp.10.cpp:32646` |
| `sub_8249C0B8` | registered-object/state query used by the front-end | generated `ds_ignition_recomp.3.cpp:33361` |
| `sub_8249D528` | state transition around manager `+0x24/+0x28` | generated `ds_ignition_recomp.44.cpp:32438` |
| `sub_8249D608` | device and busy readiness latch | generated `ds_ignition_recomp.60.cpp:31211` |

The strongest static statement is therefore:

```text
front-end script/state glue
  -> manager state/readiness
  -> vtable +0x34 create package
  -> mount savedrive:
  -> vtable +0x38 write vt3_save.bin
  -> wait/close
```

The exact title-menu label ("New Game", "Continue", or an automatic prompt)
cannot be proven from the XEX alone because those labels are data/script
driven. Do not patch `0x8267CA5C` or the sign-in manager to force this path.

## Script-level corroboration

The shipped script packs confirm the UI and memcard vocabulary. They were
read with `strings` only; no script asset was modified.

`game/x360rs_verified/58410A7B/scripts/FrontEndScripts.sbn` contains:

```text
0x5DAE   source path containing ignition.smos
0x745A   source path containing intogame.smos
0xBC7E   source path containing mainmenu.smos
0xC129   source path containing memcard.smos
0x140D7  source path containing savedata.smos
0x18080  source path containing titlescreen.smos
```

`game/x360rs_verified/58410A7B/scripts/SuMemcardScripts.sbn` contains the
autosave/autoload state vocabulary:

```text
0x99    mc_autoload
0xA5    mc_autosave
0x698   Dialog_ConfirmContinueWithoutSave
0x75E   Dialog_AutosaveDisabled
0x1E10  Called: Autosave.smos
0x2012  SaveDeviceRemovedCheck
0x2090  SaveDeviceSelect
0x20EA  SaveDataValidityCheck
0x2133  SaveDataTimeCheck
0x2178  SaveData
0x21F4  SaveDataSuccess
0x2227  SaveDataError
0x2417  SaveDataCreate
0x25C9  SaveDataConfirmOverwrite
```

This establishes that the title's normal save UX is the SuMemCard
`Autosave.smos` / `SaveData*` state machine and that the title screen has
separate `titlescreen.smos`, `mainmenu.smos`, `memcard.smos` and
`savedata.smos` scripts. It does not by itself identify which menu item or
script transition invokes the vtable slot above.

## Current ReXGlue behavior and gaps

Relevant current SDK code:

- `_tmp_rexglue_sdk_20261115/src/xam/xam_content.cpp`
- `_tmp_rexglue_sdk_20261115/src/xam/content_manager.cpp`
- `_tmp_rexglue_sdk_20261115/src/xam/xam_file.cpp`
- `_tmp_rexglue_sdk_20261115/src/kernel/xboxkrnl/xboxkrnl_io.cpp`

What already matches the title:

- `XamContentCreateEx` takes a 0x134-byte `XCONTENT_DATA`.
- saved-game content type `1` is mapped to package type `00000001`;
- the package owner path uses the local XUID;
- `XamContentCreateEx` writes a 0x148-byte aggregate header;
- `XamContentClose` unmounts and closes files under the package root;
- generic `ReadFile`/`WriteFile` and `NtWriteFile` paths exist and can honor
  the overlapped state.

What must be tightened for the Android host contract:

- `XamContentCreateEx` currently does not reject ODD/device ID `2` in
  `CreateAndMountContent`; the title's wrapper accepts any nonzero device ID.
  The Android policy must expose only device `1` as writable.
- `ContentManager::CreateContent` creates the package directory directly.
  A crash or Android process death can leave a partially created package.
  Use a staging directory plus atomic rename before exposing the package.
- The inner file write must be flushed and synced before `XamContentClose`
  reports success. A header-only success is not a save success.
- `XamContentOpenFile` is currently a stub returning file-not-found. This
  title opens the inner file through the mounted generic file helpers, so
  the stub does not block this save path, but it must not be used as a false
  success path.
- `XamContentCreateEnumerator` must not be treated as the save-creation
  mechanism. This title uses it for a 0x1000 content inventory with
  `items_per_enumerate=0xC08`; the fixed save package is created directly.
- Do not delete or recreate an existing save merely because a create-time
  check has a transient failure. The title's own delete/create paths use
  distinct failure states.

## Proposed minimal host bridge contract

This is a contract description, not production code.

```text
HostSaveRoot =
    app-private root

PackageRoot(xuid, title_id, type, name) =
    HostSaveRoot / hex64(xuid) / hex32(title_id) / hex32(type) / name

ResolveSavedGame(name="SaveGame") =
    package = PackageRoot(local_xuid, 0x58410A7B, 1, name)
    header  = HostSaveRoot / hex64(local_xuid) / hex32(0x58410A7B)
              / "Headers" / "00000001" / (name + ".header")
    inner   = package / "vt3_save.bin"
```

Required operations:

1. `CreateOrOpenSavedGame`
   - accept only user 0 / local XUID;
   - accept only saved-game type `1`;
   - accept only private device `1`;
   - accept only package name `SaveGame`;
   - create or replace the package only through a staging directory;
   - serialize the guest header as 0x148 bytes;
   - return `997` when an overlapped operation really is pending.

2. `MountSavedGame`
   - map `savedrive:` to the package directory;
   - reject `..`, absolute paths, empty names and foreign package names;
   - never fall back to `game/`.

3. `ReadInnerSave`
   - open `vt3_save.bin` read-only for load;
   - report file-not-found and malformed/short records distinctly;
   - never synthesize a default save silently.

4. `WriteInnerSave`
   - write the complete guest payload through the title's overlapped write
     path;
   - verify byte count;
   - flush/fsync the inner file and header;
   - keep the old package until the new payload and header are durable.

5. `CloseSavedGame`
   - close child file handles, sync, unmount `savedrive:`;
   - return `X_ERROR_FILE_NOT_FOUND` when the package is not open;
   - return `X_ERROR_ACCESS_DENIED` when a delete is attempted while open.

6. `DeleteSavedGame`
   - target only the local XUID, title `58410A7B`, type `1`, name
     `SaveGame`;
   - remove the package only when no handle is open;
   - remove the matching header after the package;
   - report missing content as `X_ERROR_FILE_NOT_FOUND`.

7. `DevicePolicy`
   - device `1`: writable application-private HDD;
   - device `2`: either not enumerated or permanently non-writable ODD;
   - `XamContentGetDeviceState/GetDeviceData` must agree with the selected
     policy;
   - do not report "ready" solely because a dummy path exists.

## Failure and return-code contract

The following values are already defined by the SDK and are the minimum
stable set for the bridge:

| Condition | Result |
| --- | --- |
| success | `0` |
| missing file | `2` (`X_ERROR_FILE_NOT_FOUND`) |
| missing path/package | `3` (`X_ERROR_PATH_NOT_FOUND`) |
| delete while open or storage denied | `5` (`X_ERROR_ACCESS_DENIED`) |
| malformed/null content data | `87` (`X_ERROR_INVALID_PARAMETER`) |
| duplicate package under create-new | `183` (`X_ERROR_ALREADY_EXISTS`) |
| real asynchronous operation | `997` (`X_ERROR_IO_PENDING`) |
| device unavailable | `1167` (`X_ERROR_DEVICE_NOT_CONNECTED`) |
| user not logged on | `1245` (`X_ERROR_NOT_LOGGED_ON`) |
| no such user | `1317` (`X_ERROR_NO_SUCH_USER`) |

The game also compares `1392` (`0x570`) explicitly in the content-create
completion branch. That value is a title-side sentinel in the observed code;
do not alias it to a guessed SDK error without a trace of the actual host
condition.

Do not return success for:

- a create that only created a header;
- a write that reported fewer bytes than requested;
- a close whose child file was still open;
- a delete of a foreign owner;
- an enumerator that used the ODD placeholder as writable storage.

## Observed saved-game artifact

The completed PC save backup was read only:

```text
backups/three_games_completed_20261115_20261115_135935/
  B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin
```

Observed properties:

- `vt3_save.bin`: 2048 bytes;
- SHA-256:
  `16c24a2f02c00f1fd6a45266b77d91b592510b74138f6894adf636cd8671b932`;
- first 16 bytes:
  `B2 B5 31 AD 00 00 00 13 D9 5A 97 D3 00 00 01 F4`;
- matching `SaveGame.header`: 328 bytes (`0x148`);
- header SHA-256:
  `db88da48053e0d8e5ce742927b6bfd45b7e08ae93bcc16a350e87477dd388cf9`;
- header starts with the packed `XCONTENT_AGGREGATE_DATA`, including the
  saved-game identity and title fields.

This proves the expected package and payload are real, but it does not prove
the payload schema. The 2048-byte payload must be treated as opaque unless
the title's own checksum/version parser is traced.

## Unresolved points

1. The exact front-end menu label and script callback that reaches the
   manager vtable `+0x34` slot remain indirect. The static candidates are
   `sub_8243CA48`, `sub_8243CAD0`, `sub_8249D528`, and `sub_8249D608`.
2. The hashed save errors at `0x8252CE20..0x8252CEC4` are not fully named.
   `sub_8249BFF8` maps failure branches to these hashes; the string labels
   are known, but the exact branch-to-label mapping needs one focused trace.
3. The 2048-byte `vt3_save.bin` schema, checksum and version rules have not
   been reconstructed.
4. The current ReXGlue content manager must be tested with a real Android
   package write, including overlapped completion and process death during
   the staging rename.
5. No device behavior is claimed here. A later bounded Android test should
   instrument `sub_8249DA60`, `sub_8249D218`, `sub_8249DFA0`,
   `sub_8249D968`, and `sub_8249E620`, then compare the resulting package,
   header and inner-file hashes with the PC backup.

## Next static step

Trace the script/UI callback table that selects among the state functions
above and name the exact "New Game / Continue / Autosave" branch. The useful
breakpoints are:

```text
0x8243CA48  front-end entry candidate
0x8243CAD0  readiness/save-manager handoff candidate
0x8249CF90  front-end manager initialization
0x8249E3C0  sign-in/profile state pump
0x8249D608  device/busy readiness latch
0x8249DA60  package create/mount
0x8249DFA0  inner file write
0x8249D968  write completion
```

No production Android code should be changed until these addresses have a
confirmed menu/script edge and the host bridge has a staging, sync and
failure-code test.

## Android first-act device probe

The static contract was followed on the rooted tablet through ADB without
modifying `game/`:

```text
host EaHd completed
Blood guest background loop selected
A closed the recurring sign-in warning
Start entered the real main menu
A selected Ignition
Comic1_1.bik requested, host MP4 missing, guest Bink used
TRManual1.bik requested, host MP4 missing, guest Bink used
SoftwareHack/Hack_1_1 gameplay became visible
```

The first act rendered with live guest frame diagnostics around 1.8 to 2.6
FPS. After the gameplay scene had been active for more than 20 seconds, the
on-device inventory was still empty:

```text
adb shell run-as com.hleig.xbox360 find files/user -maxdepth 6 -type f
<empty>
```

Neither package path nor header existed:

```text
files/user/B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin
files/user/B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header
```

This confirms that entering or idling in the first minigame does not create a
save by itself. The next live test must complete or reach the first scripted
autosave transition while the save-bridge trace hooks are active.

Evidence:

- Four-stage menu/comic/first-act contact sheet:
  [`android_save_flow_first_act_contact_20261118.jpg`](../analysis/android_save_flow_first_act_contact_20261118.jpg)
  (SHA-256
  `CDB4946F3FCB821CD1051D05FD6F339B3DA4DB51A67F02843035C274B82CAAB0`)
- Filtered input/movie and empty-inventory record:
  [`android_save_flow_first_act_20261118.txt`](../analysis/android_save_flow_first_act_20261118.txt)
  (SHA-256
  `97EFB7D06AA3B66FE320A30B458812D8478C144DC77FB04E14E21B67C5F139D8`)

The process was force-stopped after the bounded run, debug properties were
reset, and the tablet returned to `mWakefulness=Asleep` at 100%, 24.8 C and on
AC power.

## Android staged PC-save read probe

A second bounded run staged the known-good PC save into the exact Android
paths described by this contract. Source and destination SHA-256 values
matched:

```text
16c24a2f02c00f1fd6a45266b77d91b592510b74138f6894adf636cd8671b932
  vt3_save.bin (2048 bytes)

db88da48053e0d8e5ce742927b6bfd45b7e08ae93bcc16a350e87477dd388cf9
  SaveGame.header (328 bytes)
```

The launch snapshot changed from an absent saved-games leaf to:

```text
files/user/B13EBABEBABEBABE/58410A7B/00000001
  exists=true directory=true names=[SaveGame]
```

After the cold start, dismissing the sign-in warning and pressing Start, the
main menu appeared normally. Selecting `Ignition` still requested
`Comic1_1.bik` and entered the first-act flow. The selected log contained no
`XamContentCreateEx`, content-open/read, `SaveDataValidityCheck`, or
`NtWriteFile` transition triggered by the menu action.

This proves that the current ReXGlue mobile build recognizes the package
directory at the path layer but has not yet proven guest-side load selection or
header validation. Copying the file is not sufficient evidence for a working
Continue path. The next host trace must hook the save manager inventory,
front-end validity callback, and `XamContentGetDeviceState` before changing
menu state or recreating the save.

Evidence:

- Menu plus post-Ignition comic state:
  [`android_save_load_contact2_20261118.jpg`](../analysis/android_save_load_contact2_20261118.jpg)
  (SHA-256
  `350F6964CFDAA57B733D63B676F0387AAC86DE94FDDFCDCB2ECBB76543AFF33F`)
- Staged hashes and filtered device log:
  [`android_save_load_probe_20261118.txt`](../analysis/android_save_load_probe_20261118.txt)
  (SHA-256
  `776D5136C1B50B17DEE4A0F481A9A310F579CFADB5A8811E7FA1C4BA2D072250`)

The process was force-stopped and the screen returned to sleep at 100%,
24.9 C and on AC power.
