package app.salati.wear.calc

import com.ibm.icu.util.Calendar
import com.ibm.icu.util.IslamicCalendar
import com.ibm.icu.util.TimeZone
import com.ibm.icu.util.ULocale
import java.time.LocalDate
import java.time.ZoneOffset

/**
 * Umm al-Qura month via ICU4J — the same ICU API (and data) the app uses
 * through `android.icu.util.IslamicCalendar` on the watch.
 */
object Icu4jHijri : HijriMonthProvider {
    override fun hijriMonth(date: LocalDate): Int {
        val cal = IslamicCalendar(TimeZone.GMT_ZONE, ULocale.ROOT)
        cal.calculationType = IslamicCalendar.CalculationType.ISLAMIC_UMALQURA
        cal.timeInMillis = date.atTime(12, 0).toInstant(ZoneOffset.UTC).toEpochMilli()
        return cal.get(Calendar.MONTH) + 1 // ICU months are 0-based (Ramadan = 8)
    }
}

/** Dart enum name (e.g. "ummAlQura") → Kotlin enum. */
fun methodFromDartName(name: String): CalculationMethodId =
    CalculationMethodId.entries.first { it.name.replace("_", "").equals(name, ignoreCase = true) }

fun madhabFromDartName(name: String): Madhab = Madhab.valueOf(name.uppercase())

/** One row of src/test/resources/dart_reference.csv. */
data class ReferenceRow(
    val city: String,
    val latitude: Double,
    val longitude: Double,
    val method: CalculationMethodId,
    val madhab: Madhab,
    val date: LocalDate,
    /** Fajr, sunrise, Dhuhr, Asr, Maghrib, Isha in epoch minutes (UTC). */
    val minutes: List<Long>,
)

fun readReference(resource: String): List<ReferenceRow> {
    val stream = requireNotNull(ReferenceRow::class.java.classLoader.getResourceAsStream(resource)) {
        "missing test resource $resource"
    }
    return stream.bufferedReader().readLines()
        .filter { it.isNotBlank() && !it.startsWith("#") && !it.startsWith("city,") }
        .map { line ->
            val c = line.split(',')
            ReferenceRow(
                city = c[0],
                latitude = c[1].toDouble(),
                longitude = c[2].toDouble(),
                method = methodFromDartName(c[3]),
                madhab = madhabFromDartName(c[4]),
                date = LocalDate.parse(c[5]),
                minutes = c.subList(6, 12).map { it.toLong() },
            )
        }
}
