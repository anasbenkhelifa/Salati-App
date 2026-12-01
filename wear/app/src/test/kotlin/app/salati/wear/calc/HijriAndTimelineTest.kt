package app.salati.wear.calc

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

class HijriAndTimelineTest {

    /**
     * ICU's Umm al-Qura calendar (what the watch uses) must put Ramadan on the
     * same Gregorian days as package:hijri (what the phone uses), otherwise
     * the Umm al-Qura Isha differs by 30 min on boundary days. The two tables
     * agree on every Ramadan day through 1452 AH (2031); they differ on one
     * boundary day in 1453 and 1454 AH (listed below), see wear/README.md.
     */
    @Test
    fun icuUmmAlQuraRamadanMatchesThePhonesHijriCalendar() {
        val knownDifferences = mapOf(
            LocalDate.parse("2031-12-15") to 8, // package:hijri: 1 Ramadan 1453
            LocalDate.parse("2033-01-02") to 9, // package:hijri: 1 Shawwal 1454
        )
        fun check(date: LocalDate, phoneMonth: Int) =
            assertEquals(date.toString(), knownDifferences[date] ?: phoneMonth, Icu4jHijri.hijriMonth(date))

        val stream = javaClass.classLoader.getResourceAsStream("ramadan_reference.csv")!!
        val rows = stream.bufferedReader().readLines()
            .filter { it.isNotBlank() && !it.startsWith("#") && !it.startsWith("hijri_year") }
        assertTrue(rows.size >= 10)
        for (row in rows) {
            val (_, first, last) = row.split(',')
            val firstDay = LocalDate.parse(first)
            val lastDay = LocalDate.parse(last)
            check(firstDay.minusDays(1), 8)
            check(firstDay, 9)
            check(firstDay.plusDays(1), 9)
            check(lastDay, 9)
            check(lastDay.plusDays(1), 10)
        }
    }

    private val london = CalculationConfig(51.5074, -0.1278, CalculationMethodId.MWL, Madhab.SHAFI)
    private val zone = ZoneId.of("Europe/London")

    @Test
    fun nextAndPreviousAcrossMidnight() {
        val timeline = PrayerTimeline.build(london, LocalDate.parse("2026-06-21"), zone, Icu4jHijri)
        val today = timeline.day(LocalDate.parse("2026-06-21"))!!
        // Between Isha (23:27) and midnight: next is tomorrow's Fajr.
        val lateEvening = Instant.parse("2026-06-21T22:45:00Z") // 23:45 BST
        val next = timeline.next(lateEvening)!!
        assertEquals(Prayer.FAJR, next.prayer)
        assertEquals(timeline.day(LocalDate.parse("2026-06-22"))!!.fajr, next.time)
        assertEquals(PrayerEvent(Prayer.ISHA, today.isha), timeline.previous(lateEvening))
        // Exactly at a prayer: it is the previous one, the next is the following.
        assertEquals(Prayer.ASR, timeline.previous(today.asr)!!.prayer)
        assertEquals(Prayer.MAGHRIB, timeline.next(today.asr)!!.prayer)
    }

    @Test
    fun ishaAfterMidnightIsStillUpcomingEarlyInTheMorning() {
        val tromso = CalculationConfig(69.6492, 18.9553, CalculationMethodId.MWL, Madhab.SHAFI)
        val oslo = ZoneId.of("Europe/Oslo")
        val timeline = PrayerTimeline.build(tromso, LocalDate.parse("2026-06-22"), oslo, Icu4jHijri)
        val yesterday = timeline.day(LocalDate.parse("2026-06-21"))!!
        // Yesterday's Isha is at 00:21 local on the 22nd.
        val justAfterMidnight = Instant.parse("2026-06-21T22:10:00Z") // 00:10 CEST on the 22nd
        assertEquals(PrayerEvent(Prayer.ISHA, yesterday.isha), timeline.next(justAfterMidnight))
    }

    @Test
    fun progressGoesFromZeroToOne() {
        val timeline = PrayerTimeline.build(london, LocalDate.parse("2026-03-20"), zone, Icu4jHijri)
        val d = timeline.day(LocalDate.parse("2026-03-20"))!!
        assertEquals(0f, timeline.progress(d.dhuhr), 0f)
        val mid = d.dhuhr.plusSeconds((d.asr.epochSecond - d.dhuhr.epochSecond) / 2)
        assertEquals(0.5f, timeline.progress(mid), 0.01f)
        assertEquals(0f, timeline.progress(d.asr), 0f) // a new interval starts
    }

    @Test
    fun eventsAreOrderedFivePerDay() {
        val timeline = PrayerTimeline.build(london, LocalDate.parse("2026-10-25"), zone, Icu4jHijri, daysAhead = 2)
        assertEquals(4 * 5, timeline.events.size)
        assertEquals(timeline.events.sortedBy { it.time }, timeline.events)
        assertTrue(timeline.events.none { it.prayer == Prayer.SUNRISE })
    }
}
