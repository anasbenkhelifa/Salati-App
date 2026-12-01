package com.example.adhan_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.log10

/**
 * The adhan "gentle start" gain ramp (pure math).
 * Run: ./gradlew testDebugUnitTest (no device needed).
 */
class AdhanFadeInTest {

    private val d = AdhanFadeIn.DURATION_MS

    @Test
    fun `starts quiet and ends at exactly full gain`() {
        assertEquals(AdhanFadeIn.START_GAIN, AdhanFadeIn.gainAt(0), 1e-6f)
        assertEquals(1f, AdhanFadeIn.gainAt(d), 0f)
        assertEquals(1f, AdhanFadeIn.gainAt(d + 5_000), 0f)
        assertEquals(1f, AdhanFadeIn.gainAt(Long.MAX_VALUE), 0f)
    }

    @Test
    fun `before the start it holds the start gain`() {
        assertEquals(AdhanFadeIn.START_GAIN, AdhanFadeIn.gainAt(-1_000), 1e-6f)
    }

    @Test
    fun `rises monotonically and stays within bounds`() {
        var previous = 0f
        var t = 0L
        while (t <= d) {
            val g = AdhanFadeIn.gainAt(t)
            assertTrue("gain $g at $t below the previous $previous", g >= previous)
            assertTrue(g in AdhanFadeIn.START_GAIN..1f)
            previous = g
            t += AdhanFadeIn.STEP_MS
        }
        assertEquals(1f, previous, 0f)
    }

    @Test
    fun `is linear in decibels (perceptually even)`() {
        fun db(g: Float) = 20 * log10(g.toDouble())
        // -20 dB → 0 dB: halfway in time is -10 dB
        assertEquals(-20.0, db(AdhanFadeIn.gainAt(0)), 1e-3)
        assertEquals(-10.0, db(AdhanFadeIn.gainAt(d / 2)), 1e-3)
        assertEquals(-5.0, db(AdhanFadeIn.gainAt(d * 3 / 4)), 1e-3)
    }

    @Test
    fun `no duration means no fade`() {
        assertEquals(1f, AdhanFadeIn.gainAt(0, durationMs = 0), 0f)
        assertEquals(1f, AdhanFadeIn.gainAt(0, durationMs = -5), 0f)
        assertFalse(AdhanFadeIn.isRunning(0, durationMs = 0))
    }

    @Test
    fun `a silent start gain is clamped so the ramp still rises`() {
        val g0 = AdhanFadeIn.gainAt(0, startGain = 0f)
        assertTrue(g0 > 0f)
        assertTrue(AdhanFadeIn.gainAt(d / 2, startGain = 0f) > g0)
        assertEquals(1f, AdhanFadeIn.gainAt(d, startGain = 0f), 0f)
    }

    @Test
    fun `the ramp runs until the duration, then stops`() {
        assertTrue(AdhanFadeIn.isRunning(0))
        assertTrue(AdhanFadeIn.isRunning(d - 1))
        assertFalse(AdhanFadeIn.isRunning(d))
        // About 8 seconds, from a tenth of full gain
        assertEquals(8_000L, AdhanFadeIn.DURATION_MS)
        assertEquals(0.1f, AdhanFadeIn.START_GAIN, 0f)
    }
}
