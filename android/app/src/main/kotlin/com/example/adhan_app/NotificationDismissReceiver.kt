package com.example.adhan_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log

/**
 * BroadcastReceiver that handles notification dismissal
 * When the notification is dismissed (if possible), this receiver restarts it
 */
class NotificationDismissReceiver : BroadcastReceiver() {
    
    companion object {
        const val TAG = "NotificationDismissReceiver"
        /** Whether the dismissed notification was a promoted Live Update. */
        const val EXTRA_PROMOTED = "promoted"
    }
    
    override fun onReceive(context: Context, intent: Intent?) {
        // Android 14+ lets users swipe away foreground-service notifications.
        // Re-post it only while the live countdown is meant to be visible
        // (mode Always / inside the Dynamic window).
        if (!LiveNotification.shouldShow(context)) {
            Log.d(TAG, "Notification dismissed - live countdown not wanted now")
            return
        }
        // Live Update guidance: a dismissed promotion must not come back for
        // that prayer — re-post the plain countdown instead.
        if (intent?.getBooleanExtra(EXTRA_PROMOTED, false) == true) {
            AdhanAlarmScheduler.nextOccurrences(context).filterNotNull().minOfOrNull { it.second }
                ?.let { LiveUpdate.markDismissed(context, it) }
        }
        Log.d(TAG, "Notification dismissed - re-posting live countdown")
        try {
            Compat.startForegroundService(context, Intent(context, AdhanForegroundService::class.java))
        } catch (e: Exception) {
            Log.e(TAG, "Failed to restart service: ${e.message}")
        }
    }
}
