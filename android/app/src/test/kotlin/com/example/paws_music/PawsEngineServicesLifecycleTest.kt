package com.example.paws_music

import android.media.AudioDeviceInfo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

class PawsEngineServicesLifecycleTest {

    private class TrackingEqualizer(
        var throwOnRelease: Throwable? = null
    ) : EqualizerHandle {
        override val numberOfBands: Short = 5
        override val bandLevelRange: ShortArray = shortArrayOf(-1500, 1500)
        override var enabled: Boolean = false
        var releaseCount: Int = 0

        override fun setBandLevel(band: Short, level: Short) {}
        override fun getCenterFreq(band: Short): Int = 1_000_000
        override fun release() {
            releaseCount++
            throwOnRelease?.let { throw it }
        }
    }

    private class TrackingLoudness(
        var throwOnRelease: Throwable? = null
    ) : LoudnessEnhancerHandle {
        override var enabled: Boolean = false
        var releaseCount: Int = 0

        override fun setTargetGain(gainmB: Int) {}
        override fun release() {
            releaseCount++
            throwOnRelease?.let { throw it }
        }
    }

    private class TrackingBassBoost(
        var throwOnRelease: Throwable? = null
    ) : BassBoostHandle {
        override val strengthSupported: Boolean = true
        override var enabled: Boolean = false
        var releaseCount: Int = 0

        override fun setStrength(strength: Short) {}
        override fun release() {
            releaseCount++
            throwOnRelease?.let { throw it }
        }
    }

    private class TrackingVirtualizer(
        var throwOnRelease: Throwable? = null
    ) : VirtualizerHandle {
        override val strengthSupported: Boolean = true
        override var enabled: Boolean = false
        var releaseCount: Int = 0

        override fun setStrength(strength: Short) {}
        override fun release() {
            releaseCount++
            throwOnRelease?.let { throw it }
        }
    }

    private class TrackingReverb(
        var throwOnRelease: Throwable? = null
    ) : PresetReverbHandle {
        override var preset: Short = 0
        override var enabled: Boolean = false
        var releaseCount: Int = 0

        override fun release() {
            releaseCount++
            throwOnRelease?.let { throw it }
        }
    }

    private class TrackingEffectsSuite(throwOnRelease: Throwable? = null) {
        val eq = TrackingEqualizer(throwOnRelease)
        val loudness = TrackingLoudness(throwOnRelease)
        val bassBoost = TrackingBassBoost(throwOnRelease)
        val virtualizer = TrackingVirtualizer(throwOnRelease)
        val reverb = TrackingReverb(throwOnRelease)

        val factory = object : AudioEffectsFactory {
            override fun createEqualizer(audioSessionId: Int): EqualizerHandle = eq
            override fun createLoudnessEnhancer(audioSessionId: Int): LoudnessEnhancerHandle = loudness
            override fun createBassBoost(audioSessionId: Int): BassBoostHandle = bassBoost
            override fun createVirtualizer(audioSessionId: Int): VirtualizerHandle = virtualizer
            override fun createPresetReverb(audioSessionId: Int): PresetReverbHandle = reverb
        }
    }

    private class CountingReleaser(
        private val errorToThrow: Throwable? = null
    ) : EngineServiceReleaser {
        var releaseCount: Int = 0

        override fun release() {
            releaseCount++
            errorToThrow?.let { throw it }
        }
    }

    @Test
    fun activityDestroyPreservesAllEngineScopedServicesAndActiveAudioEffectsSession() {
        val effectsSuite = TrackingEffectsSuite()
        val mediaArtwork = CountingReleaser()
        val challengeSolver = CountingReleaser()
        val secureSession = CountingReleaser()
        val channels = CountingReleaser()
        val networkHandoff = CountingReleaser()
        var createCount = 0

        val lifecycle = PawsEngineServicesLifecycle<String, String> {
            createCount++
            EngineServicesBundle(
                audioEffectsManager = AudioEffectsManager(effectsSuite.factory),
                mediaArtworkReleaser = mediaArtwork,
                challengeSolverReleaser = challengeSolver,
                secureSessionUnregister = secureSession,
                channelsUnregister = channels,
                mediaScanExecutor = Executors.newSingleThreadExecutor(),
                networkHandoffReleaser = networkHandoff
            )
        }

        try {
            val bundle = lifecycle.onAttachedToEngine("shared-audio-engine")
            lifecycle.onAttachedToActivity("MainActivity#1")

            // Attach active ExoPlayer audio session and configure DSP.
            val caps = bundle.audioEffectsManager.attachSession(473)
            assertTrue(caps["hasProbedHardware"] as Boolean)
            assertTrue(caps["isHardwareSupported"] as Boolean)
            assertEquals(473, bundle.audioEffectsManager.activeSessionId)

            // Simulate user swiping MainActivity from Recents while AudioService plays in background.
            lifecycle.onDetachedFromActivity()

            // Activity reference is cleared (no Activity leak), but engine & ALL services remain alive!
            assertNull(lifecycle.currentActivity)
            assertTrue(lifecycle.isEngineAttached)
            assertSame(bundle, lifecycle.currentServices)
            assertEquals(1, createCount)
            assertEquals(473, bundle.audioEffectsManager.activeSessionId)
            assertTrue(bundle.audioEffectsManager.buildCapabilitiesMap()["hasProbedHardware"] as Boolean)

            assertEquals(0, effectsSuite.eq.releaseCount)
            assertEquals(0, effectsSuite.loudness.releaseCount)
            assertEquals(0, effectsSuite.bassBoost.releaseCount)
            assertEquals(0, effectsSuite.virtualizer.releaseCount)
            assertEquals(0, effectsSuite.reverb.releaseCount)
            assertEquals(0, mediaArtwork.releaseCount)
            assertEquals(0, challengeSolver.releaseCount)
            assertEquals(0, secureSession.releaseCount)
            assertEquals(0, channels.releaseCount)
            assertEquals(0, networkHandoff.releaseCount)

            // Background mediaScanExecutor (e.g. ReplayGainParser readContentHeader) MUST still accept tasks!
            assertFalse(bundle.mediaScanExecutor.isShutdown)
            val backgroundResult = bundle.mediaScanExecutor
                .submit<String> { "content-header-ok" }
                .get(5, TimeUnit.SECONDS)
            assertEquals("content-header-ok", backgroundResult)
        } finally {
            lifecycle.onDetachedFromEngine()
        }
    }

    @Test
    fun activityRecreateOnSameCachedEngineReusesLiveServicesWithoutLeakingExecutors() {
        val effectsSuite = TrackingEffectsSuite()
        val mediaArtwork = CountingReleaser()
        val challengeSolver = CountingReleaser()
        val secureSession = CountingReleaser()
        val channels = CountingReleaser()
        var pluginCreateCount = 0
        var servicesCreateCount = 0
        var registeredPlugin: PawsEngineServicesLifecycle<String, String>? = null

        fun simulateConfigureFlutterEngine(): PawsEngineServicesLifecycle<String, String> =
            ensureEnginePluginRegistered(
                getExisting = { registeredPlugin },
                createPlugin = {
                    pluginCreateCount++
                    PawsEngineServicesLifecycle {
                        servicesCreateCount++
                        EngineServicesBundle(
                            audioEffectsManager = AudioEffectsManager(effectsSuite.factory),
                            mediaArtworkReleaser = mediaArtwork,
                            challengeSolverReleaser = challengeSolver,
                            secureSessionUnregister = secureSession,
                            channelsUnregister = channels,
                            mediaScanExecutor = Executors.newSingleThreadExecutor()
                        )
                    }
                },
                registerPlugin = { plugin ->
                    registeredPlugin = plugin
                    plugin.onAttachedToEngine("shared-audio-engine")
                }
            )

        val plugin1 = simulateConfigureFlutterEngine()
        try {
            plugin1.onAttachedToActivity("MainActivity#1")
            val bundle1 = plugin1.currentServices!!
            bundle1.audioEffectsManager.attachSession(473)
            bundle1.audioEffectsManager.setEqualizer(true, listOf(2.0, 1.0, 0.0, -1.0, 2.0))

            // 1. Config change detach + reattach.
            plugin1.onDetachedFromActivityForConfigChanges()
            assertNull(plugin1.currentActivity)
            assertEquals(473, bundle1.audioEffectsManager.activeSessionId)
            plugin1.onReattachedToActivityForConfigChanges("MainActivity#1-rotated")
            assertEquals("MainActivity#1-rotated", plugin1.currentActivity)

            // 2. Full Activity destroy, followed by new Activity attaching to the SAME cached FlutterEngine.
            plugin1.onDetachedFromActivity()
            assertNull(plugin1.currentActivity)

            val plugin2 = simulateConfigureFlutterEngine()
            plugin2.onAttachedToActivity("MainActivity#2")

            assertSame(plugin1, plugin2)
            assertEquals(1, pluginCreateCount)
            assertEquals(1, servicesCreateCount)
            assertSame(bundle1, plugin2.currentServices)
            assertSame(bundle1.audioEffectsManager, plugin2.currentServices!!.audioEffectsManager)
            assertSame(bundle1.mediaScanExecutor, plugin2.currentServices!!.mediaScanExecutor)
            assertEquals("MainActivity#2", plugin2.currentActivity)
            assertEquals(473, plugin2.currentServices!!.audioEffectsManager.activeSessionId)
            assertFalse(plugin2.currentServices!!.mediaScanExecutor.isShutdown)
            assertEquals(0, effectsSuite.eq.releaseCount)
            assertEquals(0, mediaArtwork.releaseCount)
            assertEquals(0, challengeSolver.releaseCount)
        } finally {
            plugin1.onDetachedFromEngine()
        }
    }

    @Test
    fun onDetachedFromEngineReleasesAllEngineScopedServicesOnceAndIsIdempotent() {
        val effectsSuite = TrackingEffectsSuite()
        val mediaArtwork = CountingReleaser()
        val challengeSolver = CountingReleaser()
        val secureSession = CountingReleaser()
        val channels = CountingReleaser()
        val networkHandoff = CountingReleaser()

        val lifecycle = PawsEngineServicesLifecycle<String, String> {
            EngineServicesBundle(
                audioEffectsManager = AudioEffectsManager(effectsSuite.factory),
                mediaArtworkReleaser = mediaArtwork,
                challengeSolverReleaser = challengeSolver,
                secureSessionUnregister = secureSession,
                channelsUnregister = channels,
                mediaScanExecutor = Executors.newSingleThreadExecutor(),
                networkHandoffReleaser = networkHandoff
            )
        }

        val bundle = lifecycle.onAttachedToEngine("shared-audio-engine")
        lifecycle.onAttachedToActivity("MainActivity#1")
        bundle.audioEffectsManager.attachSession(512)
        assertEquals(512, bundle.audioEffectsManager.activeSessionId)

        // Detach engine once -> releases all resources cleanly.
        lifecycle.onDetachedFromEngine()

        assertFalse(lifecycle.isEngineAttached)
        assertNull(lifecycle.currentServices)
        assertNull(lifecycle.currentActivity)
        assertEquals(-1, bundle.audioEffectsManager.activeSessionId)
        assertFalse(bundle.audioEffectsManager.buildCapabilitiesMap()["hasProbedHardware"] as Boolean)
        assertTrue(bundle.mediaScanExecutor.isShutdown)

        assertEquals(1, effectsSuite.eq.releaseCount)
        assertEquals(1, effectsSuite.loudness.releaseCount)
        assertEquals(1, effectsSuite.bassBoost.releaseCount)
        assertEquals(1, effectsSuite.virtualizer.releaseCount)
        assertEquals(1, effectsSuite.reverb.releaseCount)
        assertEquals(1, mediaArtwork.releaseCount)
        assertEquals(1, challengeSolver.releaseCount)
        assertEquals(1, secureSession.releaseCount)
        assertEquals(1, channels.releaseCount)
        assertEquals(1, networkHandoff.releaseCount)

        // Repeated detach calls must be safe no-ops with zero double-release.
        lifecycle.onDetachedFromEngine()
        lifecycle.onDetachedFromEngine()

        assertEquals(1, effectsSuite.eq.releaseCount)
        assertEquals(1, effectsSuite.loudness.releaseCount)
        assertEquals(1, effectsSuite.bassBoost.releaseCount)
        assertEquals(1, effectsSuite.virtualizer.releaseCount)
        assertEquals(1, effectsSuite.reverb.releaseCount)
        assertEquals(1, mediaArtwork.releaseCount)
        assertEquals(1, challengeSolver.releaseCount)
        assertEquals(1, secureSession.releaseCount)
        assertEquals(1, channels.releaseCount)
        assertEquals(1, networkHandoff.releaseCount)
    }

    @Test
    fun onDetachedFromEngineIsolatesReleaserFailuresAndCompletesFullTeardown() {
        val effectsSuite = TrackingEffectsSuite(throwOnRelease = RuntimeException("DSP release failed"))
        val mediaArtwork = CountingReleaser(IllegalStateException("artwork teardown boom"))
        val challengeSolver = CountingReleaser(RuntimeException("solver teardown boom"))
        val secureSession = CountingReleaser(RuntimeException("secure storage boom"))
        val channels = CountingReleaser(RuntimeException("channels boom"))
        val networkHandoff = CountingReleaser(RuntimeException("network handoff boom"))

        val lifecycle = PawsEngineServicesLifecycle<String, String> {
            EngineServicesBundle(
                audioEffectsManager = AudioEffectsManager(effectsSuite.factory),
                mediaArtworkReleaser = mediaArtwork,
                challengeSolverReleaser = challengeSolver,
                secureSessionUnregister = secureSession,
                channelsUnregister = channels,
                mediaScanExecutor = Executors.newSingleThreadExecutor(),
                networkHandoffReleaser = networkHandoff
            )
        }

        val bundle = lifecycle.onAttachedToEngine("shared-audio-engine")
        bundle.audioEffectsManager.attachSession(600)

        // Must not throw even when every single releaser fails.
        lifecycle.onDetachedFromEngine()

        assertFalse(lifecycle.isEngineAttached)
        assertNull(lifecycle.currentServices)
        assertEquals(-1, bundle.audioEffectsManager.activeSessionId)
        assertTrue(bundle.mediaScanExecutor.isShutdown)
        assertEquals(1, channels.releaseCount)
        assertEquals(1, networkHandoff.releaseCount)
        assertEquals(1, secureSession.releaseCount)
        assertEquals(1, effectsSuite.eq.releaseCount)
        assertEquals(1, mediaArtwork.releaseCount)
        assertEquals(1, challengeSolver.releaseCount)
    }

    @Test
    fun onAttachedToEngineIsIdempotentWhileAttachedAndCreatesFreshBundleAfterDetach() {
        var createCount = 0
        val lifecycle = PawsEngineServicesLifecycle<String, String> {
            createCount++
            EngineServicesBundle(
                audioEffectsManager = AudioEffectsManager(TrackingEffectsSuite().factory),
                mediaArtworkReleaser = CountingReleaser(),
                challengeSolverReleaser = CountingReleaser(),
                secureSessionUnregister = CountingReleaser(),
                channelsUnregister = CountingReleaser(),
                mediaScanExecutor = Executors.newSingleThreadExecutor()
            )
        }

        val first = lifecycle.onAttachedToEngine("engine-1")
        val duplicate = lifecycle.onAttachedToEngine("engine-1")
        assertSame(first, duplicate)
        assertEquals(1, createCount)

        lifecycle.onDetachedFromEngine()
        assertTrue(first.mediaScanExecutor.isShutdown)

        val second = lifecycle.onAttachedToEngine("engine-2")
        try {
            assertNotNull(second)
            assertNotSame(first, second)
            assertEquals(2, createCount)
            assertFalse(second.mediaScanExecutor.isShutdown)
        } finally {
            lifecycle.onDetachedFromEngine()
        }
    }

    @Test
    fun audioOutputHelperClassifiesBluetoothTypesAcrossApiLevels() {
        // Classic Bluetooth outputs are recognized on all supported API levels.
        for (sdk in listOf(26, 30, 31, 33, 37)) {
            assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, sdk))
            assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLUETOOTH_SCO, sdk))
        }

        // BLE headset / speaker require API 31 (Android 12 / S).
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_HEADSET, 30))
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_SPEAKER, 30))
        assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_HEADSET, 31))
        assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_SPEAKER, 31))
        assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_HEADSET, 33))

        // BLE broadcast requires API 33 (Android 13 / Tiramisu).
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_BROADCAST, 30))
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_BROADCAST, 31))
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_BROADCAST, 32))
        assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_BROADCAST, 33))
        assertTrue(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BLE_BROADCAST, 37))

        // Non-Bluetooth device types must return false.
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, 35))
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_WIRED_HEADSET, 35))
        assertFalse(AudioOutputHelper.isBluetoothOutputType(AudioDeviceInfo.TYPE_USB_HEADSET, 35))
    }

    @Test
    fun audioOutputHelperClassifiesWiredOutputTypesAccurately() {
        assertTrue(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_WIRED_HEADSET))
        assertTrue(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_WIRED_HEADPHONES))
        assertTrue(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_USB_HEADSET))
        assertTrue(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_USB_DEVICE))
        assertTrue(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_LINE_ANALOG))
        assertTrue(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_LINE_DIGITAL))

        assertFalse(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER))
        assertFalse(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_BUILTIN_EARPIECE))
        assertFalse(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_BLUETOOTH_A2DP))
        assertFalse(AudioOutputHelper.isWiredOutputType(AudioDeviceInfo.TYPE_BLE_HEADSET))
    }

    @Test
    fun audioOutputHelperSanitizesBluetoothNamesAndEnforcesMaxLength() {
        assertEquals("unknown", AudioOutputHelper.sanitizeBluetoothName(null))
        assertEquals("unknown", AudioOutputHelper.sanitizeBluetoothName(""))
        assertEquals("unknown", AudioOutputHelper.sanitizeBluetoothName("   "))
        assertEquals("unknown", AudioOutputHelper.sanitizeBluetoothName("!!! @@@ ///"))

        assertEquals(
            "Sony_WH-1000XM5",
            AudioOutputHelper.sanitizeBluetoothName("  Sony WH-1000XM5  ")
        )
        assertEquals(
            "AirPods_Pro_2nd_Gen",
            AudioOutputHelper.sanitizeBluetoothName("AirPods Pro (2nd Gen)!")
        )
        assertEquals(
            "Galaxy_Buds3_Pro",
            AudioOutputHelper.sanitizeBluetoothName("__Galaxy::Buds3   Pro__")
        )

        val longName = "A".repeat(100)
        val sanitizedLong = AudioOutputHelper.sanitizeBluetoothName(longName)
        assertEquals(AudioOutputHelper.MAX_BT_NAME_LENGTH, sanitizedLong.length)
        assertEquals("A".repeat(64), sanitizedLong)
    }

    @Test
    fun audioOutputHelperEstimatesBluetoothLatencyWithFloorAndSafeFallbacks() {
        // Missing / malformed / invalid AudioManager properties fall back to 150ms floor.
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs(null, null))
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("", "48000"))
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("abc", "48000"))
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("512", "0"))
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("512", "-48000"))
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("-9600", "48000"))

        // Low-latency buffer (256 frames @ 48kHz = 5ms) is bounded below by 150ms floor.
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("256", "48000"))
        assertEquals(150, AudioOutputHelper.estimateBluetoothLatencyMs("4800", "48000"))

        // Large output buffer exceeding floor (9600 frames @ 48kHz = 200ms) is preserved.
        assertEquals(200, AudioOutputHelper.estimateBluetoothLatencyMs("9600", "48000"))
        assertEquals(250, AudioOutputHelper.estimateBluetoothLatencyMs("11025", "44100"))
    }

    @Test
    fun audioOutputHelperResolvesOutputPriorityBluetoothOverWiredOverSpeaker() {
        // 1. Empty outputs -> speaker.
        val speaker = AudioOutputHelper.resolveAudioOutputInfo(emptyList(), sdkInt = 34)
        assertEquals("speaker", speaker["outputKey"])
        assertEquals(false, speaker["isBluetooth"])
        assertEquals(0, speaker["estimatedLatencyMs"])

        // 2. Wired device wins over speaker, and does not query Bluetooth latency.
        var latencyProviderCalls = 0
        val wired = AudioOutputHelper.resolveAudioOutputInfo(
            outputs = listOf(
                AudioOutputHelper.OutputDeviceSnapshot(AudioDeviceInfo.TYPE_BUILTIN_SPEAKER, "Speaker"),
                AudioOutputHelper.OutputDeviceSnapshot(AudioDeviceInfo.TYPE_USB_HEADSET, "USB DAC")
            ),
            sdkInt = 34,
            latencyProvider = {
                latencyProviderCalls++
                180
            }
        )
        assertEquals("wired", wired["outputKey"])
        assertEquals(false, wired["isBluetooth"])
        assertEquals(0, wired["estimatedLatencyMs"])
        assertEquals(0, latencyProviderCalls)

        // 3. Bluetooth wins over wired and sanitizes product name + estimates latency.
        val bt = AudioOutputHelper.resolveAudioOutputInfo(
            outputs = listOf(
                AudioOutputHelper.OutputDeviceSnapshot(AudioDeviceInfo.TYPE_WIRED_HEADPHONES, "Wired"),
                AudioOutputHelper.OutputDeviceSnapshot(
                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                    "Bose QC Ultra (BT)"
                )
            ),
            sdkInt = 34,
            latencyProvider = {
                latencyProviderCalls++
                185
            }
        )
        assertEquals("bluetooth:Bose_QC_Ultra_BT", bt["outputKey"])
        assertEquals(true, bt["isBluetooth"])
        assertEquals(185, bt["estimatedLatencyMs"])
        assertEquals(1, latencyProviderCalls)

        // 4. BLE broadcast is ignored on API 32 (falls back to speaker) and recognized on API 33.
        val bleBroadcastOnly = listOf(
            AudioOutputHelper.OutputDeviceSnapshot(AudioDeviceInfo.TYPE_BLE_BROADCAST, "Auracast")
        )
        val onApi32 = AudioOutputHelper.resolveAudioOutputInfo(bleBroadcastOnly, sdkInt = 32)
        assertEquals("speaker", onApi32["outputKey"])
        assertEquals(false, onApi32["isBluetooth"])

        val onApi33 = AudioOutputHelper.resolveAudioOutputInfo(
            outputs = bleBroadcastOnly,
            sdkInt = 33,
            latencyProvider = { 160 }
        )
        assertEquals("bluetooth:Auracast", onApi33["outputKey"])
        assertEquals(true, onApi33["isBluetooth"])
        assertEquals(160, onApi33["estimatedLatencyMs"])
    }
}
