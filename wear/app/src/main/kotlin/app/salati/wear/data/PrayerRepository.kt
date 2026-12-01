package app.salati.wear.data

import android.content.Context
import app.salati.wear.calc.PrayerTimeline
import java.time.Instant
import java.time.ZoneId

/** Builds the prayer timeline from the saved settings (pure computation, no I/O beyond prefs). */
object PrayerRepository {
    /**
     * Yesterday … today+[daysAhead] in the watch's current timezone, or null
     * while no location is known.
     */
    fun timeline(context: Context, now: Instant = Instant.now(), daysAhead: Int = 2): PrayerTimeline? {
        val config = WearSettings(context).config() ?: return null
        val zone = ZoneId.systemDefault()
        val today = now.atZone(zone).toLocalDate()
        return PrayerTimeline.build(config, today, zone, IcuHijriMonthProvider, daysAhead)
    }
}
