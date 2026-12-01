package app.salati.wear.calc

import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.Duration
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * Readable spot checks. Expected wall-clock times were printed from the
 * phone's Dart implementation (same source as dart_reference.csv) and
 * converted to each city's timezone.
 */
class KnownCitiesTest {

    private val fmt = DateTimeFormatter.ofPattern("MM-dd HH:mm")

    private fun times(
        lat: Double, lon: Double, method: CalculationMethodId, madhab: Madhab,
        date: String, zone: String,
    ): List<String> {
        val day = PrayerTimeline.computeDay(
            CalculationConfig(lat, lon, method, madhab), LocalDate.parse(date), Icu4jHijri,
        )
        val z = ZoneId.of(zone)
        return Prayer.entries.map { day[it].atZone(z).format(fmt) }
    }

    private fun expect(date: String, vararg hm: String): List<String> {
        val md = date.substring(5)
        return hm.map { if (it.length == 5) "$md $it" else it }
    }

    @Test
    fun meccaUmmAlQuraOutsideRamadan() {
        assertEquals(
            expect("2026-12-21", "05:32", "06:54", "12:19", "15:23", "17:44", "19:14"),
            times(21.4225, 39.8262, CalculationMethodId.UMM_AL_QURA, Madhab.SHAFI, "2026-12-21", "Asia/Riyadh"),
        )
    }

    @Test
    fun meccaUmmAlQuraInRamadanIshaIs120MinutesAfterMaghrib() {
        // 1 Ramadan 1448 = 2027-02-08 (Umm al-Qura)
        val t = times(21.4225, 39.8262, CalculationMethodId.UMM_AL_QURA, Madhab.SHAFI, "2027-02-08", "Asia/Riyadh")
        assertEquals(expect("2027-02-08", "05:38", "06:55", "12:35", "15:50", "18:15", "20:15"), t)
        val day = PrayerTimeline.computeDay(
            CalculationConfig(21.4225, 39.8262, CalculationMethodId.UMM_AL_QURA, Madhab.SHAFI),
            LocalDate.parse("2027-02-08"), Icu4jHijri,
        )
        assertEquals(Duration.ofMinutes(120), Duration.between(day.maghrib, day.isha))
    }

    @Test
    fun algiersAlgerianMinistry() {
        assertEquals(
            expect("2026-06-21", "03:38", "05:29", "12:51", "16:42", "20:14", "21:55"),
            times(36.7538, 3.0588, CalculationMethodId.ALGERIA, Madhab.SHAFI, "2026-06-21", "Africa/Algiers"),
        )
    }

    @Test
    fun casablancaMoroccanMinistry() {
        assertEquals(
            expect("2026-12-21", "05:57", "07:28", "12:33", "15:08", "17:31", "18:50"),
            times(33.5731, -7.5898, CalculationMethodId.MOROCCO, Madhab.SHAFI, "2026-12-21", "Africa/Casablanca"),
        )
    }

    @Test
    fun londonSummerUsesTheTwilightAngleRule() {
        // Above 48°: angle-based rule, so Isha and Fajr don't collapse onto
        // the middle of the night.
        assertEquals(
            expect("2026-06-21", "02:31", "04:43", "13:03", "17:25", "21:22", "23:27"),
            times(51.5074, -0.1278, CalculationMethodId.MWL, Madhab.SHAFI, "2026-06-21", "Europe/London"),
        )
    }

    @Test
    fun karachiHanafiAsr() {
        val hanafi = times(24.8607, 67.0011, CalculationMethodId.KARACHI, Madhab.HANAFI, "2026-03-20", "Asia/Karachi")
        val shafi = times(24.8607, 67.0011, CalculationMethodId.KARACHI, Madhab.SHAFI, "2026-03-20", "Asia/Karachi")
        assertEquals(expect("2026-03-20", "05:20", "06:36", "12:41", "17:02", "18:43", "19:59"), hanafi)
        assertEquals("03-20 16:06", shafi[Prayer.ASR.ordinal])
    }

    @Test
    fun tehranMaghribAngle() {
        assertEquals(
            expect("2026-06-21", "03:02", "04:49", "12:06", "15:55", "19:45", "20:44"),
            times(35.6892, 51.3890, CalculationMethodId.TEHRAN, Madhab.SHAFI, "2026-06-21", "Asia/Tehran"),
        )
    }

    @Test
    fun tromsoPolarDayAndNightFallBackToTheNearestLatitude() {
        assertEquals(
            listOf("06-21 01:09", "06-21 01:45", "06-21 12:47", "06-21 17:41", "06-21 23:47", "06-22 00:21"),
            times(69.6492, 18.9553, CalculationMethodId.MWL, Madhab.SHAFI, "2026-06-21", "Europe/Oslo"),
        )
        assertEquals(
            expect("2026-12-21", "06:13", "09:55", "11:43", "11:56", "13:30", "17:02"),
            times(69.6492, 18.9553, CalculationMethodId.MWL, Madhab.SHAFI, "2026-12-21", "Europe/Oslo"),
        )
    }

    @Test
    fun osloQatarIntervalMethodUsesSeventhOfTheNight() {
        assertEquals(
            listOf("06-21 03:09", "06-21 03:54", "06-21 13:19", "06-21 18:00", "06-21 22:44", "06-22 00:14"),
            times(59.9139, 10.7522, CalculationMethodId.QATAR, Madhab.SHAFI, "2026-06-21", "Europe/Oslo"),
        )
    }

    @Test
    fun highLatitudeRuleSelection() {
        val mwl = CalculationMethodId.MWL.parametersFor(LocalDate.parse("2026-06-21"), Icu4jHijri)
        val qatar = CalculationMethodId.QATAR.parametersFor(LocalDate.parse("2026-06-21"), Icu4jHijri)
        val uq = CalculationMethodId.UMM_AL_QURA.parametersFor(LocalDate.parse("2026-06-21"), Icu4jHijri)
        assertEquals(HighLatitudeRule.MIDDLE_OF_THE_NIGHT, PrayerEngine.highLatitudeRuleFor(47.9, mwl))
        assertEquals(HighLatitudeRule.TWILIGHT_ANGLE, PrayerEngine.highLatitudeRuleFor(48.0, mwl))
        assertEquals(HighLatitudeRule.TWILIGHT_ANGLE, PrayerEngine.highLatitudeRuleFor(-51.0, mwl))
        assertEquals(HighLatitudeRule.SEVENTH_OF_THE_NIGHT, PrayerEngine.highLatitudeRuleFor(60.0, qatar))
        // The phone sets ishaAngle = 0 for Umm al-Qura (non-null).
        assertEquals(HighLatitudeRule.TWILIGHT_ANGLE, PrayerEngine.highLatitudeRuleFor(60.0, uq))
    }
}
