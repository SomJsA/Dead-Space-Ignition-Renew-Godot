package com.hleig.godot.client;

import com.hleig.xbox360.CampaignAssistant;
import com.hleig.xbox360.CampaignCheckpoint;
import com.hleig.xbox360.CampaignMigrationUi;
import com.hleig.xbox360.LanRoomSession;
import com.hleig.xbox360.LeaderboardDialog;
import com.hleig.xbox360.LeaderboardSettings;
import com.hleig.xbox360.LanRoomSetup;
import com.hleig.xbox360.RoomLobbyClient;
import com.hleig.xbox360.RoomLobbyDialog;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.util.Log;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.view.ViewGroup;
import android.widget.CheckBox;
import android.view.Gravity;
import android.view.View;
import android.widget.ArrayAdapter;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.Spinner;
import android.widget.TextView;
import android.widget.Toast;

import com.hleig.xbox360.GameDataLocator;
import com.hleig.xbox360.GameDataPackage;

import java.io.IOException;
import java.io.InputStream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class HostLaunchActivity extends Activity {
    private static final int IMPORT_GAME = 1;
    private static final int IMPORT_SAVE = 2;
    private static final int EXPORT_SAVE = 3;
    private static volatile boolean importingData;

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Runnable refreshImportStatus = () -> refresh("");
    private LinearLayout panel;
    private TextView status;
    private LinearLayout mainPage, savePage;
    private Button homeTab, savesTab, localPlay, onlinePlay, serverSetup;
    private static final int INK = 0xffeff9fa, SOFT = 0xffabc0c6, SEA = 0xff7ce4d3;
    private static final int DEEP = 0xff08161c, LINE = 0xff25414a;
    private Spinner courses;
    private Button play;
    private Button importGame;
    private Button edit;
    private Button backup;
    private Button restore;
    private Button importSave;
    private Button exportSave;
    private boolean busy;
    private boolean openingRoom;
    private boolean resumed;
    private RoomLobbyDialog roomLobby;
    private boolean saveReady;
    private boolean backupReady;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        // Existing dedicated scene and diagnostic APKs retain their launch entry point.
        if (!BuildConfig.CAMPAIGN) {
            launch();
            finish();
            return;
        }
        String rejection = HostSafety.rejection(this, getIntent());
        if (BuildConfig.DEBUG && rejection != null &&
                (getIntent().hasExtra("hleig_test_battery") ||
                        getIntent().hasExtra("hleig_test_temperature"))) {
            HostSafety.stop(this, "boot_rejected", rejection);
            return;
        }

        LinearLayout shell = new LinearLayout(this);
        shell.setOrientation(LinearLayout.VERTICAL);
        shell.setBackground(new GradientDrawable(GradientDrawable.Orientation.TL_BR,
                new int[]{0xff102b34, DEEP, 0xff071115}));
        int pad = dp(getResources().getConfiguration().screenWidthDp < 600 ? 12 : 22);
        shell.setPadding(pad, dp(6), pad, 0);
        setContentView(shell);
        LinearLayout nav = row();
        TextView title = label(getString(R.string.port_app_name), 22, INK);
        title.setMinWidth(0);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        title.setSingleLine(true);
        title.setAutoSizeTextTypeUniformWithConfiguration(11, 23, 1, android.util.TypedValue.COMPLEX_UNIT_SP);
        nav.addView(title, new LinearLayout.LayoutParams(0, dp(48), 1));
        homeTab = action(nav, getString(R.string.port_play_tab), () -> page(false), 80);
        savesTab = action(nav, getString(R.string.port_saves_tab), () -> page(true), 80);
        shell.addView(nav, new LinearLayout.LayoutParams(-1, -2));
        View line = new View(this);
        line.setBackgroundColor(LINE);
        shell.addView(line, new LinearLayout.LayoutParams(-1, dp(1)));

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        panel = column();
        panel.setPadding(0, dp(12), 0, dp(12));
        scroll.addView(panel);
        shell.addView(scroll, new LinearLayout.LayoutParams(-1, 0, 1));
        status = label("", 14, SOFT);
        status.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        status.setPadding(dp(3), 0, dp(3), dp(6));
        panel.addView(status);

        mainPage = section(panel);
        LinearLayout campaign = pane(mainPage, getString(R.string.port_campaign));
        importGame = action(campaign, getString(R.string.port_import_game),
                () -> chooseDocument(IMPORT_GAME, "*/*"), -1);
        play = action(campaign, getString(R.string.port_play_campaign), this::launch, -1);
        CheckBox assistant = CampaignAssistant.setting(this);
        assistant.setTextColor(INK);
        assistant.setTextSize(15);
        assistant.setMinHeight(dp(48));
        assistant.setButtonTintList(new ColorStateList(
                new int[][]{new int[]{android.R.attr.state_checked}, new int[0]}, new int[]{SEA, SOFT}));
        campaign.addView(assistant, new LinearLayout.LayoutParams(-1, -2));
        com.hleig.xbox360.ControllerFeedback.addControls(campaign, INK);

        if (BuildConfig.HAS_LAN_ROOM) {
            LinearLayout network = pane(mainPage, getString(R.string.port_multiplayer));
            localPlay = action(network, getString(R.string.lan_title), this::openLanRoom, -1);
            onlinePlay = action(network, getString(R.string.room_title), this::openOnlineRoom, -1);
            serverSetup = action(network, getString(R.string.leaderboard_custom), () -> {
                if (!openingRoom && roomLobby == null && !importingData)
                    LeaderboardDialog.show(this, () -> { });
            }, -1);
        }

        savePage = section(panel);
        LinearLayout storage = pane(savePage, getString(R.string.port_campaign_save));
        LinearLayout portable = row();
        exportSave = action(portable, getString(R.string.port_export_save),
                () -> chooseDocument(EXPORT_SAVE, "application/zip"), 0);
        importSave = action(portable, getString(R.string.port_import_save),
                () -> chooseDocument(IMPORT_SAVE, "application/zip"), 0);
        storage.addView(portable);
        action(storage, getString(R.string.migration_title), () -> CampaignMigrationUi.choose(this), -1);
        backup = action(storage, getString(R.string.port_backup), () ->
                confirm(backup.getText().toString(), getString(R.string.port_backup_note),
                () -> saveTask(getString(R.string.port_backup_success), CampaignSave::createBackup)), -1);
        restore = action(storage, getString(R.string.port_restore), () ->
                confirm(restore.getText().toString(), getString(R.string.port_restore_note),
                () -> saveTask(getString(R.string.port_restore_success), CampaignSave::restoreBackup)), -1);

        LinearLayout chapters = pane(savePage, getString(R.string.port_resume));
        courses = new Spinner(this);
        String[] labels = new String[CampaignSave.COURSES.length];
        for (int i = 0; i < labels.length; i++) labels[i] = courseLabel(CampaignSave.COURSES[i].toString());
        ArrayAdapter<String> adapter = new ArrayAdapter<>(this, android.R.layout.simple_spinner_item, labels);
        adapter.setDropDownViewResource(android.R.layout.simple_spinner_dropdown_item);
        courses.setAdapter(adapter);
        courses.setMinimumHeight(dp(48));
        courses.setContentDescription(getString(R.string.port_resume));
        chapters.addView(courses, new LinearLayout.LayoutParams(-1, -2));
        edit = action(chapters, getString(R.string.port_select_checkpoint), () -> {
            int index = courses.getSelectedItemPosition();
            if (index < 0 || index >= CampaignSave.COURSES.length) return;
            CampaignSave.Course course = CampaignSave.COURSES[index];
            confirm(edit.getText().toString(), getString(R.string.port_checkpoint_confirm, labels[index]), () ->
                    saveTask(getString(R.string.port_checkpoint_changed), store -> store.select(course)));
        }, -1);
        TextView note = label(getString(R.string.port_backup_hint), 13, SOFT);
        note.setPadding(dp(5), dp(8), dp(5), 0);
        chapters.addView(note);
        page(state != null && state.getBoolean("saves"));
    }

    // Keep messages and paths from the storage provider out of the visible UI.
    // Only the presentation layer translates the frozen save and marker contracts.
    String failureText(Exception failure, boolean gameData) {
        String reason = failure.getMessage();
        if (failure instanceof SecurityException)
            return getString(R.string.port_no_permission);
        if (reason == null) reason = "";
        if (reason.contains("ENOSPC"))
            return getString(R.string.port_no_space);
        if (failure instanceof java.io.FileNotFoundException || reason.equals("Could not read the selected file."))
            return getString(R.string.port_unreadable);
        if (gameData) {
            if (reason.startsWith("Invalid data path: ") || reason.equals("Too many data entries")
                    || reason.equals("Data exceeds the extraction limit"))
                return getString(R.string.port_bad_package);
            if (reason.contains("manifest") || reason.contains("catalog"))
                return getString(R.string.port_bad_catalog);
            return getString(R.string.port_incomplete);
        }
        switch (reason) {
            case "Close the game before editing your save.":
                return getString(R.string.port_close_before_edit);
            case "The save has no space for another route.":
                return getString(R.string.port_no_route_space);
            case "Could not write to the selected file.":
                return getString(R.string.port_no_export);
            case "Could not preserve the damaged save before importing.":
                return getString(R.string.port_could_not_back_up);
            case "The ZIP must contain one original save and one container header.":
            case "A required file is missing from the save ZIP.":
                return getString(R.string.port_bad_zip);
            case "The original save container header must be 328 bytes.":
            case "The save container header has an incompatible version or content type.":
                return getString(R.string.port_bad_header);
            case "The save version or checksum does not match.":
            case "The route list in the save is damaged.":
            case "The original save file must be 2,048 bytes.":
            case "The save file size does not match.":
                return getString(R.string.port_invalid_save);
            case "Could not write the save.":
                return getString(R.string.port_save_write_failed);
            default:
                return getString(R.string.port_bad_storage);
        }
    }

    private String courseLabel(String course) {
        int end = course.indexOf(" · Hack_");
        if (end > 0) course = course.substring(0, end);
        if (course.startsWith("0x")) return getString(R.string.port_saved_progress);
        return course.replace("Hardware Crack", getString(R.string.port_hardware))
                .replace("Trace Route", getString(R.string.port_trace))
                .replace("System Override", getString(R.string.port_virus));
    }

    private TextView label(String text, int size, int color) {
        TextView v = new TextView(this);
        v.setText(text);
        v.setTextSize(size);
        v.setTextColor(color);
        v.setGravity(Gravity.CENTER_VERTICAL);
        return v;
    }

    private LinearLayout column() {
        LinearLayout v = new LinearLayout(this);
        v.setOrientation(LinearLayout.VERTICAL);
        return v;
    }

    private LinearLayout row() {
        LinearLayout v = new LinearLayout(this);
        v.setGravity(Gravity.CENTER_VERTICAL);
        return v;
    }

    private LinearLayout section(LinearLayout parent) {
        LinearLayout pair = new LinearLayout(this);
        if (getResources().getConfiguration().screenWidthDp < 490)
            pair.setOrientation(LinearLayout.VERTICAL);
        parent.addView(pair, new LinearLayout.LayoutParams(-1, -2));
        return pair;
    }

    private LinearLayout pane(LinearLayout parent, String title) {
        boolean split = parent.getOrientation() == LinearLayout.HORIZONTAL;
        LinearLayout frame = column();
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(split ? 0 : -1, -2, split ? 1 : 0);
        if (split && parent.getChildCount() != 0) lp.setMarginStart(dp(20));
        lp.topMargin = dp(4);
        parent.addView(frame, lp);
        TextView header = label(title, 14, SEA);
        header.setTypeface(Typeface.DEFAULT_BOLD);
        header.setLetterSpacing(.05f);
        header.setPadding(dp(4), 0, 0, dp(4));
        frame.addView(header);
        return frame;
    }

    private void page(boolean saves) {
        savePage.setVisibility(saves ? View.VISIBLE : View.GONE);
        mainPage.setVisibility(saves ? View.GONE : View.VISIBLE);
        homeTab.setSelected(!saves);
        savesTab.setSelected(saves);
        tint(homeTab, !saves);
        tint(savesTab, saves);
        ((ScrollView) panel.getParent()).scrollTo(0, 0);
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putBoolean("saves", savePage != null && savePage.getVisibility() == View.VISIBLE);
    }

    @Override protected void onResume() {
        super.onResume();
        resumed = true;
        if (roomLobby != null) {
            roomLobby.setForeground(true);
            roomLobby.gameReturned();
        }
        if (panel != null && !busy) refresh("");
    }

    @Override protected void onPause() {
        resumed = false;
        if (roomLobby != null) roomLobby.setForeground(false);
        super.onPause();
    }

    @Override protected void onStop() {
        super.onStop();
        CampaignAssistant.dismissJumpLoading(this);
    }

    @Override protected void onDestroy() {
        if (roomLobby != null) roomLobby.close();
        if (status != null) status.removeCallbacks(refreshImportStatus);
        worker.shutdown();
        super.onDestroy();
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private Button action(LinearLayout parent, String title, Runnable handler, int width) {
        Button button = new Button(this);
        button.setText(title);
        button.setGravity(Gravity.CENTER);
        button.setAllCaps(false);
        button.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        button.setMinHeight(dp(48));
        button.setMinimumHeight(dp(48));
        button.setMinWidth(0);
        button.setMinimumWidth(0);
        button.setMaxLines(2);
        button.setAutoSizeTextTypeUniformWithConfiguration(11, width > 0 ? 14 : 16, 1,
                android.util.TypedValue.COMPLEX_UNIT_SP);
        button.setPadding(dp(8), dp(4), dp(8), dp(4));
        button.setOnClickListener(view -> handler.run());
        button.setStateListAnimator(null);
        tint(button, false);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(width > 0 ? dp(width) : width,
                -2, width == 0 ? 1 : 0);
        lp.setMargins(dp(3), dp(3), dp(3), dp(3));
        parent.addView(button, lp);
        return button;
    }

    private void tint(Button button, boolean primary) {
        int[][] states = {new int[]{-android.R.attr.state_enabled},new int[]{android.R.attr.state_focused},new int[0]};
        GradientDrawable shape = new GradientDrawable();
        shape.setCornerRadius(dp(7));
        shape.setColor(new ColorStateList(states, new int[]{0xff10222a,primary ? 0xffbcfcec : 0xff24515e,
                primary ? SEA : 0xff16313c}));
        shape.setStroke(dp(1), new ColorStateList(states, new int[]{0xff18313b, SEA, primary ? SEA : LINE}));
        button.setTextColor(new ColorStateList(states, new int[]{0xff869aa3, primary ? DEEP : INK,
                primary ? DEEP : INK}));
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(0x405bbbac), shape, null));
    }

    private void openOnlineRoom() {
        if (openingRoom || roomLobby != null || importingData) return;
        Context context = getApplicationContext();
        LeaderboardSettings settings = LeaderboardSettings.read(context);
        if (!settings.hasServer()) {
            LeaderboardDialog.show(this, () -> { });
            return;
        }
        java.io.File game = GameDataPackage.campaignTitle(context);
        if (!GameDataLocator.hasTitleExecutable(game)) {
            Toast.makeText(this, R.string.lan_start_error, Toast.LENGTH_LONG).show();
            return;
        }
        openingRoom = true;
        worker.execute(() -> {
            try {
                RoomLobbyClient client = settings.roomClient(context, game, "godot");
                runOnUiThread(() -> {
                    openingRoom = false;
                    if (isDestroyed() || isFinishing() || !resumed) return;
                    roomLobby = new RoomLobbyDialog(this, client, ticket -> launch(null, ticket),
                            () -> roomLobby = null);
                    roomLobby.show();
                });
            } catch (Exception failure) {
                runOnUiThread(() -> {
                    openingRoom = false;
                    if (!isDestroyed()) Toast.makeText(this, R.string.room_settings_error, Toast.LENGTH_LONG).show();
                });
            }
        });
    }

    private void openLanRoom() {
        if (openingRoom || roomLobby != null || importingData) return;
        Context context = getApplicationContext();
        java.io.File game = GameDataPackage.campaignTitle(context);
        if (!GameDataLocator.hasTitleExecutable(game)) {
            Toast.makeText(this, R.string.lan_start_error, Toast.LENGTH_LONG).show();
            return;
        }
        openingRoom = true;
        LanRoomSetup.show(this, selected -> worker.execute(() -> {
            try {
                LanRoomSession session = LanRoomSession.open(context, game, selected, "godot");
                runOnUiThread(() -> {
                    openingRoom = false;
                    if (isDestroyed() || isFinishing() || !resumed) {
                        session.closeInBackground();
                        return;
                    }
                    roomLobby = new RoomLobbyDialog(this, session.client, ticket -> launch(null, ticket), () -> {
                        roomLobby = null;
                        session.closeInBackground();
                    });
                    roomLobby.show();
                });
            } catch (Exception failure) {
                Log.e(HostSafety.TAG, "Could not start local room transport", failure);
                runOnUiThread(() -> {
                    openingRoom = false;
                    if (!isDestroyed()) Toast.makeText(this, R.string.lan_start_error, Toast.LENGTH_LONG).show();
                });
            }
        }), () -> openingRoom = false);
    }

    private void launch() {
        if (!openingRoom && (roomLobby == null || !roomLobby.engaged())) launch(null);
    }

    private boolean launch(CampaignCheckpoint.Target target) {
        return launch(target, null);
    }

    private boolean launch(CampaignCheckpoint.Target target, Bundle ticket) {
        if (!CampaignMigrationUi.canLaunch(this)) return false;
        String rejection = HostSafety.rejection(this, getIntent());
        if (rejection != null) {
            if (panel == null) HostSafety.stop(this, "boot_rejected", rejection);
            else {
                Log.w(HostSafety.TAG, "boot_rejected reason=" + rejection);
                status.setText(getString(R.string.port_unsafe));
            }
            return false;
        }
        Log.i(HostSafety.TAG, "boot_allowed");
        Intent game = new Intent(this, GodotClientActivity.class);
        if (ticket != null) game.putExtra(RoomLobbyClient.EXTRA, ticket);
        if (target != null) {
            try {
                CampaignCheckpoint.prepareReplay(this, game, target);
            } catch (CampaignCheckpoint.UnseenStory ignored) {
                if (status != null) status.setText(R.string.port_seen_required);
                return false;
            } catch (IOException | org.json.JSONException error) {
                Log.e(HostSafety.TAG, "Cannot create an isolated checkpoint", error);
                status.setText(getString(R.string.port_failed_checkpoint));
                return false;
            }
        }
        CampaignAssistant.configureLaunch(this, game, BuildConfig.CAMPAIGN);
        startActivityForResult(game, CampaignAssistant.PLAY_REQUEST);
        if (target != null) overridePendingTransition(0, 0);
        return true;
    }

    private void refresh(String message) {
        status.removeCallbacks(refreshImportStatus);
        if (importingData) {
            status.setText(getString(R.string.port_verifying));
            setNetworkEnabled(false);
            for (View view : new View[]{courses,edit,backup,restore,exportSave,importSave}) view.setEnabled(false);
            play.setEnabled(false);
            importGame.setEnabled(false);
            status.postDelayed(refreshImportStatus, 500);
            return;
        }
        boolean hasGame = GameDataLocator.hasTitleExecutable(GameDataPackage.campaignTitle(this));
        String description;
        try (CampaignSave.Lease lease = CampaignSave.lock(this)) {
            CampaignSave store = new CampaignSave(this);
            store.recover();
            saveReady = store.hasSave();
            backupReady = store.hasBackup();
            description = saveReady ? getString(R.string.port_current, courseLabel(store.current()))
                    : getString(R.string.port_no_save);
        } catch (IOException error) {
            saveReady = false;
            backupReady = false;
            description = failureText(error, false);
        }
        String data = hasGame ? getString(R.string.port_data_ready)
                : getString(R.string.port_import_needed);
        String summary = getString(hasGame ? R.string.port_inline_summary : R.string.port_line_summary, data, description);
        status.setText(message.isEmpty() ? summary : getString(R.string.port_line_summary, message, summary));
        play.setEnabled(hasGame && !busy);
        boolean needsImport = !GameDataPackage.hasFrancoData(this);
        importGame.setEnabled(!busy && needsImport);
        importGame.setVisibility(needsImport ? View.VISIBLE : View.GONE);
        tint(importGame, needsImport);
        tint(play, !needsImport);
        setNetworkEnabled(hasGame && !busy);
        courses.setEnabled(!busy && saveReady);
        edit.setEnabled(!busy && saveReady);
        backup.setEnabled(!busy && saveReady);
        restore.setEnabled(!busy && backupReady);
        exportSave.setEnabled(!busy && saveReady);
        importSave.setEnabled(!busy);
    }

    private void setNetworkEnabled(boolean enabled) {
        if (localPlay == null) return;
        localPlay.setEnabled(enabled);
        onlinePlay.setEnabled(enabled);
        serverSetup.setEnabled(!busy && !importingData);
    }

    private void chooseDocument(int request, String type) {
        Intent intent = new Intent(request == EXPORT_SAVE ? Intent.ACTION_CREATE_DOCUMENT :
                Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType(type);
        if (request == EXPORT_SAVE) intent.putExtra(Intent.EXTRA_TITLE, "hleig-campaign-save.zip");
        startActivityForResult(intent, request);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (CampaignMigrationUi.onResult(this, request, result, data, () -> refresh(""))) return;
        if (request == CampaignAssistant.PLAY_REQUEST) {
            if (result == RESULT_OK) CampaignAssistant.resumeJump(this, data, this::launch);
            return;
        }
        if (result != RESULT_OK || data == null || data.getData() == null) return;
        Uri uri = data.getData();
        switch (request) {
            case IMPORT_GAME:
                importGameData(uri);
                break;
            case IMPORT_SAVE:
                CampaignMigrationUi.confirmImport(this, uri, () -> refresh(""));
                break;
            case EXPORT_SAVE:
                saveTask(getString(R.string.port_exported), store ->
                        store.exportSave(() -> getContentResolver().openOutputStream(uri, "wt")));
                break;
            default:
                break;
        }
    }

    private void importGameData(Uri uri) {
        if (importingData || busy) return;
        importingData = true;
        refresh("");
        Context app = getApplicationContext();
        worker.execute(() -> {
            String result = getString(R.string.port_installed);
            try (InputStream in = app.getContentResolver().openInputStream(uri)) {
                if (in == null) throw new IOException("Could not read the selected file.");
                GameDataPackage.installCampaign(app, in);
                Log.i(HostSafety.TAG, "Game data imported");
            } catch (IOException | SecurityException failure) {
                result = getString(R.string.port_import_error, failureText(failure, true));
                Log.w(HostSafety.TAG, "game_data_import_failed", failure);
            } finally {
                importingData = false;
            }
            String message = result;
            runOnUiThread(() -> {
                if (!isDestroyed()) {
                    refresh(message);
                    Toast.makeText(this, message, Toast.LENGTH_LONG).show();
                }
            });
        });
    }

    private InputStream openInput(Uri uri) throws IOException {
        InputStream input = getContentResolver().openInputStream(uri);
        if (input == null) throw new IOException("Could not read the selected file.");
        return input;
    }

    private void confirm(String title, String message, Runnable action) {
        new AlertDialog.Builder(this)
                .setTitle(title).setMessage(message)
                .setNegativeButton(getString(R.string.port_cancel), null)
                .setPositiveButton(getString(R.string.port_confirm), (dialog, which) -> action.run()).show();
    }

    private interface SaveTask { void run(CampaignSave store) throws IOException; }

    private void saveTask(String success, SaveTask task) {
        if (busy) return;
        busy = true;
        refresh(getString(R.string.port_working));
        worker.execute(() -> {
            String detail = success;
            try (CampaignSave.Lease lease = CampaignSave.lock(this)) {
                CampaignSave store = new CampaignSave(this);
                store.recover();
                task.run(store);
            } catch (IOException | SecurityException failure) {
                detail = getString(R.string.port_action_error, failureText(failure, false));
                Log.w(HostSafety.TAG, "launcher_operation_failed", failure);
            }
            String message = detail;
            runOnUiThread(() -> {
                if (!isDestroyed()) {
                    busy = false;
                    refresh(message);
                }
            });
        });
    }
}
