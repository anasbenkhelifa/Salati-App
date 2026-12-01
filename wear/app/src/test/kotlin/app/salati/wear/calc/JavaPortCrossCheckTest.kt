package app.salati.wear.calc

import com.batoulapps.adhan.CalculationMethod
import com.batoulapps.adhan.Coordinates
import com.batoulapps.adhan.Madhab as JMadhab
import com.batoulapps.adhan.HighLatitudeRule as JRule
import com.batoulapps.adhan.PrayerAdjustments as JAdjustments
import com.batoulapps.adhan.PrayerTimes
import com.batoulapps.adhan.data.DateComponents
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.LocalDate

/**
 * [PrayerEngine.computeDay] re-assembles the Dart `PrayerTimes` on top of the
 * Java port's astronomy. Wherever the Java port's own `PrayerTimes` can
 * express the same parameters (everything but Tehran's Maghrib angle), both
 * must agree exactly — this guards the port against drifting from the
 * library it builds on.
 */
class JavaPortCrossCheckTest {

    private val cities = listOf(
        21.4225 to 39.8262, 36.7538 to 3.0588, 51.5074 to -0.1278, 24.8607 to 67.0011,
        59.9139 to 10.7522, -33.9249 to 18.4241, -54.8019 to -68.3030, 61.2181 to -149.9003,
        -36.8485 to 174.7633, 64.1466 to -21.9426,
    )

    private fun javaParams(p: CalculationParameters): com.batoulapps.adhan.CalculationParameters {
        val j = if (p.ishaInterval > 0) {
            com.batoulapps.adhan.CalculationParameters(p.fajrAngle, p.ishaInterval, CalculationMethod.OTHER)
        } else {
            com.batoulapps.adhan.CalculationParameters(p.fajrAngle, p.ishaAngle!!, CalculationMethod.OTHER)
        }
        p.ishaAngle?.let { j.ishaAngle = it }
        val m = p.methodAdjustments
        j.methodAdjustments = JAdjustments(m.fajr, m.sunrise, m.dhuhr, m.asr, m.maghrib, m.isha)
        j.madhab = if (p.madhab == Madhab.HANAFI) JMadhab.HANAFI else JMadhab.SHAFI
        j.highLatitudeRule = when (p.highLatitudeRule) {
            HighLatitudeRule.MIDDLE_OF_THE_NIGHT -> JRule.MIDDLE_OF_THE_NIGHT
            HighLatitudeRule.SEVENTH_OF_THE_NIGHT -> JRule.SEVENTH_OF_THE_NIGHT
            HighLatitudeRule.TWILIGHT_ANGLE -> JRule.TWILIGHT_ANGLE
        }
        return j
    }

    @Test
    fun engineMatchesJavaPrayerTimes() {
        var compared = 0
        for (method in CalculationMethodId.entries.filter { it != CalculationMethodId.TEHRAN }) {
            for ((lat, lon) in cities) {
                for (madhab in Madhab.entries) {
                    var date = LocalDate.parse("2026-01-03")
                    while (date.year == 2026) {
                        val base = method.parametersFor(date, Icu4jHijri).copy(madhab = madhab)
                        val p = base.copy(highLatitudeRule = PrayerEngine.highLatitudeRuleFor(lat, base))
                        val ours = PrayerEngine.computeDay(lat, lon, date, p)
                        val java = PrayerTimes(
                            Coordinates(lat, lon),
                            DateComponents(date.year, date.monthValue, date.dayOfMonth),
                            javaParams(p),
                        )
                        if (ours == null) {
                            assertNull("$method $lat,$lon $date", java.fajr)
                        } else {
                            val msg = "$method $madhab $lat,$lon $date"
                            // The Java port's Dates carry the current wall-clock
                            // milliseconds (see PrayerEngine), so compare minutes.
                            fun minute(d: java.util.Date) = d.time / 60_000
                            val expected = listOf(java.fajr, java.sunrise, java.dhuhr, java.asr, java.maghrib, java.isha)
                                .map(::minute)
                            val actual = Prayer.entries.map { ours[it] }
                            assertEquals(msg, expected, actual.map { it.epochSecond / 60 })
                            assertTrue(msg, actual.all { it.epochSecond % 60 == 0L && it.nano == 0 })
                            compared++
                        }
                        date = date.plusDays(11)
                    }
                }
            }
        }
        assert(compared > 5000) { "only $compared days compared" }
    }
}
