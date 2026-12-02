package com.example.paws_music

import android.media.audiofx.BassBoost
import android.media.audiofx.PresetReverb
import android.media.audiofx.Virtualizer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/**
 * Manages hardware-backed Android AudioEffect instances (BassBoost, Virtualizer,
 * and PresetReverb) bound to ExoPlayer's active audioSessionId.
 */
class AudioEffectsManager {
    companion object {
        const val CHANNEL_NAME = "com.example.paws_music/audio_effects"
    }

    private var bassBoost: BassBoost? = null
    private var virtualizer: Virtualizer? = null
    private var presetReverb: PresetReverb? = null

    private var bassBoostSupported = false
    private var virtualizerSupported = false
    private var reverbSupported = false
    private var currentSessionId = -1

    private var lastEnabled = true
    private var lastBassBoost = 0.0
    private var lastVirtualizer = 0.0
    private var lastReverbPreset = 0

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "attachSession" -> {
                        val sessionId = call.argument<Number>("audioSessionId")?.toInt() ?: 0
                        result.success(attachSession(sessionId))
                    }

                    "setEffects" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        val bass = call.argument<Number>("bassBoost")?.toDouble() ?: 0.0
                        val virt = call.argument<Number>("virtualizer")?.toDouble() ?: 0.0
                        val reverbPreset = call.argument<Number>("reverbPreset")?.toInt() ?: 0
                        result.success(setEffects(enabled, bass, virt, reverbPreset))
                    }

                    "release" -> {
                        release()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun attachSession(audioSessionId: Int): Map<String, Any> {
        if (audioSessionId <= 0) {
            release()
            return buildCapabilitiesMap()
        }

        if (audioSessionId == currentSessionId &&
            (bassBoost != null || virtualizer != null || presetReverb != null)
        ) {
            return buildCapabilitiesMap()
        }

        release()
        currentSessionId = audioSessionId

        try {
            val bb = BassBoost(0, audioSessionId)
            bassBoost = bb
            bassBoostSupported = bb.strengthSupported
        } catch (_: Throwable) {
            bassBoost = null
            bassBoostSupported = false
        }

        try {
            val virt = Virtualizer(0, audioSessionId)
            virtualizer = virt
            virtualizerSupported = virt.strengthSupported
        } catch (_: Throwable) {
            virtualizer = null
            virtualizerSupported = false
        }

        try {
            val rev = PresetReverb(0, audioSessionId)
            presetReverb = rev
            reverbSupported = true
        } catch (_: Throwable) {
            presetReverb = null
            reverbSupported = false
        }

        applyCurrentEffectParameters()
        return buildCapabilitiesMap()
    }

    private fun setEffects(
        enabled: Boolean,
        bassBoostLevel: Double,
        virtualizerLevel: Double,
        reverbPreset: Int
    ): Map<String, Any> {
        lastEnabled = enabled
        lastBassBoost = bassBoostLevel.coerceIn(0.0, 1.0)
        lastVirtualizer = virtualizerLevel.coerceIn(0.0, 1.0)
        lastReverbPreset = reverbPreset.coerceIn(0, 6)

        applyCurrentEffectParameters()
        return buildCapabilitiesMap()
    }

    private fun applyCurrentEffectParameters() {
        val bb = bassBoost
        if (bb != null) {
            try {
                val shouldEnable = lastEnabled && lastBassBoost > 0.0
                if (bassBoostSupported) {
                    val strength = (lastBassBoost * 1000.0).roundToInt().coerceIn(0, 1000).toShort()
                    bb.setStrength(strength)
                }
                bb.enabled = shouldEnable
            } catch (_: Throwable) {
                bassBoostSupported = false
            }
        }

        val virt = virtualizer
        if (virt != null) {
            try {
                val shouldEnable = lastEnabled && lastVirtualizer > 0.0
                if (virtualizerSupported) {
                    val strength = (lastVirtualizer * 1000.0).roundToInt().coerceIn(0, 1000).toShort()
                    virt.setStrength(strength)
                }
                virt.enabled = shouldEnable
            } catch (_: Throwable) {
                virtualizerSupported = false
            }
        }

        val rev = presetReverb
        if (rev != null) {
            try {
                val shouldEnable = lastEnabled && lastReverbPreset > 0
                val preset = if (shouldEnable) {
                    lastReverbPreset.toShort()
                } else {
                    PresetReverb.PRESET_NONE
                }
                rev.preset = preset
                rev.enabled = shouldEnable
            } catch (_: Throwable) {
                reverbSupported = false
            }
        }
    }

    private fun release() {
        try {
            bassBoost?.release()
        } catch (_: Throwable) {
        }
        bassBoost = null

        try {
            virtualizer?.release()
        } catch (_: Throwable) {
        }
        virtualizer = null

        try {
            presetReverb?.release()
        } catch (_: Throwable) {
        }
        presetReverb = null

        bassBoostSupported = false
        virtualizerSupported = false
        reverbSupported = false
        currentSessionId = -1
    }

    private fun buildCapabilitiesMap(): Map<String, Any> {
        return mapOf(
            "bassBoostSupported" to bassBoostSupported,
            "virtualizerSupported" to virtualizerSupported,
            "reverbSupported" to reverbSupported,
            "isHardwareSupported" to (bassBoostSupported || virtualizerSupported || reverbSupported)
        )
    }
}
