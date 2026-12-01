package app.salati.wear.calc

// Pure Kotlin/JVM: no Android imports in this package (it is compiled and unit
// tested on a plain JVM, see wear/README.md).

/** The six daily times, in order. Sunrise is shown but is not a prayer. */
enum class Prayer {
    FAJR, SUNRISE, DHUHR, ASR, MAGHRIB, ISHA;

    val isPrayer: Boolean get() = this != SUNRISE

    companion object {
        /** The five obligatory prayers (no sunrise), in order. */
        val FIVE: List<Prayer> = listOf(FAJR, DHUHR, ASR, MAGHRIB, ISHA)
    }
}

/** Asr school. Ids match the phone's `MadhabId` (persisted the same way). */
enum class Madhab(val id: Int, internal val shadowLength: Double) {
    SHAFI(1, 1.0),
    HANAFI(2, 2.0);

    companion object {
        fun fromId(id: Int): Madhab = entries.firstOrNull { it.id == id } ?: SHAFI
    }
}

/** Mirrors package:adhan's `HighLatitudeRule`. */
enum class HighLatitudeRule { MIDDLE_OF_THE_NIGHT, SEVENTH_OF_THE_NIGHT, TWILIGHT_ANGLE }

/** Minute offsets per time (package:adhan `PrayerAdjustments`). */
data class PrayerAdjustments(
    val fajr: Int = 0,
    val sunrise: Int = 0,
    val dhuhr: Int = 0,
    val asr: Int = 0,
    val maghrib: Int = 0,
    val isha: Int = 0,
)

/**
 * Mirrors package:adhan 2.0.0 `CalculationParameters` (the Dart library the
 * phone uses). Unlike the Java port's class it has a nullable [ishaAngle] and a
 * [maghribAngle] (needed by the Tehran method), so the phone's parameters can
 * be expressed exactly.
 */
data class CalculationParameters(
    val fajrAngle: Double,
    val ishaAngle: Double? = null,
    val ishaInterval: Int = 0,
    val maghribAngle: Double? = null,
    val methodAdjustments: PrayerAdjustments = PrayerAdjustments(),
    val adjustments: PrayerAdjustments = PrayerAdjustments(),
    val madhab: Madhab = Madhab.SHAFI,
    val highLatitudeRule: HighLatitudeRule = HighLatitudeRule.MIDDLE_OF_THE_NIGHT,
) {
    internal class NightPortions(val fajr: Double, val isha: Double)

    internal fun nightPortions(): NightPortions = when (highLatitudeRule) {
        HighLatitudeRule.MIDDLE_OF_THE_NIGHT -> NightPortions(1.0 / 2.0, 1.0 / 2.0)
        HighLatitudeRule.SEVENTH_OF_THE_NIGHT -> NightPortions(1.0 / 7.0, 1.0 / 7.0)
        HighLatitudeRule.TWILIGHT_ANGLE -> {
            val isha = requireNotNull(ishaAngle) { "ishaAngle's value isn't defined" }
            NightPortions(fajrAngle / 60.0, isha / 60.0)
        }
    }
}
