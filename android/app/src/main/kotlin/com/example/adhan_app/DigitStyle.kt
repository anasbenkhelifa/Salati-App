package com.example.adhan_app

import java.util.Locale
import kotlin.math.abs

/**
 * The live notification's ticking timer is a system chronometer, drawn by
 * SystemUI in the DEVICE locale's digits (Arabic-Indic "٥٩:٣٦" on an ar-EG
 * phone). The app always shows 0-9, so on such phones the countdown is
 * written into the text instead, at minute precision, and re-posted each
 * minute.
 */
object DigitStyle {
    /** Whether numbers in [locale] are drawn with 0-9 (ICU numbering system). */
    fun systemUsesWesternDigits(locale: Locale = Locale.getDefault()): Boolean =
        try {
            android.icu.text.DecimalFormatSymbols.getInstance(locale).zeroDigit == '0'
        } catch (_: Throwable) {
            true
        }

    /**
     * "-1:05" until a prayer (minutes rounded up, so it never shows 0:00
     * before the time) or "+0:12" since one; always Latin digits, wrapped in
     * a left-to-right isolate so the sign stays in front inside Arabic text.
     */
    fun countdownText(millis: Long, countUp: Boolean): String {
        val a = abs(millis)
        val totalMin = if (countUp) a / 60_000L else (a + 59_999L) / 60_000L
        val text = String.format(
            Locale.US, "%s%d:%02d", if (countUp) "+" else "-", totalMin / 60, totalMin % 60
        )
        return "⁦$text⁩"
    }
}
