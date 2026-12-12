package com.example.paws_music

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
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

                    "extractContentArtwork" -> {
                        val rawUri = call.argument<String>("uri")
                        if (!isContentUri(rawUri)) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val normalized = rawUri!!.trim()
                        executor.execute {
                            val bytes = readContentArtworkBytes(normalized)
                            mainHandler.post {
                                result.success(bytes)
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun readContentArtworkBytes(uriString: String): ByteArray? {
        return try {
            val parsed = Uri.parse(uriString)
            val mimeType = context.contentResolver.getType(parsed)?.lowercase()
            if (mimeType != null && mimeType.startsWith("audio/")) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(context, parsed)
                    return retriever.embeddedPicture
                } finally {
                    try {
                        retriever.release()
                    } catch (_: Exception) {}
                }
            }

            context.contentResolver.openInputStream(parsed)?.use { input ->
                val maxBytes = 2 * 1024 * 1024
                val out = ByteArrayOutputStream()
                val buf = ByteArray(8192)
                var total = 0
                while (total < maxBytes) {
                    val read = input.read(buf, 0, minOf(buf.size, maxBytes - total))
                    if (read <= 0) break
                    out.write(buf, 0, read)
                    total += read
                }
                val result = out.toByteArray()
                if (result.isEmpty()) null else result
            }
        } catch (_: Exception) {
            null
        }
    }

    fun release() {
        channel?.setMethodCallHandler(null)
        channel = null
        executor.shutdownNow()
    }
}
