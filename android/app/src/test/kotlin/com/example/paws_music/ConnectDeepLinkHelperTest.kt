package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ConnectDeepLinkHelperTest {

    private val validHub = "AbCdEfGhIjKlMnOpQrStUv"
    private val validSecret = "0123456789abcdef0123456789abcdef0123456789A"
    private val validRelay = "wss%3A%2F%2Fpaws-jam-relay.dongquochn1-206.workers.dev"

    @Test
    fun acceptsValidPawseConnectUriWithAllParameters() {
        val uri = "pawse://connect?v=1&hub=$validHub&secret=$validSecret&relay=$validRelay&enc=1&exp=1893456000"
        assertEquals(uri, ConnectDeepLinkHelper.validateConnectUri(uri))
    }

    @Test
    fun acceptsUppercaseSchemeAndHostAndOptionalTrailingSlash() {
        val uppercase = "PAWSE://CONNECT?v=1&hub=$validHub&secret=$validSecret&relay=$validRelay"
        assertEquals(uppercase, ConnectDeepLinkHelper.validateConnectUri(uppercase))

        val mixedCaseWithSlash = "Pawse://Connect/?v=1&hub=$validHub&secret=$validSecret"
        assertEquals(mixedCaseWithSlash, ConnectDeepLinkHelper.validateConnectUri(mixedCaseWithSlash))
    }

    @Test
    fun allowsPastWellFormedExpSoDartCanRenderExpiredErrorUi() {
        val expiredButWellFormed = "pawse://connect?v=1&hub=$validHub&secret=$validSecret&exp=1600000000"
        assertEquals(expiredButWellFormed, ConnectDeepLinkHelper.validateConnectUri(expiredButWellFormed))
    }

    @Test
    fun rejectsMalformedOrNonPositiveExpAndInvalidEnc() {
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&exp=notanumber"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&exp=0"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&exp=-10"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&exp="
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&enc=2"
            )
        )
    }

    @Test
    fun rejectsWrongSchemes() {
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "http://connect?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "https://connect?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "javascript:alert(1)//pawse://connect?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse:connect?v=1&hub=$validHub&secret=$validSecret"
            )
        )
    }

    @Test
    fun rejectsWrongHostUserInfoPortPathAndFragment() {
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://other?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://user@connect?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect:8080?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect/evil?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret#frag"
            )
        )
    }

    @Test
    fun rejectsMissingOrInvalidRequiredQueryParameters() {
        // Missing v
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?hub=$validHub&secret=$validSecret"
            )
        )
        // Wrong v
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=2&hub=$validHub&secret=$validSecret"
            )
        )
        // Missing hub
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&secret=$validSecret"
            )
        )
        // Empty hub
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=&secret=$validSecret"
            )
        )
        // Missing secret
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub"
            )
        )
        // Empty secret
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret="
            )
        )
        // Duplicate secret parameter pollution
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&secret=another"
            )
        )
        // Malformed percent encoding
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&relay=wss%ZZinvalid"
            )
        )
    }

    @Test
    fun rejectsOversizedUriControlCharsWhitespaceAndNullOrEmpty() {
        assertNull(ConnectDeepLinkHelper.validateConnectUri(null))
        assertNull(ConnectDeepLinkHelper.validateConnectUri(""))
        assertNull(ConnectDeepLinkHelper.validateConnectUri("   "))

        val base = "pawse://connect?v=1&hub=$validHub&secret=$validSecret&relay=wss://r.example/"
        val exactLimit = base + "a".repeat(ConnectDeepLinkHelper.MAX_URI_LENGTH - base.length)
        assertEquals(ConnectDeepLinkHelper.MAX_URI_LENGTH, exactLimit.length)
        assertNotNull(ConnectDeepLinkHelper.validateConnectUri(exactLimit))

        val oversized = exactLimit + "b"
        assertEquals(ConnectDeepLinkHelper.MAX_URI_LENGTH + 1, oversized.length)
        assertNull(ConnectDeepLinkHelper.validateConnectUri(oversized))

        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret\r\n"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=${validSecret}\u0000"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                " pawse://connect?v=1&hub=$validHub&secret=$validSecret"
            )
        )
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&relay=wss://a b"
            )
        )
        // Percent-encoded CRLF inside query value must also be rejected
        assertNull(
            ConnectDeepLinkHelper.validateConnectUri(
                "pawse://connect?v=1&hub=$validHub&secret=$validSecret&relay=wss%3A%2F%2Fr%0D%0A"
            )
        )
    }

    @Test
    fun extractValidatedConnectUriRequiresActionViewAndValidUri() {
        val validUri = "pawse://connect?v=1&hub=$validHub&secret=$validSecret"
        assertNull(ConnectDeepLinkHelper.extractValidatedConnectUri(null))
        assertNull(
            ConnectDeepLinkHelper.extractValidatedConnectUri(
                action = "android.intent.action.MAIN",
                dataString = validUri
            )
        )
        assertNull(
            ConnectDeepLinkHelper.extractValidatedConnectUri(
                action = null,
                dataString = validUri
            )
        )
        assertEquals(
            validUri,
            ConnectDeepLinkHelper.extractValidatedConnectUri(
                action = ConnectDeepLinkHelper.ACTION_VIEW,
                dataString = validUri
            )
        )
    }

    @Test
    fun redactUriForLogNeverLeaksSecretValue() {
        val superSecret = "TOP_SECRET_K_MASTER_9876543210_ABCDEF"
        val uri = "pawse://connect?v=1&hub=$validHub&secret=$superSecret&relay=$validRelay&enc=1"
        val redacted = ConnectDeepLinkHelper.redactUriForLog(uri)

        assertFalse(redacted.contains(superSecret))
        assertTrue(redacted.contains("secret=***"))
        assertTrue(redacted.contains("hub=$validHub"))

        // Uppercase SECRET= and embedded control characters must also be stripped/redacted.
        val ugly = "PAWSE://CONNECT?SECRET=$superSecret\r\n&hub=$validHub"
        val redactedUgly = ConnectDeepLinkHelper.redactedForLog(ugly)
        assertFalse(redactedUgly.contains(superSecret))
        assertFalse(redactedUgly.contains("\r"))
        assertFalse(redactedUgly.contains("\n"))
        assertTrue(redactedUgly.contains("SECRET=***"))

        assertEquals("<empty>", ConnectDeepLinkHelper.redactUriForLog(null))
        assertEquals("<empty>", ConnectDeepLinkHelper.redactUriForLog("   "))
    }

    @Test
    fun deepLinkStateSupportsConsumeOnceInitialAndWarmStartFallback() {
        val state = ConnectDeepLinkState()
        val firstUri = "pawse://connect?v=1&hub=$validHub&secret=$validSecret"
        val secondUri = "pawse://connect?v=1&hub=$validHub&secret=${validSecret}B"

        assertFalse(state.hasPendingUri())
        assertNull(state.consumeInitialUri())

        // Cold-start initial URI is consume-once.
        state.onInitialUri(firstUri)
        assertTrue(state.hasPendingUri())
        assertEquals(firstUri, state.consumeInitialUri())
        assertFalse(state.hasPendingUri())
        assertNull(state.consumeInitialUri())

        // Warm-start before channel is ready buffers as pending.
        assertFalse(state.onNewUri(secondUri, isChannelReady = false) {
            throw AssertionError("Should not dispatch while channel is not ready")
        })
        assertEquals(secondUri, state.consumeInitialUri())

        // Warm-start with ready channel dispatches directly and leaves no stale pending link.
        val dispatched = mutableListOf<String>()
        assertTrue(state.onNewUri(firstUri, isChannelReady = true) { dispatched.add(it) })
        assertEquals(listOf(firstUri), dispatched)
        assertNull(state.consumeInitialUri())

        // Warm-start where dispatch throws safely falls back to pending buffer.
        assertFalse(state.onNewUri(secondUri, isChannelReady = true) {
            throw IllegalStateException("Engine detached")
        })
        assertEquals(secondUri, state.consumeInitialUri())
    }
}
