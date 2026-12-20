package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.io.IOException
import java.nio.file.Files

class YouTubeChallengeSolverTest {

    @Test
    fun extractPlayerIdParsesEscapedAndUnescapedForms() {
        val escaped = """
            var scriptUrl = 'https:\/\/www.youtube.com\/s\/player\/abcd1234\/www-widgetapi.vflset\/www-widgetapi.js';
        """.trimIndent()
        assertEquals("abcd1234", YouTubeChallengeSolver.extractPlayerId(escaped))

        val unescaped =
            "https://www.youtube.com/s/player/01ef9a2b/player_ias.vflset/en_US/base.js"
        assertEquals("01ef9a2b", YouTubeChallengeSolver.extractPlayerId(unescaped))

        assertEquals("deadbeef", YouTubeChallengeSolver.extractPlayerId("player/deadbeef"))
        assertEquals("cafebabe", YouTubeChallengeSolver.extractPlayerId("""player\/cafebabe"""))
    }

    @Test
    fun extractPlayerIdRejectsUppercaseInvalidAndMissingValues() {
        // Uppercase hex must be rejected
        assertNull(YouTubeChallengeSolver.extractPlayerId("https://www.youtube.com/s/player/ABCD1234/base.js"))
        assertNull(YouTubeChallengeSolver.extractPlayerId("""player\/AbCd1234\/base.js"""))

        // Too short, too long, or non-hex
        assertNull(YouTubeChallengeSolver.extractPlayerId("player/abcd123/base.js"))
        assertNull(YouTubeChallengeSolver.extractPlayerId("player/abcd12345/base.js"))
        assertNull(YouTubeChallengeSolver.extractPlayerId("player/abcd123g/base.js"))
        assertNull(YouTubeChallengeSolver.extractPlayerId("player//base.js"))

        // Missing or blank
        assertNull(YouTubeChallengeSolver.extractPlayerId(""))
        assertNull(YouTubeChallengeSolver.extractPlayerId("   "))
        assertNull(YouTubeChallengeSolver.extractPlayerId("var yt = { version: 1 };"))
    }

    @Test
    fun extractSignatureTimestampParsesStandardAndWhitespaceVariants() {
        assertEquals(
            20123,
            YouTubeChallengeSolver.extractSignatureTimestamp("var cfg={signatureTimestamp:20123};")
        )
        assertEquals(
            19999,
            YouTubeChallengeSolver.extractSignatureTimestamp("a.sts:19999,b:2")
        )
        assertEquals(
            20456,
            YouTubeChallengeSolver.extractSignatureTimestamp("signatureTimestamp :   20456 ")
        )
        assertEquals(
            19876,
            YouTubeChallengeSolver.extractSignatureTimestamp("{\n  sts :\t19876\n}")
        )
        assertEquals(
            20333,
            YouTubeChallengeSolver.extractSignatureTimestamp("""{"signatureTimestamp": 20333}""")
        )
    }

    @Test
    fun extractSignatureTimestampRejectsMissingNonNumericAndFalseMatches() {
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp(""))
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("   "))
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("var x = 12345;"))
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("signatureTimestamp:abc"))
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("sts: "))
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("sts:19999abc"))
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("sts:999999999999999999"))

        // Must not match unrelated identifiers ending in "sts"
        assertNull(YouTubeChallengeSolver.extractSignatureTimestamp("var a={lists:10,posts:20,my_sts:30};"))
    }

    @Test
    fun requireSignatureTimestampThrowsWhenMissing() {
        assertEquals(
            20123,
            YouTubeChallengeSolver.requireSignatureTimestamp("signatureTimestamp:20123", "abcd1234")
        )
        try {
            YouTubeChallengeSolver.requireSignatureTimestamp("var noStsHere = 1;", "abcd1234")
            fail("Expected IOException when signatureTimestamp is missing")
        } catch (e: IOException) {
            assertTrue(e.message?.contains("abcd1234") == true)
        }
    }

    @Test
    fun pruneOldPlayerCacheFilesKeepsOnlyCurrentPlayer() {
        val dir = Files.createTempDirectory("yt_player_cache_test").toFile()
        try {
            val oldFile = File(dir, "11111111.js").apply { writeText("old") }
            val tmpFile = File(dir, "abcd1234.js.tmp").apply { writeText("tmp") }
            val currentFile = File(dir, "abcd1234.js").apply { writeText("current") }

            YouTubeChallengeSolver.pruneOldPlayerCacheFiles(dir, "abcd1234")

            assertFalse(oldFile.exists())
            assertFalse(tmpFile.exists())
            assertTrue(currentFile.exists())
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun quoteJsStringAndBuildRequestsJsonEscapeSpecialCharacters() {
        val quoted = YouTubeChallengeSolver.quoteJsString("a\"b\\c\nd\u2028e\u2029f")
        assertEquals("\"a\\\"b\\\\c\\nd\\u2028e\\u2029f\"", quoted)

        val requests = YouTubeChallengeSolver.buildRequestsJson(
            nChallenges = listOf("n1", "n\"2"),
            sigChallenges = listOf("s1")
        )
        assertEquals(
            """[{"type":"n","challenges":["n1","n\"2"]},{"type":"sig","challenges":["s1"]}]""",
            requests
        )
    }
}
