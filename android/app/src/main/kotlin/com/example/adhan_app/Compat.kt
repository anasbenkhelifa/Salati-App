package com.example.adhan_app

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build

/** Small helpers shared by the native components (minSdk is 24). */
object Compat {
    /** startForegroundService() exists from API 26; plain startService() before. */
    fun startForegroundService(context: Context, intent: Intent) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(intent)
        } else {
            context.startService(intent)
        }
    }

    /**
     * PendingIntent that opens the app. Uses an explicit component instead of
     * getLaunchIntentForPackage(): before the first unlock after a reboot
     * (Direct Boot) that lookup returns null — MainActivity isn't
     * direct-boot-aware — and PendingIntent.getActivity(null) crashes.
     */
    fun openAppPendingIntent(context: Context, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(
            context, requestCode, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }
}
