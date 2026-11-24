package com.hleig.godot.client;

import android.app.Activity;
import android.content.Context;
import android.util.Log;
import android.view.View;
import android.widget.RelativeLayout;

import com.hleig.xbox360.GameDataLocator;
import com.hleig.xbox360.GameDataPackage;
import com.hleig.xbox360.HostMovieBridge;
import com.hleig.xbox360.UserDataPaths;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;
import java.io.IOException;

public final class HostedTitlePlugin extends GodotPlugin {
    private static final String TAG = "HLEIG-HOSTED";
    private static final int CONFIRM = 0x1000;
    private volatile String bootStatus = "idle";
    private volatile boolean libraryLoaded;
    private volatile boolean stopping;
    private int touchButtons;
    private int controllerButtons;
    private boolean movieConfirmCaptured;

    HostedTitlePlugin(Godot godot) {
        super(godot);
    }

    @Override
    public String getPluginName() {
        return "HleigHostedTitle";
    }

    @Override
    public View onMainCreate(Activity owner) {
        RelativeLayout movieLayer = new RelativeLayout(owner);
        File dataRoot = GameDataPackage.isInstalled(owner)
                ? GameDataPackage.root(owner) : owner.getFilesDir();
        HostMovieBridge.attach(owner, movieLayer, dataRoot, true);
        HostMovieBridge.configure(true, true, "system",
                owner.getResources().getConfiguration().getLocales().get(0).toLanguageTag());
        return movieLayer;
    }

    @UsedByGodot
    public synchronized String startOriginal() {
        if (!"idle".equals(bootStatus) || stopping) return originalStatus();
        Context context = getContext();
        File game = GameDataLocator.find(context);
        if (!GameDataLocator.hasTitleExecutable(game)) {
            bootStatus = "data_missing";
            return bootStatus;
        }
        bootStatus = "starting";
        new Thread(() -> runOriginal(context, game), "HleigOriginalRuntime").start();
        return bootStatus;
    }

    @UsedByGodot
    public String originalStatus() {
        if (!"starting".equals(bootStatus) || !libraryLoaded) return bootStatus;
        switch (nativePhase()) {
            case 2: return "running";
            case 3: return "stopped";
            case 4: return "failed";
            default: return "starting";
        }
    }

    @UsedByGodot
    public void stopOriginal() {
        stopping = true;
        if (libraryLoaded) nativeStop();
        HostMovieBridge.cancelScheduledPlayback(getActivity());
    }

    @UsedByGodot
    public int pendingMovieToken() {
        return HostMovieBridge.pendingMovieToken(getActivity());
    }

    @UsedByGodot
    public boolean playPendingMovie(int token) {
        return !stopping && HostMovieBridge.playPendingMovie(getActivity(), token);
    }

    @UsedByGodot
    public synchronized void setOriginalButtons(int buttons) {
        touchButtons = buttons;
        if (libraryLoaded && !stopping) nativeSetButtons(touchButtons | controllerButtons);
    }

    synchronized boolean setControllerConfirm(boolean pressed) {
        if (!libraryLoaded || stopping) return false;
        if (movieConfirmCaptured) {
            movieConfirmCaptured = pressed;
            return true;
        }
        if (pressed && controllerButtons == 0 && HostMovieBridge.requestControllerSkip(getActivity())) {
            movieConfirmCaptured = true;
            return true;
        }
        controllerButtons = pressed ? CONFIRM : 0;
        nativeSetButtons(touchButtons | controllerButtons);
        return true;
    }

    @Override
    public synchronized void onMainPause() {
        controllerButtons = 0;
        movieConfirmCaptured = false;
        setOriginalButtons(0);
        HostMovieBridge.setPaused(getActivity(), true);
    }

    @Override
    public void onMainResume() {
        HostMovieBridge.setPaused(getActivity(), false);
    }

    @Override
    public void onMainDestroy() {
        HostMovieBridge.detach(getActivity());
        stopOriginal();
    }

    private void runOriginal(Context context, File game) {
        try {
            GameDataPackage.seedNewProfile(context);
            File user = UserDataPaths.prepareUserRoot(context);
            File cache = new File(context.getCacheDir(), "rexglue");
            if (!cache.isDirectory() && !cache.mkdirs() && !cache.isDirectory()) {
                throw new IOException("Cannot create the original runtime cache");
            }
            boolean installedTitle = UserDataPaths.usesInstalledTitleMode(context, user);
            System.loadLibrary("main");
            libraryLoaded = true;
            if (stopping) {
                bootStatus = "stopped";
                return;
            }
            int result = nativeRun(game.getAbsolutePath(), user.getAbsolutePath(),
                    cache.getAbsolutePath(), installedTitle);
            bootStatus = result == 0 ? "stopped" : "failed";
        } catch (LinkageError error) {
            bootStatus = "failed";
            Log.e(TAG, "Original runtime library could not load", error);
        } catch (IOException | IllegalStateException error) {
            bootStatus = "failed";
            Log.e(TAG, "Original runtime storage could not initialize", error);
        }
    }

    private static native int nativeRun(
            String gameRoot, String userRoot, String cacheRoot, boolean installedTitle);
    private static native void nativeStop();
    private static native int nativePhase();
    private static native void nativeSetButtons(int buttons);
}
