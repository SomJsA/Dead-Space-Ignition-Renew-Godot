# Android saveflow and script opcode 0x22 audit (2026-11-19)

## Scope

This record preserves the default-off SaveManager trace added during the
Android saveflow investigation, corrects a misleading recompiler case number,
implements a bounded true-opcode `0x22` native-call probe, and separates what
the runtime proved from the still-unresolved savedata branch.

The trace does not force a save, fabricate a menu state, or change game data. It
observes the guest XAM/content and SaveManager boundaries only when
`debug.hleig.save_trace=1` is set before process start.

## Runtime result

The authoritative compact capture used one Android PID from the launcher and
warning through the title, Ignition selection, first movie, and first campaign
path. It recorded:

- the launcher and warning flow;
- `EaHd.bik` completing normally;
- `Blood.bik` as a guest-composited background movie;
- two `frontend_save_start` boundary observations;
- no `content_poll`, `content_enumerator`, `content_enumerate`, `content_create`,
  saved-game `read`, `vt3_save`, or `mc_autoload` event;
- after A input, `SoftwareHack\Hack_1_1.hack` and `Comic1_1.bik`.

This does not prove that the SaveManager returned a failure. It proves that the
captured route did not reach the inventory poll. The route entered the normal
first campaign node instead.

## True 0x22 probe result

A separate default-off `debug.hleig.script_native_trace=1` probe was added to the
script VM hook. It decodes only a structurally valid instruction:

```text
flag <= 1
argc <= 16
a nonzero object-table entry at 0x8266C780 + slot * 4
a nonzero vtable at object + 0
a nonzero callback at vtable + 0x60
```

An early permissive decode produced one false positive inside data. After those
checks, a fresh single-PID run from launcher through title, menu and Ignition
selection produced no valid true-opcode `0x22` record. The same route emitted
only `frontend_save_start` and then entered:

```text
HLEIG-LEVELID ... path=SoftwareHack\Hack_1_1.hack
HLEIG-HOSTMOVIE: async start name=Comic1_1.bik
```

The staged save content already matched the primary checkpoint candidate:

```text
vt3_save.bin
5ECE30F9A16D35FEF3DEB7EC27F02BE72D612E50A64741FA9B0455A4D66C8C76
SaveGame.header
5DB241A94D1E01A12D505F7205C613C688F3F5EBDD78D4A5F62A0726B6C2B07A
```

The failure is therefore earlier than ContentManager enumeration and is not a
missing-file issue. The next probe should trace the actual callees of
`sub_8243CA48` (`sub_8249DEF0` and `sub_8243C7C0`) and the caller selecting the
`savedata` branch. Do not rewrite the save payload or fabricate Continue.

## Correcting opcode 0x22

The script VM function `sub_823F0E68` subtracts one before indexing its 93-entry
dispatch table. Therefore the source label `case 22` is the script byte `0x17`;
it jumps to the shared failure exit `loc_823F1B38`, pushes false, and does not
invoke a native callback.

The true script opcode `0x22` is source `case 33` and enters
`loc_823F1DF0`. Its payload is:

```text
0x22 slot flag argc_be32 arg[0] ... arg[argc-1]
```

The native object comes from the runtime table at `0x8266C780 + slot * 4`, and
the call dispatches through the object's vtable `+0x60`. After the call, the VM
pops `argc` arguments and pushes the callback result.

This correction is important because tracing the wrong case would appear to show
missing native calls rather than the intended callback path.

## SaveManager boundary evidence

The observed `frontend_save_start` hook is only `sub_8243CA48`. That function
does not call the inventory poll. The actual enumerator path is guarded inside
`sub_8249D6B8`, which reaches `XamContentCreateEnumerator` and `XamEnumerate`
only after its earlier manager/device/profile states allow it.

`sub_8243CAD0` remains the more promising pump/handoff boundary because it calls
`sub_8249E3C0`, the 0-through-14 SaveManager state machine. The current logs do
not show which condition, if any, prevented inventory from starting.

## Open questions

- the native object, vtable and callback identity for the script slot used by
  the frontend save request;
- whether `mainmenu.smos` executes `memcard.smos` or `mc_autoload` on this route;
- whether SaveManager is never invoked or stops at profile/device/readiness;
- whether Ignition is an explicit new-game path or a failed-continue fallback;
- why a staged save still reaches Act 11.

## Next diagnostic

The default-off `debug.hleig.script_native_trace` probe is now implemented in
`ds_ignition_movie_trace.cpp`. It emits at most 128 structurally validated
records per thread and currently reports:

```text
machine, instruction_pc, VM pc before/after, slot, flag, argc,
up to 16 argument values, object, vtable, callback, callback_return
```

It emits nothing when disabled and does not alter control flow. The next probe
must move one level outward: trace the savedata branch around `sub_8243CA48`,
its callees `sub_8249DEF0` and `sub_8243C7C0`, the `sub_8249E3C0` manager pump,
and the caller that chooses savedata versus a new campaign. Do not force a
Continue state or rewrite the save payload.

### Front-end branch checkpoint

The old `frontend_save_start` capture showed `r9=82531C30`, `r7=8252C270`,
`r6=8243CA48` and `r4=r5`. This matches the register setup in the
`sub_82476D88` callback dispatcher. The dispatcher indexes the bank table at
`0x82531C30`, loads the selected target into `r6` and tail-calls it. The
selector and incoming link register identify the invocation in the next
capture. The older opcode probe samples only the interpreter entry, and
`sub_823F0E68` can execute multiple instructions per invocation.

The existing `debug.hleig.save_trace=1` property enables the front-end branch
records for a cold process. Collect `HLEIG-SAVE-TRACE` and `HLEIG-LEVELID`
with `debug.hleig.packet_level_identity=1` to correlate campaign callbacks
with the resolved level path.

| Record | Branch evidence |
| --- | --- |
| `frontend_save_start_*` | Caller return PC, dispatcher selector when available, callback frame and one-time latch at `0x8267CFE0`. The initial call can execute both startup callees when the latch is clear. |
| `save_config_selected` | `sub_8249DEF0` writes the selected name and the configuration pointer that gates the manager pump. |
| `save_collection_*` | `sub_8243C7C0` searches for a collection and tests its returned type. A zero type skips the walk. |
| `frontend_save_ready_*` | `sub_8243C548` reports the combined test of manager bytes `+0x06` and `+0x0E` through the callback frame. |
| `frontend_save_pump_*` | `sub_8243CAD0` distinguishes its direct manager-pump path using `frame+0x04`. The trace preserves the entry frame address across the call. |
| `manager_pump_*` | `sub_8249E3C0` checks the configuration pointer and the downstream state machine tests manager `+0x07`. Both records use the entry manager pointer. |
| `campaign_request_before` | The campaign callback `sub_824CAC38` provides the caller and dispatcher selector, which can be matched to the `HLEIG-LEVELID` path record on the same thread. |

The added records have per-thread budgets. The front-end readiness, front-end
pump and manager-pump records also sample once per 500 ms at most. The new
hexadecimal snapshot fields report `FFFFFFFF` when a guest read fails. The
runtime captures found both calls at return PC `0x823F1A2C`. In the VM this
return address is shared by opcodes `0x12` and `0x32`. The save startup uses
dispatch selector `0x0800`, and the campaign path callback uses `0x1506`.

### Android cold-start A/B

All runs used the same staged `vt3_save.bin` and `SaveGame.header` hashes from
the handoff and followed the actual menu prompts.

| PID | Change | Observed route |
| --- | --- | --- |
| `27394` | Branch instrumentation | Entered Act 11 on the first Ignition confirmation. No SaveManager pump, enumeration or open occurred. |
| `28008` | Restored the existing PC-compatible local unlock marker at Android startup | Reached both manager pump call sites (`0x8243C630` and `0x8243CC14`). The enumeration returned `SaveGame`. `XamContentCreateEx` returned synchronous success (`0`) and the guest displayed `LOAD ERROR` before the inner-file open. |
| `29890` | Reused the deferred command path for `XamContentCreateEx` with an overlapped block | The real block at `0x83081698` returned `997`, and completion advanced the manager from state `1` to `2` with a valid handle. The guest opened `savedrive:\vt3_save.bin`, displayed the autosave success message and offered `Continue` from the latest save. |
| `30959` | Repeated the repaired route and selected visible `Continue` | The guest requested `HardwareCrack\Hack_1_3.crack` and `Comic1_3.bik`. The Hardware Crack SHADOW hook rejected the path because it interpreted the argument array as the string. The level identity hook resolved the string through the first argument correctly. |
| `533` | Fixed the SHADOW hook to decode the same first argument and observed the run with frame tracing enabled | Accepted the exact Act 13 path, completed the comic and tutorial transitions, and reached the live Hardware Crack board. The current snapshot gate rejected the level/scene identity. |

Android now recognizes the current ReXGlue marker and the exact older marker
found in the PC checkpoint. Their title and offer encodings differ. The
compatibility path reads the existing record from the app-private user root.

`sub_8249DA60` expects `997` after it submits an overlapped content mount. The
updated SDK patch defers the actual mount on the existing dispatcher and
publishes its result in the guest's overlapped block. `sub_8249E620` returns
guest-specific codes. The earlier diagnostic labeled any nonzero code
`read_failure`, including the pending marker `0x5421CAC8` and the terminal
return `1` seen on the verified success route. The updated diagnostic records
the raw return value and manager state without the failure label.

### Hardware Crack board timing

The `1920x1200` game SurfaceView delivered 34 presentation intervals over
28.98 seconds on the visible Act 13 board. SurfaceFlinger timestamps give
1.17 FPS, with p50 **846.5 ms** and p95 **902.2 ms**. This was an idle board
sample with performance tracing and the read-only SHADOW probe enabled.

In the last 26 guest frame records, median raster draw entries were 1,387,
transfer calls were 1,397, and resolve calls were 20. The present API took
793.4 ms p50 and 831.0 ms p95. Submission fence wait took 42 us p50. The
actual paint path was UI with FIFO and repeatedly returned `VK_SUBOPTIMAL_KHR`.

The callback staged `HardwareCrack\Hack_1_3.crack` twice. The actual board
logic reached `sub_8247F4A8` with a nonzero owner. The capture contained no
level-publication record from `sub_82477D38` and no accepted scene link.
`sub_82481618` reached the probe, which rejected its scene read. The generated
consumer confirms `[[input_context+0x0C]+0x24]` as the board owner. The current
probe also requires a live pointer at `scene+0x434`, so its aggregate
`scene-read` status cannot distinguish an owner read from a rejected container
assumption. The live HWC loader and this pointer require same-PID attribution
before a SHADOW board comparison or any draw-family lease.

### Live board owner and SHADOW follow-up

PID `2958` captured the campaign-specific call `sub_82483CF0 -> sub_82483470`
with owner `BB74A1A0` and path `HardwareCrack\Hack_1_3.crack`. Its registry
lookup returned a resource with header `00070A08`. The input consumer later
resolved scene `BB74A534` and that same owner through `[[r3+0x0C]+0x24]`.
`scene+0x434` was zero for this scene. The older level-container gate was
derived from the shared three-game path. The `sub_82481288` callback was
seen during setup before the board load and did not recur in this window.

PID `4731` repeated the route with direct board observation enabled. The
loader returned a 10x8 board, and input and update observed the same owner.
The owner dimensions are big-endian words at `+0x40C` and `+0x410`, as written
by `sub_8246B8B8`. The SHADOW probe compares the completed loader dimensions
with the resource header, then verifies the owner and update epoch across the
snapshot copy. It published `identity_flags=0x0E` with increasing epochs and
displayed the 10x8 diagnostic overlay in the same process. This evidence
authorizes the read-only snapshot. The render ticket still requires its
independent level identity and draw-family proof.

The host scene reader now uses the SDK's checked `GuestMemory::CopyFrom`
instead of repeating Linux process map scans for individual cells. The board
snapshot tests cover malformed resource dimensions, input owner mismatch and
same-owner reload invalidation. A brief diagnostic capture collected 169
distinct draw tuples, deduplicated by shader, primitive, index count and
color mask. Those tuples identify possible render families. They do not count
individual draws or prove replacement coverage.

Both save hashes matched before and after the run. ADB independently confirmed
that the process had exited, the screen was off, and the debug properties had
returned to their previous values. Peak observed battery temperature was
26.7 C. The capture script's cleanup log hit a transient missing display
field during the screen transition. The independent check ran after the
transition and verified `mScreenState=OFF`.

## Verification

Android target build:

```text
cmake --build projects/ds_ignition/out/build/android-arm64-hwc-phase-20261119 \
  --target ds_ignition -j 16
```

The original opcode-probe artifact contains the `HLEIG-SAVE-TRACE` and
`HLEIG-SCRIPT-TRACE` strings and completed an AArch64 Android build. The
installed/tested artifact used during the capture was:

| Artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| `libmain.so` | 19,572,632 | `F4154BD28744A607D35F58DBC2A37063C9D794818915690AD338D047AD36FD40` |

The updated Android native target and debug APK also built successfully.
All 59 Android unit tests and the ReXGlue saved-game host contract tests
passed, as did the Hardware Crack shadow host tests. The `xam_content.cpp`
hunk of the tracked save bridge patch applied
to the ReXGlue base `ebac1cf` and reproduced the source used in the build.

| Run 7 artifact | Bytes | SHA-256 |
| --- | ---: | --- |
| Native `libmain.so` | 19,606,232 | `50441C7FAC14B2770C543ED41916FCB8EE64518F4B09046FCF3B67F193D001FC` |
| Installed `app-debug.apk` | 23,945,247 | `6F092FD6CBD76A1D97CC28808DFF2B8C6A06AE75BDF44882AF63652387E4C64C` |
| Device log | 925,617 | `289C93C43E54EDF47ED8C9C74D67020B9227A98837795267522723A658173595` |

## Evidence

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| `analysis/android_saveflow_enum_20261119.logcat.txt` | 2,788 | `9417460F9E9598DB2BD3344B636865633D391695B988B5C0D2C5AADE4BF203D7` |
| `analysis/android_saveflow_launcher_20261119.png` | 278,165 | `B30157EFBF57FDFC60228AF82ADFB6C7E0032400098F2DB7D421AE6CE4CFB366` |
| `analysis/android_saveflow_main_menu_20261119_small.jpg` | 62,842 | `4DBF744C9652DE8851F1B75843EF35A710DF42A1AE97CC29A6F07B1A238AE96D` |
| `analysis/android_saveflow_warning_ok_20261119_small.jpg` | 74,466 | `0AE1FD62FBE6365F1437038023E303FA61F8F066C09E1DC496791903E5129679` |
| `analysis/android_saveflow_blood_20261119_small.jpg` | 75,569 | `E540EBC609A23B1871491F316EA5E6886E75C90C9A6E8A91D87DD9625D5934C3` |
| `analysis/android_saveflow_after_start_20261119_small.jpg` | 73,158 | `EA5990CC60D1ABB80700233317A3E026762A18DED58FA4F7D9F037BF508B4023` |
| `analysis/android_saveflow_after_ignition_a_20261119_small.jpg` | 50,629 | `013E53D49DD0050D4A362837CE23087645D40E1B305B15EC1FD75CDDEABA660F` |
| `analysis/android_hwc_primary_title_20261119_small.jpg` | 48,638 | `0BEBDDBE708B2575A9AFA08AA53C0D5A1E7F70F002691723E4F787C295906D4A` |
| `analysis/android_hwc_primary_route_20261119.logcat.txt` | 1,560,941 | `0A6610FCAB52719F8993DFF18E8B70DADAAE6627B75185CF5E6ED1F348EEB992` |
| `analysis/android_hwc_save_title_20261119.png` | 1,180,862 | `39A388B403B3E2355D6837B7B57E6F028F038F5FD0D66CB547403F1C6154F763` |
| `analysis/android_hwc_save_title_20261119_small.jpg` | 70,188 | `FCBA8C7A2DE56D9B07584F9625A60497210306B74AA6C8A281B4FFD87EC86139` |
| `analysis/android_hwc_after_a_20261119.png` | 1,071,019 | `F642575219CFC068F4540125F690E3804F771A92AC8CD16EC9C139650B0FCBD4` |
| `analysis/android_hwc_after_a_20261119_small.jpg` | 67,994 | `6841338F7C43971EA8D0D705C3AB1E09B136B213184C4476435680C6101807A5` |
| `analysis/android_hwc_after_start_20261119.png` | 1,212,581 | `A72D4CEAA6CE508A238249E59692172F6988A1E93FFDB2D4875FEDF20889B633` |
| `analysis/android_hwc_after_start_20261119_small.jpg` | 64,362 | `AA2A53F6A808A92C2565FE2E232E6BEB00B5F4F587566AD3230BC9C9E0C98A1D` |
| `analysis/android_hwc_after_ignition_20261119.png` | 1,785,854 | `4CCE6A0D48E62A58EFCDCE81520BA31407699F7E467B3B97F20F57C2099AC378` |
| `analysis/android_hwc_after_ignition_20261119_small.jpg` | 69,146 | `F482CD2D16ECB2BCD6F0AD6382346070556270E0A784FA44628953440DB4A641` |
| `analysis/android_hwc_save_route_20261119.logcat.txt` | 2,753 | `238DC0D9FDB98B8D73D999D8625018463FC310AA2059F9483245E73DBF8F5088` |
| `analysis/android_hwc_script_native_route_20261119.logcat.txt` | 2,864 | `DF9D8DDBCAA200E4CA55E1AE3B904B123E0DB1D1C957A6CFF644FEEB438C855F` |
| `analysis/android_hwc_save_route_summary_20261119.txt` | 3,242 | `2CE9F802B6C66C2FD0A6A2B0FC610DB58EC541EED894479FC9E6C4CAABBCCF40` |

The device was returned to sleep and the game process was stopped after each
capture. The investigation did not modify `game/`.
