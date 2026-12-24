package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class MainActivityMediaStoreTest {
    @Test
    fun materialYouSeedGuardRequiresApi31OrHigher() {
        assertFalse(MediaStoreTrackHelper.shouldUseMaterialYouSeed(26))
        assertFalse(MediaStoreTrackHelper.shouldUseMaterialYouSeed(29))
        assertFalse(MediaStoreTrackHelper.shouldUseMaterialYouSeed(30))
        assertTrue(MediaStoreTrackHelper.shouldUseMaterialYouSeed(31))
        assertTrue(MediaStoreTrackHelper.shouldUseMaterialYouSeed(34))
        assertTrue(MediaStoreTrackHelper.shouldUseMaterialYouSeed(37))
    }

    @Test
    fun api30AndIsPendingColumnGuardsMatchAndroidVersions() {
        assertFalse(MediaStoreTrackHelper.shouldIncludeIsPendingColumn(28))
        assertTrue(MediaStoreTrackHelper.shouldIncludeIsPendingColumn(29))
        assertTrue(MediaStoreTrackHelper.shouldIncludeIsPendingColumn(37))

        assertFalse(MediaStoreTrackHelper.shouldIncludeApi30MediaColumns(29))
        assertTrue(MediaStoreTrackHelper.shouldIncludeApi30MediaColumns(30))
        assertTrue(MediaStoreTrackHelper.shouldIncludeApi30MediaColumns(37))
    }

    @Test
    fun buildAlbumArtUriHandlesPositiveAndNonPositiveAlbumIds() {
        assertEquals(
            "content://media/external/audio/albumart/42",
            MediaStoreTrackHelper.buildAlbumArtUri(42L)
        )
        assertNull(MediaStoreTrackHelper.buildAlbumArtUri(0L))
        assertNull(MediaStoreTrackHelper.buildAlbumArtUri(-5L))
    }

    @Test
    fun shouldSkipPseudoAudioVideoPathFiltersMoviesAndDcimMp4Only() {
        assertTrue(MediaStoreTrackHelper.shouldSkipPseudoAudioVideoPath("/storage/emulated/0/DCIM/Camera/clip.mp4"))
        assertTrue(MediaStoreTrackHelper.shouldSkipPseudoAudioVideoPath("/storage/emulated/0/Movies/msg.MP4"))
        assertFalse(MediaStoreTrackHelper.shouldSkipPseudoAudioVideoPath("/storage/emulated/0/Music/song.m4a"))
        assertFalse(MediaStoreTrackHelper.shouldSkipPseudoAudioVideoPath("/storage/emulated/0/Music/song.mp4"))
        assertFalse(MediaStoreTrackHelper.shouldSkipPseudoAudioVideoPath("/storage/emulated/0/Movies/score.mp3"))
    }

    @Test
    fun buildMediaStoreTrackMapClampsNegativesAndPreservesNullables() {
        val mapped = MediaStoreTrackHelper.buildMediaStoreTrackMap(
            id = 7L,
            contentUri = "content://media/external/audio/media/7",
            dataPath = null,
            displayName = null,
            title = null,
            artist = "Test Artist",
            album = null,
            genre = null,
            durationMs = -100L,
            sizeBytes = -50L,
            trackNumber = -2,
            year = -1,
            dateAddedSeconds = -10L,
            bitrateBps = -320000,
            mimeType = null,
            albumId = -9L
        )

        assertEquals(7L, mapped["id"])
        assertEquals("", mapped["data"])
        assertEquals("", mapped["displayName"])
        assertEquals("", mapped["mimeType"])
        assertNull(mapped["title"])
        assertEquals("Test Artist", mapped["artist"])
        assertEquals(0L, mapped["duration"])
        assertEquals(0L, mapped["size"])
        assertEquals(0, mapped["track"])
        assertEquals(0, mapped["year"])
        assertEquals(0L, mapped["dateAdded"])
        assertEquals(0, mapped["bitrate"])
        assertEquals(0L, mapped["albumId"])
        assertNull(mapped["artworkUri"])
    }

    @Test
    fun buildMediaStoreTrackMapPopulatesArtworkUriAndApi30Metadata() {
        val mapped = MediaStoreTrackHelper.buildMediaStoreTrackMap(
            id = 99L,
            contentUri = "content://media/external/audio/media/99",
            dataPath = "/storage/emulated/0/Music/track.flac",
            displayName = "track.flac",
            title = "Lossless",
            artist = "Artist",
            album = "Album",
            genre = "Ambient",
            durationMs = 245000L,
            sizeBytes = 32000000L,
            trackNumber = 1004,
            year = 2026,
            dateAddedSeconds = 1700000000L,
            bitrateBps = 960000,
            mimeType = "audio/flac",
            albumId = 123L
        )

        assertEquals("content://media/external/audio/albumart/123", mapped["artworkUri"])
        assertEquals(960000, mapped["bitrate"])
        assertEquals(1700000000L, mapped["dateAdded"])
        assertEquals(1004, mapped["track"])
        assertEquals("Ambient", mapped["genre"])
    }
}
