package com.example.adhan_app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Native source of truth for the live countdown notification's mode, so it
 * behaves the same whether or not the Flutter UI is running:
 *  - 0 Off      — never shown
 *  - 1 Always   — shown all day
 *  - 2 Dynamic  — shown from [WINDOW_BEFORE_MIN] min before a prayer until
 *                 [WINDOW_AFTER_MIN] min after it; hidden otherwise, and
 *                 re-shown by an alarm when the next window opens.
 */
object LiveNotification {
    private const val TAG = "LiveNotification"

    const val MODE_OFF = 0
    const val MODE_ALWAYS = 1
    const val MODE_DYNAMIC = 2

    const val WINDOW_BEFORE_MIN = 60L
    const val WINDOW_AFTER_MIN = 30L

    private const val WINDOW_ALARM_REQUEST_CODE = 9100

    /** Current mode: Flutter's `live_notification_mode`, or the legacy flag. */
    fun mode(context: Context): Int {
        val flutter = NativePrefs.flutter(context)
        if (flutter.contains("flutter.live_notification_mode")) {
            return try {
                flutter.getLong("flutter.live_notification_mode", 1L).toInt()
            } catch (e: ClassCastException) {
                MODE_ALWAYS
            }
        }
        // Never configured in Flutter: fall back to the native enabled flag
        val legacyEnabled = NativePrefs.native(context)
            .getBoolean(BootReceiver.KEY_ENABLED, false)
        return if (legacyEnabled) MODE_ALWAYS else MODE_OFF
    }

    /** Whether the countdown should be visible right now. */
    fun shouldShow(context: Context, now: Long = System.currentTimeMillis()): Boolean {
        return when (mode(context)) {
            MODE_OFF -> false
            MODE_DYNAMIC -> isInWindow(context, now)
            else -> true
        }
    }

    /** Dynamic-mode window: shortly before the next prayer / after the last. */
    fun isInWindow(context: Context, now: Long): Boolean {
        val next = AdhanAlarmScheduler.nextOccurrences(context, now)
            .filterNotNull().minOfOrNull { it.second }
        return isInWindow(next, lastPrayerEpoch(context, now), now)
    }

    /** Pure window rule (unit-tested). */
    fun isInWindow(nextPrayer: Long?, lastPrayer: Long?, now: Long): Boolean {
        if (nextPrayer != null && nextPrayer - now <= WINDOW_BEFORE_MIN * 60_000L) return true
        return lastPrayer != null && now - lastPrayer <= WINDOW_AFTER_MIN * 60_000L
    }

    /** Most recent prayer instant at or before [now] (yesterday/today). */
    fun lastPrayerEpoch(context: Context, now: Long): Long? {
        var best: Long? = null
        for (offset in -1..0) {
            val day = AdhanAlarmScheduler.getPrayerDay(context, AdhanAlarmScheduler.dayOffset(offset)) ?: continue
            for (e in day.epochs) if (e <= now && (best == null || e > best)) best = e
        }
        return best
    }

    /**
     * Arm the next countdown wake-up: the dynamic window opening (next prayer
     * − [WINDOW_BEFORE_MIN]) and/or the Android 16 Live Update start.
     */
    fun scheduleWindowAlarm(context: Context) {
        val pi = PendingIntent.getBroadcast(
            context, WINDOW_ALARM_REQUEST_CODE,
            Intent(context, LiveWindowReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val am = context.getSystemService(Context.ALARM_SERVICE) as android.app.AlarmManager
        val mode = mode(context)
        val now = System.currentTimeMillis()
        val next = if (mode == MODE_OFF) null
            else AdhanAlarmScheduler.nextOccurrences(context, now).filterNotNull().minOfOrNull { it.second }
        if (next == null) {
            am.cancel(pi)
            return
        }
        // Wake-ups: the dynamic window opening, and the Live Update starting
        // (Android 16+), whichever comes first and is still ahead. Each fired
        // alarm re-runs scheduleUpcoming, which re-arms the next one.
        val openAt = listOfNotNull(
            if (mode == MODE_DYNAMIC) next - WINDOW_BEFORE_MIN * 60_000L else null,
            LiveUpdate.startTime(context, next)
        ).filter { it > now }.minOrNull()
        if (openAt == null) {
            // Already inside the window; the next one is armed when this
            // window closes (the service re-runs this on hide).
            am.cancel(pi)
            return
        }
        AdhanAlarmScheduler.setAlarmSafely(context, openAt, pi)
        Log.d(TAG, "Countdown wake-up at ${java.util.Date(openAt)}")
    }

    /**
     * Start the countdown service if it should be visible and isn't running.
     * Safe to call from receivers (catches background-start refusals).
     */
    fun ensureShown(context: Context) {
        val running = AdhanForegroundService.getInstance()
        if (running != null) {
            running.refreshPrayerNotification()
            return
        }
        if (!shouldShow(context)) return
        try {
            Compat.startForegroundService(context, Intent(context, AdhanForegroundService::class.java))
        } catch (e: Exception) {
            Log.e(TAG, "Could not start live notification: ${e.message}")
        }
    }
}

/** Fires when a dynamic-mode display window opens. */
class LiveWindowReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        LiveNotification.ensureShown(context)
        // Two wake-ups can be pending (window + Live Update): arm the next
        LiveNotification.scheduleWindowAlarm(context)
    }
}
