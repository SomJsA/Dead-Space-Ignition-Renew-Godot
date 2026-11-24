package com.hleig.xbox360;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertThrows;

import org.junit.Test;

public class LeaderboardSettingsTest {
    @Test
    public void internationalDecimalDigitsAndLeadingZerosKeepTheSameCode() {
        String digits = LeaderboardSettings.normalizeCode("０١2٣４5６7８");
        assertEquals("012345678", digits);
        assertEquals("012***678", LeaderboardSettings.maskCode(digits));
        assertEquals("***", LeaderboardSettings.maskCode("000123"));
        assertThrows(IllegalArgumentException.class, () -> LeaderboardSettings.normalizeCode("12.3"));
    }

    @Test
    public void customServerAcceptsOnlyAnHttpOrigin() {
        assertEquals("https://example.test", LeaderboardSettings.normalizeOrigin("HTTPS://Example.Test:443/"));
        assertEquals("http://[::1]:8787", LeaderboardSettings.normalizeOrigin("http://[::1]:8787"));
        assertThrows(IllegalArgumentException.class, () ->
                LeaderboardSettings.normalizeOrigin("https://test:secret@example.test"));
        assertThrows(IllegalArgumentException.class, () ->
                LeaderboardSettings.normalizeOrigin("https://example.test/v2"));
    }
}
