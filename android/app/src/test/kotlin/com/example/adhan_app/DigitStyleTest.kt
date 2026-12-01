package com.example.adhan_app

import org.junit.Assert.assertEquals
import org.junit.Test

class DigitStyleTest {
    private fun plain(s: String) = s.removePrefix("⁦").removeSuffix("⁩")

    @Test
    fun countdownRoundsUpSoItNeverShowsZeroBeforeThePrayer() {
        assertEquals("-1:05", plain(DigitStyle.countdownText(64 * 60_000L + 1_000L, countUp = false)))
        assertEquals("-0:01", plain(DigitStyle.countdownText(5_000L, countUp = false)))
        assertEquals("-2:00", plain(DigitStyle.countdownText(120 * 60_000L, countUp = false)))
    }

    @Test
    fun countUpRoundsDown() {
        assertEquals("+0:12", plain(DigitStyle.countdownText(12 * 60_000L + 59_000L, countUp = true)))
        assertEquals("+0:00", plain(DigitStyle.countdownText(30_000L, countUp = true)))
    }

    @Test
    fun alwaysLatinDigitsAndIsolated() {
        val s = DigitStyle.countdownText(3 * 60_000L, countUp = false)
        assertEquals('⁦', s.first())
        assertEquals('⁩', s.last())
        assert(plain(s).all { it in "0123456789:-+" })
    }
}
