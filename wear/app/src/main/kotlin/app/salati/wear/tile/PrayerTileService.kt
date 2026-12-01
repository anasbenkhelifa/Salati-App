package app.salati.wear.tile

import android.icu.text.NumberFormat
import androidx.wear.protolayout.ActionBuilders
import androidx.wear.protolayout.ColorBuilders.argb
import androidx.wear.protolayout.DimensionBuilders.dp
import androidx.wear.protolayout.DimensionBuilders.expand
import androidx.wear.protolayout.DimensionBuilders.sp
import androidx.wear.protolayout.DimensionBuilders.wrap
import androidx.wear.protolayout.LayoutElementBuilders
import androidx.wear.protolayout.ModifiersBuilders
import androidx.wear.protolayout.ResourceBuilders
import androidx.wear.protolayout.TimelineBuilders
import androidx.wear.protolayout.TypeBuilders
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInstant
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicInt32
import androidx.wear.protolayout.expression.DynamicBuilders.DynamicString
import androidx.wear.tiles.RequestBuilders
import androidx.wear.tiles.TileBuilders
import androidx.wear.tiles.TileService
import app.salati.wear.R
import app.salati.wear.calc.DayPrayers
import app.salati.wear.calc.Prayer
import app.salati.wear.calc.PrayerEvent
import app.salati.wear.calc.PrayerTimeline
import app.salati.wear.data.Formats
import app.salati.wear.data.PrayerRepository
import app.salati.wear.ui.MainActivity
import com.google.common.util.concurrent.ListenableFuture
import java.time.Duration
import java.time.Instant

/**
 * Tile: the five prayers of the day of the next prayer, the next one
 * emphasized, and the time left until it.
 *
 * The countdown is a dynamic expression evaluated by the tile renderer every
 * second (schema 1.2+, Wear OS 4+); older renderers show the static text
 * computed at request time (see [countdownText] for locales whose digits are
 * not 0-9).
 *
 * A timeline entry per prayer interval switches the emphasis at each prayer
 * instant, and the freshness interval asks for a new tile at the next prayer.
 */
class PrayerTileService : TileService() {

    override fun onTileRequest(requestParams: RequestBuilders.TileRequest): ListenableFuture<TileBuilders.Tile> {
        val now = Instant.now()
        val timeline = PrayerRepository.timeline(this, now)
        val next = timeline?.next(now)
        val tile = TileBuilders.Tile.Builder().setResourcesVersion(RESOURCES_VERSION)
        if (timeline == null || next == null) {
            tile.setTileTimeline(TimelineBuilders.Timeline.fromLayoutElement(noLocationLayout()))
        } else {
            tile.setTileTimeline(buildTimeline(timeline, now))
                .setFreshnessIntervalMillis(
                    Duration.between(now, next.time).toMillis().coerceAtLeast(MIN_FRESHNESS_MILLIS),
                )
        }
        return ImmediateFuture(tile.build())
    }

    override fun onTileResourcesRequest(
        requestParams: RequestBuilders.ResourcesRequest,
    ): ListenableFuture<ResourceBuilders.Resources> =
        ImmediateFuture(ResourceBuilders.Resources.Builder().setVersion(RESOURCES_VERSION).build())

    private fun buildTimeline(timeline: PrayerTimeline, now: Instant): TimelineBuilders.Timeline {
        val builder = TimelineBuilders.Timeline.Builder()
        val horizon = now.plus(HORIZON)
        var start = now
        while (start.isBefore(horizon)) {
            val next = timeline.next(start) ?: break
            val day = timeline.days.firstOrNull { d -> Prayer.FIVE.any { d[it] == next.time } } ?: break
            builder.addTimelineEntry(
                TimelineBuilders.TimelineEntry.Builder()
                    .setValidity(
                        TimelineBuilders.TimeInterval.Builder()
                            .setStartMillis(start.toEpochMilli())
                            .setEndMillis(next.time.toEpochMilli())
                            .build(),
                    )
                    .setLayout(LayoutElementBuilders.Layout.fromLayoutElement(layout(day, next, start)))
                    .build(),
            )
            start = next.time
        }
        return builder.build()
    }

    private fun layout(day: DayPrayers, next: PrayerEvent, at: Instant): LayoutElementBuilders.LayoutElement {
        val column = LayoutElementBuilders.Column.Builder()
            .setWidth(wrap())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .addContent(text(Formats.prayerName(this, next.prayer), 16f, ACCENT, bold = true))
            .addContent(countdownText(next, at))
            .addContent(LayoutElementBuilders.Spacer.Builder().setHeight(dp(6f)).build())
        for (prayer in Prayer.FIVE) {
            val time = day[prayer]
            val color = when {
                time == next.time -> ACCENT
                !time.isAfter(at) -> DIMMED
                else -> PRIMARY
            }
            column.addContent(row(Formats.prayerName(this, prayer), Formats.time(this, time), color, time == next.time))
        }
        return LayoutElementBuilders.Box.Builder()
            .setWidth(expand())
            .setHeight(expand())
            .setHorizontalAlignment(LayoutElementBuilders.HORIZONTAL_ALIGN_CENTER)
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .setModifiers(openAppModifiers())
            .addContent(column.build())
            .build()
    }

    private fun row(name: String, time: String, color: Int, bold: Boolean): LayoutElementBuilders.LayoutElement =
        LayoutElementBuilders.Row.Builder()
            .setVerticalAlignment(LayoutElementBuilders.VERTICAL_ALIGN_CENTER)
            .addContent(cell(text(name, 13f, color, bold), LayoutElementBuilders.HORIZONTAL_ALIGN_START))
            .addContent(cell(text(time, 13f, color, bold), LayoutElementBuilders.HORIZONTAL_ALIGN_END))
            .build()

    private fun cell(content: LayoutElementBuilders.LayoutElement, alignment: Int) =
        LayoutElementBuilders.Box.Builder()
            .setWidth(dp(CELL_WIDTH_DP))
            .setHorizontalAlignment(alignment)
            .addContent(content)
            .build()

    private fun text(value: String, size: Float, color: Int, bold: Boolean = false) =
        LayoutElementBuilders.Text.Builder()
            .setText(value)
            .setMaxLines(1)
            .setFontStyle(fontStyle(size, color, bold))
            .build()

    private fun fontStyle(size: Float, color: Int, bold: Boolean): LayoutElementBuilders.FontStyle {
        val style = LayoutElementBuilders.FontStyle.Builder().setSize(sp(size)).setColor(argb(color))
        if (bold) style.setWeight(LayoutElementBuilders.FONT_WEIGHT_BOLD)
        return style.build()
    }

    /**
     * "in 1:25": live on schema 1.2+ renderers, static fallback otherwise.
     * The renderer formats dynamic numbers with the locale's digits, so the
     * live countdown is only used where those are Western (0-9); elsewhere
     * (e.g. Arabic with Arabic-Indic digits) the tile shows "at 15:42",
     * which never goes stale and keeps the app's Western-digit rule.
     */
    private fun countdownText(next: PrayerEvent, at: Instant): LayoutElementBuilders.LayoutElement {
        val text = LayoutElementBuilders.Text.Builder()
            .setMaxLines(1)
            .setFontStyle(fontStyle(13f, PRIMARY, bold = false))
        if (!localeUsesWesternDigits()) {
            return text.setText(getString(R.string.tile_at, Formats.time(this, next.time))).build()
        }
        val template = getString(R.string.tile_in, PLACEHOLDER)
        val prefix = template.substringBefore(PLACEHOLDER)
        val suffix = template.substringAfter(PLACEHOLDER, "")
        val static = prefix + Formats.countdownMinutes(Duration.between(at, next.time)) + suffix

        // Minutes left, rounded up (as the static text)
        val minutes = DynamicInstant.platformTimeWithSecondsPrecision()
            .durationUntil(DynamicInstant.withSecondsPrecision(next.time))
            .toIntSeconds()
            .plus(59)
            .div(60)
        val plain = DynamicInt32.IntFormatter.Builder().setGroupingUsed(false).build()
        val twoDigits = DynamicInt32.IntFormatter.Builder().setGroupingUsed(false).setMinIntegerDigits(2).build()
        val dynamic = DynamicString.constant(prefix)
            .concat(minutes.div(60).format(plain))
            .concat(DynamicString.constant(":"))
            .concat(minutes.rem(60).format(twoDigits))
            .concat(DynamicString.constant(suffix))

        return text
            .setText(TypeBuilders.StringProp.Builder(static).setDynamicValue(dynamic).build())
            .setLayoutConstraintsForDynamicText(
                TypeBuilders.StringLayoutConstraint.Builder("${prefix}00:00$suffix").build(),
            )
            .build()
    }

    /** Whether the renderer's locale-based number formatting yields 0-9. */
    private fun localeUsesWesternDigits(): Boolean {
        val locale = resources.configuration.locales[0]
        val formatted = NumberFormat.getIntegerInstance(locale).format(1234567890L)
        return formatted.filter { it.isDigit() } == "1234567890"
    }

    private fun noLocationLayout(): LayoutElementBuilders.LayoutElement =
        LayoutElementBuilders.Box.Builder()
            .setWidth(expand())
            .setHeight(expand())
            .setModifiers(openAppModifiers())
            .addContent(
                LayoutElementBuilders.Text.Builder()
                    .setText(getString(R.string.tile_no_location))
                    .setMaxLines(3)
                    .setMultilineAlignment(LayoutElementBuilders.TEXT_ALIGN_CENTER)
                    .setFontStyle(fontStyle(14f, PRIMARY, bold = false))
                    .build(),
            )
            .build()

    private fun openAppModifiers(): ModifiersBuilders.Modifiers =
        ModifiersBuilders.Modifiers.Builder()
            .setClickable(
                ModifiersBuilders.Clickable.Builder()
                    .setId("open_app")
                    .setOnClick(
                        ActionBuilders.LaunchAction.Builder()
                            .setAndroidActivity(
                                ActionBuilders.AndroidActivity.Builder()
                                    .setPackageName(packageName)
                                    .setClassName(MainActivity::class.java.name)
                                    .build(),
                            )
                            .build(),
                    )
                    .build(),
            )
            .build()

    private companion object {
        const val RESOURCES_VERSION = "1"
        const val PLACEHOLDER = "\u0000"
        const val MIN_FRESHNESS_MILLIS = 60_000L
        const val CELL_WIDTH_DP = 56f
        const val ACCENT = 0xFFE3B65C.toInt() // gold, the phone's accent
        const val PRIMARY = 0xFFFFFFFF.toInt()
        const val DIMMED = 0xFF8E9299.toInt()

        /** Timeline length; a fresh tile is requested at the next prayer anyway. */
        val HORIZON: Duration = Duration.ofHours(30)
    }
}
