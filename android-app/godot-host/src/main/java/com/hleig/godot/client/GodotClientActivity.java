package com.hleig.godot.client;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.util.Log;
import android.view.KeyEvent;

import org.godotengine.godot.GodotActivity;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;

import java.util.Collections;
import java.util.Set;

public final class GodotClientActivity extends GodotActivity {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable locked = () -> HostSafety.stop(this, "client_stopped", "locked");
    private final Runnable background = () -> HostSafety.stop(this, "client_stopped", "background");
    private boolean lockedStopScheduled;
    private HostedTitlePlugin hostedTitle;
    private final BroadcastReceiver powerEvents = new BroadcastReceiver() {
        @Override
        public void onReceive(Context context, Intent event) {
            if (Intent.ACTION_SCREEN_OFF.equals(event.getAction())) {
                scheduleStop(true);
            } else {
                stopIfUnsafe();
            }
        }
    };

    @Override
    protected void onCreate(Bundle state) {
        if (stopIfUnsafe()) return;
        Log.i(HostSafety.TAG, "engine_start");
        super.onCreate(state);
        IntentFilter filter = new IntentFilter(Intent.ACTION_BATTERY_CHANGED);
        filter.addAction(Intent.ACTION_SCREEN_OFF);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(powerEvents, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(powerEvents, filter);
        }
    }

    @Override
    public void onGodotMainLoopStarted() {
        Log.i(HostSafety.TAG, "main_loop_started");
    }

    @Override
    public Set<GodotPlugin> getHostPlugins(Godot godot) {
        if (!BuildConfig.HOSTED_ORIGINAL) return super.getHostPlugins(godot);
        hostedTitle = new HostedTitlePlugin(godot);
        return Collections.singleton(hostedTitle);
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (hostedTitle != null && hostedTitle.handleBoardKeyboard(event)) return true;
        if (hostedTitle != null && event.getKeyCode() == KeyEvent.KEYCODE_BUTTON_A
                && (event.getAction() == KeyEvent.ACTION_DOWN || event.getAction() == KeyEvent.ACTION_UP)
                && hostedTitle.setControllerConfirm(event.getAction() == KeyEvent.ACTION_DOWN)) {
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    @Override
    protected void onResume() {
        super.onResume();
        cancelStop();
        stopIfUnsafe();
    }

    @Override
    protected void onPause() {
        super.onPause();
        scheduleStop(!getSystemService(PowerManager.class).isInteractive());
    }

    @Override
    protected void onDestroy() {
        cancelStop();
        unregisterReceiver(powerEvents);
        super.onDestroy();
    }

    private boolean stopIfUnsafe() {
        String rejection = HostSafety.rejection(this, null);
        if (rejection == null) return false;
        HostSafety.stop(this, "client_stopped", rejection);
        return true;
    }

    private void scheduleStop(boolean screenOff) {
        if (screenOff) {
            main.removeCallbacks(background);
            if (!lockedStopScheduled) {
                lockedStopScheduled = true;
                main.postDelayed(locked, HostSafety.LOCKED_TIMEOUT_MS);
            }
        } else if (!lockedStopScheduled) {
            main.removeCallbacks(background);
            main.postDelayed(background, HostSafety.BACKGROUND_TIMEOUT_MS);
        }
    }

    private void cancelStop() {
        main.removeCallbacks(locked);
        main.removeCallbacks(background);
        lockedStopScheduled = false;
    }
}
