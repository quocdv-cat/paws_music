package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class YouTubeLoginActivityHelperTest {
    @Test
    fun isAllowedLoginHostAcceptsAllowlistedAndRegionalGoogleAuthHosts() {
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("accounts.google.com"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("MUSIC.YOUTUBE.COM"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("accounts.youtube.com"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("gds.google.com"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("www.google.com"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("accounts.google.com.vn"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("www.google.com.vn"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("accounts.google.co.uk"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("evil-youtube.com"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("music.youtube.com.evil.org"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("accounts.google.com.evil.org"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("accounts.google.evil.com"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("evil.accounts.google.com"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost(null))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("   "))
    }

    @Test
    fun hasRequiredAuthCookiesDetectsNonEmptySessionTokens() {
        assertTrue(YouTubeLoginActivity.hasRequiredAuthCookies("VISITOR_INFO1_LIVE=x; SAPISID=abc123"))
        assertTrue(YouTubeLoginActivity.hasRequiredAuthCookies("__Secure-3PAPISID=xyz"))
        assertTrue(YouTubeLoginActivity.hasRequiredAuthCookies("__Secure-1PAPISID=tok"))
        assertFalse(YouTubeLoginActivity.hasRequiredAuthCookies("SAPISID=; YSC=123"))
        assertFalse(YouTubeLoginActivity.hasRequiredAuthCookies("PREF=tz=UTC; YSC=123"))
        assertFalse(YouTubeLoginActivity.hasRequiredAuthCookies(""))
        assertFalse(YouTubeLoginActivity.hasRequiredAuthCookies(null))
    }

    @Test
    fun mergeCookieHeadersPrefersPrimaryAndSkipsEmptyValues() {
        val merged = YouTubeLoginActivity.mergeCookieHeaders(
            "SAPISID=primary_sapi; PREF=tz=UTC; EMPTY=",
            "SAPISID=secondary_sapi; __Secure-3PAPISID=sec_3p; YSC=abc"
        )
        assertEquals(
            "SAPISID=primary_sapi; PREF=tz=UTC; __Secure-3PAPISID=sec_3p; YSC=abc",
            merged
        )
        assertEquals(
            "SID=s1",
            YouTubeLoginActivity.mergeCookieHeaders(null, "SID=s1")
        )
        assertEquals("", YouTubeLoginActivity.mergeCookieHeaders("", "  "))
    }

    @Test
    fun normalizeAuthUserAcceptsNumericSessionIndexAndFallsBackToZero() {
        assertEquals("0", YouTubeLoginActivity.normalizeAuthUser("0"))
        assertEquals("2", YouTubeLoginActivity.normalizeAuthUser(" 2 "))
        assertEquals("12", YouTubeLoginActivity.normalizeAuthUser("12"))
        assertEquals("0", YouTubeLoginActivity.normalizeAuthUser(""))
        assertEquals("0", YouTubeLoginActivity.normalizeAuthUser("   "))
        assertEquals("0", YouTubeLoginActivity.normalizeAuthUser(null))
        assertEquals("0", YouTubeLoginActivity.normalizeAuthUser("abc"))
        assertEquals("0", YouTubeLoginActivity.normalizeAuthUser("-1"))
    }
}
