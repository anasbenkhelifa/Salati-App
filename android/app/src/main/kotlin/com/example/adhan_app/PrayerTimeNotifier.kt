package com.example.adhan_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.os.Build
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import androidx.core.app.NotificationCompat

/**
 * One-shot "It's Asr time" notification posted when a prayer starts.
 *
 * - Vibrate mode: the visible alert (the receiver also vibrates directly).
 * - Sound mode: a quiet companion to the ongoing "Adhan playing" notification.
 * - Late alarms (device asleep/clock jump): replaces the adhan audio.
 *
 * It is short, plain text, not ongoing and auto-expiring, which is what
 * companion apps of non-Wear OS watches (e.g. Nothing X for CMF watches)
 * mirror reliably — ongoing foreground notifications usually aren't.
 */
object PrayerTimeNotifier {
    private const val TAG = "PrayerTimeNotifier"
    private const val CHANNEL_ALERT = "prayer_time_alert"   // high importance, heads-up
    private const val CHANNEL_QUIET = "prayer_time_quiet"   // default importance, no sound
    // 4300+id: clear of journal summaries (4201-4203) and push (4001)
    private const val NOTIFICATION_ID_BASE = 4300
    private const val EXPIRE_MS = 30 * 60 * 1000L

    private val namesAr = arrayOf("الفجر", "الظهر", "العصر", "المغرب", "العشاء")
    private val namesEn = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")

    /**
     * @param headsUp true → high-importance channel (vibrate mode / late);
     *        false → quiet companion (sound mode, the adhan itself alerts).
     */
    fun post(context: Context, prayerId: Int, timeLabel: String, headsUp: Boolean, late: Boolean = false) {
        try {
            val lang = NativePrefs.flutter(context).getString("flutter.app_language", "ar") ?: "ar"
            ensureChannels(context, lang)
            val idx = prayerId.coerceIn(0, 4)
            val shown = TimeLabels.format(context, timeLabel, lang)
            val name = if (lang == "ar") namesAr[idx] else namesEn[idx]
            val title = when {
                late && lang == "ar" -> "دخل وقت صلاة $name ($shown)"
                late && lang == "fr" -> "L'heure de $name a commencé à $shown"
                late -> "$name time began at $shown"
                lang == "ar" -> "حان وقت صلاة $name"
                lang == "fr" -> "C'est l'heure de $name"
                else -> "It's time for $name"
            }
            val body = if (late) "" else shown

            val open = context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            }
            val openPi = open?.let {
                PendingIntent.getActivity(
                    context, 300 + idx, it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
            }

            val notification = NotificationCompat.Builder(context, if (headsUp) CHANNEL_ALERT else CHANNEL_QUIET)
                .setSmallIcon(R.drawable.ic_stat_adhan)
                .setContentTitle(title)
                .apply { if (body.isNotEmpty()) setContentText(body) }
                .setCategory(if (headsUp) NotificationCompat.CATEGORY_ALARM else NotificationCompat.CATEGORY_REMINDER)
                .setPriority(if (headsUp) NotificationCompat.PRIORITY_HIGH else NotificationCompat.PRIORITY_DEFAULT)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setTimeoutAfter(EXPIRE_MS)
                .apply { if (openPi != null) setContentIntent(openPi) }
                .build()

            context.getSystemService(NotificationManager::class.java)
                .notify(NOTIFICATION_ID_BASE + idx, notification)
        } catch (e: Exception) {
            Log.e(TAG, "Could not post prayer-time notification: ${e.message}")
        }
    }

    private fun ensureChannels(context: Context, lang: String) {
        val nm = context.getSystemService(NotificationManager::class.java)
        val (alertName, quietName) = when (lang) {
            "ar" -> "تنبيه دخول الوقت" to "إشعار دخول الوقت"
            "fr" -> "Alerte heure de prière" to "Avis heure de prière"
            else -> "Prayer time alert" to "Prayer time notice"
        }
        // Sound comes from the adhan (or nothing in vibrate mode) and
        // vibration is done directly with alarm attributes, so neither
        // channel makes noise itself.
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_ALERT, alertName, NotificationManager.IMPORTANCE_HIGH).apply {
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            }
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_QUIET, quietName, NotificationManager.IMPORTANCE_DEFAULT).apply {
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            }
        )
    }

    /**
     * Vibrate with ALARM usage. Since Android 12, background vibrations with
     * no/unknown usage are silently dropped — this is what made "vibrate"
     * mode do nothing when the app wasn't in the foreground.
     */
    fun vibrateAlarm(context: Context, pattern: LongArray = longArrayOf(0, 500, 200, 500, 200, 500)) {
        try {
            val vibrator: Vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            if (!vibrator.hasVibrator()) return
            val effect = VibrationEffect.createWaveform(pattern, -1)
            if (Build.VERSION.SDK_INT >= 33) {
                vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_ALARM))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(
                    effect,
                    AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ALARM).build()
                )
            }
        } catch (e: Exception) {
            Log.e(TAG, "Vibration failed: ${e.message}")
        }
    }
}
