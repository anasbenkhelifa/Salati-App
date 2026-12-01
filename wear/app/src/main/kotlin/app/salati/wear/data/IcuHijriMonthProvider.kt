package app.salati.wear.data

import android.icu.util.Calendar
import android.icu.util.IslamicCalendar
import android.icu.util.TimeZone
import android.icu.util.ULocale
import app.salati.wear.calc.HijriMonthProvider
import java.time.LocalDate
import java.time.ZoneOffset

/**
 * Umm al-Qura Hijri month from the platform ICU (API 24+). Used only by the
 * Umm al-Qura method (Isha 120 min after Maghrib in Ramadan).
 */
object IcuHijriMonthProvider : HijriMonthProvider {
    override fun hijriMonth(date: LocalDate): Int {
        val calendar = IslamicCalendar(TimeZone.GMT_ZONE, ULocale.ROOT)
        calendar.calculationType = IslamicCalendar.CalculationType.ISLAMIC_UMALQURA
        // Noon UTC of the Gregorian day, like the phone (DateTime(y, m, d, 12))
        calendar.timeInMillis = date.atTime(12, 0).toInstant(ZoneOffset.UTC).toEpochMilli()
        return calendar.get(Calendar.MONTH) + 1 // ICU months are 0-based
    }
}
