package com.example.adhan_app

import android.content.ComponentName
import android.content.Context
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log

/**
 * Quick Settings tile: shows the next prayer ("Asr · 3:42 PM") and toggles
 * "mute the next adhan" — for a meeting, a class or the mosque. Only that one
 * occurrence is silenced (it still gets a quiet notification); the following
 * adhans play normally.
 */
class NextAdhanTileService : TileService() {

    companion object {
        private const val TAG = "NextAdhanTile"
        private const val KEY_MUTED_OCCURRENCE = "muted_next_occurrence"

        private val namesAr = arrayOf("الفجر", "الظهر", "العصر", "المغرب", "العشاء")
        private val namesEn = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")

        private val prayerKeys = arrayOf("fajr", "dhuhr", "asr", "maghrib", "isha")

        /** Alert mode 2 = silent: there is no adhan to mute. */
        private fun isSilent(context: Context, index: Int): Boolean = try {
            NativePrefs.flutter(context).getLong("flutter.prayer_alert_mode_${prayerKeys[index]}", 0L) == 2L
        } catch (_: Exception) {
            false
        }

        /** Occurrence key of the next audible adhan, and its prayer index/label. */
        private fun next(context: Context): Triple<String, Int, String>? {
            val occ = AdhanAlarmScheduler.nextOccurrences(context)
            var best = -1
            for (i in occ.indices) {
                val o = occ[i] ?: continue
                if (isSilent(context, i)) continue
                if (best < 0 || o.second < occ[best]!!.second) best = i
            }
            if (best < 0) return null
            val (day, _) = occ[best]!!
            return Triple(AdhanAlarmScheduler.occurrenceKey(best, day), best, day.labels[best])
        }

        /** Whether the adhan for [occurrenceKey] was muted from the tile. */
        fun isMuted(context: Context, occurrenceKey: String): Boolean =
            occurrenceKey.isNotEmpty() &&
                NativePrefs.native(context).getString(KEY_MUTED_OCCURRENCE, null) == occurrenceKey

        fun isNextMuted(context: Context): Boolean {
            val n = next(context) ?: return false
            return isMuted(context, n.first)
        }

        /** Ask the system to refresh the tile (after alarms/prefs change). */
        fun requestUpdate(context: Context) {
            try {
                requestListeningState(context, ComponentName(context, NextAdhanTileService::class.java))
            } catch (e: Exception) {
                Log.w(TAG, "requestListeningState: ${e.message}")
            }
        }
    }

    override fun onStartListening() {
        super.onStartListening()
        render()
    }

    override fun onClick() {
        super.onClick()
        val n = next(this) ?: return
        val prefs = NativePrefs.native(this)
        if (isMuted(this, n.first)) {
            prefs.edit().remove(KEY_MUTED_OCCURRENCE).apply()
        } else {
            prefs.edit().putString(KEY_MUTED_OCCURRENCE, n.first).apply()
        }
        render()
        AdhanForegroundService.getInstance()?.refreshPrayerNotification()
    }

    private fun render() {
        val tile = qsTile ?: return
        val lang = NativePrefs.flutter(this).getString("flutter.app_language", "ar") ?: "ar"
        val n = next(this)
        tile.icon = Icon.createWithResource(this, R.drawable.ic_stat_adhan)
        if (n == null) {
            tile.state = Tile.STATE_UNAVAILABLE
            tile.label = when (lang) { "ar" -> "الأذان القادم"; "fr" -> "Prochain adhan"; else -> "Next adhan" }
            tile.updateTile()
            return
        }
        val muted = isMuted(this, n.first)
        val name = if (lang == "ar") namesAr[n.second] else namesEn[n.second]
        val time = TimeLabels.format(this, n.third, lang)
        tile.state = if (muted) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
        tile.label = when {
            muted && lang == "ar" -> "أذان $name مكتوم"
            muted && lang == "fr" -> "Adhan de $name coupé"
            muted -> "$name adhan muted"
            lang == "ar" -> "كتم أذان $name"
            lang == "fr" -> "Couper l'adhan de $name"
            else -> "Mute $name adhan"
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.subtitle = time
        else tile.label = "${tile.label} · $time"
        tile.updateTile()
    }
}
