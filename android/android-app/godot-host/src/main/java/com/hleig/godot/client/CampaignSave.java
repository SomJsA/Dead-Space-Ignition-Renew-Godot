package com.hleig.godot.client;

import android.content.Context;
import android.util.AtomicFile;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.channels.FileLock;
import java.nio.channels.OverlappingFileLockException;
import java.util.Arrays;
import java.util.TreeSet;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import java.util.zip.ZipOutputStream;

final class CampaignSave {
    private static final String PROFILE = "B13EBABEBABEBABE/58410A7B/";
    private static final String PAYLOAD = "vt3_save.bin";
    private static final String HEADER = "SaveGame.header";
    private static final String PROFILE_SAVE = PROFILE + "00000001/SaveGame/" + PAYLOAD;
    private static final String PROFILE_HEADER = PROFILE + "Headers/00000001/" + HEADER;
    private static final int PAYLOAD_BYTES = 2048;
    private static final int HEADER_BYTES = 328;
    private static final int ROUTES = 0x1c;
    private static final int ROUTES_END = 0x1a0;
    private static final int CURRENT = 0x1ec;

    record Course(String node, String name, int key) {
        @Override public String toString() { return node + " · " + name; }
    }

    static final Course[] COURSES = {
        new Course("11", "Trace Route · Hack_1_1", 0x92b38a50),
        new Course("12", "System Override · Hack_1_2", 0x412faf0d),
        new Course("13", "Hardware Crack · Hack_1_3", 0x29670585),
        new Course("14a", "Hardware Crack · Hack_1_5", 0x1dd6677f),
        new Course("14b", "Trace Route · Hack_1_4", 0x8c1f8b44),
        new Course("2A1", "Hardware Crack · Hack_2A_1", 0x244a8fad),
        new Course("2A2", "Trace Route · Hack_2A_2", 0x4ce2c930),
        new Course("2A3", "System Override · Hack_2A_3", 0xad40e8e2),
        new Course("2A4", "Hardware Crack · Hack_2A_4", 0xcc1e4ffe),
        new Course("2B1", "System Override · Hack_2B_1", 0x2af407b5),
        new Course("2B2", "Hardware Crack · Hack_2B_2", 0xcf5eae70),
        new Course("2B3A", "Trace Route · Hack_2B_3A", 0xbefb5cae),
        new Course("2B3B", "System Override · Hack_2B_3B", 0xc0223251),
        new Course("3A1", "Hardware Crack · Hack_3A_3A", 0x0d1c9c08),
        new Course("3A3B", "Trace Route · Hack_3A_3B", 0x8971383e),
        new Course("3A3c", "System Override · Hack_3A_3C", 0x6a670cac),
        new Course("3A2", "Hardware Crack · Hack_3A_5", 0xc843049b),
        new Course("3B1", "Trace Route · Hack_3B_1", 0xfefe826a),
        new Course("3B2", "System Override · Hack_3B_2", 0x973f7a7f),
        new Course("3B3", "Hardware Crack · Hack_3B_3", 0x893e3b87),
        new Course("3B4", "Trace Route · Hack_3B_5", 0x492bd7a4),
        new Course("3C1", "Hardware Crack · Hack_3C_1", 0xc6f0c73d),
        new Course("3C2", "System Override · Hack_3C_2", 0x32cbff3b),
        new Course("3C3", "Trace Route · Hack_3C_3", 0x1f8e9a0a),
        new Course("3C4", "System Override · Hack_3C_4", 0x64b07ce5),
        new Course("3D1", "System Override · Hack_3D_1", 0xbe94e41a),
        new Course("3D2", "Hardware Crack · Hack_3D_4A", 0x337e64d9),
        new Course("3D4B", "Trace Route · Hack_3D_4B", 0x9dccf188),
        new Course("3D4C", "System Override · Hack_3D_4C", 0x92070e08),
        new Course("41", "Trace Route · Hack_4_1A", 0x1d516653),
        new Course("41B", "System Override · Hack_4_1B", 0xa15738e1),
        new Course("41C", "Hardware Crack · Hack_4_1C", 0x467d6af6),
        new Course("41D", "Trace Route · Hack_4_1D", 0x1af65970),
    };

    private final File payload;
    private final File header;
    private final AtomicFile backup;
    private final AtomicFile damagedBeforeRestore;
    private final AtomicFile restorePending;

    CampaignSave(Context context) {
        File files = context.getFilesDir();
        File user = new File(files, "user");
        payload = new File(user, PROFILE_SAVE);
        header = new File(user, PROFILE_HEADER);
        backup = new AtomicFile(new File(files, "campaign-save-backup.zip"));
        damagedBeforeRestore = new AtomicFile(new File(files, "campaign-save-damaged-before-restore.zip"));
        restorePending = new AtomicFile(new File(files, "campaign-save-restore.zip"));
    }

    static final class Lease implements AutoCloseable {
        private final RandomAccessFile file;
        private final FileLock lock;

        Lease(RandomAccessFile file, FileLock lock) {
            this.file = file;
            this.lock = lock;
        }

        @Override public void close() throws IOException {
            try {
                lock.release();
            } finally {
                file.close();
            }
        }
    }

    static Lease lock(Context context) throws IOException {
        RandomAccessFile file = new RandomAccessFile(
                new File(context.getFilesDir(), ".hleig-campaign.lock"), "rw");
        try {
            FileLock lock = file.getChannel().tryLock();
            if (lock != null) return new Lease(file, lock);
        } catch (OverlappingFileLockException ignored) {
            // Another worker in this process owns the save.
        } catch (IOException failure) {
            file.close();
            throw failure;
        }
        file.close();
        throw new IOException("Close the game before editing your save.");
    }

    boolean hasSave() { return payload.isFile(); }
    boolean hasBackup() { return backup.getBaseFile().isFile(); }

    String current() throws IOException {
        int key = validate(readFile(payload, PAYLOAD_BYTES)).getInt(CURRENT);
        for (Course course : COURSES) if (course.key() == key) return course.toString();
        return String.format(java.util.Locale.ROOT, "0x%08x", key);
    }

    void select(Course course) throws IOException {
        byte[] data = readFile(payload, PAYLOAD_BYTES);
        byte[] metadata = readFile(header, HEADER_BYTES);
        byte[] edited = select(data, course);
        writeArchive(backup, data, metadata);
        writeAtomic(new AtomicFile(payload), output -> output.write(edited));
    }

    static byte[] select(byte[] data, Course course) throws IOException {
        byte[] edited = data.clone();
        ByteBuffer words = validate(edited);
        TreeSet<Integer> routes = new TreeSet<>(Integer::compareUnsigned);
        for (int offset = ROUTES; offset < ROUTES_END; offset += Integer.BYTES) {
            int key = words.getInt(offset);
            if (key == 0) break;
            routes.add(key);
        }
        routes.add(course.key());
        if (routes.size() >= (ROUTES_END - ROUTES) / Integer.BYTES) {
            throw new IOException("The save has no space for another route.");
        }
        int offset = ROUTES;
        for (int route : routes) {
            words.putInt(offset, route);
            offset += Integer.BYTES;
        }
        words.putInt(offset, 0);
        words.putInt(CURRENT, course.key());
        words.putInt(0, checksum(words));
        return edited;
    }

    void createBackup() throws IOException {
        writeArchive(backup, readFile(payload, PAYLOAD_BYTES), readFile(header, HEADER_BYTES));
    }

    interface ArchiveDestination { OutputStream open() throws IOException; }

    void exportSave(ArchiveDestination destination) throws IOException {
        exportSave(readFile(payload, PAYLOAD_BYTES), readFile(header, HEADER_BYTES), destination);
    }

    static void exportSave(byte[] data, byte[] metadata, ArchiveDestination destination) throws IOException {
        // Opening a document for writing may truncate it even if validation fails later.
        byte[] archive = encodeArchive(data, metadata);
        try (OutputStream output = destination.open()) {
            if (output == null) throw new IOException("Could not write to the selected file.");
            output.write(archive);
        }
    }

    void restoreBackup() throws IOException {
        try (InputStream input = backup.openRead()) {
            restore(input, false);
        }
    }

    void restore(InputStream input, boolean backUpCurrent) throws IOException {
        byte[][] files = readArchive(input);
        if (backUpCurrent && hasSave()) backUpBeforeRestore();
        writeArchive(restorePending, files[0], files[1]);
        recover();
    }

    private void backUpBeforeRestore() throws IOException {
        byte[] data = readFile(payload, PAYLOAD_BYTES);
        byte[] metadata = readFile(header, HEADER_BYTES);
        if (isSupportedHeader(metadata)) {
            writeArchive(backup, data, metadata);
            return;
        }

        // Preserve the damaged pair without replacing the last importable backup.
        validate(data);
        byte[] archive = encodePair(data, metadata);
        writeAtomic(damagedBeforeRestore, output -> output.write(archive));
        try (InputStream stored = damagedBeforeRestore.openRead()) {
            if (!Arrays.equals(archive, readBytes(stored, archive.length))) {
                throw new IOException("Could not preserve the damaged save before importing.");
            }
        }
    }

    void recover() throws IOException {
        if (!restorePending.getBaseFile().exists() &&
                !new File(restorePending.getBaseFile() + ".bak").exists()) return;
        byte[][] files;
        try (InputStream input = restorePending.openRead()) {
            files = readArchive(input);
        }
        writeAtomic(new AtomicFile(header), output -> output.write(files[1]));
        writeAtomic(new AtomicFile(payload), output -> output.write(files[0]));
        restorePending.delete();
    }

    private static ByteBuffer validate(byte[] data) throws IOException {
        if (data.length != PAYLOAD_BYTES) throw new IOException("The original save file must be 2,048 bytes.");
        ByteBuffer words = ByteBuffer.wrap(data).order(ByteOrder.BIG_ENDIAN);
        if (words.getInt(4) != 19 || words.getInt(12) != 500 || checksum(words) != words.getInt(0)) {
            throw new IOException("The save version or checksum does not match.");
        }
        int previous = 0;
        for (int offset = ROUTES; offset < ROUTES_END; offset += Integer.BYTES) {
            int key = words.getInt(offset);
            if (key == 0) return words;
            if (Integer.compareUnsigned(previous, key) >= 0) break;
            previous = key;
        }
        throw new IOException("The route list in the save is damaged.");
    }

    private static int checksum(ByteBuffer words) {
        int sum = 0;
        int end = 16 + words.getInt(12);
        for (int offset = 4; offset < end; offset += Integer.BYTES) sum += words.getInt(offset);
        return sum;
    }

    private static byte[] readFile(File file, int expected) throws IOException {
        try (InputStream input = new AtomicFile(file).openRead()) {
            return readBytes(input, expected);
        }
    }

    private static byte[] readBytes(InputStream input, int expected) throws IOException {
        byte[] bytes = new byte[expected];
        int filled = 0;
        while (filled < expected) {
            int count = input.read(bytes, filled, expected - filled);
            if (count < 0) break;
            filled += count;
        }
        if (filled != expected || input.read() != -1) throw new IOException("The save file size does not match.");
        return bytes;
    }

    static byte[][] readArchive(InputStream input) throws IOException {
        byte[] data = null;
        byte[] metadata = null;
        try (ZipInputStream zip = new ZipInputStream(input)) {
            for (ZipEntry entry; (entry = zip.getNextEntry()) != null; zip.closeEntry()) {
                String name = entry.getName();
                if (name.equals(PAYLOAD) && data == null && !entry.isDirectory()) {
                    data = readBytes(zip, PAYLOAD_BYTES);
                } else if (name.equals(HEADER) && metadata == null && !entry.isDirectory()) {
                    metadata = readBytes(zip, HEADER_BYTES);
                } else {
                    throw new IOException("The ZIP must contain one original save and one container header.");
                }
            }
        }
        if (data == null || metadata == null) throw new IOException("A required file is missing from the save ZIP.");
        validateArchive(data, metadata);
        return new byte[][] {data, metadata};
    }

    private static void validateArchive(byte[] data, byte[] metadata) throws IOException {
        validate(data);
        if (metadata.length != HEADER_BYTES) {
            throw new IOException("The original save container header must be 328 bytes.");
        }
        if (!isSupportedHeader(metadata)) {
            throw new IOException("The save container header has an incompatible version or content type.");
        }
    }

    private static boolean isSupportedHeader(byte[] metadata) {
        ByteBuffer container = ByteBuffer.wrap(metadata).order(ByteOrder.BIG_ENDIAN);
        return container.getInt(0) == 1 && container.getInt(4) == 1;
    }

    private static void writeArchive(AtomicFile file, byte[] data, byte[] metadata) throws IOException {
        byte[] archive = encodeArchive(data, metadata);
        writeAtomic(file, output -> output.write(archive));
    }

    private static byte[] encodeArchive(byte[] data, byte[] metadata) throws IOException {
        validateArchive(data, metadata);
        return encodePair(data, metadata);
    }

    private static byte[] encodePair(byte[] data, byte[] metadata) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream(PAYLOAD_BYTES + HEADER_BYTES);
        try (ZipOutputStream zip = new ZipOutputStream(output)) {
            zip.putNextEntry(new ZipEntry(PAYLOAD));
            zip.write(data);
            zip.closeEntry();
            zip.putNextEntry(new ZipEntry(HEADER));
            zip.write(metadata);
            zip.closeEntry();
        }
        return output.toByteArray();
    }

    private interface Writer { void write(OutputStream output) throws IOException; }

    private static void writeAtomic(AtomicFile file, Writer writer) throws IOException {
        FileOutputStream output = file.startWrite();
        try {
            writer.write(output);
            output.getFD().sync();
            file.finishWrite(output);
        } catch (IOException | RuntimeException failure) {
            file.failWrite(output);
            throw failure;
        }
        if (!file.getBaseFile().isFile()) throw new IOException("Could not write the save.");
    }
}
