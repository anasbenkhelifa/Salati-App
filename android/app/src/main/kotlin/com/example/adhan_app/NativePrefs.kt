package com.example.adhan_app

import android.content.Context
import android.content.SharedPreferences
import android.os.UserManager
import android.util.Log
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * SharedPreferences access that also works in Direct Boot (after a reboot,
 * before the user first unlocks — e.g. Samsung's nightly auto-restart or an
 * overnight OTA). Credential-encrypted storage, where Flutter keeps its
 * prefs, is unreadable then, so:
 *  - native flags (`adhan_live_prefs`) live in device-protected storage;
 *  - a small mirror of the Flutter prefs the alarm path needs (next few days
 *    of prayer instants, alert modes, adhan choice, language…) is copied to
 *    device-protected storage whenever alarms are scheduled while unlocked.
 * Components marked directBootAware must read prefs only through here.
 */
object NativePrefs {
    private const val TAG = "NativePrefs"
    private const val FLUTTER = "FlutterSharedPreferences"
    private const val FLUTTER_MIRROR = "FlutterSharedPreferences_directboot"
    const val NATIVE = "adhan_live_prefs"
    private const val META = "native_prefs_meta"
    private const val KEY_MIGRATED = "native_moved_to_dp"

    private val prayerKeys = listOf("fajr", "dhuhr", "asr", "maghrib", "isha")

    private fun dpContext(context: Context): Context =
        context.createDeviceProtectedStorageContext()

    fun isUserUnlocked(context: Context): Boolean {
        val um = context.getSystemService(Context.USER_SERVICE) as? UserManager ?: return true
        return um.isUserUnlocked
    }

    /** Flutter's prefs, or their Direct Boot mirror while locked. */
    fun flutter(context: Context): SharedPreferences =
        if (isUserUnlocked(context)) {
            context.getSharedPreferences(FLUTTER, Context.MODE_PRIVATE)
        } else {
            dpContext(context).getSharedPreferences(FLUTTER_MIRROR, Context.MODE_PRIVATE)
        }

    /** Native flags (always device-protected, readable before unlock). */
    fun native(context: Context): SharedPreferences {
        val dp = dpContext(context)
        if (isUserUnlocked(context)) {
            val meta = dp.getSharedPreferences(META, Context.MODE_PRIVATE)
            if (!meta.getBoolean(KEY_MIGRATED, false)) {
                // One-time move of the pre-existing credential-encrypted file
                try {
                    dp.moveSharedPreferencesFrom(context, NATIVE)
                } catch (e: Exception) {
                    Log.w(TAG, "Native prefs migration failed: ${e.message}")
                }
                meta.edit().putBoolean(KEY_MIGRATED, true).apply()
            }
        }
        return dp.getSharedPreferences(NATIVE, Context.MODE_PRIVATE)
    }

    /**
     * Copy what the alarm/adhan path needs into the Direct Boot mirror.
     * No-op while locked (the mirror is the only source then).
     */
    fun mirrorForDirectBoot(context: Context) {
        if (!isUserUnlocked(context)) return
        try {
            val src = context.getSharedPreferences(FLUTTER, Context.MODE_PRIVATE)
            val dst = dpContext(context).getSharedPreferences(FLUTTER_MIRROR, Context.MODE_PRIVATE)
            val fmt = SimpleDateFormat("yyyy-MM-dd", Locale.US)
            val dateKeys = (-1..3).map { offset ->
                fmt.format(Calendar.getInstance().apply { add(Calendar.DAY_OF_MONTH, offset) }.time)
            }

            val wanted = mutableSetOf(
                "flutter.app_language", "flutter.cached_city_ar", "flutter.cached_city_en",
                "flutter.adhan_selections", "flutter.max_volume_override",
                AdhanFadeIn.PREF_KEY,
                "flutter.pre_adhan_enabled", "flutter.live_notification_mode"
            )
            prayerKeys.forEach {
                wanted += "flutter.prayer_alert_mode_$it"
                wanted += "flutter.pre_adhan_$it"
                wanted += "flutter.pre_adhan_minutes_$it"
            }
            wanted += "flutter.hijri_offset"
            wanted += "flutter.hijri_maghrib_rollover"
            // Live Update chip and widget style (read by the countdown/widget)
            wanted += "flutter.live_update_enabled"
            wanted += "flutter.live_update_minutes"
            wanted += "flutter.widget_material_you"
            wanted += "flutter.adhan_alarm_clock"

            val editor = dst.edit().clear()
            for ((key, value) in src.all) {
                if (key !in wanted) continue
                when (value) {
                    is String -> editor.putString(key, value)
                    is Boolean -> editor.putBoolean(key, value)
                    is Long -> editor.putLong(key, value)
                    is Int -> editor.putInt(key, value)
                    is Float -> editor.putFloat(key, value)
                }
            }

            // Only the next few days of the (large) multi-day caches
            for (cacheKey in listOf("flutter.cached_prayer_times_by_date", "flutter.hijri_by_date")) {
                src.getString(cacheKey, null)?.let { json ->
                    val all = JSONObject(json)
                    val slice = JSONObject()
                    for (k in dateKeys) all.optJSONObject(k)?.let { slice.put(k, it) }
                    editor.putString(cacheKey, slice.toString())
                }
            }
            editor.apply()
        } catch (e: Exception) {
            Log.w(TAG, "Direct Boot mirror failed: ${e.message}")
        }
    }
}
