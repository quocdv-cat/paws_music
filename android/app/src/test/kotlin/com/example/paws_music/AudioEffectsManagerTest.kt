package com.example.paws_music

import org.junit.Assert.assertEquals
import org.junit.Test

class AudioEffectsManagerTest {
    @Test
    fun normalizeEffectStrengthClampsAndScales() {
        assertEquals(0.toShort(), AudioEffectsManager.normalizeEffectStrength(-0.5))
        assertEquals(0.toShort(), AudioEffectsManager.normalizeEffectStrength(0.0))
        assertEquals(500.toShort(), AudioEffectsManager.normalizeEffectStrength(0.5))
        assertEquals(1000.toShort(), AudioEffectsManager.normalizeEffectStrength(1.0))
        assertEquals(1000.toShort(), AudioEffectsManager.normalizeEffectStrength(2.4))
    }

    @Test
    fun clampReverbPresetBoundsRange() {
        assertEquals(0, AudioEffectsManager.clampReverbPreset(-3))
        assertEquals(0, AudioEffectsManager.clampReverbPreset(0))
        assertEquals(4, AudioEffectsManager.clampReverbPreset(4))
        assertEquals(6, AudioEffectsManager.clampReverbPreset(6))
        assertEquals(6, AudioEffectsManager.clampReverbPreset(99))
    }
}
