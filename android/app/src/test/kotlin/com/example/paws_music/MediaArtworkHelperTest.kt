package com.example.paws_music

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.FileNotFoundException

class MediaArtworkHelperTest {
    @Test
    fun isContentUriRecognizesValidContentSchemeOnly() {
        assertTrue(MediaArtworkHelper.isContentUri("content://media/external/audio/albumart/12"))
        assertTrue(MediaArtworkHelper.isContentUri("  CONTENT://media/external/audio/media/5/albumart "))
        assertFalse(MediaArtworkHelper.isContentUri(null))
        assertFalse(MediaArtworkHelper.isContentUri(""))
        assertFalse(MediaArtworkHelper.isContentUri("   "))
        assertFalse(MediaArtworkHelper.isContentUri("file:///storage/emulated/0/cover.jpg"))
        assertFalse(MediaArtworkHelper.isContentUri("https://example.com/art.png"))
    }

    @Test
    fun canOpenContentUriHandlesReadableMissingAndThrowingCases() {
        assertTrue(
            MediaArtworkHelper.canOpenContentUri("content://media/external/audio/albumart/99") { true }
        )
        assertFalse(
            MediaArtworkHelper.canOpenContentUri("content://media/external/audio/albumart/99") { false }
        )
        assertFalse(
            MediaArtworkHelper.canOpenContentUri("content://media/external/audio/albumart/99") {
                throw FileNotFoundException("No album art")
            }
        )
        assertFalse(
            MediaArtworkHelper.canOpenContentUri("content://media/external/audio/albumart/99") {
                throw SecurityException("Permission denied")
            }
        )
        assertFalse(
            MediaArtworkHelper.canOpenContentUri("/storage/emulated/0/Music/cover.jpg") { true }
        )
    }
}
