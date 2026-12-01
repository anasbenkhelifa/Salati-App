package com.example.adhan_app

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.os.Build
import android.util.Log
import android.view.View
import android.widget.RemoteViews
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Everything the three home-screen widgets show, computed once from the
 * shared prayer cache (absolute instants: DST-, Isha-after-midnight- and
 * timezone-safe).
 */
internal class WidgetModel(
    val lang: String,
    /** Index 0..4 of the next prayer, or -1 when nothing is cached. */
    val nextIndex: Int,
    val nextEpoch: Long,
    /** The day containing the next prayer (after Isha that's tomorrow). */
    val day: AdhanAlarmScheduler.PrayerDay?,
    val hasCache: Boolean,
    /** Material You colours (Android 12+, opted in from the app). */
    val you: Boolean = false
) {
    val isArabic get() = lang == "ar"

    companion object {
        fun compute(context: Context): WidgetModel {
            val prefs = NativePrefs.flutter(context)
            val lang = prefs.getString("flutter.app_language", "ar") ?: "ar"
            val you = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                prefs.getBoolean("flutter.widget_material_you", false)
            val now = System.currentTimeMillis()
            val occ = AdhanAlarmScheduler.nextOccurrences(context, now)
            var next = -1
            for (i in occ.indices) {
                val o = occ[i] ?: continue
                if (next < 0 || o.second < occ[next]!!.second) next = i
            }
            val hasCache = next >= 0 || AdhanAlarmScheduler.getPrayerDay(context, Calendar.getInstance()) != null
            return if (next < 0) WidgetModel(lang, -1, 0L, null, hasCache, you)
            else WidgetModel(lang, next, occ[next]!!.second, occ[next]!!.first, hasCache, you)
        }
    }
}

/** Shared rendering helpers for all widget sizes. */
internal object WidgetRender {
    const val GOLD = 0xFFF0C97E.toInt()
    const val SOFT_WHITE = 0x99FFFFFF.toInt()
    const val WHITE = 0xFFFFFFFF.toInt()
    const val GOLD_SOFT = 0xCCF0C97E.toInt()
    const val DIM_WHITE = 0x4DFFFFFF.toInt()
    const val MUTED_WHITE = 0xB3FFFFFF.toInt()

    /** Colour roles, mapped to the lapis palette or to Material You. */
    enum class Role(val argb: Int, val res: Int) {
        PRIMARY(WHITE, R.color.widget_you_primary),
        SECONDARY(SOFT_WHITE, R.color.widget_you_secondary),
        MUTED(MUTED_WHITE, R.color.widget_you_secondary),
        /** Prayers already behind us today */
        DIM(DIM_WHITE, R.color.widget_you_dim),
        ACCENT(GOLD, R.color.widget_you_accent),
        ACCENT_SOFT(GOLD_SOFT, R.color.widget_you_accent_soft)
    }

    /**
     * Colour a text view. Material You colours are passed as resources so
     * the launcher resolves them itself: they follow wallpaper and dark-mode
     * changes without the app having to redraw the widget.
     */
    fun color(v: RemoteViews, id: Int, role: Role, m: WidgetModel) {
        if (m.you && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            v.setColor(id, "setTextColor", role.res)
        } else {
            v.setTextColor(id, role.argb)
        }
    }

    /** Tint an icon (ImageView) the same way. */
    fun tint(v: RemoteViews, id: Int, role: Role, m: WidgetModel) {
        if (m.you && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            v.setColor(id, "setColorFilter", role.res)
        } else {
            v.setInt(id, "setColorFilter", role.argb)
        }
    }

    /** Colour of a prayer's name/time/icon: next lit, past dimmed. */
    private fun stateRole(isNext: Boolean, past: Boolean, normal: Role) =
        if (isNext) Role.ACCENT else if (past) Role.DIM else normal

    /** Fixed texts of a layout (lapis colours already come from the XML). */
    private fun colorStatic(v: RemoteViews, m: WidgetModel, vararg pairs: Pair<Int, Role>) {
        if (!m.you) return
        for ((id, role) in pairs) color(v, id, role, m)
    }

    private fun highlight(m: WidgetModel) =
        if (m.you) R.drawable.widget_next_col_you else R.drawable.widget_next_col

    private val keys = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")
    private val namesAr = arrayOf("الفجر", "الظهر", "العصر", "المغرب", "العشاء")
    private val icons = intArrayOf(
        R.drawable.widget_ic_fajr, R.drawable.widget_ic_dhuhr, R.drawable.widget_ic_asr,
        R.drawable.widget_ic_maghrib, R.drawable.widget_ic_isha
    )

    fun prayerName(index: Int, lang: String) = if (lang == "ar") namesAr[index] else keys[index]
    fun icon(index: Int) = icons[index]
    fun tomorrowWord(lang: String) = when (lang) { "ar" -> "غداً"; "fr" -> "Demain"; else -> "Tomorrow" }
    fun sunriseName(lang: String) = when (lang) { "ar" -> "الشروق"; "fr" -> "Lever"; else -> "Sunrise" }

    fun nextLabel(lang: String, projected: Boolean) = when {
        projected && lang == "ar" -> "افتح التطبيق للتحديث"
        projected && lang == "fr" -> "Ouvrez l'app (à actualiser)"
        projected -> "Open app to update"
        lang == "ar" -> "الصلاة القادمة"
        lang == "fr" -> "Prochaine prière"
        else -> "Next prayer"
    }

    private fun todayKey() = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Calendar.getInstance().time)

    /**
     * Prayer [index] (0..4) is already behind us today. After Isha the rows
     * show tomorrow, where nothing is past.
     */
    private fun isPast(m: WidgetModel, index: Int): Boolean {
        val day = m.day ?: return false
        return day.dateKey == todayKey() && index < m.nextIndex
    }

    fun emptyText(lang: String, hasCache: Boolean) = when {
        !hasCache && lang == "ar" -> "افتح التطبيق"
        !hasCache && lang == "fr" -> "Ouvrez l'app"
        !hasCache -> "Open app"
        lang == "ar" -> "لا توجد بيانات"
        lang == "fr" -> "Aucune donnée"
        else -> "No data"
    }

    /** Common: language direction, tap-to-open, live chronometer. */
    fun common(context: Context, views: RemoteViews, m: WidgetModel) {
        // Follow the APP language: Arabic mirrors the layout (needs supportsRtl)
        views.setInt(
            R.id.widget_root, "setLayoutDirection",
            if (m.isArabic) View.LAYOUT_DIRECTION_RTL else View.LAYOUT_DIRECTION_LTR
        )
        views.setOnClickPendingIntent(R.id.widget_root, Compat.openAppPendingIntent(context, 0))
        if (m.you) {
            views.setInt(R.id.widget_root, "setBackgroundResource", R.drawable.widget_background_you)
            tint(views, R.id.widget_art, Role.ACCENT, m)
            tint(views, R.id.widget_mark, Role.ACCENT, m)
            color(views, R.id.countdown_chrono, Role.ACCENT, m)
        }
        val diff = m.nextEpoch - System.currentTimeMillis()
        if (m.nextIndex >= 0 && diff > 0) {
            // Ticks by itself in the launcher: base = uptime at the prayer
            val base = android.os.SystemClock.elapsedRealtime() + diff
            views.setChronometerCountDown(R.id.countdown_chrono, true)
            views.setChronometer(R.id.countdown_chrono, base, null, true)
            views.setViewVisibility(R.id.countdown_chrono, View.VISIBLE)
        } else {
            views.setViewVisibility(R.id.countdown_chrono, View.GONE)
        }
    }

    /** Today's Hijri date (day month year, no "AH" to save space). */
    fun hijri(context: Context, isArabic: Boolean): String {
        val p = HijriText.today(context)
        return "${p.day} ${if (isArabic) p.monthNameAr else p.monthNameEn} ${p.year}"
    }

    /** "Monday 1 December" in the app language, Western digits. */
    fun gregorian(lang: String, now: Calendar = Calendar.getInstance()): String {
        val loc = Locale.forLanguageTag(lang)
        val weekday = SimpleDateFormat("EEEE", loc).format(now.time)
        val month = SimpleDateFormat("MMMM", loc).format(now.time)
        return "$weekday ${now.get(Calendar.DAY_OF_MONTH)} $month"
    }

    fun update(context: Context, provider: Class<out AppWidgetProvider>) {
        val mgr = AppWidgetManager.getInstance(context)
        val ids = mgr.getAppWidgetIds(ComponentName(context, provider))
        if (ids.isEmpty()) return
        render(context, mgr, ids, provider)
    }

    /** Draw [ids] of [provider]; never throws (falls back to a plain view). */
    fun render(context: Context, mgr: AppWidgetManager, ids: IntArray, provider: Class<out AppWidgetProvider>) {
        try {
            val m = WidgetModel.compute(context)
            when (provider) {
                // Sized per widget: one row high gets the compact layout
                PrayerWidgetSmallProvider::class.java -> for (id in ids) {
                    mgr.updateAppWidget(id, small(context, m, isCompact(mgr, id)))
                }
                PrayerWidgetLargeProvider::class.java -> mgr.updateAppWidget(ids, large(context, m))
                else -> mgr.updateAppWidget(ids, medium(context, m))
            }
        } catch (e: Exception) {
            Log.e(PrayerWidgetProvider.TAG, "Widget render failed (${provider.simpleName}): ${e.message}", e)
            try {
                val layout = when (provider) {
                    PrayerWidgetSmallProvider::class.java -> R.layout.prayer_widget_small
                    PrayerWidgetLargeProvider::class.java -> R.layout.prayer_widget_large
                    else -> R.layout.prayer_widget
                }
                val lang = NativePrefs.flutter(context).getString("flutter.app_language", "ar") ?: "ar"
                val v = RemoteViews(context.packageName, layout)
                v.setTextViewText(R.id.next_prayer_label, emptyText(lang, hasCache = false))
                v.setOnClickPendingIntent(R.id.widget_root, Compat.openAppPendingIntent(context, 0))
                mgr.updateAppWidget(ids, v)
            } catch (_: Exception) {
            }
        }
    }

    /** One row high (launchers report the smallest height in any orientation). */
    private fun isCompact(mgr: AppWidgetManager, id: Int): Boolean {
        val h = mgr.getAppWidgetOptions(id)?.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 0) ?: 0
        return h in 1 until 100
    }

    /** 4x2: next prayer hero with the countdown, then the five prayers. */
    fun medium(context: Context, m: WidgetModel): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.prayer_widget)
        common(context, v, m)
        colorStatic(
            v, m, R.id.next_prayer_label to Role.ACCENT_SOFT, R.id.hijri_date to Role.SECONDARY,
            R.id.prayer_name to Role.PRIMARY, R.id.prayer_time to Role.MUTED
        )
        v.setTextViewText(R.id.hijri_date, hijri(context, m.isArabic))
        val day = m.day
        v.setTextViewText(R.id.next_prayer_label, nextLabel(m.lang, day?.isProjected == true))
        if (day == null) {
            v.setTextViewText(R.id.prayer_name, emptyText(m.lang, m.hasCache))
            v.setTextViewText(R.id.prayer_time, "--:--")
            return v
        }
        val colIds = intArrayOf(R.id.col_fajr, R.id.col_dhuhr, R.id.col_asr, R.id.col_maghrib, R.id.col_isha)
        val iconIds = intArrayOf(R.id.icon_fajr, R.id.icon_dhuhr, R.id.icon_asr, R.id.icon_maghrib, R.id.icon_isha)
        val nameIds = intArrayOf(R.id.name_fajr, R.id.name_dhuhr, R.id.name_asr, R.id.name_maghrib, R.id.name_isha)
        val timeIds = intArrayOf(R.id.time_fajr, R.id.time_dhuhr, R.id.time_asr, R.id.time_maghrib, R.id.time_isha)
        for (i in 0..4) {
            val isNext = i == m.nextIndex
            val past = isPast(m, i)
            v.setTextViewText(nameIds[i], prayerName(i, m.lang))
            v.setTextViewText(timeIds[i], TimeLabels.format(context, day.labels[i], m.lang, withPeriod = false))
            color(v, nameIds[i], stateRole(isNext, past, Role.SECONDARY), m)
            color(v, timeIds[i], stateRole(isNext, past, Role.PRIMARY), m)
            tint(v, iconIds[i], stateRole(isNext, past, Role.SECONDARY), m)
            v.setInt(colIds[i], "setBackgroundResource", if (isNext) highlight(m) else 0)
        }
        v.setTextViewText(R.id.prayer_name, prayerName(m.nextIndex, m.lang))
        v.setTextViewText(R.id.prayer_time, TimeLabels.format(context, day.labels[m.nextIndex], m.lang))
        return v
    }

    /** 2x2: next prayer, its time and the countdown; 2x1 ([compact]): name + time. */
    fun small(context: Context, m: WidgetModel, compact: Boolean = false): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.prayer_widget_small)
        common(context, v, m)
        colorStatic(
            v, m, R.id.next_prayer_label to Role.ACCENT_SOFT,
            R.id.prayer_name to Role.PRIMARY, R.id.prayer_time to Role.ACCENT
        )
        if (m.you) {
            v.setInt(R.id.countdown_chrono, "setBackgroundResource", R.drawable.widget_pill_you)
            tint(v, R.id.prayer_icon, Role.ACCENT, m)
        }
        if (compact) {
            // A single row can't fit 4 lines: keep the essentials
            v.setViewVisibility(R.id.small_header, View.GONE)
            v.setViewVisibility(R.id.countdown_chrono, View.GONE)
            v.setTextViewTextSize(R.id.prayer_time, android.util.TypedValue.COMPLEX_UNIT_SP, 18f)
        }
        val day = m.day
        v.setTextViewText(R.id.next_prayer_label, nextLabel(m.lang, day?.isProjected == true))
        if (day == null) {
            v.setViewVisibility(R.id.prayer_icon, View.GONE)
            v.setTextViewText(R.id.prayer_name, emptyText(m.lang, m.hasCache))
            v.setTextViewText(R.id.prayer_time, "--:--")
            return v
        }
        v.setImageViewResource(R.id.prayer_icon, icon(m.nextIndex))
        v.setTextViewText(R.id.prayer_name, prayerName(m.nextIndex, m.lang))
        v.setTextViewText(R.id.prayer_time, TimeLabels.format(context, day.labels[m.nextIndex], m.lang))
        return v
    }

    /** 4x3 / 4x4: dates, next prayer panel with countdown, the whole day incl. sunrise. */
    fun large(context: Context, m: WidgetModel): RemoteViews {
        val v = RemoteViews(context.packageName, R.layout.prayer_widget_large)
        common(context, v, m)
        colorStatic(
            v, m, R.id.hijri_date to Role.ACCENT, R.id.gregorian_date to Role.SECONDARY,
            R.id.next_prayer_label to Role.ACCENT_SOFT, R.id.prayer_name to Role.PRIMARY,
            R.id.prayer_time to Role.MUTED
        )
        if (m.you) v.setInt(R.id.hero_panel, "setBackgroundResource", R.drawable.widget_panel_you)
        v.setTextViewText(R.id.hijri_date, hijri(context, m.isArabic))
        val day = m.day
        // After Isha the rows are tomorrow's: say so instead of showing them
        // under today's date
        if (day != null && day.dateKey > todayKey()) {
            val cal = Calendar.getInstance().apply {
                time = SimpleDateFormat("yyyy-MM-dd", Locale.US).parse(day.dateKey) ?: time
            }
            v.setTextViewText(R.id.gregorian_date, "${tomorrowWord(m.lang)} · ${gregorian(m.lang, cal)}")
        } else {
            v.setTextViewText(R.id.gregorian_date, gregorian(m.lang))
        }
        v.setTextViewText(R.id.next_prayer_label, nextLabel(m.lang, day?.isProjected == true))
        if (day == null) {
            v.setTextViewText(R.id.prayer_name, emptyText(m.lang, m.hasCache))
            v.setTextViewText(R.id.prayer_time, "--:--")
        } else {
            v.setTextViewText(R.id.prayer_name, prayerName(m.nextIndex, m.lang))
            v.setTextViewText(R.id.prayer_time, TimeLabels.format(context, day.labels[m.nextIndex], m.lang))
        }
        // Rows in display order: Fajr, Sunrise, Dhuhr, Asr, Maghrib, Isha
        val rowIds = intArrayOf(R.id.lrow_fajr, R.id.lrow_sunrise, R.id.lrow_dhuhr, R.id.lrow_asr, R.id.lrow_maghrib, R.id.lrow_isha)
        val iconIds = intArrayOf(R.id.licon_fajr, R.id.licon_sunrise, R.id.licon_dhuhr, R.id.licon_asr, R.id.licon_maghrib, R.id.licon_isha)
        val nameIds = intArrayOf(R.id.lname_fajr, R.id.lname_sunrise, R.id.lname_dhuhr, R.id.lname_asr, R.id.lname_maghrib, R.id.lname_isha)
        val timeIds = intArrayOf(R.id.ltime_fajr, R.id.ltime_sunrise, R.id.ltime_dhuhr, R.id.ltime_asr, R.id.ltime_maghrib, R.id.ltime_isha)
        val prayerOfRow = intArrayOf(0, -1, 1, 2, 3, 4)
        for (r in rowIds.indices) {
            val p = prayerOfRow[r]
            val isNext = p >= 0 && p == m.nextIndex
            // Sunrise is behind us once Dhuhr (or later) is next
            val past = if (p < 0) isPast(m, 1) else isPast(m, p)
            val label = when {
                day == null -> "--:--"
                p < 0 -> if (day.sunriseLabel.isNotEmpty()) TimeLabels.format(context, day.sunriseLabel, m.lang) else "--:--"
                else -> TimeLabels.format(context, day.labels[p], m.lang)
            }
            v.setTextViewText(nameIds[r], if (p < 0) sunriseName(m.lang) else prayerName(p, m.lang))
            v.setTextViewText(timeIds[r], label)
            color(v, nameIds[r], stateRole(isNext, past, Role.SECONDARY), m)
            color(v, timeIds[r], stateRole(isNext, past, Role.PRIMARY), m)
            tint(v, iconIds[r], stateRole(isNext, past, Role.SECONDARY), m)
            v.setInt(rowIds[r], "setBackgroundResource", if (isNext) highlight(m) else 0)
        }
        return v
    }
}

/** 4x2 widget (original). Class name kept so placed widgets survive updates. */
class PrayerWidgetProvider : AppWidgetProvider() {
    companion object {
        const val TAG = "PrayerWidgetProvider"

        /** Redraw every placed widget of every size (no-op when none). */
        fun updateAll(context: Context) {
            for (p in listOf(
                PrayerWidgetProvider::class.java,
                PrayerWidgetSmallProvider::class.java,
                PrayerWidgetLargeProvider::class.java
            )) {
                try {
                    WidgetRender.update(context, p)
                } catch (e: Exception) {
                    Log.w(TAG, "Widget refresh failed (${p.simpleName}): ${e.message}")
                }
            }
        }
    }

    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        WidgetRender.render(context, appWidgetManager, appWidgetIds, PrayerWidgetProvider::class.java)
    }
}

/** 2x1 / 2x2 "next prayer" widget. */
class PrayerWidgetSmallProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        WidgetRender.render(context, appWidgetManager, appWidgetIds, PrayerWidgetSmallProvider::class.java)
    }

    /** Resized: switch between the compact (1 row) and full layout. */
    override fun onAppWidgetOptionsChanged(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: android.os.Bundle?
    ) {
        WidgetRender.render(context, appWidgetManager, intArrayOf(appWidgetId), PrayerWidgetSmallProvider::class.java)
    }
}

/** 4x3 / 4x4 "today" widget. */
class PrayerWidgetLargeProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, appWidgetManager: AppWidgetManager, appWidgetIds: IntArray) {
        WidgetRender.render(context, appWidgetManager, appWidgetIds, PrayerWidgetLargeProvider::class.java)
    }
}
