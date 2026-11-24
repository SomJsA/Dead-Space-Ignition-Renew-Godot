package com.hleig.xbox360;

import android.content.Context;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.file.Files;
import java.nio.file.StandardOpenOption;
import java.nio.file.StandardCopyOption;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;

/** Imports the portable data ZIP without exposing the app's save directory to it. */
public final class GameDataPackage {
    static final String ASSET_NAME = "hleig-data.zip";
    private static final String ROOT = "xbox360-preview-data-zh-cn-v3";
    private static final String MARKER = "hleig-zh-cn-v3";
    private static final long MAX_BYTES = 3L * 1024 * 1024 * 1024;
    private static final int MAX_ENTRIES = 4096;
    private static final String SAVE = "B13EBABEBABEBABE/58410A7B/00000001/SaveGame/vt3_save.bin";
    private static final String HEADER = "B13EBABEBABEBABE/58410A7B/Headers/00000001/SaveGame.header";

    private GameDataPackage() {}

    public static File root(Context context) {
        File localized = new File(context.getFilesDir(), ROOT);
        if (hasLocalizedTitle(localized, MARKER) || hasBundledAsset(context)) {
            return localized;
        }
        for (String revision : new String[] { "v2", "v1" }) {
            String marker = "hleig-zh-cn-" + revision;
            File previousChinese = new File(context.getFilesDir(), "xbox360-preview-data-zh-cn-" + revision);
            if (hasLocalizedTitle(previousChinese, marker)) {
                return previousChinese;
            }
        }
        File legacy = new File(context.getFilesDir(), "xbox360-preview-data-v1");
        return hasTitle(legacy) ? legacy : localized;
    }

    public static boolean isInstalled(Context context) {
        File imported = root(context);
        return ROOT.equals(imported.getName()) ? hasLocalizedTitle(imported, MARKER) : hasTitle(imported);
    }

    private static boolean hasTitle(File packageRoot) {
        return GameDataLocator.hasTitleExecutable(new File(packageRoot, GameDataLocator.TITLE_ROOT));
    }

    private static boolean hasLocalizedTitle(File packageRoot, String marker) {
        return hasTitle(packageRoot) && new File(packageRoot, GameDataLocator.TITLE_ROOT + "/" + marker).isFile();
    }

    public static synchronized void seedNewProfile(Context context) throws IOException {
        File user = UserDataPaths.userRoot(context);
        File seed = new File(root(context), "checkpoint");
        if (user.exists() || !isInstalled(context)
                || new File(seed, SAVE).length() != 2048 || new File(seed, HEADER).length() != 328) {
            return;
        }
        File stage = new File(context.getFilesDir(), ".preview-profile-staging");
        deleteTree(stage);
        Files.createDirectory(stage.toPath());
        try {
            for (String path : new String[] { SAVE, HEADER }) {
                File target = new File(stage, path);
                Files.createDirectories(target.getParentFile().toPath());
                Files.copy(new File(seed, path).toPath(), target.toPath());
            }
            if (!user.exists()) {
                Files.move(stage.toPath(), user.toPath(), StandardCopyOption.ATOMIC_MOVE);
            }
        } finally {
            deleteTree(stage);
        }
    }

    static boolean hasBundledAsset(Context context) {
        try {
            String[] files = context.getAssets().list("");
            return files != null && java.util.Arrays.asList(files).contains(ASSET_NAME);
        } catch (IOException missing) {
            return false;
        }
    }

    static synchronized void install(Context context, InputStream source) throws IOException {
        File target = new File(context.getFilesDir(), ROOT);
        if (hasLocalizedTitle(target, MARKER)) {
            return;
        }
        File stage = new File(context.getFilesDir(), "." + ROOT + "-staging");
        deleteTree(stage);
        Files.createDirectory(stage.toPath());
        try {
            unpack(source, stage);
            if (!hasLocalizedTitle(stage, MARKER)
                    || !new File(stage, GameDataLocator.TITLE_ROOT
                            + "/Resource/SumoTool/Frontend_EN.stz").isFile()
                    || !new File(stage, GameDataLocator.TITLE_ROOT
                            + "/scripts/FrontEndScripts.sbn").isFile()) {
                throw new IOException("Missing Xbox 360 title files");
            }
            Files.move(stage.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE);
        } finally {
            deleteTree(stage);
        }
    }

    private static void unpack(InputStream source, File stage) throws IOException {
        String stagePrefix = stage.getCanonicalPath() + File.separator;
        byte[] buffer = new byte[128 * 1024];
        long totalBytes = 0;
        int count = 0;
        try (ZipInputStream zip = new ZipInputStream(source)) {
            for (ZipEntry entry; (entry = zip.getNextEntry()) != null; zip.closeEntry()) {
                if (++count > MAX_ENTRIES) {
                    throw new IOException("Too many data entries");
                }
                String name = entry.getName();
                File target = new File(stage, name).getCanonicalFile();
                if (name.startsWith("/") || name.indexOf('\\') >= 0
                        || !target.getPath().startsWith(stagePrefix)) {
                    throw new IOException("Invalid data path: " + name);
                }
                if (entry.isDirectory()) {
                    Files.createDirectories(target.toPath());
                    continue;
                }
                Files.createDirectories(target.getParentFile().toPath());
                try (OutputStream output = Files.newOutputStream(target.toPath(),
                        StandardOpenOption.CREATE_NEW, StandardOpenOption.WRITE)) {
                    for (int size; (size = zip.read(buffer)) != -1;) {
                        totalBytes += size;
                        if (totalBytes > MAX_BYTES) {
                            throw new IOException("Data exceeds the extraction limit");
                        }
                        output.write(buffer, 0, size);
                    }
                }
            }
        }
    }

    private static void deleteTree(File root) throws IOException {
        File[] children = root.listFiles();
        if (children != null) {
            for (File child : children) {
                deleteTree(child);
            }
        }
        Files.deleteIfExists(root.toPath());
    }
}
