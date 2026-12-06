package com.example.paws_music

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Safely checks whether Android MediaStore `content://` artwork URIs can be opened
 * on a dedicated background thread so the notification pipeline never blocks the UI thread
 * or passes unreadable `content://` URIs that have no embedded album art.
 */
class MediaArtworkHelper(
    private val context: Context,
    private val executor: ExecutorService = Executors.newSingleThreadExecutor(),
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
) {
    companion object {
        const val CHANNEL_NAME = "com.example.paws_music/media_artwork"

        /**
         * Returns true when [raw] uses the Android `content` URI scheme.
         */
        @JvmStatic
        fun isContentUri(raw: String?): Boolean {
            if (raw.isNullOrBlank()) return false
            return raw.trim().startsWith("content://", ignoreCase = true)
        }

        /**
         * Evaluates readability of a `content://` URI via an injectable [opener] callback,
         * catching any exception safely and returning false for null/blank or non-content URIs.
         */
        @JvmStatic
        fun canOpenContentUri(raw: String?, opener: (String) -> Boolean): Boolean {
            if (!isContentUri(raw)) return false
            val normalized = raw!!.trim()
            return try {
                opener(normalized)
            } catch (_: Exception) {
                false
            }
        }
    }

    private var channel: MethodChannel? = null

    fun register(flutterEngine: FlutterEngine) {
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "canOpenContentUri" -> {
                        val rawUri = call.argument<String>("uri")
                        if (!isContentUri(rawUri)) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        executor.execute {
                            val readable = canOpenContentUri(rawUri) { uriString ->
                                val parsed = Uri.parse(uriString)
                                context.contentResolver
                                    .openAssetFileDescriptor(parsed, "r")
                                    ?.use { true } ?: false
                            }
                            mainHandler.post {
                                result.success(readable)
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        executor.shutdownNow()
    }
}
