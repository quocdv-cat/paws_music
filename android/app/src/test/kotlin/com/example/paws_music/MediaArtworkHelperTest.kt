package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files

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

    @Test
    fun computeSampleSizeAndTargetDimensionsDownscaleProportionally() {
        assertEquals(1, MediaArtworkHelper.computeSampleSize(400, 400, 512))
        assertEquals(2, MediaArtworkHelper.computeSampleSize(2000, 1500, 512))
        assertEquals(Pair(512, 256), MediaArtworkHelper.computeTargetDimensions(1024, 512, 512))
        assertEquals(Pair(300, 200), MediaArtworkHelper.computeTargetDimensions(300, 200, 512))
    }

    @Test
    fun cacheFileNameForIsDeterministicAndUniquePerSize() {
        val a = MediaArtworkHelper.cacheFileNameFor("content://media/external/audio/media/10", 512)
        val b = MediaArtworkHelper.cacheFileNameFor("content://media/external/audio/media/10", 512)
        val c = MediaArtworkHelper.cacheFileNameFor("content://media/external/audio/media/10", 256)
        assertEquals(a, b)
        assertTrue(a.endsWith(".jpg"))
        assertNotEquals(a, c)
    }

    @Test
    fun pruneCacheDirectoryRemovesTmpAndEnforcesCountAndByteCaps() {
        val dir = Files.createTempDirectory("media_artwork_cache_test").toFile()
        try {
            val tmp = File(dir, "stale.tmp").apply { writeBytes(ByteArray(32)) }
            val old1 = File(dir, "1.jpg").apply {
                writeBytes(ByteArray(120))
                setLastModified(1000L)
            }
            val mid2 = File(dir, "2.jpg").apply {
                writeBytes(ByteArray(120))
                setLastModified(2000L)
            }
            val new3 = File(dir, "3.jpg").apply {
                writeBytes(ByteArray(120))
                setLastModified(3000L)
            }

            MediaArtworkHelper.pruneCacheDirectory(dir, maxFiles = 2, maxBytes = 250L)

            assertFalse(tmp.exists())
            assertFalse(old1.exists())
            assertTrue(mid2.exists())
            assertTrue(new3.exists())
        } finally {
            dir.deleteRecursively()
        }
    }
}
