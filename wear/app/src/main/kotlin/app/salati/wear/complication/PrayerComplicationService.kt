package app.salati.wear.complication

import android.app.PendingIntent
import android.content.Intent
import androidx.wear.watchface.complications.data.ComplicationData
import androidx.wear.watchface.complications.data.ComplicationText
import androidx.wear.watchface.complications.data.ComplicationType
import androidx.wear.watchface.complications.data.CountDownTimeReference
import androidx.wear.watchface.complications.data.NoDataComplicationData
import androidx.wear.watchface.complications.data.PlainComplicationText
import androidx.wear.watchface.complications.data.RangedValueComplicationData
import androidx.wear.watchface.complications.data.ShortTextComplicationData
import androidx.wear.watchface.complications.data.TimeDifferenceComplicationText
import androidx.wear.watchface.complications.data.TimeDifferenceStyle
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceService
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceService.ComplicationRequestListener
import androidx.wear.watchface.complications.datasource.ComplicationDataTimeline
import androidx.wear.watchface.complications.datasource.ComplicationRequest
import androidx.wear.watchface.complications.datasource.TimeInterval
import androidx.wear.watchface.complications.datasource.TimelineEntry
import app.salati.wear.R
import app.salati.wear.calc.Prayer
import app.salati.wear.calc.PrayerEvent
import app.salati.wear.calc.PrayerTimeline
import app.salati.wear.data.Formats
import app.salati.wear.data.PrayerRepository
import app.salati.wear.ui.MainActivity
import java.time.Duration
import java.time.Instant
import java.util.concurrent.TimeUnit

/**
 * "Next prayer" complication.
 *  - SHORT_TEXT: title = prayer name ("Asr"), text = live countdown
 *    (TimeDifferenceComplicationText, rendered by the watch face every minute).
 *  - RANGED_VALUE: progress from the previous to the next prayer + countdown.
 *
 * A ComplicationDataTimeline holds an entry per upcoming prayer interval (and,
 * for RANGED_VALUE, 15-minute progress steps), so the watch face switches to
 * the following prayer at each prayer instant without waking this app.
 * Settings/location/timezone changes push an update (WearRefresh); the
 * hourly UPDATE_PERIOD_SECONDS in the manifest is only a safety net.
 */
class PrayerComplicationService : ComplicationDataSourceService() {

    override fun onComplicationRequest(request: ComplicationRequest, listener: ComplicationRequestListener) {
        val now = Instant.now()
        val type = request.complicationType
        val timeline = PrayerRepository.timeline(this, now)
        if (timeline == null || (type != ComplicationType.SHORT_TEXT && type != ComplicationType.RANGED_VALUE)) {
            listener.onComplicationData(noLocation(type))
            return
        }
        listener.onComplicationDataTimeline(buildTimeline(timeline, type, now))
    }

    override fun getPreviewData(type: ComplicationType): ComplicationData? {
        val next = PrayerEvent(Prayer.ASR, Instant.now().plus(Duration.ofMinutes(83)))
        return when (type) {
            ComplicationType.SHORT_TEXT -> shortText(next)
            ComplicationType.RANGED_VALUE -> rangedValue(next, 0.63f) // 140 of 223 min elapsed
            else -> null
        }
    }

    private fun buildTimeline(timeline: PrayerTimeline, type: ComplicationType, now: Instant): ComplicationDataTimeline {
        val horizon = now.plus(HORIZON)
        // Interval boundaries: the previous prayer, then every prayer up to the horizon.
        val prev = timeline.previous(now) ?: PrayerEvent(Prayer.ISHA, now)
        val upcoming = timeline.eventsBetween(now, horizon.plus(Duration.ofDays(1)))
        val bounds = listOf(prev) + upcoming

        fun dataAt(at: Instant, from: PrayerEvent, to: PrayerEvent): ComplicationData =
            if (type == ComplicationType.SHORT_TEXT) {
                shortText(to)
            } else {
                rangedValue(to, fraction(from.time, to.time, at))
            }

        val entries = ArrayList<TimelineEntry>()
        for (i in 0 until bounds.size - 1) {
            val from = bounds[i]
            val to = bounds[i + 1]
            if (!to.time.isAfter(now) || from.time.isAfter(horizon)) continue
            val start = maxOf(from.time, now)
            if (!to.time.isAfter(start)) continue // TimeInterval requires start < end
            if (type == ComplicationType.SHORT_TEXT) {
                entries += TimelineEntry(TimeInterval(start, to.time), dataAt(start, from, to))
            } else {
                // Static progress, refreshed in 15-minute steps (shorter entries win).
                var t = start
                while (t.isBefore(to.time) && t.isBefore(horizon)) {
                    val end = minOf(t.plus(PROGRESS_STEP), to.time)
                    entries += TimelineEntry(TimeInterval(t, end), dataAt(t, from, to))
                    t = end
                }
            }
        }
        val first = bounds.firstOrNull { it.time.isAfter(now) }
        val default = if (first != null) dataAt(now, prev, first) else noLocation(type)
        return ComplicationDataTimeline(default, entries)
    }

    private fun shortText(next: PrayerEvent): ShortTextComplicationData {
        val name = Formats.prayerName(this, next.prayer)
        return ShortTextComplicationData.Builder(countdown(next), description(next))
            .setTitle(PlainComplicationText.Builder(name).build())
            .setTapAction(openApp())
            .build()
    }

    private fun rangedValue(next: PrayerEvent, progress: Float): RangedValueComplicationData =
        RangedValueComplicationData.Builder(progress, 0f, 1f, description(next))
            .setText(countdown(next))
            .setTitle(PlainComplicationText.Builder(Formats.prayerName(this, next.prayer)).build())
            .setTapAction(openApp())
            .build()

    /** "1h 25m" / "25m", counting down to the prayer; "now" once reached. */
    private fun countdown(next: PrayerEvent): ComplicationText =
        TimeDifferenceComplicationText.Builder(TimeDifferenceStyle.SHORT_DUAL_UNIT, CountDownTimeReference(next.time))
            .setMinimumTimeUnit(TimeUnit.MINUTES)
            .setDisplayAsNow(true)
            .build()

    /** "Asr at 15:42" for accessibility. */
    private fun description(next: PrayerEvent): ComplicationText = PlainComplicationText.Builder(
        getString(R.string.next_prayer_at, Formats.prayerName(this, next.prayer), Formats.time(this, next.time)),
    ).build()

    private fun noLocation(type: ComplicationType): ComplicationData {
        val text = PlainComplicationText.Builder(getString(R.string.complication_no_location)).build()
        return when (type) {
            ComplicationType.SHORT_TEXT ->
                ShortTextComplicationData.Builder(text, text).setTapAction(openApp()).build()
            ComplicationType.RANGED_VALUE ->
                RangedValueComplicationData.Builder(0f, 0f, 1f, text).setText(text).setTapAction(openApp()).build()
            else -> NoDataComplicationData()
        }
    }

    private fun openApp(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun fraction(from: Instant, to: Instant, at: Instant): Float {
        val total = Duration.between(from, to).seconds
        if (total <= 0) return 0f
        return (Duration.between(from, at).seconds.toFloat() / total).coerceIn(0f, 1f)
    }

    private companion object {
        /** How far ahead the timeline reaches (the hourly update renews it). */
        val HORIZON: Duration = Duration.ofHours(30)
        val PROGRESS_STEP: Duration = Duration.ofMinutes(15)
    }
}
