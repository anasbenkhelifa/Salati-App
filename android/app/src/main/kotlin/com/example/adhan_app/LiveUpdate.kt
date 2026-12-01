package com.example.adhan_app

import android.app.Notification
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/**
 * Optional Android 16+ "Live Update" (promoted ongoing notification): in the
 * last minutes before a prayer the countdown is promoted to the status-bar
 * chip / lock screen (and Samsung's Now Bar where supported).
 *
 * Google's guidance: Live Updates are for time-sensitive, user-initiated
 * activities — a 24/7 countdown doesn't qualify — so it is OPT-IN
 * (`live_update_enabled`), limited to a short window before each prayer
 * (`live_update_minutes`, default 20), has an "Unpin" action, and is not
 * re-promoted after the user unpins/dismisses it for that prayer.
 */
object LiveUpdate {
    private const val PREF_ENABLED = "flutter.live_update_enabled"
    private const val PREF_MINUTES = "flutter.live_update_minutes"
    private const val KEY_DISMISSED_FOR = "live_update_dismissed_for"
    const val ACTION_UNPIN = "com.example.adhan_app.LIVE_UPDATE_UNPIN"
    const val EXTRA_TARGET = "target_epoch"

    /** Platform extras (Android 16 Notification.EXTRA_REQUEST_PROMOTED_ONGOING). */
    private const val EXTRA_REQUEST_PROMOTED = "android.requestPromotedOngoing"
    /** Undocumented Samsung One UI 8.5+ extra that admits promoted
     *  notifications of non-partner apps to the Now Bar (best effort,
     *  ignored elsewhere). */
    private const val EXTRA_SAMSUNG_NOW_BAR = "android.ongoingActivityNoti.automation"

    fun isSupported(): Boolean = Build.VERSION.SDK_INT >= 36

    /**
     * When the promotion for the prayer at [nextPrayerAt] should start, or
     * null when Live Updates are off/unsupported. Used to arm a wake-up so
     * the promotion begins on time even in Doze.
     */
    fun startTime(context: Context, nextPrayerAt: Long): Long? {
        if (!isSupported()) return null
        val prefs = NativePrefs.flutter(context)
        if (!prefs.getBoolean(PREF_ENABLED, false)) return null
        val minutes = try { prefs.getLong(PREF_MINUTES, 20L) } catch (_: Exception) { 20L }
        return nextPrayerAt - minutes.coerceIn(5L, 60L) * 60_000L
    }

    /**
     * Whether the countdown to [nextPrayerAt] should be promoted right now.
     * Never during the grace window (counting up) — only before a prayer.
     */
    fun shouldPromote(context: Context, nextPrayerAt: Long?, isGrace: Boolean, now: Long = System.currentTimeMillis()): Boolean {
        if (!isSupported() || isGrace || nextPrayerAt == null) return false
        val prefs = NativePrefs.flutter(context)
        if (!prefs.getBoolean(PREF_ENABLED, false)) return false
        val minutes = try { prefs.getLong(PREF_MINUTES, 20L) } catch (_: Exception) { 20L }
        val remaining = nextPrayerAt - now
        if (remaining <= 0 || remaining > minutes.coerceIn(5L, 60L) * 60_000L) return false
        return NativePrefs.native(context).getLong(KEY_DISMISSED_FOR, 0L) != nextPrayerAt
    }

    /** The user unpinned/dismissed the promotion for the prayer at [target]. */
    fun markDismissed(context: Context, target: Long) {
        NativePrefs.native(context).edit().putLong(KEY_DISMISSED_FOR, target).apply()
    }

    /** Add the promotion request + an Unpin action to [builder]. */
    fun promote(context: Context, builder: NotificationCompat.Builder, target: Long, lang: String) {
        builder.addExtras(android.os.Bundle().apply {
            putBoolean(EXTRA_REQUEST_PROMOTED, true)
            putBoolean(EXTRA_SAMSUNG_NOW_BAR, true)
        })
        // Live Updates must not be colorized
        builder.setColorized(false)
        val unpin = android.app.PendingIntent.getBroadcast(
            context, 400,
            Intent(context, LiveUpdateReceiver::class.java)
                .setAction(ACTION_UNPIN)
                .putExtra(EXTRA_TARGET, target),
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE
        )
        val label = when (lang) {
            "ar" -> "إلغاء التثبيت"
            "fr" -> "Désépingler"
            else -> "Unpin"
        }
        builder.addAction(0, label, unpin)
    }

    /** Whether the system actually promoted [n] (Android 16+). */
    fun wasPromoted(n: Notification): Boolean =
        isSupported() && (n.flags and 0x00040000 /* FLAG_PROMOTED_ONGOING */) != 0
}

/** Handles the Live Update "Unpin" action. */
class LiveUpdateReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        if (intent?.action != LiveUpdate.ACTION_UNPIN) return
        val target = intent.getLongExtra(LiveUpdate.EXTRA_TARGET, 0L)
        if (target > 0) LiveUpdate.markDismissed(context, target)
        AdhanForegroundService.getInstance()?.refreshPrayerNotification()
    }
}
