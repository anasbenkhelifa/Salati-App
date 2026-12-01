package app.salati.wear.data

import android.content.Context
import android.text.format.DateFormat
import app.salati.wear.R
import app.salati.wear.calc.CalculationMethodId
import app.salati.wear.calc.Madhab
import app.salati.wear.calc.Prayer
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/**
 * Display helpers. Digits are always Western (0-9), like the phone app:
 * java.time formatters use DecimalStyle.STANDARD unless told otherwise, and
 * numbers are formatted with Locale.ROOT.
 */
object Formats {

    /** "15:42" or "3:42 PM", following the watch's 12/24-hour setting. */
    fun time(context: Context, instant: Instant, zone: ZoneId = ZoneId.systemDefault()): String {
        val pattern = if (DateFormat.is24HourFormat(context)) "HH:mm" else "h:mm a"
        return DateTimeFormatter.ofPattern(pattern, locale(context)).withZone(zone).format(instant)
    }

    /** "1:05:09" / "5:09" (seconds shown), never negative. */
    fun countdown(remaining: Duration): String {
        val s = remaining.seconds.coerceAtLeast(0)
        val h = s / 3600
        val m = (s % 3600) / 60
        val sec = s % 60
        return if (h > 0) String.format(Locale.ROOT, "%d:%02d:%02d", h, m, sec)
        else String.format(Locale.ROOT, "%d:%02d", m, sec)
    }

    /** "1:05" (hours:minutes, rounded up so it never shows 0:00 before the time). */
    fun countdownMinutes(remaining: Duration): String {
        val totalMinutes = (remaining.seconds.coerceAtLeast(0) + 59) / 60
        return String.format(Locale.ROOT, "%d:%02d", totalMinutes / 60, totalMinutes % 60)
    }

    fun coordinates(latitude: Double, longitude: Double): String =
        String.format(Locale.ROOT, "%.3f°, %.3f°", latitude, longitude)

    fun prayerName(context: Context, prayer: Prayer): String = context.getString(
        when (prayer) {
            Prayer.FAJR -> R.string.fajr
            Prayer.SUNRISE -> R.string.sunrise
            Prayer.DHUHR -> R.string.dhuhr
            Prayer.ASR -> R.string.asr
            Prayer.MAGHRIB -> R.string.maghrib
            Prayer.ISHA -> R.string.isha
        },
    )

    fun methodName(context: Context, method: CalculationMethodId): String = context.getString(
        when (method) {
            CalculationMethodId.MWL -> R.string.method_mwl
            CalculationMethodId.ISNA -> R.string.method_isna
            CalculationMethodId.EGYPT -> R.string.method_egypt
            CalculationMethodId.UMM_AL_QURA -> R.string.method_umm_al_qura
            CalculationMethodId.KARACHI -> R.string.method_karachi
            CalculationMethodId.DUBAI -> R.string.method_dubai
            CalculationMethodId.QATAR -> R.string.method_qatar
            CalculationMethodId.KUWAIT -> R.string.method_kuwait
            CalculationMethodId.SINGAPORE -> R.string.method_singapore
            CalculationMethodId.TEHRAN -> R.string.method_tehran
            CalculationMethodId.TURKEY -> R.string.method_turkey
            CalculationMethodId.ALGERIA -> R.string.method_algeria
            CalculationMethodId.FRANCE -> R.string.method_france
            CalculationMethodId.JAKIM -> R.string.method_jakim
            CalculationMethodId.TUNISIA -> R.string.method_tunisia
            CalculationMethodId.JORDAN -> R.string.method_jordan
            CalculationMethodId.MOROCCO -> R.string.method_morocco
        },
    )

    fun madhabName(context: Context, madhab: Madhab): String = context.getString(
        if (madhab == Madhab.HANAFI) R.string.asr_hanafi else R.string.asr_standard,
    )

    private fun locale(context: Context): Locale = context.resources.configuration.locales[0]
}
