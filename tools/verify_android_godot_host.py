"""Verify the isolated Android Godot build on a connected stock-driver device."""

import argparse
import io
import json
from pathlib import Path
import re
import subprocess
import time

from PIL import Image


PACKAGE = "com.hleig.godot.client.calibration"
ACTIVITY = PACKAGE + "/com.hleig.godot.client.HostLaunchActivity"
CLIENT = PACKAGE + "/com.hleig.godot.client.GodotClientActivity"
TAGS = ["HLEIG-GODOT:I", "godot:I", "Godot:I", "GodotActivity:I", "SDL:I",
        "Vulkan:I", "AdrenoGLES-0:I", "AndroidRuntime:E", "*:S"]
REPORT = "HLEIG_ACT13_ANDROID "


class Device:
    def __init__(self, adb, serial):
        self.command = [str(adb), "-s", serial]

    def run(self, *arguments, timeout=10, check=True):
        return subprocess.run(self.command + list(arguments), capture_output=True,
                              check=check, timeout=timeout).stdout

    def shell(self, *arguments, timeout=10, check=True):
        return self.run("shell", *arguments, timeout=timeout, check=check).decode("utf-8", "replace")

    def require_safe(self):
        state = self.shell("dumpsys", "battery")
        level = re.search(r"^\s*level: (\d+)", state, re.M)
        temperature = re.search(r"^\s*temperature: (-?\d+)", state, re.M)
        if not level or not temperature or int(level[1]) <= 5 or int(temperature[1]) >= 450:
            raise RuntimeError("The tablet is outside the launch power limits")

    def awake(self):
        return "mWakefulness=Awake" in self.shell("dumpsys", "power")

    def wake(self):
        self.require_safe()
        self.shell("input", "keyevent", "224")
        self.shell("wm", "dismiss-keyguard")

    def sleep(self):
        self.shell("input", "keyevent", "223")

    def pid(self):
        return self.shell("pidof", PACKAGE, check=False).strip()

    def stop(self):
        self.shell("am", "force-stop", PACKAGE)

    def launch(self, *, low=False):
        if low:
            self.shell("am", "start", "-W", "-n", ACTIVITY, "--ei", "hleig_test_battery", "5")
        else:
            self.shell("am", "start", "-n", ACTIVITY)

    def foreground(self):
        activities = self.shell("dumpsys", "activity", "activities")
        return any(CLIENT in line and ("ResumedActivity" in line or "resumedActivity" in line)
                   for line in activities.splitlines())

    def capture(self):
        data = self.run("exec-out", "screencap", "-p", timeout=6, check=False)
        if not data.startswith(b"\x89PNG"):
            return None
        with Image.open(io.BytesIO(data)) as source:
            image = source.convert("RGB")
        image.thumbnail((1280, 720), Image.Resampling.LANCZOS)
        # Sample the interior, where the calibration scene draws the two rays.
        center = image.crop((image.width // 4, image.height // 5,
                             image.width * 4 // 5, image.height * 4 // 5))
        colors = list(center.getdata())
        green = sum(g > 145 and g > r * 1.5 and g > b * 1.5 for r, g, b in colors)
        red = sum(r > 165 and r > g * 1.7 and r > b * 1.7 for r, g, b in colors)
        return image if green > 15 and red > 25 else None


def collect(device, directory, name, duration=0, *, low=False, lock=False):
    device.stop()
    trace = directory / f"{name}.log"
    screenshot = directory / f"{name}.jpg"
    with trace.open("wb") as target:
        recorder = subprocess.Popen(device.command + ["logcat", "-T", "1", "-v", "threadtime", *TAGS],
                                    stdout=target, stderr=subprocess.DEVNULL)
        try:
            device.wake()
            device.launch(low=low)
            if not low:
                deadline = time.monotonic() + duration
                while time.monotonic() < deadline:
                    image = device.capture()
                    if image is not None and device.foreground():
                        if not screenshot.exists():
                            image.save(screenshot, quality=84)
                        if lock or not device.pid():
                            break
                    if screenshot.exists() and not device.pid():
                        break
        finally:
            device.sleep()
            # Let the device report the rejection or idle shutdown with the screen off.
            if low or lock:
                deadline = time.monotonic() + (8 if lock else 4)
                while device.pid() and time.monotonic() < deadline:
                    time.sleep(0.25)
            exited = not device.pid()
            device.stop()
            recorder.terminate()
            recorder.wait(timeout=6)
    if device.awake() or device.pid():
        raise RuntimeError("Android Godot test did not return to an idle device")
    log = trace.read_text(encoding="utf-8", errors="replace")
    return log, exited, screenshot.is_file()


def verify(device, apk, directory):
    directory.mkdir(parents=True, exist_ok=False)
    device.require_safe()
    device.sleep()
    device.run("install", "-r", str(apk.resolve()), timeout=180)
    low, exited, _ = collect(device, directory, "low-power", low=True)
    rejected = re.findall(r"boot_rejected reason=battery_level pid=(\d+)", low)
    if not rejected or not exited:
        raise RuntimeError("The low-battery launch was not rejected and terminated")
    own_lines = [line for line in low.splitlines()
                 if re.search(rf"\s{rejected[-1]}\s+\d+\s", line)]
    if any(marker in line for line in own_lines for marker in ("engine_start", "main_loop_started",
           "Vulkan", "SDL", "Godot Engine", "HLEIG_ACT13_PRESENT_START")):
        raise RuntimeError("The engine started on the rejected low-battery launch")
    normal, _, visible = collect(device, directory, "present", duration=20)
    result = next((json.loads(line.split(REPORT, 1)[1])
                   for line in reversed(normal.splitlines()) if REPORT in line), None)
    if (not result or result["original_paired_updates"] != 148
            or result["presented_updates"] != result["original_paired_updates"]
            or result["render_driver"] != "opengl3" or "Adreno" not in result["gpu"] or not visible):
        raise RuntimeError("The Android runtime or its visible Act 13 calibration did not pass")
    locked, locked_exit, lock_image = collect(device, directory, "locked", duration=15, lock=True)
    if not (lock_image and locked_exit and "client_stopped reason=locked" in locked):
        raise RuntimeError("The Android Godot process did not stop on screen lock")
    report = {"native_replay": result, "low_battery_rejected_before_engine": True,
              "locked_process_exited": True, "visible_rays_captured": True,
              "device_screen_asleep": not device.awake()}
    (directory / "verification.json").write_text(json.dumps(report, indent=2) + "\n",
                                                  encoding="utf-8")
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--adb", type=Path, required=True)
    parser.add_argument("--serial", required=True)
    parser.add_argument("--apk", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    print(json.dumps(verify(Device(args.adb, args.serial), args.apk, args.out), indent=2))
