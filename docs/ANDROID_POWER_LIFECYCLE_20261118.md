# Android power and lifecycle audit: 2026-11-18

## Scope

This audit covered the Android launcher-to-title transition, SDL native startup,
foreground screen policy, background/lock-screen shutdown, and the 5% battery /
45 C high-load limits. It did not use ADB, did not launch the title, did not
modify `game/`, and did not touch the movie-trace investigation.

The implementation is now split into:

- `PowerSafetyPolicy`: pure thresholds and 5/30 second grace policy;
- `PowerLifecycleStateMachine`: pure startup/foreground/background/termination
  transitions;
- `DeadSpaceIgnitionActivity`: Android battery, wake-lock and attention wiring;
- `SDLActivity`: two product hooks around native startup and late keep-screen
  requests.

## Findings and fixes

### Native libraries were loaded before the startup power check

The previous check ran after `SDLActivity.onCreate()` had already called
`loadLibraries()`. That did not prove a low-battery launch avoided SDL native
work.

`SDLActivity` now calls `shouldLoadNativeLibraries()` immediately after the
Activity base constructor and before any SDL JNI call or `loadLibraries()`.
When `DeadSpaceIgnitionActivity` rejects startup, the base returns before:

- loading `libSDL3.so` or `libmain.so`;
- calling `SDL.setupJNI()`;
- creating the SDL surface;
- starting the `SDLThread`.

The rejected state is also latched. A late `onResume()` cannot turn the title on
if battery data is temporarily unavailable during the same Activity lifetime.

### The keep-screen flag was not tied to the foreground state

The old implementation added `FLAG_KEEP_SCREEN_ON` once in `onCreate()` and
never cleared it. It also accepted late native SDL keep-screen commands while
the Activity was entering the background.

The flag is now present only while all of these are true:

- startup power preflight passed;
- the Activity is resumed;
- the lifecycle state is `FOREGROUND`.

This still permits the title to keep the display awake through long automatic
animations. `onPause()` clears the flag immediately, and SDL keep-screen
requests are rejected until a safe foreground resume.

### Lock-screen/background shutdown could be delayed by CPU sleep

A plain `Handler.postDelayed()` is not guaranteed to run on time once the
device suspends. The old 5-second lock-screen policy could therefore leave the
emulator alive indefinitely until the device woke.

For the bounded grace period only, the Activity now holds a non-reference-
counted `PARTIAL_WAKE_LOCK` for `delay + 1 second`. It releases that lock on
resume, timeout, unsafe power, cancellation, or destruction. There is no
unbounded wake lock.

### `ACTION_BATTERY_LOW` did not implement the requested 5% threshold

Android's `ACTION_BATTERY_LOW` warning is device-defined and commonly arrives
near 15%. Treating it as the product cutoff stopped the title too early.

The receiver now relies on the numeric `ACTION_BATTERY_CHANGED` level and
stops only when the computed percentage is 5% or lower. Runtime temperature
also uses the numeric reading and stops at 45.0 C or higher.

### Termination could race a late resume

The state machine now exposes `canEnterForeground()` as well as the native
initialization gate. `STARTUP_REJECTED`, `TERMINATING`, and `DESTROYED` cannot
re-enter the foreground or re-enable the screen-on flag.

## State machine

| State | Native initialized | Keep screen on | Exit |
| --- | --- | --- | --- |
| `STARTUP_PENDING` | no | no | preflight |
| `STARTUP_REJECTED` | no | no | finish without loading native libraries |
| `NATIVE_READY` | library load allowed | no | safe foreground resume |
| `FOREGROUND` | yes | yes | pause or unsafe power |
| `BACKGROUND_GRACE` | already initialized | no | 5s screen-off / 30s background deadline |
| `TERMINATING` | no new foreground entry | no | `finishAndRemoveTask()` |
| `DESTROYED` | no | no | terminal |

The policy thresholds are:

- launch or continue above 5%;
- stop at 5% or lower;
- permit below 45.0 C;
- stop at 45.0 C or higher;
- use 5000 ms after screen-off;
- use 30000 ms for ordinary backgrounding.

## Verification

Command:

```powershell
Push-Location android-app
.\gradlew.bat testDebugUnitTest --no-daemon
Pop-Location
```

Result: `BUILD SUCCESSFUL`.

The JVM suite ran 17 tests with 0 failures:

- `PowerLifecycleStateMachineTest`: 9;
- `LauncherPreferencesTest`: 2;
- `SubtitleTrackTest`: 3;
- `UserDataPathsTest`: 3.

The power tests cover:

- rejection at exactly 5% before native initialization;
- allowance at 6% and 44.9 C;
- rejection at exactly 45.0 C;
- a rejected startup staying rejected when a later sensor read is missing;
- foreground keep-screen state;
- 5-second screen-off and 30-second background grace;
- resume cancellation and one-shot timeout;
- runtime low battery entering a non-resumable termination state.

`assembleDebug lintDebug testDebugUnitTest` also completed successfully and
produced `android-app/app/build/outputs/apk/debug/app-debug.apk`. Lint reports
existing SDL-vendor and manifest warnings, but no finding on the new power
classes, native-load hook, keep-screen hook or `WAKE_LOCK` permission.

Static ordering evidence is the call site in
`SDLActivity.onCreate()`: the `shouldLoadNativeLibraries()` return check occurs
at line 361, before the first `loadLibraries()` call later in the same method.

## Deferred device verification

This task explicitly prohibited ADB, so it does not claim a new real-device
frame counter or wakefulness observation. The previously recorded device tests
remain historical evidence only. A later bounded device run should verify:

- 4-5% simulated launch logs no native-library load, Vulkan present or guest
  paint;
- 5% while running removes the task;
- 45.0 C stops the task;
- screen-off removes the keep-screen flag and terminates within the grace
  window;
- ordinary background terminates within 30 seconds;
- long foreground automatic animation remains awake.

During future debugging, screen-off is still an operator action while builds,
logs, editing or thinking are idle. The app cannot infer that a developer is
idle; it only knows whether it is actually in the safe foreground state.
