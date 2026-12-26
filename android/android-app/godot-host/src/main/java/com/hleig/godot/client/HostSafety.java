package com.hleig.godot.client;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.BatteryManager;
import android.os.Process;
import android.util.Log;

final class HostSafety {
    static final String TAG = "HLEIG-GODOT";
    static final long LOCKED_TIMEOUT_MS = 5_000;
    static final long BACKGROUND_TIMEOUT_MS = 30_000;

    private HostSafety() {}

    static String rejection(Context context, Intent test) {
        Intent status = context.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (status == null) return "battery_status_unavailable";
        int level = status.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
        int scale = status.getIntExtra(BatteryManager.EXTRA_SCALE, 0);
        if (level < 0 || scale <= 0) return "battery_status_invalid";
        int percent = 100 * level / scale;
        int temperature = status.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, Integer.MAX_VALUE);
        if (BuildConfig.DEBUG && test != null) {
            percent = Math.min(percent, test.getIntExtra("hleig_test_battery", percent));
            temperature = Math.max(temperature, test.getIntExtra("hleig_test_temperature", temperature));
        }
        if (percent <= 5) return "battery_level";
        if (temperature >= 450) return "battery_temperature";
        return null;
    }

    static void stop(Activity activity, String phase, String reason) {
        Log.w(TAG, phase + " reason=" + reason + " pid=" + Process.myPid());
        activity.finish();
        Process.killProcess(Process.myPid());
    }
}
