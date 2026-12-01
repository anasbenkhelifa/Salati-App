package app.salati.wear.alerts

import android.Manifest
import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import app.salati.wear.R
import app.salati.wear.calc.Prayer
import app.salati.wear.data.Formats
import app.salati.wear.data.PrayerRepository
import app.salati.wear.data.WearSettings
import app.salati.wear.ui.MainActivity
import java.time.Duration
import java.time.Instant

/**
 * Optional notification at each prayer time (off by default — the phone
 * already alerts and Wear OS mirrors its notifications). One alarm is armed
 * for the next prayer; when it fires, the receiver notifies and arms the
 * following one. Exact when the app may schedule exact alarms (same rules
 * as phones: Wear OS 4+/API 33+ needs the user's permission), inexact
 * otherwise.
 */
object PrayerAlerts {
    private const val CHANNEL_ID = "prayer_time"
    private const val REQUEST_CODE = 4300
    private const val NOTIFICATION_ID = 4300
    internal const val EXTRA_PRAYER = "prayer"
    internal const val EXTRA_TIME = "time"

    /** A notification more than this late (watch was off) is skipped. */
    private val MAX_LATENESS: Duration = Duration.ofMinutes(30)

    fun schedule(context: Context) {
        val app = context.applicationContext
        val alarmManager = app.getSystemService(AlarmManager::class.java) ?: return
        val settings = WearSettings(app)
        if (!settings.alertsEnabled) {
            alarmManager.cancel(pendingIntent(app, null, null))
            return
        }
        val now = Instant.now()
        val next = PrayerRepository.timeline(app, now)?.next(now) ?: run {
            alarmManager.cancel(pendingIntent(app, null, null))
            return
        }
        val pi = pendingIntent(app, next.prayer, next.time)
        val at = next.time.toEpochMilli()
        if (canScheduleExact(alarmManager)) {
            alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
        } else {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pi)
        }
    }

    fun canScheduleExact(alarmManager: AlarmManager): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarmManager.canScheduleExactAlarms()

    fun canPostNotifications(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

    private fun pendingIntent(context: Context, prayer: Prayer?, time: Instant?): PendingIntent {
        val intent = Intent(context, PrayerAlarmReceiver::class.java)
        if (prayer != null && time != null) {
            intent.putExtra(EXTRA_PRAYER, prayer.name).putExtra(EXTRA_TIME, time.toEpochMilli())
        }
        return PendingIntent.getBroadcast(
            context, REQUEST_CODE, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    @SuppressLint("MissingPermission") // checked by canPostNotifications()
    internal fun notify(context: Context, prayer: Prayer, time: Instant) {
        if (!WearSettings(context).alertsEnabled || !canPostNotifications(context)) return
        if (Duration.between(time, Instant.now()) > MAX_LATENESS) return

        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                context.getString(R.string.alerts_channel),
                NotificationManager.IMPORTANCE_HIGH,
            ).apply { enableVibration(true) },
        )
        val open = PendingIntent.getActivity(
            context, 0, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val name = Formats.prayerName(context, prayer)
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_prayer)
            .setContentTitle(context.getString(R.string.alert_title, name))
            .setContentText(Formats.time(context, time))
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, notification)
    }
}

/** Fires at a prayer time: notify, then arm the next prayer. */
class PrayerAlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prayer = intent.getStringExtra(PrayerAlerts.EXTRA_PRAYER)
            ?.let { name -> Prayer.entries.firstOrNull { it.name == name } }
        val time = intent.getLongExtra(PrayerAlerts.EXTRA_TIME, -1L)
        if (prayer != null && time > 0) {
            PrayerAlerts.notify(context, prayer, Instant.ofEpochMilli(time))
        }
        PrayerAlerts.schedule(context)
    }
}
