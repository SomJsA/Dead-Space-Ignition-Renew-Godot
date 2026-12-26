package com.hleig.godot.client;

import com.hleig.xbox360.CampaignAssistant;
import com.hleig.xbox360.CampaignCheckpoint;

import android.app.Activity;
import android.content.Context;
import com.hleig.xbox360.PlayerScores;
import android.os.Bundle;
import android.os.Process;
import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.util.Log;
import android.view.KeyEvent;
import android.view.View;
import android.widget.RelativeLayout;

import com.hleig.xbox360.GameDataLocator;
import com.hleig.xbox360.GameDataPackage;
import com.hleig.xbox360.HostMovieBridge;
import com.hleig.xbox360.LanRoomProfile;
import com.hleig.xbox360.RoomFrameAudit;
import com.hleig.xbox360.RoomFrameHttp;
import com.hleig.xbox360.RoomLobbyClient;
import com.hleig.xbox360.UserDataPaths;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.UsedByGodot;

import java.io.File;
import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.StandardCopyOption;
import java.util.UUID;

public final class HostedTitlePlugin extends GodotPlugin {
    private static final String TAG = "HLEIG-HOSTED";
    private com.hleig.xbox360.ControllerFeedback feedback;
    private boolean assistantExpanded;
    private boolean resetPending;
    private volatile int lastController = -1;
    private volatile String bootStatus = "idle";
    private volatile boolean libraryLoaded;
    private volatile boolean stopping;
    private int touchButtons;
    private int leftX;
    private int leftY;
    private int rightTrigger;
    private int leftTrigger;
    private boolean analogPad;
    private boolean inputPaused;
    private boolean boardKeyboardEnabled;
    private int pendingBoardShortcut;
    private int movieConfirmDevice = -1;
    private volatile File campaignProfileLink;
    private CampaignCheckpoint.Target pendingStoryTarget;
    private android.content.Intent pendingStoryIntent;
    private volatile long storyStartedAt = -1;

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
        Bundle roomTicket = owner.getIntent().getBundleExtra(RoomLobbyClient.EXTRA);
        HostMovieBridge.configure(!LanRoomProfile.isLocalRoom(roomTicket), true, "system",
                owner.getResources().getConfiguration().getLocales().get(0).toLanguageTag());
        if (BuildConfig.CAMPAIGN && !CampaignCheckpoint.directEvent(owner.getIntent()).isEmpty()) {
            storyStartedAt = owner.getIntent().getLongExtra(
                    CampaignCheckpoint.STORY_START_EXTRA, SystemClock.elapsedRealtime());
            startStoryBackend(owner);
        }
        return movieLayer;
    }

    private void startStoryBackend(Activity owner) {
        // The title VM can boot while Godot loads scripts and assets. It will
        // wait for the frontend to send the checkpoint's Continue sequence.
        if (getActivity() == null || originalGameRoot().isEmpty()) return;
        File probe = new File(owner.getCacheDir(), "trace-story-" + Process.myPid());
        if (!probe.isDirectory() && !probe.mkdirs()) return;
        try {
            Os.setenv("HLEIG_ANDROID_STORY_TRACE_DIR", probe.getAbsolutePath(), true);
            Os.setenv("HLEIG_TRACE_COMPOSE_PROBE", probe.getAbsolutePath(), true);
            for (String flag : new String[] {"LATEST", "RAIL", "BACKGROUND", "SCENE",
                    "CABINET_STRIPS", "LEFT_RAIL_GLOW", "FIELD_LINES", "FIELD_DIGITS"}) {
                Os.setenv("HLEIG_TRACE_COMPOSE_" + flag, "1", true);
            }
            Os.setenv("HLEIG_ANDROID_CPU_CAMPAIGN", "1", true);
            Os.setenv("HLEIG_STORY_JUMP_BOOT", "1", true);
            Os.setenv("HLEIG_STORY_JUMP_CLOCK", "1", true);
            startOriginal();
        } catch (ErrnoException error) {
            Log.w(TAG, "Could not prepare the early checkpoint launch", error);
        }
    }

    @UsedByGodot
    public String originalGameRoot() {
        File game = BuildConfig.CAMPAIGN ? GameDataPackage.campaignTitle(getContext()) :
                GameDataLocator.find(getContext());
        return GameDataLocator.hasTitleExecutable(game) ? game.getAbsolutePath() : "";
    }

    @UsedByGodot
    public synchronized String originalCampaignMoviePath(String movie) {
        if (!BuildConfig.CAMPAIGN || movie == null || !movie.matches("[a-z0-9_-]{1,64}")) return "";
        File title = GameDataPackage.campaignTitle(getContext());
        File titleParent = title.getParentFile();
        if (titleParent == null || titleParent.getParentFile() == null) return "";
        File data = titleParent.getParentFile();
        File source = new File(new File(data, "host_movies_theora"), movie + ".ogv");
        return cacheCampaignAsset(getContext(), source, "campaign-theora", "movie.ogv");
    }

    @UsedByGodot
    public synchronized String originalCampaignOverridePath(String course) {
        if (!BuildConfig.CAMPAIGN || course == null
                || !course.matches("packetattack/hack_[a-z0-9_]{1,40}\\.tur")) return "";
        File title = GameDataPackage.campaignTitle(getContext());
        String filename = course.substring(course.indexOf('/') + 1);
        File folder = new File(title, "PacketAttack");
        File[] matches = folder.listFiles((dir, name) -> name.equalsIgnoreCase(filename));
        if (matches == null || matches.length != 1) {
            Log.w(TAG, "Could not find unique campaign course " + course);
            return "";
        }
        return cacheCampaignAsset(getContext(), matches[0], "campaign-boards", "board.tur");
    }

    private static synchronized String cacheCampaignAsset(
            Context context, File source, String folder, String filename) {
        if (!source.isFile() || !source.canRead()) {
            Log.w(TAG, "Campaign asset not readable: " + source.getAbsolutePath());
            return "";
        }
        // Godot can read the app cache. Keep only the current movie and board,
        // and replace each cache file atomically after a complete copy.
        File directory = new File(context.getCacheDir(), folder);
        if (!directory.isDirectory() && !directory.mkdirs()) {
            Log.w(TAG, "Could not prepare the campaign asset cache " + directory);
            return "";
        }
        File target = new File(directory, filename);
        File stage = new File(directory, "." + filename + ".stage");
        try {
            long bytes = source.length();
            if (bytes <= 0) return "";
            Files.copy(source.toPath(), stage.toPath(), StandardCopyOption.REPLACE_EXISTING);
            if (stage.length() != bytes) throw new IOException("Incomplete campaign asset copy");
            Os.rename(stage.getAbsolutePath(), target.getAbsolutePath());
            Log.i(TAG, "Campaign asset staged name=" + source.getName() + " bytes=" + bytes
                    + " path=" + target.getAbsolutePath());
            return target.getAbsolutePath();
        } catch (ErrnoException | IOException error) {
            Log.w(TAG, "Could not stage campaign asset " + source.getName(), error);
            return "";
        } finally {
            if (stage.exists() && !stage.delete()) {
                Log.w(TAG, "Could not remove unfinished campaign asset copy " + stage);
            }
        }
    }

    @UsedByGodot
    public String campaignStoryHistoryDirectory() {
        Activity owner = getActivity();
        return owner != null && BuildConfig.CAMPAIGN
                ? CampaignCheckpoint.storyHistoryDirectory(owner) : "";
    }

    @UsedByGodot
    public String directStoryCheckpoint() {
        Activity activity = getActivity();
        if (activity == null) return "";
        String node = activity.getIntent().getStringExtra(CampaignCheckpoint.NODE_EXTRA);
        return node == null ? "" : node;
    }

    @UsedByGodot
    public String directStoryEvent() {
        Activity activity = getActivity();
        return activity == null ? "" : CampaignCheckpoint.directEvent(activity.getIntent());
    }

    @UsedByGodot
    public void finishDirectStoryJump() {
        if (getActivity() instanceof GodotClientActivity) {
            ((GodotClientActivity) getActivity()).finishDirectStoryJump();
        }
    }

    @UsedByGodot
    public int storyJumpRemainingMs() {
        long startedAt = storyStartedAt;
        return startedAt < 0 ? CampaignCheckpoint.LOAD_LIMIT_MS : CampaignCheckpoint.remainingLoadMs(startedAt);
    }

    @UsedByGodot
    public void updateStoryJumpStage(int stage) {
        if (getActivity() instanceof GodotClientActivity) {
            ((GodotClientActivity) getActivity()).updateStoryJumpStage(stage);
        }
    }

    @UsedByGodot
    public void reportStoryJumpFailure(String outcome) {
        if (getActivity() instanceof GodotClientActivity) {
            ((GodotClientActivity) getActivity()).reportStoryJumpFailure(outcome);
        }
    }

    synchronized boolean requestWarmStoryJump(CampaignCheckpoint.Target target) {
        Activity activity = getActivity();
        if (!BuildConfig.CAMPAIGN || activity == null || activity.isFinishing() || stopping ||
                !libraryLoaded || campaignProfileLink == null || nativePhase() != 2 ||
                pendingStoryTarget != null || CampaignCheckpoint.remainingLoadMs(target.startedAt) == 0) return false;
        android.content.Intent destination = new android.content.Intent(activity.getIntent());
        try {
            CampaignCheckpoint.prepareReplay(activity, destination, target);
            if (CampaignCheckpoint.directEvent(destination).isEmpty() ||
                    CampaignCheckpoint.remainingLoadMs(target.startedAt) == 0) return false;
        } catch (IOException | org.json.JSONException error) {
            Log.e(TAG, "Could not prepare the checkpoint save", error);
            return false;
        }
        pendingStoryTarget = target;
        pendingStoryIntent = destination;
        storyStartedAt = target.startedAt;
        return true;
    }

    @UsedByGodot
    public synchronized String pendingWarmStoryJump() {
        return pendingStoryTarget == null ? "" : pendingStoryTarget.node + "|" + pendingStoryTarget.event;
    }

    @UsedByGodot
    public synchronized boolean beginWarmStoryJump() {
        if (pendingStoryTarget == null || getActivity() == null) return false;
        android.content.Intent destination = pendingStoryIntent;
        CampaignCheckpoint.Target requested = pendingStoryTarget;
        pendingStoryTarget = null;
        pendingStoryIntent = null;
        if (storyJumpRemainingMs() == 0 || !CampaignCheckpoint.canReplay(getActivity(), requested)) return false;
        try {
            File target = CampaignCheckpoint.userRoot(getContext(), destination);
            CampaignAssistant.configureNative(destination);
            return nativeQueueStoryReload(target.getAbsolutePath());
        } catch (ErrnoException error) {
            Log.e(TAG, "Could not queue the checkpoint reload", error);
            return false;
        }
    }

    @UsedByGodot
    public synchronized String startOriginal() {
        return startOriginal(null);
    }

    @UsedByGodot
    public String takeLocalRoomTicket() {
        Activity activity = getActivity();
        if (activity == null) return "";
        Bundle ticket = activity.getIntent().getBundleExtra(RoomLobbyClient.EXTRA);
        if (ticket == null) return "";
        activity.getIntent().removeExtra(RoomLobbyClient.EXTRA);
        try {
            return new org.json.JSONObject()
                    .put("origin", ticket.getString("ORIGIN"))
                    .put("token", ticket.getString("TOKEN"))
                    .put("room", ticket.getString("ID"))
                    .put("key", ticket.getString("KEY"))
                    .put("round", Integer.parseInt(ticket.getString("ROUND")))
                    .put("seat", Integer.parseInt(ticket.getString("SEAT")))
                    .toString();
        } catch (org.json.JSONException | IllegalArgumentException failure) {
            return "{}";
        }
    }

    @UsedByGodot
    public synchronized String startHardwareRoom(
            String origin, String token, String room, String key, int round, int seat) {
        if (origin == null || token == null || room == null || key == null
                || !room.matches("[0-9a-fA-F]{32}") || !key.matches("[0-9a-fA-F]{64}")
                || round < 1 || (seat != 1 && seat != 2)) {
            return "invalid_room_ticket";
        }
        Bundle ticket = new Bundle();
        ticket.putString("MODE", "hardware-crack");
        ticket.putString("LEVEL", "1");
        ticket.putString("ORIGIN", origin);
        ticket.putString("TOKEN", token);
        ticket.putString("ID", room);
        ticket.putString("KEY", key);
        ticket.putString("ROUND", Integer.toString(round));
        ticket.putString("SEAT", Integer.toString(seat));
        return startOriginal(ticket);
    }

    private String startOriginal(Bundle roomTicket) {
        if (!"idle".equals(bootStatus) || stopping) return originalStatus();
        Context context = getContext();
        File game = BuildConfig.CAMPAIGN ? GameDataPackage.campaignTitle(context) :
                GameDataLocator.find(context);
        if (!GameDataLocator.hasTitleExecutable(game)) {
            bootStatus = "data_missing";
            return bootStatus;
        }
        bootStatus = "starting";
        new Thread(() -> runOriginal(context, game, roomTicket), "HleigOriginalRuntime").start();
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
    public synchronized void stopOriginal() {
        stopping = true;
        if (libraryLoaded) nativeStop();
        HostMovieBridge.cancelScheduledPlayback(getActivity());
    }

    @UsedByGodot
    public int[] readHardwareRoomState() {
        return libraryLoaded && !stopping ? nativeReadHardwareRoomState() : null;
    }

    @UsedByGodot
    public int[] readHardwareRoomVisualState() {
        return libraryLoaded && !stopping ? nativeReadHardwareRoomVisualState() : null;
    }

    @UsedByGodot
    public int pendingMovieToken() {
        return HostMovieBridge.pendingMovieToken(getActivity());
    }

    @UsedByGodot
    public String dispatchPendingMovie(int token) {
        return stopping ? "" : HostMovieBridge.dispatchPendingMovie(getActivity(), token);
    }

    @UsedByGodot
    public boolean playPendingMovie(int token) {
        return !stopping && HostMovieBridge.playPendingMovie(getActivity(), token);
    }

    @UsedByGodot
    public synchronized void setOriginalButtons(int buttons) {
        touchButtons = buttons;
        analogPad = false;
        publishPad();
    }

    @UsedByGodot
    public synchronized boolean setOriginalPadState(
            int buttons, int horizontal, int vertical, int trigger) {
        return setOriginalCampaignPad(buttons, horizontal, vertical, trigger, 0);
    }

    @UsedByGodot
    public synchronized boolean setOriginalCampaignPad(
            int buttons, int horizontal, int vertical, int right, int left) {
        if (!canPublishPad() ||
                !nativeSetPadState(buttons, horizontal, vertical, right, left)) {
            return false;
        }
        touchButtons = buttons;
        leftX = horizontal;
        leftY = vertical;
        rightTrigger = right;
        leftTrigger = left;
        analogPad = true;
        return true;
    }

    @UsedByGodot
    public boolean isCampaignAssistantEnabled() {
        Activity activity = getActivity();
        return BuildConfig.CAMPAIGN && activity != null
                && CampaignAssistant.enabledForLaunch(activity.getIntent());
    }

    @UsedByGodot
    public synchronized boolean requestCampaignPuzzleSkip(String course) {
        return BuildConfig.CAMPAIGN && canPublishPad() && nativeRequestCampaignPuzzleSkip(course);
    }

    private boolean canPublishPad() {
        return libraryLoaded && !stopping && !inputPaused;
    }

    private void publishPad() {
        if (!canPublishPad()) return;
        int buttons = touchButtons;
        if (analogPad) {
            nativeSetPadState(buttons, leftX, leftY, rightTrigger, leftTrigger);
        } else {
            nativeSetButtons(buttons);
        }
    }

    @UsedByGodot
    public synchronized boolean setOriginalLeftStick(int x, int y) {
        if (!canPublishPad() || nativePhase() != 2) return false;
        nativeSetLeftStick(x, y);
        return true;
    }

    @UsedByGodot
    public synchronized boolean controllerConfirmPressed() {
        return movieConfirmDevice >= 0;
    }

    @UsedByGodot
    public synchronized void setBoardKeyboardEnabled(boolean enabled) {
        if (boardKeyboardEnabled != enabled) Log.i(TAG, "board_keyboard enabled=" + enabled);
        boardKeyboardEnabled = enabled;
        if (!enabled) pendingBoardShortcut = 0;
    }

    @UsedByGodot
    public synchronized int takeBoardShortcut() {
        int shortcut = pendingBoardShortcut;
        pendingBoardShortcut = 0;
        return shortcut;
    }

    synchronized boolean handleBoardKeyboard(KeyEvent event) {
        if (!boardKeyboardEnabled || stopping) return false;
        int key = event.getKeyCode();
        boolean remove = key == KeyEvent.KEYCODE_FORWARD_DEL || key == KeyEvent.KEYCODE_DEL;
        if (!remove && key != KeyEvent.KEYCODE_SPACE) return false;
        if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
            pendingBoardShortcut = remove ? 2 : 1;
            Log.i(TAG, "board_keyboard accepted key=" + key);
        }
        return true;
    }

    @UsedByGodot
    public boolean controllerVibrationEnabled() {
        Activity owner = getActivity();
        return owner != null && com.hleig.xbox360.ControllerFeedback.controllerVibrationEnabled(owner);
    }

    @UsedByGodot
    public boolean deviceVibrationEnabled() {
        Activity owner = getActivity();
        return owner != null && com.hleig.xbox360.ControllerFeedback.deviceVibrationEnabled(owner);
    }

    @UsedByGodot
    public synchronized void pulseFeedback(int deviceId) {
        Activity owner = getActivity();
        if (owner == null || !canPublishPad()) return;
        if (feedback == null) feedback = new com.hleig.xbox360.ControllerFeedback(owner);
        feedback.pulse(deviceId < 0 ? lastController : deviceId);
    }

    void selectController(int id) {
        lastController = id;
    }

    synchronized void assistantChanged(boolean visible) {
        assistantExpanded = visible;
        resetPending = true;
        setOriginalCampaignPad(0, 0, 0, 0, 0);
    }

    @UsedByGodot
    public synchronized boolean assistantConsumesPad() {
        boolean blocked = assistantExpanded || resetPending;
        resetPending = false;
        return blocked;
    }

    synchronized boolean captureMovieConfirm(KeyEvent event) {
        int id = event.getDeviceId();
        if (movieConfirmDevice == id && id >= 0) {
            if (event.getAction() == KeyEvent.ACTION_UP) movieConfirmDevice = -1;
            return true;
        }
        if (!canPublishPad() || event.getAction() != KeyEvent.ACTION_DOWN
                || event.getRepeatCount() != 0 || !HostMovieBridge.requestControllerSkip(getActivity())) {
            return false;
        }
        movieConfirmDevice = id;
        return true;
    }

    @Override
    public synchronized void onMainPause() {
        movieConfirmDevice = -1;
        lastController = -1;
        setBoardKeyboardEnabled(false);
        setOriginalCampaignPad(0, 0, 0, 0, 0);
        inputPaused = true;
        HostMovieBridge.setPaused(getActivity(), true);
    }

    @Override
    public synchronized void onMainResume() {
        inputPaused = false;
        HostMovieBridge.setPaused(getActivity(), false);
    }

    @Override
    public void onMainDestroy() {
        HostMovieBridge.detach(getActivity());
        stopOriginal();
    }

    private void runOriginal(Context context, File game, Bundle roomTicket) {
        boolean lanRoom = LanRoomProfile.isLocalRoom(roomTicket);
        Activity activity = getActivity();
        if (activity == null) return;
        boolean storyJump = BuildConfig.CAMPAIGN && CampaignCheckpoint.isStoryJump(activity.getIntent());
        boolean campaign = BuildConfig.CAMPAIGN && !lanRoom;
        try (CampaignSave.Lease lease = campaign && !storyJump ? CampaignSave.lock(context) : null) {
            if (campaign && !storyJump) new CampaignSave(context).recover();
            if (!BuildConfig.CAMPAIGN && !lanRoom) GameDataPackage.seedNewProfile(context);
            File user = lanRoom ? LanRoomProfile.prepare(context)
                    : CampaignCheckpoint.userRoot(context, activity.getIntent());
            File cache = new File(context.getCacheDir(), "rexglue");
            if (!cache.isDirectory() && !cache.mkdirs() && !cache.isDirectory()) {
                throw new IOException("Cannot create the original runtime cache");
            }
            if (campaign) {
                File alias = new File(cache, "active-profile-" + UUID.randomUUID());
                Os.symlink(user.getAbsolutePath(), alias.getAbsolutePath());
                campaignProfileLink = alias;
                user = alias;
            }
            boolean installedTitle = BuildConfig.CAMPAIGN || UserDataPaths.usesInstalledTitleMode(context, user);
            System.loadLibrary("main");
            libraryLoaded = true;
            if (stopping) {
                bootStatus = "stopped";
                return;
            }
            RoomLobbyClient.configureNative(roomTicket);
            File frameAudit = RoomFrameAudit.claim(context.getFilesDir(),
                    BuildConfig.DEBUG && BuildConfig.HLEIG_ROOM_AUDIT && roomTicket != null);
            if (frameAudit != null) {
                Os.setenv("HLEIG_ROOM_FRAME_AUDIT", frameAudit.getAbsolutePath(), true);
                Log.i("HLEIG-ROOM-AUDIT", "room-audit/" + frameAudit.getName());
            }
            // A local match already has a selected level. Complete the guest
            // startup movies through the same callbacks used by story jumps.
            if (lanRoom) Os.setenv("HLEIG_STORY_JUMP_BOOT", "1", true);
            CampaignAssistant.configureNative(activity.getIntent());
            try (PlayerScores scores = campaign && roomTicket == null && !storyJump
                    ? PlayerScores.open(context) : null) {
                int result = nativeRun(game.getAbsolutePath(), user.getAbsolutePath(),
                        cache.getAbsolutePath(), installedTitle);
                bootStatus = result == 0 ? "stopped" : "failed";
            }
        } catch (LinkageError error) {
            bootStatus = "failed";
            Log.e(TAG, "Original runtime library could not load", error);
        } catch (IOException | ErrnoException | IllegalStateException error) {
            bootStatus = "failed";
            Log.e(TAG, "Original runtime could not initialize", error);
        } finally {
            if (campaignProfileLink != null) {
                try {
                    Files.deleteIfExists(campaignProfileLink.toPath());
                } catch (IOException error) {
                    Log.w(TAG, "Could not remove the session profile link", error);
                }
                campaignProfileLink = null;
            }
            try {
                RoomLobbyClient.configureNative(null);
                Os.unsetenv("HLEIG_ROOM_FRAME_AUDIT");
                if (lanRoom) Os.unsetenv("HLEIG_STORY_JUMP_BOOT");
            } catch (IOException | ErrnoException error) {
                Log.e(TAG, "Original runtime could not clear room configuration", error);
            }
        }
    }

    @SuppressWarnings("unused") // Called by the original runtime's room worker, after JNI registration.
    private static byte[] postRoomFrame(
            String origin, String token, String device, int operation, String payload) {
        try {
            return RoomFrameHttp.post(origin, token, device, operation, payload);
        } catch (IOException | IllegalArgumentException failure) {
            return null;
        }
    }

    private static native int nativeRun(
            String gameRoot, String userRoot, String cacheRoot, boolean installedTitle);
    private static native void nativeStop();
    private static native int nativePhase();
    private static native int[] nativeReadHardwareRoomState();
    private static native int[] nativeReadHardwareRoomVisualState();
    private static native boolean nativeQueueStoryReload(String userRoot);
    private static native void nativeSetButtons(int buttons);
    private static native boolean nativeSetPadState(
            int buttons, int leftX, int leftY, int rightTrigger, int leftTrigger);
    private static native boolean nativeRequestCampaignPuzzleSkip(String course);
    private static native void nativeSetLeftStick(int x, int y);
}
