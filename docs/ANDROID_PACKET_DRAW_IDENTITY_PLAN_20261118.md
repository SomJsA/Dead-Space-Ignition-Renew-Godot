# Android Packet Attack draw identity capture plan: 2026-11-18

## Execution update: 2026-11-19

This plan was executed on the physical device against the `Countermeasure:
Trace` board. The bounded capture produced 15,478 draw records, 1,242 transfer
records, 309 resolve records and 144 complete draw identities. The candidate
node pair `15F91B1AD2D45F81 / E8992BE7C75C54AA` appeared in the capture.

The actual atlas binding was then captured in a separate default-off build:
guest physical `0x0C8C7000`, 128x128 DXT5, packed mips, base-page SHA-256 equal
to the PC atlas. Final results and the distinction between the top-down
preview and the interactive trace-route scene are recorded in
[`ANDROID_PACKET_SHADOW_AND_ATLAS_VERIFICATION_20261119.md`](ANDROID_PACKET_SHADOW_AND_ATLAS_VERIFICATION_20261119.md).

## Scope and decision

Capture one stable Packet Attack board frame with the existing
`debug.hleig.draw_identity` probe, then derive a complete draw,
ownership-transfer, resolve and render-pass table.

This plan is device-ready but was not executed during authoring. It does not
change runtime code, generated guest code, save data or anything under `game/`.
The first capture is observational only. It must not suppress draws, replace a
texture, modify guest memory or change the level result.

The first pass deliberately uses an external evidence window instead of
stopping or single-stepping guest code:

1. enter the Packet Attack level normally;
2. wait for the board and tutorial state to settle without input;
3. enable the probe for a bounded 1.5 to 3 second window;
4. bracket the window with existing guest-paint and Vulkan-present sequence
   numbers;
5. disable the probe immediately;
6. select one complete present interval offline.

Do not use `kill -STOP`, a debugger break, game pause, or synthetic guest-tick
injection for the first capture. Those methods can deadlock or change the GPU
batch under inspection, and they do not provide a frame identity by themselves.

## Existing probe audit

The reusable runtime patch is
[`rexglue-android-draw-identity-probe.patch`](../patches/rexglue-android-draw-identity-probe.patch).
The current staged Android runtime,
`android-app/app/src/main/jniLibs/arm64-v8a/librexgpu-xenos-vulkan.so`,
contains both `debug.hleig.draw_identity` and `HLEIG-DRAWID`. Its SHA-256 at
planning time was
`FBAD3E3B4762EDD49B23341F74ADFFFE1D1FF9A4CEDA13D2468F2B23CE5E5706`.

The probe is suitable for the first identity table because:

- it is disabled by default;
- it is checked at draw, transfer and resolve observation points;
- it does not feed values back into culling, pipeline choice, transfers or
  presentation;
- draw records include shader hashes, primitive/count, normalized state,
  render-pass key, pitches, path and five attachment keys;
- transfer records include mode, source/destination/host-depth keys, tile span,
  rectangle count, render-pass key and destination pitch;
- resolve copy and clear records expose the copy shader, guest addresses,
  extent or rectangle, and destination targets.

The probe is not sufficient by itself to claim a complete frame:

- it has no frame number, event number, scene generation or resource path;
- it has no render-pass begin/end record;
- `rp` is a derived `RenderPassKey.key`, not a `VkRenderPass` handle;
- resolve-clear records do not always have an `rp` value;
- log ordering is only trustworthy per thread; cross-thread order needs
  timestamps and TID checks;
- it does not contain texture fetch metadata;
- it is verbose enough that captures must remain short.

The current staged runtime does not contain
`debug.hleig.texture_bindings` or `HLEIG-TEXBIND`. Therefore this plan freezes
the draw/transfer/render-pass table first. Locating the actual glyph atlas
requires a separate build under
[`ANDROID_TEXTURE_BINDING_PROBE_20261117.md`](ANDROID_TEXTURE_BINDING_PROBE_20261117.md),
and must not be inferred from the draw table alone.

## Existing evidence defects

The title/menu capture in
[`ANDROID_DRAW_IDENTITY_PROBE_20261118.md`](ANDROID_DRAW_IDENTITY_PROBE_20261118.md)
proves that the logging path works, but it is not a Packet Attack capture.

Two repository issues must be handled before accepting new machine-readable
evidence:

- no draw-identity parser or summarizer exists under `tools/`;
- `analysis/android_draw_identity_probe_20261118.json` records
  `runtime.device_used=true`, while the schema requires
  `constraints.android_device_used=false`.

Do not force a real device capture through the old schema. The first new
capture should use a packet-specific capture manifest and row schema, or wait
for the old constraint model to be corrected. The old schema is useful as a
field checklist, not as proof of a Packet Attack run.

## Target scene gate

The target is the interactive Packet Attack board reached from the first-act
flow, not the startup `PAAssets` preload.

Required scene-gate evidence:

- the first-act per-level request
  `PacketAttack\Hack_1_2.tur`, not the startup `PAAssets` bundle;
- a board screenshot showing the tri-lobe Packet Attack nodes;
- the foreground activity is
  `com.hleig.xbox360/.DeadSpaceIgnitionActivity`;
- the process is stable for at least two present intervals before capture;
- no movie, title prompt, comic page, pause menu or level transition is on
  screen;
- `debug.hleig.draw_identity` was `0` before the target board was established.

The PC investigation established this candidate node draw for Android
cross-checking:

```text
VS: 15F91B1AD2D45F81
PS: E8992BE7C75C54AA
color mask: 00000001
primitive: 4
indices: 6
```

Treat this as a lookup signature, not as an Android result. If it appears in
the selected frame, it is the first glyph-draw candidate. If it does not
appear, record that discrepancy and do not revive the rejected UI-strip pair:

```text
VS: 03E356B7D9DAC2C5
PS: 2EE9A270D8F6DA5E
```

## Avoiding the 30 Hz guest logic

The capture window is based on rendered presents, not guest ticks.

- Establish the board with normal operator input before enabling the probe.
- Stop all input after the board is stable.
- Do not wait for a fixed 30 Hz or 33.3 ms guest interval.
- Do not call the probe from an input loop or wait for an action to be consumed.
- Do not change game speed or write phase, timer or result fields.
- Capture no more than two or three present intervals.
- Use `HLEIG-GUEST: paint #N` and `HLEIG-VK: present #N` as external frame
  brackets.
- If the board changes or the level advances, discard the interval and
  recapture rather than asserting that it was one logical tick.

Guest logic may continue at its normal rate during the window. That is accepted
only because the evidence unit is one GPU present interval on a visually stable
board, not one guest simulation tick.

## ADB preflight

Run the following only when the device is awake and the Packet Attack board is
already visible. Replace the paths only if the SDK moves. Run the preflight,
capture and postflight snippets in the same PowerShell session so the helper
function and capture variables remain defined.

```powershell
$ErrorActionPreference = 'Stop'
$ADB = 'E:\CodexBuilds\DSWII-XR-20261102\android-sdk\platform-tools\adb.exe'
$Serial = 'dc6ffe9'
$Package = 'com.hleig.xbox360'
$Capture = 'analysis/android_packet_draw_identity_20261118'
New-Item -ItemType Directory -Force $Capture | Out-Null

function Save-AdbPng([string]$Path) {
  Start-Process -FilePath $ADB -WindowStyle Hidden -Wait `
    -ArgumentList @('-s', $Serial, 'exec-out', 'screencap', '-p') `
    -RedirectStandardOutput $Path `
    -RedirectStandardError "$Path.stderr.txt"
}

$GamePid = [int]((& $ADB -s $Serial shell pidof $Package) -split '\s+')[0]
$Battery = ((& $ADB -s $Serial shell dumpsys battery) -join "`n")
$Level = [int](($Battery | Select-String 'level:').Line -replace '\D', '')
$TempTenths = [int](($Battery | Select-String 'temperature:').Line -replace '\D', '')
$Power = (($Battery | Select-String 'AC powered:|USB powered:|Wireless powered:') -join '; ')

if ($Level -lt 10) {
  throw "Capture margin gate: battery $Level%, require at least 10%"
}
if ($TempTenths -ge 420) {
  throw "Capture margin gate: battery temperature $TempTenths (42.0 C or higher)"
}

& $ADB -s $Serial shell dumpsys activity activities > "$Capture/activity.txt"
& $ADB -s $Serial shell dumpsys package $Package > "$Capture/package.txt"
& $ADB -s $Serial shell ps -T -p $GamePid -o PID,TID,PPID,STAT,NAME > "$Capture/threads.txt"
& $ADB -s $Serial shell cat /proc/$GamePid/maps > "$Capture/maps.txt"
$ProbeBefore = (& $ADB -s $Serial shell getprop debug.hleig.draw_identity).Trim()
Set-Content "$Capture/property-start.txt" $ProbeBefore
if ($ProbeBefore -ne '0') {
  throw "draw_identity must be 0 before the stable-board capture, got '$ProbeBefore'"
}
Save-AdbPng "$Capture/board-preflight.png"
```

The product hard stop remains 5% battery or 45.0 C or higher. The 10% and
42.0 C values above are stricter capture-margin gates. Abort immediately if
either hard limit is reached during the run. Put the screen to sleep whenever
the board is not actively being inspected:

```powershell
& $ADB -s $Serial shell input keyevent 223
```

## Bounded capture sequence

The following starts logcat before enabling the probe, so no global log buffer
clear is required:

```powershell
$StartUtc = (Get-Date).ToUniversalTime().ToString('o')
$BootStart = (& $ADB -s $Serial shell cat /proc/uptime).Trim()
$Logcat = Start-Process -FilePath $ADB -WindowStyle Hidden -PassThru `
  -ArgumentList @(
    '-s', $Serial, 'logcat', '-v', 'threadtime', '--pid', "$GamePid",
    'HLEIG-DRAWID:V', 'HLEIG-GUEST:I', 'HLEIG-VK:I',
    'HLEIG-SCRIPT:I', 'HLEIG-INPUT:I', 'HLEIG-POWER:I',
    'HLEIG-FRAMESTATS:V', '*:S'
  ) `
  -RedirectStandardOutput "$Capture/logcat.txt" `
  -RedirectStandardError "$Capture/logcat.stderr.txt"

try {
  Start-Sleep -Milliseconds 250
  & $ADB -s $Serial shell setprop debug.hleig.draw_identity 1
  Start-Sleep -Seconds 2
  Save-AdbPng "$Capture/board-frame.png"
  & $ADB -s $Serial shell setprop debug.hleig.draw_identity 0
  Start-Sleep -Milliseconds 300
}
finally {
  & $ADB -s $Serial shell setprop debug.hleig.draw_identity 0
  if ($Logcat -and -not $Logcat.HasExited) {
    Stop-Process -Id $Logcat.Id -Force
  }
}
```

Immediately finish the manifest and put the device back to sleep:

```powershell
$EndUtc = (Get-Date).ToUniversalTime().ToString('o')
$BootEnd = (& $ADB -s $Serial shell cat /proc/uptime).Trim()
$BatteryEnd = ((& $ADB -s $Serial shell dumpsys battery) -join "`n")
& $ADB -s $Serial shell getprop debug.hleig.draw_identity > "$Capture/property-end.txt"
Save-AdbPng "$Capture/board-postflight.png"
Get-FileHash -Algorithm SHA256 "$Capture/board-frame.png" |
  Format-List | Out-File "$Capture/board-frame.sha256.txt"
& $ADB -s $Serial shell input keyevent 223
```

Keep the screen awake only for the bounded 2 second capture. Waiting, editing,
analysis and builds happen with the device asleep.

## Frame selection

1. Split `logcat.txt` by `HLEIG-VK: present #N`.
2. Reject the first and last present intervals because they may be truncated.
3. Select one interval with a matching `HLEIG-GUEST: paint #N` and no
   `HLEIG-INPUT`, `HLEIG-SCRIPT` transition, level path change or application
   lifecycle event.
4. Include every `HLEIG-DRAWID` line whose timestamp and TID fall inside that
   bracket.
5. Flag the interval as ambiguous if adjacent present intervals disagree on
   render-pass keys, shader families or attachment signatures.
6. Do not merge records from different TIDs without retaining the TID.

The probe has no internal frame ID. The selected present number is the
external frame identifier, for example `frame-000123`.

## Required tables

### Draw table

One row per `kind=draw`, retaining:

- capture ID, present sequence, timestamp, PID, TID and log order;
- `vs`, `ps`, pixel-shader presence, primitive and submitted index count;
- raw color mask plus decoded R/G/B/A write bits;
- raw depth/stencil control plus Z enable, Z write and stencil enable;
- render-pass key;
- guest surface pitch in pixels and framebuffer pitch in 32bpp tiles;
- render-target path (`H` or `I`);
- `rt0` through `rt4`, parsed as key, base tiles, pitch tiles, MSAA, depth flag
  and resource format;
- derived attachment signature and draw-family signature.

The draw-family signature should omit volatile ordering fields but retain every
field that can change GPU behavior.

### Transfer table

One row per `kind=transfer`, retaining:

- numeric mode and decoded mode name;
- source, destination and host-depth-source target tuples;
- tile start/end and rectangle count;
- transfer render-pass key and destination pitch;
- timestamp, TID and log order.

### Resolve table

One row per `kind=resolve`, retaining:

- copy or clear mode;
- copy shader where present;
- source/destination guest addresses or render-target tuples;
- extent or rectangle and destination pitch/tile data;
- clear depth/color values where present;
- timestamp, TID and log order;
- `rp=unscoped` when the probe does not emit a render-pass key.

### Render-pass table

This table is derived, because the probe does not log begin/end events. One row
per render-pass key and contiguous occurrence group should include:

- first/last timestamp and TID;
- draw, transfer and resolve counts;
- attachment signature union;
- shader-family set;
- source/target pitch set;
- first and last draw-family signature;
- whether the group crosses a present boundary.

Do not call this a Vulkan render-pass lifetime table. It is a grouped
`RenderPassKey.key` table.

### Frame summary

The frame summary must include:

- package version, APK SHA-256, runtime-library SHA-256 and repository commit;
- selected present sequence and bracket timestamps;
- total parsed records and counts by kind;
- unique vertex shaders, pixel shaders and render-pass keys;
- transfer modes observed;
- presence or absence of the `15F91B1A` / `E8992BE7` candidate draw;
- screenshot SHA-256 and board/scene-gate result;
- battery level, temperature and power source before/after;
- property values before/after and final screen state.

## Evidence layout

Use a new directory and never overwrite an earlier capture:

```text
analysis/android_packet_draw_identity_20261118/
  capture.json
  activity.txt
  package.txt
  threads.txt
  maps.txt
  property-start.txt
  property-end.txt
  logcat.txt
  logcat.stderr.txt
  board-preflight.png
  board-frame.png
  board-postflight.png
  frame-000123.raw.txt
  frame-000123.draws.csv
  frame-000123.transfers.csv
  frame-000123.resolves.csv
  frame-000123.render-passes.csv
  frame-000123.draw-families.csv
  frame-000123.summary.json
  hashes.sha256
  failures.txt
```

`capture.json` should contain the exact ADB command list, PID, serial, package,
device properties relevant to Vulkan and power, probe values, start/end UTC and
boot time, selected present sequence and all artifact hashes.

If a texture-binding build becomes available, add separate files rather than
silently joining them:

```text
  texbind.txt
  frame-000123.texbind.jsonl
  frame-000123.draw-texture-join.json
```

Only claim a per-draw texture binding when timestamp, TID and shader hash
correlate unambiguously.

## Acceptance

The capture is accepted only when all conditions hold:

- the Packet Attack `.tur` scene gate and board screenshot agree;
- one complete present interval is selected;
- every `HLEIG-DRAWID` line in the interval parses into a known row type;
- every draw and transfer with an `rp` key is present in the render-pass table;
- the property is `0` after capture;
- no input, script transition or pause event occurs inside the selected frame;
- the manifest records artifact and runtime hashes;
- the device ends below the hard temperature limit and above the hard battery
  limit;
- no file under `game/` was written.

Finding the `15F91B1A` / `E8992BE7` candidate draw is required before making an
atlas claim. Absence of that signature is an accepted negative result, not
permission to guess a texture page.

## Failure and rollback

- No `HLEIG-DRAWID` records: verify the installed runtime contains the property
  string and tag; do not infer from the local staged library. Reset the property
  and abandon the run.
- Wrong screen or no `.tur` gate: discard the capture. Do not use the title,
  menu, comic, movie or startup preload as Packet Attack evidence.
- No matching paint/present bracket: discard the log and recapture with the same
  bounded process.
- Truncated or overflowing window: recapture for fewer present intervals. Do
  not pad missing rows.
- Multiple TIDs or ambiguous interleaving: keep the rows separate and mark the
  frame ambiguous. Do not synthesize global order from symbol names.
- Board or tutorial advances: stop immediately, reset the property, and wait
  for the next stable board. Do not freeze guest memory to recover the run.
- Battery reaches 5% or lower, or temperature reaches 45.0 C or higher: abort,
  reset the probe, sleep the screen and discard the run.
- The old evidence schema rejects the manifest: preserve the new manifest and
  mark schema validation deferred. Do not falsify
  `android_device_used=false`.
- Any request to replace a glyph page before the node draw and texture binding
  correlate: reject the change. The rollback state is no texture override.

Always execute probe cleanup in `finally`, even when capture or parsing fails.
The minimum cleanup is:

```powershell
& $ADB -s $Serial shell setprop debug.hleig.draw_identity 0
& $ADB -s $Serial shell input keyevent 223
```
