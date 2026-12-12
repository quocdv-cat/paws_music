package com.example.paws_music

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class YouTubeLoginActivityHelperTest {
    @Test
    fun isAllowedLoginHostAcceptsExactAllowlistedHostsOnly() {
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("accounts.google.com"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("MUSIC.YOUTUBE.COM"))
        assertTrue(YouTubeLoginActivity.isAllowedLoginHost("accounts.youtube.com"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("evil-youtube.com"))
        assertFalse(YouTubeLoginActivity.isAllowedLoginHost("music.youtube.com.evil.org"))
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
}
