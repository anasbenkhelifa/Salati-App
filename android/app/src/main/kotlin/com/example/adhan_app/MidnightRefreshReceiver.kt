package com.example.adhan_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import java.util.*

/**
 * BroadcastReceiver that fires at midnight to:
 * 1. Reschedule all prayer alarms for the new day
 * 2. Force the foreground service to refresh its cached data
 * 
 * This ensures alarms continue to work even when the phone is offline overnight.
 */
class MidnightRefreshReceiver : BroadcastReceiver() {
    
    companion object {
        const val TAG = "MidnightRefreshReceiver"
        const val MIDNIGHT_ALARM_REQUEST_CODE = 9999
        
        /**
         * Schedule the midnight refresh alarm
         */
        fun scheduleMidnightAlarm(context: Context) {
            // Calculate next midnight
            val midnight = Calendar.getInstance().apply {
                add(Calendar.DAY_OF_MONTH, 1)
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 1) // 00:01 to avoid edge cases
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            
            val intent = Intent(context, MidnightRefreshReceiver::class.java)
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                MIDNIGHT_ALARM_REQUEST_CODE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            
            // A plain wake-up alarm, NOT allow-while-idle: in Doze, Android
            // allows an app one allow-while-idle alarm per ~9 minutes, so a
            // midnight refresh spending it could delay an Isha/Fajr adhan due
            // right after midnight. The refresh isn't time-critical: in Doze
            // it runs at the next maintenance window or when the screen
            // turns on (the prayer alarms themselves are armed already).
            try {
                val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                alarmManager.set(AlarmManager.RTC_WAKEUP, midnight.timeInMillis, pendingIntent)
            } catch (e: Exception) {
                Log.e(TAG, "Failed to schedule midnight refresh: ${e.message}")
            }

            Log.d(TAG, "Scheduled midnight refresh for ${midnight.time}")
        }
        
        /**
         * Cancel the midnight alarm
         */
        fun cancelMidnightAlarm(context: Context) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val intent = Intent(context, MidnightRefreshReceiver::class.java)
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                MIDNIGHT_ALARM_REQUEST_CODE,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            alarmManager.cancel(pendingIntent)
            Log.d(TAG, "Cancelled midnight alarm")
        }
    }
    
    override fun onReceive(context: Context, intent: Intent) {
        Log.d(TAG, "Midnight refresh triggered!")
        AdhanForegroundService.restoreInterruptedAlarmVolume(context)

        // 1. Re-arm every prayer alarm for its next occurrence (also re-arms
        //    this midnight alarm). Independent of the steps below.
        AdhanAlarmScheduler.scheduleUpcoming(context)

        // 2. Refresh the home-screen widget (new day: Hijri date, times)
        PrayerWidgetProvider.updateAll(context)

        // 3. Refresh the live countdown — ONLY if it should be visible.
        //    (Previously this started the service unconditionally, bringing
        //    the countdown back every night for users who turned it off.)
        LiveNotification.ensureShown(context)
        Log.d(TAG, "Midnight refresh completed")
    }
}
