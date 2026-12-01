package com.example.adhan_app

import android.app.ActivityManager
import android.app.NotificationManager
import android.app.usage.UsageStatsManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * "Reliability check": everything that silently stops an adhan from firing,
 * reported to the Flutter screen, plus deep links to fix each one —
 * including phone-maker battery/autostart pages (Xiaomi, Huawei, Oppo,
 * Vivo, Samsung, OnePlus…), the #1 cause of missed adhans.
 */
object Diagnostics {
    private const val TAG = "Diagnostics"

    /** Channels whose blocking breaks alerts (id → role). */
    private val alertChannels = mapOf(
        AdhanForegroundService.CHANNEL_ID_PLAYING to "adhan",
        "prayer_time_alert" to "prayerTime",
        "prayer_time_quiet" to "prayerTime",
        PreAdhanReceiver.CHANNEL_ID to "preAdhan",
        AdhanForegroundService.CHANNEL_ID to "live"
    )

    fun collect(context: Context): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        out["sdk"] = Build.VERSION.SDK_INT
        out["manufacturer"] = Build.MANUFACTURER.lowercase(Locale.US)
        out["exactAlarms"] = AdhanAlarmScheduler.isExactAlarmAllowed(context)
        out["ignoringBatteryOptimizations"] = AdhanAlarmScheduler.isIgnoringBatteryOptimizations(context)

        val nm = context.getSystemService(NotificationManager::class.java)
        out["notificationsEnabled"] = nm.areNotificationsEnabled()
        val blocked = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            for ((id, role) in alertChannels) {
                val ch = nm.getNotificationChannel(id) ?: continue // not created yet
                if (ch.importance == NotificationManager.IMPORTANCE_NONE) blocked += role
            }
        }
        out["blockedChannels"] = blocked

        // App standby bucket (10 active … 40 rare, 45 restricted) — API 28+
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            try {
                val usm = context.getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
                out["standbyBucket"] = usm.appStandbyBucket
            } catch (e: Exception) {
                Log.w(TAG, "standby bucket: ${e.message}")
            }
            val am = context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
            out["backgroundRestricted"] = am.isBackgroundRestricted
        }

        // Last adhan alarm actually delivered vs the most recent prayer
        val native = NativePrefs.native(context)
        val lastFiredAt = native.getLong(AdhanAlarmReceiver.KEY_LAST_FIRED_AT, 0L)
        out["lastFiredAt"] = if (lastFiredAt > 0) lastFiredAt else null
        val now = System.currentTimeMillis()
        out["lastPrayerAt"] = LiveNotification.lastPrayerEpoch(context, now)
        out["lastMissedAt"] = MissedAdhanTracker.check(context, now)
        out["nextPrayerAt"] = AdhanAlarmScheduler.nextOccurrences(context, now)
            .filterNotNull().minOfOrNull { it.second }

        // How many days of pre-calculated times remain
        out["cacheDaysLeft"] = cacheDaysLeft(context)
        out["oemSettingsAvailable"] = oemBackgroundIntent(context) != null
        return out
    }

    /** Days from today to the last cached date; -1 when nothing is cached. */
    fun cacheDaysLeft(context: Context): Int {
        val json = NativePrefs.flutter(context).getString("flutter.cached_prayer_times_by_date", null)
            ?: return -1
        return try {
            val last = JSONObject(json).keys().asSequence().maxOrNull() ?: return -1
            daysBetween(SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Calendar.getInstance().time), last)
                .coerceAtLeast(0)
        } catch (e: Exception) {
            -1
        }
    }

    /** Calendar days from [from] to [to] ("yyyy-MM-dd"), immune to DST. */
    fun daysBetween(from: String, to: String): Int {
        fun utcDay(s: String): Long {
            val (y, m, d) = s.split("-").map { it.toInt() }
            val c = Calendar.getInstance(java.util.TimeZone.getTimeZone("UTC"))
            c.clear()
            c.set(y, m - 1, d)
            return c.timeInMillis / (24 * 60 * 60 * 1000L)
        }
        return (utcDay(to) - utcDay(from)).toInt()
    }

    /** Known phone-maker "autostart / background / battery" screens. */
    private val oemComponents = listOf(
        // Xiaomi / Redmi / POCO (MIUI, HyperOS)
        "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
        "com.miui.powerkeeper" to "com.miui.powerkeeper.ui.HiddenAppsConfigActivity",
        // Huawei / Honor
        "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity",
        "com.hihonor.systemmanager" to "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        // Oppo / Realme / OnePlus (ColorOS)
        "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
        "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
        "com.oplus.safecenter" to "com.oplus.safecenter.permission.startup.StartupAppListActivity",
        "com.oneplus.security" to "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
        // Vivo / iQOO
        "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
        "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
        // Samsung (battery / "Never sleeping apps")
        "com.samsung.android.lool" to "com.samsung.android.sm.battery.ui.BatteryActivity",
        "com.samsung.android.sm" to "com.samsung.android.sm.battery.ui.BatteryActivity",
        // Asus
        "com.asus.mobilemanager" to "com.asus.mobilemanager.autostart.AutoStartActivity"
    )

    fun oemBackgroundIntent(context: Context): Intent? {
        val pm = context.packageManager
        for ((pkg, cls) in oemComponents) {
            val intent = Intent().setComponent(ComponentName(pkg, cls))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (intent.resolveActivity(pm) != null) return intent
        }
        return null
    }

    /** Open a settings page; returns false when nothing could be opened. */
    fun open(context: Context, target: String): Boolean {
        val pkgUri = Uri.parse("package:${context.packageName}")
        val intent: Intent? = when (target) {
            "exactAlarms" -> AdhanAlarmScheduler.getExactAlarmSettingsIntent(context)
            "battery" -> AdhanAlarmScheduler.getBatteryOptimizationIntent(context)
            "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
            } else {
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri)
            }
            "oem" -> oemBackgroundIntent(context)
            else -> Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri) // "app"
        }
        val launch = intent ?: Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri)
        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            context.startActivity(launch)
            true
        } catch (e: Exception) {
            Log.w(TAG, "Cannot open $target settings: ${e.message}")
            try {
                context.startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, pkgUri)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                true
            } catch (_: Exception) {
                false
            }
        }
    }
}
