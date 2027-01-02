package com.example.paws_music

import android.content.Intent
import java.io.ByteArrayOutputStream
import java.net.URI
import java.net.URISyntaxException

/**
 * Pure JVM-testable validator and secret-safe redactor for Pawse Connect
 * deep-link URIs (`pawse://connect?v=1&hub=...&secret=...`).
 *
 * Security invariants:
 * - Accepts ONLY `pawse://connect` (case-insensitive scheme/host), with no
 *   userinfo, port, fragment, control characters, or whitespace, and total
 *   length <= [MAX_URI_LENGTH].
 * - Requires `v=1`, non-empty `hub`, and non-empty `secret`.
 * - Rejects malformed `exp` if present, while delegating wall-clock expiry and
 *   Ed25519 `hubId` cryptographic verification to Dart so the UI can show
 *   clear localized feedback.
 * - NEVER logs raw URIs or `secret` values.
 */
internal object ConnectDeepLinkHelper {
    const val MAX_URI_LENGTH = 2048
    const val SCHEME_PAWSE = "pawse"
    const val HOST_CONNECT = "connect"
    const val PROTOCOL_VERSION = "1"

    internal const val ACTION_VIEW = "android.intent.action.VIEW"

    private const val MAX_HUB_LENGTH = 128
    private const val MAX_SECRET_LENGTH = 256
    private val SAFE_TOKEN_REGEX = Regex("^[A-Za-z0-9_-]+$")
    private val CONTROL_CHARS_REGEX = Regex("[\\u0000-\\u001F\\u007F]")
    private val SECRET_REDACT_REGEX = Regex("(?i)((?:^|[?&;])secret=)([^&#;\\s]*)")

    fun extractValidatedConnectUri(intent: Intent?): String? {
        if (intent == null) return null
        return extractValidatedConnectUri(
            action = intent.action,
            dataString = intent.dataString ?: intent.data?.toString()
        )
    }

    internal fun extractValidatedConnectUri(action: String?, dataString: String?): String? {
        if (action != ACTION_VIEW) return null
        return validateConnectUri(dataString)
    }

    fun validateConnectUri(rawUri: String?): String? {
        if (rawUri.isNullOrEmpty()) return null
        if (rawUri.length > MAX_URI_LENGTH) return null
        if (containsControlOrWhitespace(rawUri)) return null

        val uri = try {
            URI(rawUri)
        } catch (_: URISyntaxException) {
            return null
        } catch (_: IllegalArgumentException) {
            return null
        }

        if (uri.isOpaque) return null
        if (uri.scheme?.equals(SCHEME_PAWSE, ignoreCase = true) != true) return null
        if (uri.rawUserInfo != null) return null
        if (uri.port != -1) return null
        if (uri.host?.equals(HOST_CONNECT, ignoreCase = true) != true) return null

        val rawPath = uri.rawPath
        if (!rawPath.isNullOrEmpty() && rawPath != "/") return null
        if (uri.rawFragment != null) return null

        val params = parseQueryParameters(uri.rawQuery) ?: return null

        if (params["v"] != PROTOCOL_VERSION) return null

        val hub = params["hub"] ?: return null
        if (hub.length !in 1..MAX_HUB_LENGTH || !SAFE_TOKEN_REGEX.matches(hub)) return null

        val secret = params["secret"] ?: return null
        if (secret.length !in 1..MAX_SECRET_LENGTH || !SAFE_TOKEN_REGEX.matches(secret)) return null

        if (params.containsKey("relay") && params["relay"].isNullOrEmpty()) return null

        if (params.containsKey("enc")) {
            val enc = params["enc"]
            if (enc != "0" && enc != "1") return null
        }

        if (params.containsKey("exp")) {
            val expSec = params["exp"]?.toLongOrNull()
            if (expSec == null || expSec <= 0L) return null
        }

        return rawUri
    }

    /**
     * Returns a log-safe version of [rawUri] with any `secret=` query value
     * replaced by `***` and control characters stripped.
     */
    fun redactUriForLog(rawUri: String?): String {
        if (rawUri.isNullOrBlank()) return "<empty>"
        val withoutControl = CONTROL_CHARS_REGEX.replace(rawUri, "")
        return SECRET_REDACT_REGEX.replace(withoutControl) { match ->
            "${match.groupValues[1]}***"
        }
    }

    fun redactedForLog(rawUri: String?): String = redactUriForLog(rawUri)

    private fun containsControlOrWhitespace(value: String): Boolean {
        for (i in 0 until value.length) {
            val ch = value[i]
            if (ch.code <= 0x20 || ch.code == 0x7F || ch.isISOControl() || ch.isWhitespace()) {
                return true
            }
        }
        return false
    }

    private fun parseQueryParameters(rawQuery: String?): Map<String, String>? {
        if (rawQuery.isNullOrEmpty()) return null
        val result = LinkedHashMap<String, String>()
        val segments = rawQuery.split('&')
        for (segment in segments) {
            if (segment.isEmpty()) return null
            val eqIndex = segment.indexOf('=')
            if (eqIndex <= 0) return null
            val rawKey = segment.substring(0, eqIndex)
            val rawValue = segment.substring(eqIndex + 1)
            val key = percentDecodeUtf8(rawKey) ?: return null
            val value = percentDecodeUtf8(rawValue) ?: return null
            if (key.isEmpty()) return null
            if (hasControlChar(key) || hasControlChar(value)) return null
            if (result.containsKey(key)) return null
            result[key] = value
        }
        return result
    }

    private fun hasControlChar(value: String): Boolean {
        for (i in 0 until value.length) {
            val ch = value[i]
            if (ch.code < 0x20 || ch.code == 0x7F || ch.isISOControl()) {
                return true
            }
        }
        return false
    }

    private fun percentDecodeUtf8(encoded: String): String? {
        if (!encoded.contains('%')) return encoded
        val out = ByteArrayOutputStream(encoded.length)
        var i = 0
        while (i < encoded.length) {
            val ch = encoded[i]
            if (ch == '%') {
                if (i + 2 >= encoded.length) return null
                val hi = hexDigit(encoded[i + 1])
                val lo = hexDigit(encoded[i + 2])
                if (hi < 0 || lo < 0) return null
                out.write((hi shl 4) or lo)
                i += 3
            } else {
                val bytes = ch.toString().toByteArray(Charsets.UTF_8)
                out.write(bytes)
                i++
            }
        }
        return out.toString(Charsets.UTF_8.name())
    }

    private fun hexDigit(ch: Char): Int = when (ch) {
        in '0'..'9' -> ch - '0'
        in 'a'..'f' -> ch - 'a' + 10
        in 'A'..'F' -> ch - 'A' + 10
        else -> -1
    }
}

/**
 * Pure JVM-testable state holder coordinating cold-start consume-once initial
 * deep-links and warm-start `onNewIntent` forwarding for [MainActivity].
 */
internal class ConnectDeepLinkState {
    private val lock = Any()
    private var pendingUri: String? = null

    fun hasPendingUri(): Boolean = synchronized(lock) { pendingUri != null }

    fun onInitialUri(validatedUri: String?) {
        if (validatedUri == null) return
        synchronized(lock) {
            pendingUri = validatedUri
        }
    }

    fun consumeInitialUri(): String? = synchronized(lock) {
        val current = pendingUri
        pendingUri = null
        current
    }

    /**
     * Handles a warm-start deep link from `onNewIntent`.
     *
     * Returns `true` if immediately dispatched to Flutter via [dispatch];
     * returns `false` if [validatedUri] was null or buffered as pending initial
     * link because Flutter was not ready or dispatch threw.
     */
    fun onNewUri(
        validatedUri: String?,
        isChannelReady: Boolean,
        dispatch: (String) -> Unit
    ): Boolean {
        if (validatedUri == null) return false
        if (!isChannelReady) {
            synchronized(lock) {
                pendingUri = validatedUri
            }
            return false
        }
        return try {
            dispatch(validatedUri)
            synchronized(lock) {
                if (pendingUri == validatedUri) {
                    pendingUri = null
                }
            }
            true
        } catch (_: Throwable) {
            synchronized(lock) {
                pendingUri = validatedUri
            }
            false
        }
    }
}
