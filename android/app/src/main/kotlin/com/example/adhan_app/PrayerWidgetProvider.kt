package com.example.adhan_app

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.widget.RemoteViews
import android.util.Log
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.*

/**
 * Home screen widget showing next prayer time and countdown.
 * Reads prayer data from SharedPreferences (same as foreground service).
 */
class PrayerWidgetProvider : AppWidgetProvider() {
    
    companion object {
        const val TAG = "PrayerWidgetProvider"
        
        private val prayerEmojis = mapOf(
            "Fajr" to "🌅",
            "Dhuhr" to "☀️",
            "Asr" to "🌤️",
            "Maghrib" to "🌇",
            "Isha" to "🌙"
        )
        
        private val prayerNamesAr = mapOf(
            "Fajr" to "الفجر",
            "Dhuhr" to "الظهر",
            "Asr" to "العصر",
            "Maghrib" to "المغرب",
            "Isha" to "العشاء"
        )

        // Bottom-row view ids, in prayer order
        private val colIds = intArrayOf(
            R.id.col_fajr, R.id.col_dhuhr, R.id.col_asr,
            R.id.col_maghrib, R.id.col_isha
        )
        private val nameIds = intArrayOf(
            R.id.name_fajr, R.id.name_dhuhr, R.id.name_asr,
            R.id.name_maghrib, R.id.name_isha
        )
        private val timeIds = intArrayOf(
            R.id.time_fajr, R.id.time_dhuhr, R.id.time_asr,
            R.id.time_maghrib, R.id.time_isha
        )

        private const val GOLD = 0xFFF0C97E.toInt()
        private const val SOFT_WHITE = 0x99FFFFFF.toInt()
        private const val WHITE = 0xFFFFFFFF.toInt()

        /** Redraw every placed widget (cheap no-op when none are placed). */
        fun updateAll(context: Context) {
            try {
                val mgr = AppWidgetManager.getInstance(context)
                val ids = mgr.getAppWidgetIds(
                    android.content.ComponentName(context, PrayerWidgetProvider::class.java)
                )
                if (ids.isNotEmpty()) PrayerWidgetProvider().onUpdate(context, mgr, ids)
            } catch (e: Exception) {
                Log.w(TAG, "Widget refresh failed: ${e.message}")
            }
        }

        private fun nextPrayerLabel(lang: String) = when (lang) {
            "ar" -> "الصلاة القادمة"
            "fr" -> "Prochaine prière"
            else -> "Next Prayer"
        }
    }

    /** Today's Hijri date from Flutter's per-date cache, or "". */
    private fun hijriDateString(
        prefs: SharedPreferences,
        isArabic: Boolean
    ): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val json = prefs.getString(
            "flutter.hijri_date_${sdf.format(Date())}", null
        ) ?: return ""
        return try {
            val o = JSONObject(json)
            val day = o.optInt("day", 0)
            val year = o.optInt("year", 0)
            val month =
                if (isArabic) o.optString("monthNameAr", "")
                else o.optString("monthNameEn", "")
            if (day > 0 && month.isNotEmpty()) "$day $month $year" else ""
        } catch (e: Exception) {
            ""
        }
    }
    
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        Log.d(TAG, "onUpdate called for ${appWidgetIds.size} widgets")
        
        for (appWidgetId in appWidgetIds) {
            updateWidget(context, appWidgetManager, appWidgetId)
        }
    }
    
    private fun updateWidget(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetId: Int
    ) {
        val prefs = NativePrefs.flutter(context)
        val isArabic = prefs.getString("flutter.app_language", "ar") == "ar"

        val lang = prefs.getString("flutter.app_language", "ar") ?: "ar"
        val views = RemoteViews(context.packageName, R.layout.prayer_widget)

        // Hijri date (top-right)
        views.setTextViewText(R.id.hijri_date, hijriDateString(prefs, isArabic))
        views.setTextViewText(R.id.next_prayer_label, nextPrayerLabel(lang))

        try {
            // Next occurrence of each prayer from absolute instants (handles
            // Isha after midnight, DST, device/location timezone mismatch).
            val now = System.currentTimeMillis()
            val occurrences = AdhanAlarmScheduler.nextOccurrences(context, now)
            var nextIndex = -1
            for (i in occurrences.indices) {
                val o = occurrences[i] ?: continue
                if (nextIndex < 0 || o.second < occurrences[nextIndex]!!.second) nextIndex = i
            }

            if (nextIndex < 0) {
                setNoDataView(views, lang, hasCache = AdhanAlarmScheduler.getPrayerDay(context, Calendar.getInstance()) != null)
            } else {
                val (rowDay, nextEpoch) = occurrences[nextIndex]!!
                if (rowDay.isProjected) {
                    // Cached horizon exhausted: times are approximate
                    views.setTextViewText(
                        R.id.next_prayer_label,
                        when (lang) {
                            "ar" -> "افتح التطبيق للتحديث"
                            "fr" -> "Ouvrez l'app (à actualiser)"
                            else -> "Open app to update"
                        }
                    )
                }
                val prayerOrder = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")

                // Bottom row: the day that contains the next prayer (after
                // Isha that's tomorrow), next one highlighted gold
                for (i in prayerOrder.indices) {
                    val prayer = prayerOrder[i]
                    val isNext = i == nextIndex
                    views.setTextViewText(
                        nameIds[i],
                        if (isArabic) prayerNamesAr[prayer] ?: prayer else prayer
                    )
                    views.setTextViewText(timeIds[i], rowDay.labels[i])
                    views.setTextColor(nameIds[i], if (isNext) GOLD else SOFT_WHITE)
                    views.setTextColor(timeIds[i], if (isNext) GOLD else WHITE)
                    views.setInt(
                        colIds[i], "setBackgroundResource",
                        if (isNext) R.drawable.widget_next_col else 0
                    )
                }

                val nextPrayer = prayerOrder[nextIndex]
                val displayName = if (isArabic) prayerNamesAr[nextPrayer] ?: nextPrayer else nextPrayer
                views.setTextViewText(R.id.prayer_emoji, prayerEmojis[nextPrayer] ?: "🕌")
                views.setTextViewText(R.id.prayer_name, displayName)
                views.setTextViewText(R.id.prayer_time, rowDay.labels[nextIndex])

                // Live countdown: Chronometer ticks by itself in the
                // launcher — base = uptime when the prayer arrives
                val diffMs = nextEpoch - now
                if (diffMs > 0) {
                    val base = android.os.SystemClock.elapsedRealtime() + diffMs
                    views.setChronometerCountDown(R.id.countdown_chrono, true)
                    views.setChronometer(R.id.countdown_chrono, base, null, true)
                    views.setViewVisibility(R.id.countdown_chrono, android.view.View.VISIBLE)
                } else {
                    views.setViewVisibility(R.id.countdown_chrono, android.view.View.GONE)
                }
                Log.d(TAG, "Widget updated: $nextPrayer at ${rowDay.labels[nextIndex]}")
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error building widget: ${e.message}")
            setNoDataView(views, lang, hasCache = true)
        }

        // Set click intent on entire widget root (FrameLayout)
        val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        if (launchIntent != null) {
            val pendingIntent = android.app.PendingIntent.getActivity(
                context, 0, launchIntent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pendingIntent)
        }
        
        appWidgetManager.updateAppWidget(appWidgetId, views)
    }
    
    private fun setNoDataView(views: RemoteViews, lang: String, hasCache: Boolean) {
        views.setTextViewText(R.id.prayer_emoji, "🕌")
        views.setTextViewText(R.id.next_prayer_label, nextPrayerLabel(lang))
        views.setTextViewText(
            R.id.prayer_name,
            when {
                !hasCache && lang == "ar" -> "افتح التطبيق"
                !hasCache && lang == "fr" -> "Ouvrez l'app"
                !hasCache -> "Open app"
                lang == "ar" -> "لا توجد بيانات"
                lang == "fr" -> "Aucune donnée"
                else -> "No data"
            }
        )
        views.setTextViewText(R.id.prayer_time, "--:--")
        views.setViewVisibility(R.id.countdown_chrono, android.view.View.GONE)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        
        // Handle home_widget update broadcast
        if (intent.action == "es.antonborri.home_widget.action.UPDATE") {
            val appWidgetManager = AppWidgetManager.getInstance(context)
            val appWidgetIds = appWidgetManager.getAppWidgetIds(
                android.content.ComponentName(context, PrayerWidgetProvider::class.java)
            )
            onUpdate(context, appWidgetManager, appWidgetIds)
        }
    }
}
