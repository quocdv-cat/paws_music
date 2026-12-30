package com.example.paws_music

import android.view.KeyEvent
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class PawsMediaSessionBridgeTest {

    private class FakePlaybackStateMachine(initialPlaying: Boolean) {
        var isPlaying: Boolean = initialPlaying
        var playCalls: Int = 0
        var pauseCalls: Int = 0
        var delegatedKeyCodes = mutableListOf<Int>()

        fun handleMediaKey(keyCode: Int, action: Int = KeyEvent.ACTION_DOWN, repeatCount: Int = 0): Boolean {
            return MediaKeyDispatcher.dispatch(
                keyCode = keyCode,
                action = action,
                repeatCount = repeatCount,
                onPlay = {
                    playCalls++
                    // Strict idempotent play(): stays true if already playing.
                    isPlaying = true
                },
                onPause = {
                    pauseCalls++
                    // Strict idempotent pause(): stays false if already paused.
                    isPlaying = false
                },
                onDelegate = {
                    delegatedKeyCodes.add(keyCode)
                    // Simulate audio_service 0.18.19 onMediaButtonEvent for toggle/other keys:
                    if (action == KeyEvent.ACTION_DOWN) {
                        when (keyCode) {
                            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                            KeyEvent.KEYCODE_HEADSETHOOK -> {
                                isPlaying = !isPlaying
                            }
                            KeyEvent.KEYCODE_MUTE -> {
                                playCalls++
                                isPlaying = true
                            }
                            KeyEvent.KEYCODE_MEDIA_RECORD -> {
                                pauseCalls++
                                isPlaying = false
                            }
                        }
                    }
                    true
                }
            )
        }
    }

    @Test
    fun keycodeMediaPlayIsStrictlyIdempotentWhilePlayingAndResumesWhilePaused() {
        // Case A: Starting in PLAYING state -> repeated KEYCODE_MEDIA_PLAY keeps PLAYING.
        val playingMachine = FakePlaybackStateMachine(initialPlaying = true)
        assertTrue(playingMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.ACTION_DOWN))
        assertTrue(playingMachine.isPlaying)
        assertEquals(1, playingMachine.playCalls)
        assertEquals(0, playingMachine.pauseCalls)
        assertTrue(playingMachine.delegatedKeyCodes.isEmpty())

        // ACTION_UP and key-repeat must be consumed as no-ops (no double-dispatch).
        assertTrue(playingMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.ACTION_UP))
        assertTrue(playingMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.ACTION_DOWN, repeatCount = 1))
        assertTrue(playingMachine.isPlaying)
        assertEquals(1, playingMachine.playCalls)

        // Second explicit PLAY while still PLAYING must remain PLAYING.
        assertTrue(playingMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.ACTION_DOWN))
        assertTrue(playingMachine.isPlaying)
        assertEquals(2, playingMachine.playCalls)
        assertEquals(0, playingMachine.pauseCalls)

        // Case B: Starting in PAUSED state -> KEYCODE_MEDIA_PLAY transitions cleanly to PLAYING.
        val pausedMachine = FakePlaybackStateMachine(initialPlaying = false)
        assertTrue(pausedMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.ACTION_DOWN))
        assertTrue(pausedMachine.isPlaying)
        assertEquals(1, pausedMachine.playCalls)
        assertEquals(0, pausedMachine.pauseCalls)
    }

    @Test
    fun keycodeMediaPauseIsStrictlyIdempotentWhilePausedAndPausesWhilePlaying() {
        // Case A: Starting in PAUSED state -> repeated KEYCODE_MEDIA_PAUSE keeps PAUSED (never toggles to PLAYING!).
        val pausedMachine = FakePlaybackStateMachine(initialPlaying = false)
        assertTrue(pausedMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.ACTION_DOWN))
        assertFalse(pausedMachine.isPlaying)
        assertEquals(1, pausedMachine.pauseCalls)
        assertEquals(0, pausedMachine.playCalls)
        assertTrue(pausedMachine.delegatedKeyCodes.isEmpty())

        // ACTION_UP and key-repeat consumed as no-ops.
        assertTrue(pausedMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.ACTION_UP))
        assertTrue(pausedMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.ACTION_DOWN, repeatCount = 2))
        assertFalse(pausedMachine.isPlaying)
        assertEquals(1, pausedMachine.pauseCalls)

        // Second explicit PAUSE while still PAUSED must stay PAUSED.
        assertTrue(pausedMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.ACTION_DOWN))
        assertFalse(pausedMachine.isPlaying)
        assertEquals(2, pausedMachine.pauseCalls)
        assertEquals(0, pausedMachine.playCalls)

        // Case B: Starting in PLAYING state -> KEYCODE_MEDIA_PAUSE transitions cleanly to PAUSED.
        val playingMachine = FakePlaybackStateMachine(initialPlaying = true)
        assertTrue(playingMachine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PAUSE, KeyEvent.ACTION_DOWN))
        assertFalse(playingMachine.isPlaying)
        assertEquals(1, playingMachine.pauseCalls)
        assertEquals(0, playingMachine.playCalls)
    }

    @Test
    fun keycodeMediaPlayPauseAndHeadsetHookPreserveToggleBehaviorInBothStates() {
        val machine = FakePlaybackStateMachine(initialPlaying = true)

        // KEYCODE_MEDIA_PLAY_PAUSE (85): PLAYING -> PAUSED -> PLAYING.
        assertTrue(machine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.ACTION_DOWN))
        assertFalse(machine.isPlaying)
        assertTrue(machine.handleMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE, KeyEvent.ACTION_DOWN))
        assertTrue(machine.isPlaying)

        // KEYCODE_HEADSETHOOK (79): PLAYING -> PAUSED -> PLAYING.
        assertTrue(machine.handleMediaKey(KeyEvent.KEYCODE_HEADSETHOOK, KeyEvent.ACTION_DOWN))
        assertFalse(machine.isPlaying)
        assertTrue(machine.handleMediaKey(KeyEvent.KEYCODE_HEADSETHOOK, KeyEvent.ACTION_DOWN))
        assertTrue(machine.isPlaying)

        assertEquals(
            listOf(
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                KeyEvent.KEYCODE_HEADSETHOOK,
                KeyEvent.KEYCODE_HEADSETHOOK
            ),
            machine.delegatedKeyCodes
        )
    }

    @Test
    fun notificationBypassAndTransportKeycodesDelegateUnchanged() {
        val passthroughCodes = listOf(
            KeyEvent.KEYCODE_MUTE, // AudioService.KEYCODE_BYPASS_PLAY
            KeyEvent.KEYCODE_MEDIA_RECORD, // AudioService.KEYCODE_BYPASS_PAUSE
            KeyEvent.KEYCODE_MEDIA_NEXT,
            KeyEvent.KEYCODE_MEDIA_PREVIOUS,
            KeyEvent.KEYCODE_MEDIA_STOP,
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
            KeyEvent.KEYCODE_MEDIA_REWIND
        )
        for (code in passthroughCodes) {
            assertEquals(
                "Keycode $code must delegate unchanged",
                MediaKeyDispatchAction.DELEGATE,
                MediaKeyDispatcher.resolveAction(code, KeyEvent.ACTION_DOWN)
            )
            assertEquals(
                "Keycode $code ACTION_UP must delegate unchanged",
                MediaKeyDispatchAction.DELEGATE,
                MediaKeyDispatcher.resolveAction(code, KeyEvent.ACTION_UP)
            )
        }
    }

    private open class FakeCallback(val label: String)
    private class WrappedFakeCallback(val inner: FakeCallback) : FakeCallback("wrapped:${inner.label}")
    private class FakeSession(var callback: FakeCallback? = null)

    @Test
    fun nativePatcherInstallsOncePerSessionReinstallsOnNewSessionAndAvoidsDoubleWrap() {
        val patcher = NativeMediaSessionPatcher<FakeSession, FakeCallback>(
            isAlreadyWrapped = { it is WrappedFakeCallback },
            wrapCallback = { WrappedFakeCallback(it) }
        )

        // Null service/session/callback safely returns false.
        assertFalse(patcher.installIfNeeded(null, FakeCallback("cb")) { _, _ -> })
        assertFalse(patcher.installIfNeeded(FakeSession(), null) { _, _ -> })

        val session1 = FakeSession()
        val orig1 = FakeCallback("orig1")
        var applyCount = 0

        // First install wraps and applies callback.
        assertTrue(patcher.installIfNeeded(session1, orig1) { s, cb ->
            applyCount++
            s.callback = cb
        })
        assertEquals(1, applyCount)
        assertTrue(session1.callback is WrappedFakeCallback)
        assertSame(orig1, (session1.callback as WrappedFakeCallback).inner)

        // Second install on SAME session is a strict no-op (never double-wraps).
        assertTrue(patcher.installIfNeeded(session1, orig1) { s, cb ->
            applyCount++
            s.callback = cb
        })
        assertEquals(1, applyCount)

        // Recreated AudioService -> brand-new MediaSession instance MUST be patched cleanly.
        val session2 = FakeSession()
        val orig2 = FakeCallback("orig2")
        assertTrue(patcher.installIfNeeded(session2, orig2) { s, cb ->
            applyCount++
            s.callback = cb
        })
        assertEquals(2, applyCount)
        assertTrue(session2.callback is WrappedFakeCallback)
        assertSame(orig2, (session2.callback as WrappedFakeCallback).inner)

        // Already-wrapped callback passed for a fresh session is tracked without double-wrapping.
        val session3 = FakeSession()
        val preWrapped = WrappedFakeCallback(FakeCallback("orig3"))
        assertTrue(patcher.installIfNeeded(session3, preWrapped) { s, cb ->
            applyCount++
            s.callback = cb
        })
        assertEquals(2, applyCount)
    }

    @Test
    fun nativePatcherClearMetadataClearsStaleFieldsPendingUpdatesAndSessionMetadata() {
        val patcher = NativeMediaSessionPatcher<FakeSession, FakeCallback>(
            isAlreadyWrapped = { it is WrappedFakeCallback },
            wrapCallback = { WrappedFakeCallback(it) }
        )

        var mediaMetadata: String? = "Someone i'll wait — Mhir"
        var artBitmap: String? = "bitmap@120x120"
        var sessionMetadata: String? = "Someone i'll wait — Mhir"
        var pendingCallbacksCleared = false
        val lock = Any()

        assertFalse(
            patcher.clearMetadata(
                serviceLock = null,
                clearFields = {},
                clearPendingUpdates = {},
                clearSessionMetadata = {}
            )
        )

        assertTrue(
            patcher.clearMetadata(
                serviceLock = lock,
                clearFields = {
                    mediaMetadata = null
                    artBitmap = null
                },
                clearPendingUpdates = { pendingCallbacksCleared = true },
                clearSessionMetadata = { sessionMetadata = null }
            )
        )

        assertNull(mediaMetadata)
        assertNull(artBitmap)
        assertNull(sessionMetadata)
        assertTrue(pendingCallbacksCleared)

        // Exception isolation: failures inside reflection/session call return false without throwing.
        assertFalse(
            patcher.clearMetadata(
                serviceLock = lock,
                clearFields = { throw IllegalStateException("reflection failure") },
                clearPendingUpdates = {},
                clearSessionMetadata = {}
            )
        )
        assertNotNull(patcher)
    }
}
