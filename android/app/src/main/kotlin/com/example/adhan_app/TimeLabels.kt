package com.example.adhan_app

import android.content.Context
import java.util.Locale

/**
 * Formats a prayer's wall-clock "HH:mm" label for native surfaces
 * (notifications, widget) following the phone's 12/24-hour setting, always
 * with Western digits (the app's rule, regardless of system locale).
 */
object TimeLabels {
    /** [withPeriod]=false omits AM/PM (compact rows where space is tight). */
    fun format(context: Context, label: String, lang: String, withPeriod: Boolean = true): String =
        format(label, lang, android.text.format.DateFormat.is24HourFormat(context), withPeriod)

    /** Pure formatter (unit-tested). */
    fun format(label: String, lang: String, is24h: Boolean, withPeriod: Boolean = true): String {
        val parts = label.trim().split(":")
        val hour = parts.getOrNull(0)?.trim()?.toIntOrNull() ?: return label
        val minute = parts.getOrNull(1)?.trim()?.split(" ")?.get(0)?.toIntOrNull() ?: return label
        if (is24h) {
            return String.format(Locale.US, "%02d:%02d", hour, minute)
        }
        val hour12 = when {
            hour == 0 -> 12
            hour > 12 -> hour - 12
            else -> hour
        }
        if (!withPeriod) return String.format(Locale.US, "%d:%02d", hour12, minute)
        val period = if (lang == "ar") {
            if (hour >= 12) "م" else "ص"
        } else {
            if (hour >= 12) "PM" else "AM"
        }
        return String.format(Locale.US, "%d:%02d %s", hour12, minute, period)
    }
}
