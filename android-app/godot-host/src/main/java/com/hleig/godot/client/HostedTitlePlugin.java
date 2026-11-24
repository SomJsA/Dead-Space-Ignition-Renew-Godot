package com.hleig.godot.client;

import android.app.Activity;
import android.content.Context;
import android.util.Log;
import android.view.View;
import android.widget.RelativeLayout;

import com.hleig.xbox360.HostMovieBridge;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;

public final class HostedTitlePlugin extends GodotPlugin {
    private static final String TAG = "HLEIG-HOSTED";
    private static final String TITLE_ROOT = "x360rs_verified/58410A7B";
    private volatile String bootStatus = "idle";
    private volatile boolean libraryLoaded;
    private volatile boolean stopping;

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
        HostMovieBridge.attach(owner, movieLayer, owner.getFilesDir());
        HostMovieBridge.configure(true, true, "system",
                owner.getResources().getConfiguration().getLocales().get(0).toLanguageTag());
        return movieLayer;
    }

    @UsedByGodot
    public synchronized String startOriginal() {
        if (!"idle".equals(bootStatus) || stopping) return originalStatus();
        Context context = getContext();
        File game = new File(context.getFilesDir(), TITLE_ROOT);
        File external = context.getExternalFilesDir(null);
        if (!hasTitle(game) && external != null) game = new File(external, TITLE_ROOT);
        if (!hasTitle(game)) {
            bootStatus = "data_missing";
            return bootStatus;
        }
        File user = new File(context.getFilesDir(), "user");
        File cache = new File(context.getCacheDir(), "rexglue");
        if ((!user.isDirectory() && !user.mkdirs()) || (!cache.isDirectory() && !cache.mkdirs())) {
            bootStatus = "failed";
            return bootStatus;
        }
        bootStatus = "starting";
        File gameRoot = game;
        new Thread(() -> runOriginal(gameRoot, user, cache), "HleigOriginalRuntime").start();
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
    }

    @UsedByGodot
    public void setOriginalButtons(int buttons) {
        if (libraryLoaded && !stopping) nativeSetButtons(buttons);
    }

    @Override
    public void onMainPause() {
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

    private static boolean hasTitle(File root) {
        return new File(root, "default.xex").isFile();
    }

    private void runOriginal(File game, File user, File cache) {
        try {
            System.loadLibrary("main");
            libraryLoaded = true;
            if (stopping) {
                bootStatus = "stopped";
                return;
            }
            int result = nativeRun(game.getAbsolutePath(), user.getAbsolutePath(), cache.getAbsolutePath());
            bootStatus = result == 0 ? "stopped" : "failed";
        } catch (LinkageError error) {
            bootStatus = "failed";
            Log.e(TAG, "Original runtime library could not load", error);
        }
    }

    private static native int nativeRun(String gameRoot, String userRoot, String cacheRoot);
    private static native void nativeStop();
    private static native int nativePhase();
    private static native void nativeSetButtons(int buttons);
}
