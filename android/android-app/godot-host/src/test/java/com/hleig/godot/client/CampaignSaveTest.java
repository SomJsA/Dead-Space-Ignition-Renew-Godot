package com.hleig.godot.client;

import static org.junit.Assert.assertArrayEquals;
import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertThrows;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;

import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;

public class CampaignSaveTest {
    @Rule public final TemporaryFolder temp = new TemporaryFolder();

    @Test public void validV1HeaderAndPayloadRoundTripWithoutChanges() throws IOException {
        byte[] data = payload();
        byte[] metadata = header();
        AtomicInteger closed = new AtomicInteger();
        ByteArrayOutputStream destination = new ByteArrayOutputStream() {
            @Override public void close() { closed.incrementAndGet(); }
        };

        CampaignSave.exportSave(data, metadata, () -> destination);

        assertEquals(1, closed.get());
        byte[][] files = CampaignSave.readArchive(new ByteArrayInputStream(destination.toByteArray()));
        assertArrayEquals(data, files[0]);
        assertArrayEquals(metadata, files[1]);
    }

    @Test public void invalidHeaderOrPayloadCannotTruncateExistingDocument() throws IOException {
        Path target = temp.newFile("existing-save.zip").toPath();
        byte[] existing = {7, 2, 9};
        Files.write(target, existing);
        AtomicInteger opens = new AtomicInteger();
        CampaignSave.ArchiveDestination destination = () -> {
            opens.incrementAndGet();
            return Files.newOutputStream(target);
        };

        byte[] badVersion = header();
        ByteBuffer.wrap(badVersion).putInt(0, 2);
        byte[] badType = header();
        ByteBuffer.wrap(badType).putInt(4, 2);
        byte[] badPayload = payload();
        badPayload[9] = 1;

        assertThrows(IOException.class, () -> CampaignSave.exportSave(payload(), badVersion, destination));
        assertThrows(IOException.class, () -> CampaignSave.exportSave(payload(), badType, destination));
        assertThrows(IOException.class, () ->
                CampaignSave.exportSave(payload(), Arrays.copyOf(header(), 327), destination));
        assertThrows(IOException.class, () -> CampaignSave.exportSave(badPayload, header(), destination));
        assertEquals(0, opens.get());
        assertArrayEquals(existing, Files.readAllBytes(target));
    }

    @Test public void legacyArchivesStillImportAndSameLengthBadHeaderIsRejected() throws IOException {
        byte[] data = payload();
        byte[] metadata = header();
        byte[][] files = CampaignSave.readArchive(new ByteArrayInputStream(legacyZip(data, metadata)));
        assertArrayEquals(data, files[0]);
        assertArrayEquals(metadata, files[1]);

        ByteBuffer.wrap(metadata).putInt(4, 2);
        byte[] invalid = legacyZip(data, metadata);
        assertThrows(IOException.class, () -> CampaignSave.readArchive(new ByteArrayInputStream(invalid)));
    }

    private static byte[] payload() {
        byte[] data = new byte[2048];
        ByteBuffer.wrap(data).putInt(0, 19 + 500).putInt(4, 19).putInt(12, 500);
        return data;
    }

    private static byte[] header() {
        byte[] metadata = new byte[328];
        ByteBuffer.wrap(metadata).putInt(0, 1).putInt(4, 1).putInt(12, 0x12345678);
        return metadata;
    }

    private static byte[] legacyZip(byte[] data, byte[] metadata) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(bytes)) {
            zip.putNextEntry(new ZipEntry("SaveGame.header"));
            zip.write(metadata);
            zip.closeEntry();
            zip.putNextEntry(new ZipEntry("vt3_save.bin"));
            zip.write(data);
            zip.closeEntry();
        }
        return bytes.toByteArray();
    }
}
