package com.example.adhan_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Re-arms everything after events that wipe or invalidate alarms:
 * boot, app update, clock/timezone change, and the user granting the
 * exact-alarm permission. Restarts the live countdown if it is enabled.
 */
class BootReceiver : BroadcastReceiver() {

    companion object {
        const val TAG = "BootReceiver"
        const val PREFS_NAME = "adhan_live_prefs"
        const val KEY_ENABLED = "live_notification_enabled"

        /** AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED (API 31) */
        private const val ACTION_EXACT_ALARM_PERMISSION_CHANGED =
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED"

        private const val KEY_LAST_QUICKBOOT = "last_quickboot_at"

        private val HANDLED_ACTIONS = setOf(
            // Before the first unlock (Direct Boot): re-arm from the mirror
            Intent.ACTION_LOCKED_BOOT_COMPLETED,
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_TIME_CHANGED, // "android.intent.action.TIME_SET"
            ACTION_EXACT_ALARM_PERMISSION_CHANGED,
            "android.intent.action.QUICKBOOT_POWERON",
            "com.htc.intent.action.QUICKBOOT_POWERON"
        )
    }

    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action !in HANDLED_ACTIONS) return
        // The QUICKBOOT actions aren't protected broadcasts: any app could
        // send them in a loop. Honour them at most once a minute.
        if (action.endsWith("QUICKBOOT_POWERON")) {
            val prefs = NativePrefs.native(context)
            val now = System.currentTimeMillis()
            val last = prefs.getLong(KEY_LAST_QUICKBOOT, 0L)
            if (now in last..(last + 60_000L)) return
            prefs.edit().putLong(KEY_LAST_QUICKBOOT, now).apply()
        }
        Log.d(TAG, "Rescheduling after $action")
        AdhanForegroundService.restoreInterruptedAlarmVolume(context)

        // Re-arm every prayer alarm (and the midnight refresh) from cache
        try {
            AdhanAlarmScheduler.rescheduleFromCache(context)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to reschedule alarms: ${e.message}")
        }

        // The widget's countdown is relative to the clock — rebase it
        PrayerWidgetProvider.updateAll(context)

        // Restart the live countdown if it should be visible (mode/window).
        // These broadcasts are exempt from background FGS-start limits; the
        // service enters the foreground as specialUse (allowed at boot).
        LiveNotification.ensureShown(context)
    }
}
