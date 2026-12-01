package app.salati.wear.calc

import com.batoulapps.adhan.Coordinates
import com.batoulapps.adhan.data.DateComponents
import com.batoulapps.adhan.data.TimeComponents
import com.batoulapps.adhan.internal.ShadowLength
import com.batoulapps.adhan.internal.SolarTime
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import kotlin.math.abs

/** One calendar day's times as absolute instants (UTC). */
data class DayPrayers(
    val date: LocalDate,
    val fajr: Instant,
    val sunrise: Instant,
    val dhuhr: Instant,
    val asr: Instant,
    val maghrib: Instant,
    val isha: Instant,
) {
    operator fun get(prayer: Prayer): Instant = when (prayer) {
        Prayer.FAJR -> fajr
        Prayer.SUNRISE -> sunrise
        Prayer.DHUHR -> dhuhr
        Prayer.ASR -> asr
        Prayer.MAGHRIB -> maghrib
        Prayer.ISHA -> isha
    }
}

/**
 * Prayer-time calculation, mirroring the phone exactly:
 *  - [computeDay] reproduces package:adhan 2.0.0's `PrayerTimes.utc` (Dart),
 *    built on the Java port's astronomy (`com.batoulapps.adhan` 1.2.1:
 *    SolarTime and TimeComponents — the same algorithm). The Java port's own
 *    `PrayerTimes` is not used directly: it has no `maghribAngle` (Tehran),
 *    no nullable Isha angle, and its dates carry the wall clock's current
 *    milliseconds (`TimeComponents.dateComponents` doesn't clear them).
 *  - [computeUtc] reproduces `PrayerTimesApiService.computeUtc`: automatic
 *    high-latitude rule and the polar "nearest latitude" fallback.
 */
object PrayerEngine {
    /** Above this |latitude| the twilight-angle (or 1/7) rule is used. */
    const val HIGH_LATITUDE_THRESHOLD = 48.0

    /** Latitudes tried, in order, where the sun doesn't rise/set (polar day/night). */
    private val POLAR_FALLBACK_LATITUDES = doubleArrayOf(65.0, 60.0, 55.0, 48.5)

    /** `PrayerTimesApiService.highLatitudeRuleFor` with the "auto" setting. */
    fun highLatitudeRuleFor(latitude: Double, params: CalculationParameters): HighLatitudeRule =
        when {
            abs(latitude) < HIGH_LATITUDE_THRESHOLD -> HighLatitudeRule.MIDDLE_OF_THE_NIGHT
            params.ishaAngle != null -> HighLatitudeRule.TWILIGHT_ANGLE
            else -> HighLatitudeRule.SEVENTH_OF_THE_NIGHT
        }

    /**
     * UTC instants for the calendar day [date] at ([latitude], [longitude]),
     * falling back to the nearest computable latitude in polar conditions.
     * The high-latitude rule is chosen from the real latitude (as on the phone).
     */
    fun computeUtc(
        latitude: Double,
        longitude: Double,
        date: LocalDate,
        params: CalculationParameters,
    ): DayPrayers {
        val p = params.copy(highLatitudeRule = highLatitudeRuleFor(latitude, params))
        computeDay(latitude, longitude, date, p)?.let { return it }
        val sign = if (latitude < 0) -1.0 else 1.0
        for (fallback in POLAR_FALLBACK_LATITUDES) {
            if (fallback >= abs(latitude)) continue
            computeDay(sign * fallback, longitude, date, p)?.let { return it }
        }
        // 48.5° always has a sunrise and a sunset; reaching here is a bug.
        throw IllegalStateException("Prayer times not computable at $latitude,$longitude")
    }

    /**
     * package:adhan 2.0.0 `PrayerTimes._` for UTC output. Returns null where
     * the Dart code throws (sun never rises/sets, Asr or the Maghrib angle not
     * reached), which is what triggers the polar fallback on the phone.
     */
    fun computeDay(
        latitude: Double,
        longitude: Double,
        date: LocalDate,
        p: CalculationParameters,
    ): DayPrayers? {
        val coordinates = Coordinates(latitude, longitude)
        val tomorrowDate = date.plusDays(1)

        val solarTime = SolarTime(components(date), coordinates)
        val transit = at(solarTime.transit, date) ?: return null
        val sunrise = at(solarTime.sunrise, date) ?: return null
        val sunset = at(solarTime.sunset, date) ?: return null
        val tomorrowSunrise =
            at(SolarTime(components(tomorrowDate), coordinates).sunrise, tomorrowDate) ?: return null

        val shadow = if (p.madhab == Madhab.HANAFI) ShadowLength.DOUBLE else ShadowLength.SINGLE
        val asr = at(solarTime.afternoon(shadow), date) ?: return null

        val nightMs = Duration.between(sunset, tomorrowSunrise).toMillis()
        val portions = p.nightPortions()

        var fajr = at(solarTime.hourAngle(-p.fajrAngle, false), date)
        // Dart: (portion * night) ~/ 1000, i.e. truncated whole seconds
        val safeFajr = sunrise.minusSeconds((portions.fajr * nightMs / 1000).toLong())
        if (fajr == null || fajr.isBefore(safeFajr)) fajr = safeFajr

        val isha: Instant
        if (p.ishaInterval > 0) {
            isha = sunset.plusSeconds(p.ishaInterval * 60L)
        } else {
            val ishaAngle = requireNotNull(p.ishaAngle) { "ishaAngle or ishaInterval required" }
            val angleIsha = at(solarTime.hourAngle(-ishaAngle, true), date)
            val safeIsha = sunset.plusSeconds((portions.isha * nightMs / 1000).toLong())
            isha = if (angleIsha == null || angleIsha.isAfter(safeIsha)) safeIsha else angleIsha
        }

        var maghrib = sunset
        if (p.maghribAngle != null) {
            val angleMaghrib = at(solarTime.hourAngle(-p.maghribAngle, true), date) ?: return null
            if (sunset.isBefore(angleMaghrib) && isha.isAfter(angleMaghrib)) maghrib = angleMaghrib
        }

        val a = p.adjustments
        val m = p.methodAdjustments
        return DayPrayers(
            date = date,
            fajr = finish(fajr, a.fajr, m.fajr),
            sunrise = finish(sunrise, a.sunrise, m.sunrise),
            dhuhr = finish(transit, a.dhuhr, m.dhuhr),
            asr = finish(asr, a.asr, m.asr),
            maghrib = finish(maghrib, a.maghrib, m.maghrib),
            isha = finish(isha, a.isha, m.isha),
        )
    }

    private fun components(date: LocalDate) = DateComponents(date.year, date.monthValue, date.dayOfMonth)

    /**
     * Hours-of-day value (may be < 0 or >= 24) → instant on [date] (UTC), or
     * null when not computable (NaN/∞) — where Dart's TimeComponents throws.
     * Same whole-second truncation as adhan's TimeComponents.
     */
    private fun at(hours: Double, date: LocalDate): Instant? {
        val t = TimeComponents.fromDouble(hours) ?: return null
        return date.atStartOfDay(ZoneOffset.UTC).toInstant()
            .plusSeconds(t.hours * 3600L + t.minutes * 60L + t.seconds)
    }

    /**
     * Adjustments, then method adjustments, then adhan's `roundedMinute`
     * (seconds >= 30 round up).
     */
    private fun finish(time: Instant, adjustment: Int, methodAdjustment: Int): Instant {
        val t = time.plusSeconds((adjustment + methodAdjustment) * 60L)
        val second = Math.floorMod(t.epochSecond, 60L)
        val minuteStart = t.epochSecond - second
        return Instant.ofEpochSecond(if (second >= 30) minuteStart + 60 else minuteStart)
    }
}
