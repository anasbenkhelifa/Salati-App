package app.salati.wear.alerts

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import app.salati.wear.data.WearRefresh

/**
 * Reboot, app update, clock/timezone change, language change and exact-alarm
 * permission changes: alarms are lost or wrong, and the complication/tile
 * text (timezone, 12/24 h, language) must be rebuilt.
 */
class SystemEventsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action in ACTIONS) WearRefresh.all(context)
    }

    private companion object {
        val ACTIONS = setOf(
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED, // "android.intent.action.TIME_SET"
            Intent.ACTION_TIMEZONE_CHANGED,
            Intent.ACTION_LOCALE_CHANGED,
            // AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED (API 31)
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED",
        )
    }
}
