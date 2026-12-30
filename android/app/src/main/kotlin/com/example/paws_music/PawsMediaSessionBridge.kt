package com.example.paws_music

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.support.v4.media.MediaDescriptionCompat
import android.support.v4.media.RatingCompat
import android.support.v4.media.session.MediaSessionCompat
import android.view.KeyEvent
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

/**
 * Pure JVM-testable media-button routing decision for Android MediaSession.
 *
 * `audio_service 0.18.19` (`AudioService.java:974-996`) routes BOTH
 * [KeyEvent.KEYCODE_MEDIA_PLAY] (126) and [KeyEvent.KEYCODE_MEDIA_PAUSE] (127)
 * through `listener.onClick(MediaButton.media)`, which toggles playback state.
 * That breaks Android 14 hardware / OS / AVRCP idempotency: sending explicit
 * PLAY while PLAYING pauses audio, and explicit PAUSE while PAUSED resumes it.
 *
 * This dispatcher restores strict Android MediaSession semantics:
 * - [KeyEvent.KEYCODE_MEDIA_PLAY] (126) -> idempotent [PLAY] on ACTION_DOWN (repeat 0)
 * - [KeyEvent.KEYCODE_MEDIA_PAUSE] (127) -> idempotent [PAUSE] on ACTION_DOWN (repeat 0)
 * - ACTION_UP / key-repeat for 126/127 -> [CONSUME_NOOP] (prevents double-toggle)
 * - [KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE] (85), [KeyEvent.KEYCODE_HEADSETHOOK] (79),
 *   notification bypass keys, NEXT/PREV/STOP/FF/REW -> [DELEGATE] untouched.
 */
internal enum class MediaKeyDispatchAction {
    PLAY,
    PAUSE,
    DELEGATE,
    CONSUME_NOOP
}

internal object MediaKeyDispatcher {
    fun resolveAction(
        keyCode: Int,
        action: Int,
        repeatCount: Int = 0
    ): MediaKeyDispatchAction {
        return when (keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY -> {
                if (action == KeyEvent.ACTION_DOWN && repeatCount == 0) {
                    MediaKeyDispatchAction.PLAY
                } else {
                    MediaKeyDispatchAction.CONSUME_NOOP
                }
            }
            KeyEvent.KEYCODE_MEDIA_PAUSE -> {
                if (action == KeyEvent.ACTION_DOWN && repeatCount == 0) {
                    MediaKeyDispatchAction.PAUSE
                } else {
                    MediaKeyDispatchAction.CONSUME_NOOP
                }
            }
            else -> MediaKeyDispatchAction.DELEGATE
        }
    }

    fun dispatch(
        keyCode: Int,
        action: Int,
        repeatCount: Int = 0,
        onPlay: () -> Unit,
        onPause: () -> Unit,
        onDelegate: () -> Boolean
    ): Boolean {
        return when (resolveAction(keyCode = keyCode, action = action, repeatCount = repeatCount)) {
            MediaKeyDispatchAction.PLAY -> {
                onPlay()
                true
            }
            MediaKeyDispatchAction.PAUSE -> {
                onPause()
                true
            }
            MediaKeyDispatchAction.CONSUME_NOOP -> true
            MediaKeyDispatchAction.DELEGATE -> onDelegate()
        }
    }
}

/**
 * Pure JVM-testable lifecycle coordinator for patching `AudioService`'s active
 * [MediaSessionCompat] callback idempotently and clearing stale native
 * [android.support.v4.media.MediaMetadataCompat] on queue clear / sign-out.
 */
internal class NativeMediaSessionPatcher<S : Any, C : Any>(
    private val isAlreadyWrapped: (C) -> Boolean,
    private val wrapCallback: (C) -> C
) {
    private var patchedSessionRef: WeakReference<S>? = null

    fun installIfNeeded(
        session: S?,
        currentCallback: C?,
        applyCallback: (S, C) -> Unit
    ): Boolean {
        if (session == null || currentCallback == null) {
            return false
        }
        if (patchedSessionRef?.get() === session) {
            return true
        }
        if (isAlreadyWrapped(currentCallback)) {
            patchedSessionRef = WeakReference(session)
            return true
        }
        return try {
            val wrapped = wrapCallback(currentCallback)
            applyCallback(session, wrapped)
            patchedSessionRef = WeakReference(session)
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun clearMetadata(
        serviceLock: Any?,
        clearFields: () -> Unit,
        clearPendingUpdates: () -> Unit,
        clearSessionMetadata: () -> Unit
    ): Boolean {
        if (serviceLock == null) {
            return false
        }
        return try {
            synchronized(serviceLock) {
                clearFields()
                clearPendingUpdates()
                clearSessionMetadata()
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun resetTracking() {
        patchedSessionRef = null
    }
}

/**
 * Delegating [MediaSessionCompat.Callback] wrapper around `AudioService.MediaSessionCallback`
 * that intercepts explicit `KEYCODE_MEDIA_PLAY` and `KEYCODE_MEDIA_PAUSE` key events and
 * forwards every other MediaSession / Android Auto / Bluetooth AVRCP callback verbatim.
 */
internal class PawsIdempotentMediaSessionCallback(
    private val delegate: MediaSessionCompat.Callback
) : MediaSessionCompat.Callback() {

    internal val wrappedDelegate: MediaSessionCompat.Callback
        get() = delegate

    @Suppress("DEPRECATION")
    private fun extractKeyEvent(intent: Intent?): KeyEvent? {
        if (intent == null) return null
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT, KeyEvent::class.java)
            } else {
                intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
            }
        } catch (_: Throwable) {
            null
        }
    }

    override fun onMediaButtonEvent(mediaButtonEvent: Intent?): Boolean {
        val keyEvent = extractKeyEvent(mediaButtonEvent)
            ?: return if (mediaButtonEvent?.extras != null) {
                delegate.onMediaButtonEvent(mediaButtonEvent)
            } else {
                false
            }

        return MediaKeyDispatcher.dispatch(
            keyCode = keyEvent.keyCode,
            action = keyEvent.action,
            repeatCount = keyEvent.repeatCount,
            onPlay = { delegate.onPlay() },
            onPause = { delegate.onPause() },
            onDelegate = { delegate.onMediaButtonEvent(mediaButtonEvent) }
        )
    }

    override fun onPrepare() = delegate.onPrepare()

    override fun onPrepareFromMediaId(mediaId: String?, extras: Bundle?) =
        delegate.onPrepareFromMediaId(mediaId, extras)

    override fun onPrepareFromSearch(query: String?, extras: Bundle?) =
        delegate.onPrepareFromSearch(query, extras)

    override fun onPrepareFromUri(uri: Uri?, extras: Bundle?) =
        delegate.onPrepareFromUri(uri, extras)

    override fun onPlay() = delegate.onPlay()

    override fun onPlayFromMediaId(mediaId: String?, extras: Bundle?) =
        delegate.onPlayFromMediaId(mediaId, extras)

    override fun onPlayFromSearch(query: String?, extras: Bundle?) =
        delegate.onPlayFromSearch(query, extras)

    override fun onPlayFromUri(uri: Uri?, extras: Bundle?) =
        delegate.onPlayFromUri(uri, extras)

    override fun onPause() = delegate.onPause()

    override fun onStop() = delegate.onStop()

    override fun onSkipToNext() = delegate.onSkipToNext()

    override fun onSkipToPrevious() = delegate.onSkipToPrevious()

    override fun onFastForward() = delegate.onFastForward()

    override fun onRewind() = delegate.onRewind()

    override fun onSkipToQueueItem(id: Long) = delegate.onSkipToQueueItem(id)

    override fun onSeekTo(pos: Long) = delegate.onSeekTo(pos)

    override fun onSetRating(rating: RatingCompat?) = delegate.onSetRating(rating)

    override fun onSetRating(rating: RatingCompat?, extras: Bundle?) =
        delegate.onSetRating(rating, extras)

    override fun onSetPlaybackSpeed(speed: Float) = delegate.onSetPlaybackSpeed(speed)

    override fun onSetCaptioningEnabled(enabled: Boolean) =
        delegate.onSetCaptioningEnabled(enabled)

    override fun onSetRepeatMode(repeatMode: Int) = delegate.onSetRepeatMode(repeatMode)

    override fun onSetShuffleMode(shuffleMode: Int) = delegate.onSetShuffleMode(shuffleMode)

    override fun onCustomAction(action: String?, extras: Bundle?) =
        delegate.onCustomAction(action, extras)

    override fun onAddQueueItem(description: MediaDescriptionCompat?) =
        delegate.onAddQueueItem(description)

    override fun onAddQueueItem(description: MediaDescriptionCompat?, index: Int) =
        delegate.onAddQueueItem(description, index)

    override fun onRemoveQueueItem(description: MediaDescriptionCompat?) =
        delegate.onRemoveQueueItem(description)
}

/**
 * Engine-scoped native bridge on [CHANNEL_NAME] providing:
 * 1. `installIdempotentMediaKeyCallback`: wraps `AudioService.mediaSession`'s callback so
 *    explicit `KEYCODE_MEDIA_PLAY`/`KEYCODE_MEDIA_PAUSE` are strictly idempotent on Android 14.
 * 2. `clearMediaMetadata`: clears `AudioService.mediaMetadata`, `AudioService.artBitmap`, and
 *    calls `mediaSession.setMetadata(null)` because `audio_service 0.18.19` drops `mediaItem.add(null)`
 *    on Dart and leaves stale track metadata in Android's `MediaSessionService` after sign-out.
 *
 * `com.ryanheise.audioservice.**` is explicitly kept in `proguard-rules.pro`.
 */
class PawsMediaSessionBridge(
    private val mainHandler: Handler = Handler(Looper.getMainLooper())
) {
    companion object {
        const val CHANNEL_NAME = "com.example.paws_music/media_session_bridge"
        private const val AUDIO_SERVICE_CLASS = "com.ryanheise.audioservice.AudioService"
    }

    private var channel: MethodChannel? = null
    private val patcher = NativeMediaSessionPatcher<MediaSessionCompat, MediaSessionCompat.Callback>(
        isAlreadyWrapped = { it is PawsIdempotentMediaSessionCallback },
        wrapCallback = { PawsIdempotentMediaSessionCallback(it) }
    )

    fun register(messenger: BinaryMessenger) {
        unregister()
        channel = MethodChannel(messenger, CHANNEL_NAME).also { ch ->
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "installIdempotentMediaKeyCallback" -> {
                        result.success(installIdempotentMediaKeyCallback())
                    }
                    "clearMediaMetadata" -> {
                        result.success(clearMediaMetadata())
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        patcher.resetTracking()
    }

    fun installIdempotentMediaKeyCallback(): Boolean {
        return try {
            val serviceClass = Class.forName(AUDIO_SERVICE_CLASS)
            val service = getDeclaredFieldValue(serviceClass, null, "instance") ?: return false
            val session = getDeclaredFieldValue(serviceClass, service, "mediaSession")
                as? MediaSessionCompat ?: return false
            val callback = getDeclaredFieldValue(serviceClass, service, "mediaSessionCallback")
                as? MediaSessionCompat.Callback ?: return false

            patcher.installIfNeeded(
                session = session,
                currentCallback = callback,
                applyCallback = { targetSession, wrapped ->
                    targetSession.setCallback(wrapped, mainHandler)
                }
            )
        } catch (_: Throwable) {
            false
        }
    }

    fun clearMediaMetadata(): Boolean {
        return try {
            val serviceClass = Class.forName(AUDIO_SERVICE_CLASS)
            val service = getDeclaredFieldValue(serviceClass, null, "instance") ?: return false
            val session = getDeclaredFieldValue(serviceClass, service, "mediaSession")
                as? MediaSessionCompat
            val serviceHandler = getDeclaredFieldValue(serviceClass, service, "handler") as? Handler

            patcher.clearMetadata(
                serviceLock = service,
                clearFields = {
                    setDeclaredFieldValue(serviceClass, service, "mediaMetadata", null)
                    setDeclaredFieldValue(serviceClass, service, "artBitmap", null)
                },
                clearPendingUpdates = {
                    serviceHandler?.removeCallbacksAndMessages(null)
                },
                clearSessionMetadata = {
                    session?.setMetadata(null)
                }
            )
        } catch (_: Throwable) {
            false
        }
    }

    private fun getDeclaredFieldValue(clazz: Class<*>, target: Any?, fieldName: String): Any? {
        val field = clazz.getDeclaredField(fieldName)
        field.isAccessible = true
        return field.get(target)
    }

    private fun setDeclaredFieldValue(
        clazz: Class<*>,
        target: Any?,
        fieldName: String,
        value: Any?
    ) {
        val field = clazz.getDeclaredField(fieldName)
        field.isAccessible = true
        field.set(target, value)
    }
}
