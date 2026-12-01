package com.example.adhan_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * BroadcastReceiver for pre-adhan reminder notifications.
 * Triggered X minutes before actual prayer time.
 */
class PreAdhanReceiver : BroadcastReceiver() {
    
    companion object {
        const val TAG = "PreAdhanReceiver"
        const val EXTRA_PRAYER_ID = "prayer_id"
        const val EXTRA_PRAYER_NAME = "prayer_name"
        const val EXTRA_MINUTES_UNTIL = "minutes_until"
        const val EXTRA_PRAYER_EPOCH = "prayer_epoch"
        const val CHANNEL_ID = "pre_adhan_channel"
        // 3100+id: must not collide with the Kahf reminder (3001)
        const val NOTIFICATION_ID_BASE = 3100
    }
    
    override fun onReceive(context: Context, intent: Intent) {
        val prayerId = intent.getIntExtra(EXTRA_PRAYER_ID, 0)
        val prayerName = intent.getStringExtra(EXTRA_PRAYER_NAME) ?: "Prayer"
        val armedEpoch = intent.getLongExtra(EXTRA_PRAYER_EPOCH, 0L)
        val now = System.currentTimeMillis()
        // Count down to the prayer's CURRENT cached time: the reminder may
        // have been armed before a recalculation moved the prayer (3.0.2).
        val prayerEpoch = AdhanAlarmScheduler.currentEpochNear(context, prayerId, armedEpoch)
            ?: armedEpoch
        // A delayed (inexact / OEM-deferred) reminder must not announce
        // "15 minutes to Dhuhr" after Dhuhr has started: use the real
        // remaining time, and drop it if the prayer already began.
        if (prayerEpoch > 0 && prayerEpoch <= now) {
            Log.d(TAG, "Pre-adhan for $prayerName arrived after the prayer time, skipping")
            return
        }
        val minutesUntil = if (prayerEpoch > 0) {
            ((prayerEpoch - now + 30_000L) / 60_000L).toInt().coerceAtLeast(1)
        } else {
            intent.getIntExtra(EXTRA_MINUTES_UNTIL, 15)
        }
        
        Log.d(TAG, "Pre-adhan reminder: $prayerName in $minutesUntil minutes")
        
        // Check if pre-adhan is still enabled
        val prefs = NativePrefs.flutter(context)
        val globalEnabled = prefs.getBoolean("flutter.pre_adhan_enabled", true)
        val prayerKey = prayerName.lowercase()
        val prayerEnabled = prefs.getBoolean("flutter.pre_adhan_$prayerKey", true)
        
        if (!globalEnabled || !prayerEnabled) {
            Log.d(TAG, "Pre-adhan disabled, skipping notification")
            return
        }

        // Far more time left than this reminder's window: the prayer moved
        // later after it was armed. The scheduler has armed the right one.
        val window = try {
            prefs.getLong("flutter.pre_adhan_minutes_$prayerKey", 15L).toInt()
        } catch (_: Exception) { 15 }
        if (prayerEpoch > 0 && minutesUntil > window + 5) {
            Log.d(TAG, "Pre-adhan for $prayerName is $minutesUntil min out (window $window), skipping")
            return
        }
        
        // Get language preference
        val lang = prefs.getString("flutter.app_language", "ar") ?: "ar"
        val isArabic = lang == "ar"

        // Create notification channel
        createNotificationChannel(context, isArabic)

        // Show reminder notification
        showReminderNotification(context, prayerName, minutesUntil, lang, prayerId,
            if (prayerEpoch > 0) prayerEpoch else now + minutesUntil * 60_000L)
    }
    
    private fun createNotificationChannel(context: Context, isArabic: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val name = if (isArabic) "تذكير قبل الأذان" else "Pre-Adhan Reminder"
            val description = if (isArabic) {
                "تنبيهات قبل وقت الصلاة"
            } else {
                "Notifications before prayer time"
            }
            
            val channel = NotificationChannel(
                CHANNEL_ID,
                name,
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                this.description = description
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 200, 100, 200)
            }
            
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }
    
    private fun showReminderNotification(
        context: Context,
        prayerName: String,
        minutesUntil: Int,
        lang: String,
        prayerId: Int,
        prayerEpoch: Long
    ) {
        val isArabic = lang == "ar"
        val emoji = when (prayerName.lowercase()) {
            "fajr" -> "🌅"
            "dhuhr" -> "☀️"
            "asr" -> "🌤️"
            "maghrib" -> "🌇"
            "isha" -> "🌙"
            else -> "🕌"
        }
        
        val arabicNames = mapOf(
            "fajr" to "الفجر",
            "dhuhr" to "الظهر",
            "asr" to "العصر",
            "maghrib" to "المغرب",
            "isha" to "العشاء"
        )
        
        val localizedPrayerName = if (isArabic) {
            arabicNames[prayerName.lowercase()] ?: prayerName
        } else {
            prayerName
        }

        val title = when (lang) {
            "ar" -> "$emoji ${arabicMinutes(minutesUntil)} حتى صلاة $localizedPrayerName"
            "fr" -> "$emoji $localizedPrayerName dans $minutesUntil min"
            else -> "$emoji $minutesUntil ${if (minutesUntil == 1) "minute" else "minutes"} to $localizedPrayerName"
        }

        val body = when (lang) {
            "ar" -> "استعد للصلاة"
            "fr" -> "Préparez-vous pour la prière"
            else -> "Prepare for prayer"
        }
        
        // Open app intent
        val openAppPendingIntent = Compat.openAppPendingIntent(context, 0)
        
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(R.drawable.ic_stat_adhan)
            .setColor(0xFF4CAF50.toInt()) // Green for reminder
            .setAutoCancel(true)
            // Disappear once the prayer starts — a stale "15 min to Asr"
            // after Asr began is misleading (also on mirrored watches)
            .setTimeoutAfter((prayerEpoch - System.currentTimeMillis()).coerceAtLeast(60_000L))
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(openAppPendingIntent)
            .build()
        
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID_BASE + prayerId, notification)
        
        Log.d(TAG, "Showed pre-adhan notification: $title")
    }

    /** Arabic count phrase with correct number agreement. */
    private fun arabicMinutes(n: Int): String = when {
        n == 1 -> "دقيقة واحدة"
        n == 2 -> "دقيقتان"
        n in 3..10 -> "$n دقائق"
        else -> "$n دقيقة"
    }
}
