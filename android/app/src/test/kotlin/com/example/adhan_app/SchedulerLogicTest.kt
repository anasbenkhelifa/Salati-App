package com.example.adhan_app

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

/**
 * Pure scheduling logic: which occurrence each prayer alarm is armed for,
 * how cached days are interpreted, and the live-notification window.
 * Run: ./gradlew testDebugUnitTest (no device needed).
 */
class SchedulerLogicTest {

    private val minute = 60_000L
    private val hour = 60 * minute

    private fun day(key: String, fajr: Long, step: Long = 3 * hour) = AdhanAlarmScheduler.PrayerDay(
        dateKey = key,
        epochs = LongArray(5) { fajr + it * step },
        labels = arrayOf("04:00", "07:00", "10:00", "13:00", "16:00"),
        sunriseEpoch = null,
        nextFajrEpoch = null,
        isProjected = false
    )

    @Test
    fun `each prayer is armed for its earliest future occurrence`() {
        val base = 1_800_000_000_000L
        val today = day("2027-01-15", base)
        val tomorrow = day("2027-01-16", base + 24 * hour)
        val now = base + 7 * hour // after Dhuhr (base+3h) and Asr (base+6h)
        val next = AdhanAlarmScheduler.selectNextOccurrences(listOf(today, tomorrow), now, null)
        assertEquals("2027-01-16", next[0]!!.first.dateKey) // Fajr → tomorrow
        assertEquals("2027-01-16", next[1]!!.first.dateKey) // Dhuhr → tomorrow
        assertEquals("2027-01-16", next[2]!!.first.dateKey) // Asr → tomorrow
        assertEquals("2027-01-15", next[3]!!.first.dateKey) // Maghrib → today
        assertEquals(base + 9 * hour, next[3]!!.second)
    }

    @Test
    fun `the chain never ends after Isha`() {
        val base = 1_800_000_000_000L
        val days = listOf(day("d0", base), day("d1", base + 24 * hour))
        val afterIsha = base + 13 * hour
        val next = AdhanAlarmScheduler.selectNextOccurrences(days, afterIsha, null)
        for (i in 0..4) assertNotNull("prayer $i must stay armed", next[i])
    }

    @Test
    fun `an already-fired occurrence is not re-armed`() {
        val base = 1_800_000_000_000L
        val today = day("2027-01-15", base)
        val tomorrow = day("2027-01-16", base + 24 * hour)
        val now = base - minute // just before today's Fajr
        val next = AdhanAlarmScheduler.selectNextOccurrences(listOf(today, tomorrow), now, "Fajr_2027-01-15")
        assertEquals("2027-01-16", next[0]!!.first.dateKey)
    }

    @Test
    fun `yesterday's after-midnight Isha is still armed`() {
        val base = 1_800_000_000_000L
        // Yesterday: Isha at base + 25h (i.e. 1 a.m. today)
        val yesterday = AdhanAlarmScheduler.PrayerDay(
            "y", longArrayOf(base, base + 8 * hour, base + 12 * hour, base + 17 * hour, base + 25 * hour),
            arrayOf("02:30", "13:00", "17:00", "21:30", "01:00"), null, null, false
        )
        val today = day("t", base + 24 * hour + 2 * hour)
        val now = base + 24 * hour + 30 * minute // 00:30 today
        val next = AdhanAlarmScheduler.selectNextOccurrences(listOf(yesterday, today), now, null)
        assertEquals("y", next[4]!!.first.dateKey)
        assertEquals(base + 25 * hour, next[4]!!.second)
    }

    @Test
    fun `cached instants are used as-is`() {
        val json = JSONObject().apply {
            put("Fajr", "05:00"); put("Dhuhr", "12:30"); put("Asr", "16:00")
            put("Maghrib", "19:00"); put("Isha", "20:30")
            put("FajrMs", 1L); put("DhuhrMs", 2L); put("AsrMs", 3L)
            put("MaghribMs", 4L); put("IshaMs", 5L); put("NextFajrMs", 6L)
        }
        val d = AdhanAlarmScheduler.prayerDayFromJson("k", Calendar.getInstance(), json, isProjected = false)!!
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), d.epochs.toList())
        assertEquals(6L, d.nextFajrEpoch)
    }

    @Test
    fun `legacy HH-mm days roll an after-midnight Isha to the next day`() {
        val tz = TimeZone.getDefault()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("Europe/London"))
            val json = JSONObject().apply {
                put("Fajr", "02:40"); put("Dhuhr", "13:03"); put("Asr", "17:25")
                put("Maghrib", "21:22"); put("Isha", "00:35")
            }
            val date = Calendar.getInstance().apply { set(2026, Calendar.JUNE, 21, 12, 0) }
            val d = AdhanAlarmScheduler.prayerDayFromJson("k", date, json, isProjected = true)!!
            for (i in 1..4) assertTrue("ordered at $i", d.epochs[i] > d.epochs[i - 1])
            assertTrue(d.isProjected)
        } finally {
            TimeZone.setDefault(tz)
        }
    }

    @Test
    fun `incomplete days are rejected`() {
        val json = JSONObject().apply { put("Fajr", "05:00") }
        assertNull(AdhanAlarmScheduler.prayerDayFromJson("k", Calendar.getInstance(), json, false))
        assertNull(AdhanAlarmScheduler.wallClockEpoch(Calendar.getInstance(), "25:99"))
    }

    @Test
    fun `time labels follow 12 or 24 hour and keep Western digits`() {
        assertEquals("05:07", TimeLabels.format("05:07", "ar", is24h = true))
        assertEquals("5:07 AM", TimeLabels.format("05:07", "en", is24h = false))
        assertEquals("12:00 ص", TimeLabels.format("00:00", "ar", is24h = false))
        assertEquals("1:15 م", TimeLabels.format("13:15", "ar", is24h = false))
        assertEquals("1:15", TimeLabels.format("13:15", "fr", is24h = false, withPeriod = false))
        assertEquals("garbage", TimeLabels.format("garbage", "en", is24h = true))
    }

    @Test
    fun `dynamic live window opens an hour before and closes 30 min after`() {
        val now = 1_800_000_000_000L
        assertTrue(LiveNotification.isInWindow(now + 59 * minute, null, now))
        assertFalse(LiveNotification.isInWindow(now + 61 * minute, null, now))
        assertTrue(LiveNotification.isInWindow(now + 5 * hour, now - 29 * minute, now))
        assertFalse(LiveNotification.isInWindow(now + 5 * hour, now - 31 * minute, now))
        assertFalse(LiveNotification.isInWindow(null, null, now))
    }

    @Test
    fun missedAdhanOnlyForArmedUndeliveredOccurrences() {
        val now = 1_800_000_000_000L
        val hour = 60 * minute
        val armed = mapOf(
            "Fajr_d" to now - 8 * hour,    // delivered
            "Dhuhr_d" to now - 2 * hour,   // never delivered -> missed
            "Asr_d" to now - 2 * minute,   // within grace (late inexact alarm)
            "Maghrib_d" to now + hour      // still pending
        )
        val missed = MissedAdhanTracker.findMissed(armed, setOf("Fajr_d"), now, bootTime = 0L)
        assertEquals(listOf("Dhuhr_d" to now - 2 * hour), missed)
        // Phone switched on after Dhuhr: not the app's fault
        assertTrue(MissedAdhanTracker.findMissed(armed, setOf("Fajr_d"), now, bootTime = now - hour).isEmpty())
    }

    @Test
    fun cacheDaysCountCalendarDaysAcrossDst() {
        val saved = TimeZone.getDefault()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("Europe/Paris"))
            // Spans the March 2026 DST change (a 23-hour day)
            assertEquals(10, Diagnostics.daysBetween("2026-03-25", "2026-04-04"))
            assertEquals(180, Diagnostics.daysBetween("2026-01-01", "2026-06-30"))
        } finally {
            TimeZone.setDefault(saved)
        }
    }

    @Test
    fun lateUndeliveredAlarmKeepsItsSlot() {
        val now = 1_800_000_000_000L
        val hour = 60 * minute
        fun day(key: String, base: Long) = AdhanAlarmScheduler.PrayerDay(
            key, LongArray(5) { base + it * 3 * hour }, Array(5) { "00:00" }, null, null, false
        )
        // Today's Fajr was 2 min ago; tomorrow's is in ~24 h
        val today = day("2027-01-15", now - 2 * minute)
        val tomorrow = day("2027-01-16", now - 2 * minute + 24 * hour)
        // Not armed earlier (fresh setup): skipped, tomorrow's is armed
        val plain = AdhanAlarmScheduler.selectNextOccurrences(listOf(today, tomorrow), now, null)
        assertEquals("2027-01-16", plain[0]!!.first.dateKey)
        // Armed and still undelivered: keeps today's (fires at once)
        val pending = setOf("Fajr_2027-01-15")
        val late = AdhanAlarmScheduler.selectNextOccurrences(listOf(today, tomorrow), now, null, pending)
        assertEquals("2027-01-15", late[0]!!.first.dateKey)
        // Already delivered: never re-armed
        val fired = AdhanAlarmScheduler.selectNextOccurrences(listOf(today, tomorrow), now, "Fajr_2027-01-15", pending)
        assertEquals("2027-01-16", fired[0]!!.first.dateKey)
        // Too late (beyond the grace): dropped, counted as missed instead
        val stale = AdhanAlarmScheduler.selectNextOccurrences(
            listOf(today, tomorrow), now + 20 * minute, null, pending
        )
        assertEquals("2027-01-16", stale[0]!!.first.dateKey)
    }
}
