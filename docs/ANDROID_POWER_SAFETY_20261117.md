# Android power safety: 2026-11-17

> 2026-11-18 follow-up: native-load gating, foreground-only keep-screen,
> numeric 5% handling, a bounded shutdown wake lock and JVM state-machine tests
> are recorded in
> [`ANDROID_POWER_LIFECYCLE_20261118.md`](ANDROID_POWER_LIFECYCLE_20261118.md).
> The original device evidence below remains the historical ADB validation.

## Incident

During an earlier unattended run, charging input did not keep up with device
power consumption. The title continued running after the screen was locked,
the battery drained to shutdown, and ADB disappeared.

The device subsequently reconnected normally. At reconnect it reported:

- 8-9% battery;
- AC powered;
- 3755 mV at first reconnect;
- 24.4-24.6 C battery temperature.

This is a net-power and background-execution problem, not evidence of thermal
hardware damage.

## Product policy

The emulator keeps the screen on while its Activity is actually in the
foreground. This is required because the game has long non-interactive
animations.

The application now also enforces:

- launch blocked at 5% battery or lower;
- launch blocked at battery temperature 45 C or higher;
- a running instance is closed at 5% battery or lower;
- a running instance is closed at 45 C or higher;
- battery changes are monitored while the Activity is started;
- screen-off schedules task shutdown after 5 seconds;
- ordinary backgrounding schedules shutdown after 30 seconds;
- returning to the foreground cancels the pending background shutdown.

The final shutdown uses `finishAndRemoveTask()` so the emulator does not remain
as a foreground-service-like background workload.

## Debugging policy

The screen-on flag remains intentional for normal gameplay.

During ADB debugging, whenever screenshots or input are not actively needed:

```powershell
adb -s dc6ffe9 shell input keyevent 223
```

The screen must remain off while waiting, building, inspecting logs, or editing
source. It is woken only for a bounded visual/input check and put back to sleep
immediately afterward.

## Low-battery launch validation

The new APK is installed while the screen is asleep. The safety limit is tested
with ADB's reversible battery simulator at 4%, then reset to the real battery
state.

```text
HLEIG-POWER: Battery 4% is at the power-safety limit. Charge above 5% before launching.
```

Validation results:

- no `HLEIG-VK` present log;
- no `HLEIG-GUEST` paint log;
- Activity did not remain resumed;
- process was force-stopped after the test;
- `mWakefulness=Asleep`;
- device temperature remained about 24.4 C.

## Allowed-launch validation

At 11% battery, the 5% threshold intentionally allowed bounded startup probes,
with the longest about 95 seconds. The log confirmed the explicit user root
`/data/user/0/com.hleig.xbox360/files/user`, Vulkan present and guest paint
activity were observed, and the run reached the Visceral Games transition.
The app was then force-stopped and the screen returned to `Asleep`. The battery
remained at 11%.

Machine-readable evidence is in
[`android_power_safety_20261117.json`](../analysis/android_power_safety_20261117.json).

## 2026-11-18 launcher-sidecar hardening

This follow-up was performed without ADB and did not modify `game/` or the
movie-trace implementation. It closes two host-side gaps:

- the launcher now checks the 5% battery and 45 C limits before it starts the
  SDL title Activity;
- `DeadSpaceIgnitionActivity` repeats the check during lifecycle recovery and
  closes without attaching the host movie bridge or virtual input surface.

The title Activity is non-exported and is opened through `LauncherActivity`, so
the normal launch path is rejected before `SDLActivity.onCreate()` can load the
native title. Its keep-screen-on flag is applied only while the Activity is
resumed and the session is safe. Pausing clears the flag and retains the
five-second screen-off / thirty-second background shutdown policy.

The safety thresholds, delay selection and keep-screen predicate now live in
`GameSessionPolicy`. Launcher defaults, independent subtitle state,
launcher/subtitle/guest locale separation, reset behavior and virtual-pad
opacity clamping are covered by host unit tests. `AppLocale.resolveLanguageTag`
also makes the device-locale fallback independently testable.

Host validation:

```text
.\gradlew.bat testDebugUnitTest assembleDebug --no-daemon --rerun-tasks
BUILD SUCCESSFUL
tests=18 failures=0 errors=0 skipped=0
```

The API 35 SDK warning remains a toolchain-version notice and does not fail the
build. APK artifact:

```text
app/build/outputs/apk/debug/app-debug.apk
size: 130973 bytes
SHA-256: C28151BCF0FB558D2CF49855457F8AEB607404C1BD3B257E845BE1058D350F19
```

No device execution was performed in this sidecar pass because ADB was
explicitly out of scope. The earlier device evidence above remains the latest
runtime power-safety validation; the new launcher preflight still needs a
bounded device confirmation when ADB work resumes.
