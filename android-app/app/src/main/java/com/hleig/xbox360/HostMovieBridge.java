package com.hleig.xbox360;

import android.graphics.Color;
import android.graphics.SurfaceTexture;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.Log;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.RelativeLayout;
import android.widget.TextView;
import java.io.File;
import org.libsdl.app.SDLActivity;

/** Host playback for pre-rendered Bink movies converted to MP4. */
public final class HostMovieBridge {
    private static final String TAG = "HLEIG-HOSTMOVIE";
    private static final int STATE_IDLE = 0;
    private static final int STATE_PLAYING = 1;
    private static final int STATE_FINISHED = 2;
    private static final int STATE_ERROR = -1;

    private static final Object LOCK = new Object();
    private static final Handler MAIN_HANDLER = new Handler(Looper.getMainLooper());

    private static volatile DeadSpaceIgnitionActivity activity;
    private static TextureView movieView;
    private static TextView subtitleView;
    private static MediaPlayer mediaPlayer;
    private static Surface movieSurface;
    private static SurfaceTexture movieSurfaceTexture;
    private static SubtitleTrack subtitleTrack;
    private static Runnable subtitleTicker;
    private static volatile int state = STATE_IDLE;
    private static int generation;
    private static volatile boolean hostMovieEnabled;
    private static volatile boolean subtitlesEnabled;
    private static volatile String subtitleLanguage = LauncherPreferences.LANGUAGE_SYSTEM;
    private static volatile String deviceLanguageTag = "";

    private HostMovieBridge() {}

    static void attach(DeadSpaceIgnitionActivity owner) {
        activity = owner;
    }

    static void configure(
            boolean enableHostMovie,
            boolean enableSubtitles,
            String languageTag,
            String capturedDeviceLanguageTag) {
        hostMovieEnabled = enableHostMovie;
        subtitlesEnabled = enableSubtitles;
        subtitleLanguage = languageTag;
        deviceLanguageTag = capturedDeviceLanguageTag;
    }

    public static boolean isHostMovieEnabled() {
        return hostMovieEnabled;
    }

    public static int getStateForNative() {
        return state;
    }

    static void detach(DeadSpaceIgnitionActivity owner) {
        if (activity != owner) {
            return;
        }
        synchronized (LOCK) {
            generation++;
            state = STATE_ERROR;
            LOCK.notifyAll();
        }
        MAIN_HANDLER.post(HostMovieBridge::releasePlayer);
        activity = null;
    }

    static void stop() {
        synchronized (LOCK) {
            generation++;
            state = STATE_ERROR;
            LOCK.notifyAll();
        }
        MAIN_HANDLER.post(HostMovieBridge::releasePlayer);
    }

    public static boolean start(String movieName) {
        DeadSpaceIgnitionActivity owner = activity;
        if (owner == null) {
            return false;
        }
        if (HostMoviePolicy.requiresGuestCompositing(movieName)) {
            Log.i(TAG, "Guest compositing required for background movie: "
                    + movieName);
            return false;
        }
        String baseName = movieBaseName(movieName) + ".mp4";
        File movie = findMovieFile(owner, baseName);
        if (movie == null) {
            Log.w(TAG, "Host movie not staged: " + baseName);
            return false;
        }

        final int token;
        synchronized (LOCK) {
            token = ++generation;
            state = STATE_PLAYING;
        }
        Log.i(TAG, "Staging " + movie + " token=" + token);
        MAIN_HANDLER.post(() -> play(owner, movie, token));
        return true;
    }

    public static boolean startAndWait(String movieName) {
        if (!start(movieName)) {
            return false;
        }
        synchronized (LOCK) {
            long deadline = System.currentTimeMillis() + 120_000;
            while (state == STATE_PLAYING) {
                long remaining = deadline - System.currentTimeMillis();
                if (remaining <= 0) {
                    state = STATE_ERROR;
                    break;
                }
                try {
                    LOCK.wait(remaining);
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                    state = STATE_ERROR;
                    break;
                }
            }
            return state == STATE_FINISHED;
        }
    }

    private static String movieBaseName(String movieName) {
        String normalized = movieName.replace('\\', '/');
        int slash = normalized.lastIndexOf('/');
        if (slash >= 0) {
            normalized = normalized.substring(slash + 1);
        }
        int dot = normalized.lastIndexOf('.');
        return dot > 0 ? normalized.substring(0, dot) : normalized;
    }

    private static File findMovieFile(DeadSpaceIgnitionActivity owner, String name) {
        File bundledMovies = new File(GameDataPackage.root(owner), "host_movies");
        File bundled = new File(bundledMovies, name);
        if (bundled.isFile()) {
            return bundled;
        }
        File[] matches = bundledMovies.listFiles(
                (directory, filename) -> filename.equalsIgnoreCase(name));
        if (matches != null && matches.length == 1 && matches[0].isFile()) {
            return matches[0];
        }
        File externalBase = owner.getExternalFilesDir(null);
        if (externalBase != null) {
            File external = new File(new File(externalBase, "host_movies"), name);
            if (external.isFile()) {
                return external;
            }
        }
        File privateMovie = new File(new File(owner.getFilesDir(), "host_movies"), name);
        return privateMovie.isFile() ? privateMovie : null;
    }

    private static void play(DeadSpaceIgnitionActivity owner, File movie, int token) {
        synchronized (LOCK) {
            if (token != generation) {
                return;
            }
        }
        RelativeLayout root = (RelativeLayout) SDLActivity.getContentView();
        if (root == null) {
            finish(token, STATE_ERROR, "No SDL content view");
            return;
        }

        releasePlayer();
        TextureView view = new TextureView(owner);
        view.setOpaque(true);
        view.setFocusable(true);
        view.setFocusableInTouchMode(true);
        view.setOnTouchListener((unused, event) -> {
            if (event.getAction() == MotionEvent.ACTION_UP) {
                finish(token, STATE_FINISHED, "touch skip");
            }
            return true;
        });
        view.setOnKeyListener((unused, keyCode, event) -> {
            if (event.getAction() != KeyEvent.ACTION_DOWN) {
                return false;
            }
            if (keyCode == KeyEvent.KEYCODE_BUTTON_A
                    || keyCode == KeyEvent.KEYCODE_DPAD_CENTER
                    || keyCode == KeyEvent.KEYCODE_ENTER
                    || keyCode == KeyEvent.KEYCODE_SPACE) {
                finish(token, STATE_FINISHED, "key skip");
                return true;
            }
            return false;
        });
        root.addView(view, new RelativeLayout.LayoutParams(
                RelativeLayout.LayoutParams.MATCH_PARENT,
                RelativeLayout.LayoutParams.MATCH_PARENT));
        movieView = view;

        TextView subtitles = new TextView(owner);
        subtitles.setTextColor(Color.WHITE);
        subtitles.setTextSize(18);
        File storyFont = new File(GameDataPackage.root(owner),
                "fonts/SweiShearSansCJKsc-Regular-story.ttf");
        if (storyFont.isFile()) {
            try {
                subtitles.setTypeface(android.graphics.Typeface.createFromFile(storyFont));
            } catch (RuntimeException error) {
                Log.w(TAG, "Cannot load story font", error);
            }
        }
        subtitles.setGravity(android.view.Gravity.CENTER);
        subtitles.setPadding(dp(owner, 16), dp(owner, 8), dp(owner, 16), dp(owner, 8));
        subtitles.setBackgroundColor(Color.argb(180, 0, 0, 0));
        subtitles.setVisibility(View.GONE);
        subtitles.setClickable(false);
        RelativeLayout.LayoutParams subtitleLayout = new RelativeLayout.LayoutParams(
                RelativeLayout.LayoutParams.MATCH_PARENT,
                RelativeLayout.LayoutParams.WRAP_CONTENT);
        subtitleLayout.addRule(RelativeLayout.ALIGN_PARENT_BOTTOM);
        subtitleLayout.setMargins(dp(owner, 42), 0, dp(owner, 42), dp(owner, 28));
        root.addView(subtitles, subtitleLayout);
        subtitleView = subtitles;
        subtitles.bringToFront();
        view.requestFocus();

        view.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
            @Override
            public void onSurfaceTextureAvailable(
                    SurfaceTexture texture, int width, int height) {
                movieSurfaceTexture = texture;
                movieSurface = new Surface(texture);
                preparePlayer(owner, movie, token, movieSurface);
            }

            @Override
            public void onSurfaceTextureSizeChanged(
                    SurfaceTexture texture, int width, int height) {}

            @Override
            public boolean onSurfaceTextureDestroyed(SurfaceTexture texture) {
                releaseSurface();
                return true;
            }

            @Override
            public void onSurfaceTextureUpdated(SurfaceTexture texture) {}
        });
    }

    private static void preparePlayer(
            DeadSpaceIgnitionActivity owner,
            File movie,
            int token,
            Surface surface) {
        synchronized (LOCK) {
            if (token != generation || state != STATE_PLAYING) {
                return;
            }
        }
        try {
            MediaPlayer player = new MediaPlayer();
            player.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build());
            player.setDataSource(movie.getAbsolutePath());
            player.setSurface(surface);
            player.setVideoScalingMode(MediaPlayer.VIDEO_SCALING_MODE_SCALE_TO_FIT);
            if (subtitlesEnabled) {
                subtitleTrack = SubtitleTrack.load(
                        movie, subtitleLanguage, deviceLanguageTag);
                Log.i(TAG, "Subtitle track="
                        + (subtitleTrack == null ? "missing" : "loaded")
                        + " language=" + subtitleLanguage);
            } else {
                subtitleTrack = null;
            }
            player.setOnPreparedListener(prepared -> {
                synchronized (LOCK) {
                    if (token != generation || state != STATE_PLAYING) {
                        return;
                    }
                }
                prepared.start();
                Log.i(TAG, "Playing token=" + token + " duration=" + prepared.getDuration());
                startSubtitleTicker(token, prepared);
            });
            player.setOnCompletionListener(completed ->
                    finish(token, STATE_FINISHED, "completed"));
            player.setOnErrorListener((failed, what, extra) -> {
                Log.e(TAG, "MediaPlayer error what=" + what + " extra=" + extra);
                finish(token, STATE_ERROR, "media error");
                return true;
            });
            mediaPlayer = player;
            player.prepareAsync();
        } catch (Exception error) {
            Log.e(TAG, "MediaPlayer setup failed", error);
            finish(token, STATE_ERROR, error.toString());
        }
    }

    private static void finish(int token, int finalState, String reason) {
        synchronized (LOCK) {
            if (token != generation) {
                return;
            }
            state = finalState;
            LOCK.notifyAll();
        }
        Log.i(TAG, "Finished state=" + finalState + " reason=" + reason);
        MAIN_HANDLER.post(HostMovieBridge::releasePlayer);
    }

    private static void releasePlayer() {
        stopSubtitleTicker();
        MediaPlayer player = mediaPlayer;
        mediaPlayer = null;
        if (player != null) {
            try {
                player.stop();
            } catch (Exception ignored) {
            }
            player.reset();
            player.release();
        }
        releaseSurface();
        TextView subtitles = subtitleView;
        subtitleView = null;
        if (subtitles != null) {
            ViewGroup parent = (ViewGroup) subtitles.getParent();
            if (parent != null) {
                parent.removeView(subtitles);
            }
        }
        TextureView view = movieView;
        movieView = null;
        if (view != null) {
            RelativeLayout root = (RelativeLayout) SDLActivity.getContentView();
            if (root != null) {
                root.removeView(view);
                root.requestFocus();
            }
        }
    }

    private static void startSubtitleTicker(int token, MediaPlayer player) {
        stopSubtitleTicker();
        if (subtitleTrack == null || subtitleView == null) {
            return;
        }
        TextView view = subtitleView;
        subtitleTicker = new Runnable() {
            private String visibleText;

            @Override
            public void run() {
                synchronized (LOCK) {
                    if (token != generation || state != STATE_PLAYING) {
                        return;
                    }
                }
                String text = subtitleTrack.textAt(player.getCurrentPosition());
                if (TextUtils.isEmpty(text)) {
                    text = null;
                }
                if (!TextUtils.equals(visibleText, text)) {
                    boolean wasVisible = visibleText != null;
                    visibleText = text;
                    if (text != null) {
                        view.setText(text);
                        if (!wasVisible) {
                            view.setVisibility(View.VISIBLE);
                        }
                    } else {
                        view.setVisibility(View.GONE);
                    }
                }
                MAIN_HANDLER.postDelayed(this, 100);
            }
        };
        MAIN_HANDLER.post(subtitleTicker);
    }

    private static void stopSubtitleTicker() {
        if (subtitleTicker != null) {
            MAIN_HANDLER.removeCallbacks(subtitleTicker);
            subtitleTicker = null;
        }
        if (subtitleView != null) {
            subtitleView.setVisibility(View.GONE);
        }
    }

    private static void releaseSurface() {
        if (movieSurface != null) {
            movieSurface.release();
            movieSurface = null;
        }
        if (movieSurfaceTexture != null) {
            movieSurfaceTexture.release();
            movieSurfaceTexture = null;
        }
    }

    private static int dp(DeadSpaceIgnitionActivity owner, int value) {
        return Math.round(value * owner.getResources().getDisplayMetrics().density);
    }
}
