package app.salati.wear.calc

import java.time.LocalDate

/**
 * Hijri month (1..12, Ramadan = 9) of a Gregorian date in the Umm al-Qura
 * calendar. Kept behind an interface so this package stays free of Android
 * APIs: the app uses `android.icu.util.IslamicCalendar` (see
 * `data/IcuHijriMonthProvider.kt`), JVM tests use ICU4J.
 */
fun interface HijriMonthProvider {
    fun hijriMonth(date: LocalDate): Int
}

/**
 * Calculation methods offered by the phone app, with the same ids, angles and
 * offsets (mirror of `CalculationMethodId` in
 * lib/data/services/prayer_times_api_service.dart and the package:adhan 2.0.0
 * presets it builds on). Keep both sides in sync.
 */
enum class CalculationMethodId(val id: Int) {
    MWL(3),
    ISNA(2),
    EGYPT(5),
    UMM_AL_QURA(4),
    KARACHI(1),
    DUBAI(16),
    QATAR(10),
    KUWAIT(9),
    SINGAPORE(11),
    TEHRAN(7),
    TURKEY(13),
    ALGERIA(19),
    FRANCE(20),
    JAKIM(21),
    TUNISIA(18),
    JORDAN(23),
    MOROCCO(30);

    /**
     * Parameters for the calendar day [date]. Only Umm al-Qura depends on the
     * date (Isha 120 min after Maghrib in Ramadan, 90 otherwise), through
     * [hijri].
     */
    fun parametersFor(date: LocalDate, hijri: HijriMonthProvider): CalculationParameters =
        when (this) {
            // package:adhan presets (CalculationMethod.*.getParameters())
            MWL -> CalculationParameters(18.0, 17.0, methodAdjustments = DHUHR_PLUS_1)
            ISNA -> CalculationParameters(15.0, 15.0, methodAdjustments = DHUHR_PLUS_1)
            EGYPT -> CalculationParameters(19.5, 17.5, methodAdjustments = DHUHR_PLUS_1)
            KARACHI -> CalculationParameters(18.0, 18.0, methodAdjustments = DHUHR_PLUS_1)
            DUBAI -> CalculationParameters(
                18.2, 18.2,
                methodAdjustments = PrayerAdjustments(sunrise = -3, dhuhr = 3, asr = 3, maghrib = 3),
            )
            // Interval-based: no Isha angle (null), so above 48° the phone
            // uses 1/7 of the night instead of the twilight-angle rule.
            QATAR -> CalculationParameters(18.0, ishaAngle = null, ishaInterval = 90)
            KUWAIT -> CalculationParameters(18.0, 17.5)
            SINGAPORE -> CalculationParameters(20.0, 18.0, methodAdjustments = DHUHR_PLUS_1)
            TEHRAN -> CalculationParameters(17.7, 14.0, maghribAngle = 4.5)
            TURKEY -> CalculationParameters(
                18.0, 17.0,
                methodAdjustments = PrayerAdjustments(sunrise = -7, dhuhr = 5, asr = 4, maghrib = 7),
            )
            // The phone sets ishaAngle = 0 on top of adhan's umm_al_qura preset
            // (18.5°, interval): non-null, so the twilight-angle rule applies
            // above 48° (its Isha portion is unused: Isha is interval-based).
            UMM_AL_QURA -> CalculationParameters(
                18.5,
                ishaAngle = 0.0,
                ishaInterval = if (hijri.hijriMonth(date) == RAMADAN) 120 else 90,
            )
            // Custom methods defined in the phone app
            ALGERIA -> CalculationParameters(
                18.0, 17.0,
                methodAdjustments = PrayerAdjustments(fajr = 1, dhuhr = 1, asr = 1, maghrib = 4, isha = 1),
            )
            FRANCE -> CalculationParameters(12.0, 12.0)
            JAKIM -> CalculationParameters(20.0, 18.0)
            TUNISIA -> CalculationParameters(18.0, 18.0)
            JORDAN -> CalculationParameters(18.0, 18.0, methodAdjustments = PrayerAdjustments(maghrib = 5))
            MOROCCO -> CalculationParameters(
                19.0, 17.0,
                methodAdjustments = PrayerAdjustments(sunrise = -3, dhuhr = 5, maghrib = 5),
            )
        }

    companion object {
        const val RAMADAN = 9

        /** The watch has no offline country lookup, so it starts on MWL. */
        val DEFAULT = MWL

        private val DHUHR_PLUS_1 = PrayerAdjustments(dhuhr = 1)

        fun fromId(id: Int): CalculationMethodId? = entries.firstOrNull { it.id == id }
    }
}
