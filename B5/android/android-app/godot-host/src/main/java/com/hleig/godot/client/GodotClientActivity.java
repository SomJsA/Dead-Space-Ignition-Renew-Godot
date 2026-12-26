package com.hleig.godot.client;

import com.hleig.xbox360.CampaignAssistant;
import com.hleig.xbox360.CampaignCheckpoint;

import android.app.Dialog;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.util.Log;
import android.view.KeyEvent;
import android.widget.Toast;

import org.godotengine.godot.GodotActivity;
import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;

import java.util.Collections;
import java.util.Set;

public final class GodotClientActivity extends GodotActivity implements CampaignAssistant.Ownership {
    private final java.util.Set<Long> assistantKeys = new java.util.HashSet<>();

    @Override
    public void onAssistantChanged(boolean visible) {
        if (hostedTitle != null) hostedTitle.assistantChanged(visible);
    }
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable locked = () -> HostSafety.stop(this, "client_stopped", "locked");
    private final Runnable background = () -> HostSafety.stop(this, "client_stopped", "background");
    private boolean lockedStopScheduled;
    private boolean powerReceiverRegistered;
    private boolean returningToLauncher;
    private HostedTitlePlugin hostedTitle;
    private Dialog warmStoryLoading;
    private long storyLoadingStartedAt = -1;
    private boolean timeoutShownByOverlay;
    private final Runnable storyDeadline = this::expireStoryLoading;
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
        if (BuildConfig.CAMPAIGN && !CampaignCheckpoint.directEvent(getIntent()).isEmpty()) {
            CampaignAssistant.showJumpLoading(this,
                    getIntent().getStringExtra(CampaignCheckpoint.NODE_EXTRA));
            startStoryLoading(getIntent().getLongExtra(
                    CampaignCheckpoint.STORY_START_EXTRA, SystemClock.elapsedRealtime()));
        }
        IntentFilter filter = new IntentFilter(Intent.ACTION_BATTERY_CHANGED);
        filter.addAction(Intent.ACTION_SCREEN_OFF);
        if (Build.VERSION.SDK_INT >= 33) {
            registerReceiver(powerEvents, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            registerReceiver(powerEvents, filter);
        }
        powerReceiverRegistered = true;
    }

    @Override
    public void onGodotMainLoopStarted() {
        Log.i(HostSafety.TAG, "main_loop_started");
        if (BuildConfig.CAMPAIGN && CampaignCheckpoint.directEvent(getIntent()).isEmpty()) {
            runOnUiThread(this::attachCampaignAssistant);
        }
    }

    void finishDirectStoryJump() {
        runOnUiThread(() -> {
            if (storyLoadingStartedAt >= 0) clearStoryLoading();
        });
    }

    private void startStoryLoading(long startedAt) {
        storyLoadingStartedAt = startedAt;
        timeoutShownByOverlay = false;
        updateStoryJumpStage(0);
        main.removeCallbacks(storyDeadline);
        main.postDelayed(storyDeadline, CampaignCheckpoint.remainingLoadMs(startedAt));
    }

    void updateStoryJumpStage(int stage) {
        runOnUiThread(() -> {
            if (storyLoadingStartedAt < 0) return;
            if (warmStoryLoading != null && warmStoryLoading.getWindow() != null) {
                CampaignAssistant.setJumpLoadingStage(warmStoryLoading.getWindow().getDecorView(),
                        stage, storyLoadingStartedAt);
            } else {
                CampaignAssistant.setJumpLoadingStage(getWindow().getDecorView(), stage, storyLoadingStartedAt);
            }
        });
    }

    private void clearStoryLoading() {
        main.removeCallbacks(storyDeadline);
        storyLoadingStartedAt = -1;
        if (warmStoryLoading != null) {
            warmStoryLoading.dismiss();
            warmStoryLoading = null;
        }
        CampaignAssistant.dismissJumpLoading(this);
        Log.i("HLEIG-STORY", "loading_released elapsed_ms=" + SystemClock.elapsedRealtime());
        attachCampaignAssistant();
    }

    private void expireStoryLoading() {
        if (isFinishing() || isDestroyed() || storyLoadingStartedAt < 0) return;
        timeoutShownByOverlay = true;
        clearStoryLoading();
        showStoryJumpFailure("timeout");
    }

    void reportStoryJumpFailure(String outcome) {
        runOnUiThread(() -> {
            // A blocked render thread may report the same deadline after the UI restored.
            if ("timeout".equals(outcome) && timeoutShownByOverlay) {
                timeoutShownByOverlay = false;
                return;
            }
            showStoryJumpFailure(outcome);
        });
    }

    private void showStoryJumpFailure(String outcome) {
        if (isFinishing() || isDestroyed()) return;
        int message = "timeout".equals(outcome) ? R.string.port_timed_out : R.string.port_jump_failed;
        Toast.makeText(this, message, Toast.LENGTH_LONG).show();
    }

    private void attachCampaignAssistant() {
        CampaignAssistant.attachWithHistory(this, (target, loadingDialog) -> {
            if (hostedTitle == null || !hostedTitle.requestWarmStoryJump(target)) return false;
            warmStoryLoading = loadingDialog;
            startStoryLoading(target.startedAt);
            return true;
        });
    }

    @Override
    public Set<GodotPlugin> getHostPlugins(Godot godot) {
        if (!BuildConfig.HOSTED_ORIGINAL) return super.getHostPlugins(godot);
        hostedTitle = new HostedTitlePlugin(godot);
        return Collections.singleton(hostedTitle);
    }
    //noinspection RestrictedApi
    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (hostedTitle != null && hostedTitle.handleBoardKeyboard(event)) return true;
        if (event.isFromSource(android.view.InputDevice.SOURCE_GAMEPAD)
                || (event.isFromSource(android.view.InputDevice.SOURCE_DPAD)
                    && event.getDevice() != null && event.getDevice().supportsSource(
                        android.view.InputDevice.SOURCE_GAMEPAD))) {
            if (hostedTitle != null && event.getAction() == KeyEvent.ACTION_DOWN) {
                hostedTitle.selectController(event.getDeviceId());
            }
            if (event.getKeyCode() == KeyEvent.KEYCODE_BUTTON_MODE) {
                if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                    CampaignAssistant.toggle(this);
                }
                return true;
            }
            long identity = ((long) event.getDeviceId() << 32) | (event.getKeyCode() & 0xffffffffL);
            if (event.getAction() == KeyEvent.ACTION_UP && assistantKeys.remove(identity)) {
                CampaignAssistant.handlePad(this, event);
                return true;
            }
            if (event.getAction() == KeyEvent.ACTION_DOWN && CampaignAssistant.handlePad(this, event)) {
                assistantKeys.add(identity);
                return true;
            }
            if (hostedTitle != null && event.getKeyCode() == KeyEvent.KEYCODE_BUTTON_A
                    && hostedTitle.captureMovieConfirm(event)) return true;
        }
        return super.dispatchKeyEvent(event);
    }

    @Override
    public boolean dispatchGenericMotionEvent(android.view.MotionEvent event) {
        if (hostedTitle != null && event.isFromSource(android.view.InputDevice.SOURCE_JOYSTICK)
                && event.getActionMasked() == android.view.MotionEvent.ACTION_MOVE) {
            if (CampaignAssistant.expanded(this)) return true;
            hostedTitle.selectController(event.getDeviceId());
        }
        return super.dispatchGenericMotionEvent(event);
    }

    @Override
    public boolean dispatchTouchEvent(android.view.MotionEvent event) {
        if (hostedTitle != null && event.getActionMasked() == android.view.MotionEvent.ACTION_DOWN) {
            hostedTitle.selectController(-1);
        }
        return super.dispatchTouchEvent(event);
    }

    @Override
    protected void onResume() {
        super.onResume();
        cancelStop();
        stopIfUnsafe();
        if (storyLoadingStartedAt >= 0 && CampaignCheckpoint.remainingLoadMs(storyLoadingStartedAt) == 0) {
            expireStoryLoading();
        }
    }

    @Override
    protected void onPause() {
        super.onPause();
        scheduleStop(!getSystemService(PowerManager.class).isInteractive());
    }

    @Override
    public void onBackPressed() {
        if (CampaignAssistant.collapse(this)) return;
        if (!BuildConfig.CAMPAIGN || hostedTitle == null) {
            super.onBackPressed();
            return;
        }
        if (returningToLauncher) return;
        returningToLauncher = true;
        hostedTitle.stopOriginal();
        awaitCampaignStop(android.os.SystemClock.uptimeMillis() + HostSafety.LOCKED_TIMEOUT_MS);
    }

    private void awaitCampaignStop(long deadline) {
        if (isFinishing() || isDestroyed()) return;
        String phase = hostedTitle.originalStatus();
        if (!phase.equals("running") && !phase.equals("starting")) {
            finish();
        } else if (android.os.SystemClock.uptimeMillis() >= deadline) {
            HostSafety.stop(this, "client_stopped", "exit_timeout");
        } else {
            main.postDelayed(() -> awaitCampaignStop(deadline), 100);
        }
    }

    @Override
    protected void onDestroy() {
        cancelStop();
        main.removeCallbacks(storyDeadline);
        if (warmStoryLoading != null) warmStoryLoading.dismiss();
        warmStoryLoading = null;
        storyLoadingStartedAt = -1;
        if (powerReceiverRegistered) unregisterReceiver(powerEvents);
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
