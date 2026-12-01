package app.salati.wear.calc

import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** A prayer at an absolute instant. */
data class PrayerEvent(val prayer: Prayer, val time: Instant)

/** What the user configured: where and how to calculate. */
data class CalculationConfig(
    val latitude: Double,
    val longitude: Double,
    val method: CalculationMethodId,
    val madhab: Madhab,
)

/**
 * Consecutive calendar days of prayer times, used for "next prayer",
 * countdowns and progress the same way as the phone's `PrayerSchedule`:
 * everything works on absolute instants, so an Isha after midnight (high
 * latitudes), DST changes and the device timezone are handled naturally.
 *
 * The calendar days are those of the watch's timezone ([zone]); times are
 * displayed in that zone too.
 */
class PrayerTimeline(val days: List<DayPrayers>, val zone: ZoneId) {

    /** The five prayers (no sunrise) of every day, in time order. */
    val events: List<PrayerEvent> = days
        .flatMap { d -> Prayer.FIVE.map { PrayerEvent(it, d[it]) } }
        .sortedBy { it.time }

    fun day(date: LocalDate): DayPrayers? = days.firstOrNull { it.date == date }

    /** First prayer strictly after [now] (null only if the timeline is too short). */
    fun next(now: Instant): PrayerEvent? = events.firstOrNull { it.time.isAfter(now) }

    /** Last prayer at or before [now]. */
    fun previous(now: Instant): PrayerEvent? = events.lastOrNull { !it.time.isAfter(now) }

    /** Fraction (0..1) of the previous→next interval elapsed at [now]. */
    fun progress(now: Instant): Float {
        val prev = previous(now)?.time ?: return 0f
        val nxt = next(now)?.time ?: return 0f
        val total = Duration.between(prev, nxt).seconds
        if (total <= 0) return 0f
        return (Duration.between(prev, now).seconds.toFloat() / total).coerceIn(0f, 1f)
    }

    /** Prayers with from < time <= to. */
    fun eventsBetween(from: Instant, to: Instant): List<PrayerEvent> =
        events.filter { it.time.isAfter(from) && !it.time.isAfter(to) }

    companion object {
        /**
         * Days [today]-1 … [today]+[daysAhead]: yesterday so that an Isha after
         * midnight is still found, and enough days ahead for complication/tile
         * timelines.
         */
        fun build(
            config: CalculationConfig,
            today: LocalDate,
            zone: ZoneId,
            hijri: HijriMonthProvider,
            daysAhead: Int = 2,
        ): PrayerTimeline {
            val days = (-1..daysAhead).map { offset ->
                val date = today.plusDays(offset.toLong())
                computeDay(config, date, hijri)
            }
            return PrayerTimeline(days, zone)
        }

        /** One day, exactly as the phone computes it (no elevation, no user offsets). */
        fun computeDay(config: CalculationConfig, date: LocalDate, hijri: HijriMonthProvider): DayPrayers {
            val params = config.method.parametersFor(date, hijri).copy(madhab = config.madhab)
            return PrayerEngine.computeUtc(config.latitude, config.longitude, date, params)
        }
    }
}
