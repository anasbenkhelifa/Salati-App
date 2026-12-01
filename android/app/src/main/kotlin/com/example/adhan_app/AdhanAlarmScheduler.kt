package com.example.adhan_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import android.util.Log
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.*

/**
 * Helper class for scheduling Adhan alarms using AlarmManager.
 *
 * Model: ONE pending alarm per prayer (request code 5000+id), always armed for
 * that prayer's next real occurrence, chosen from yesterday/today/tomorrow's
 * cached instants. This keeps the chain alive forever (after Isha, Fajr is
 * already armed for tomorrow), handles Isha after midnight at high latitudes,
 * and every fired alarm simply re-runs [scheduleUpcoming].
 *
 * Times come from the absolute epoch instants Flutter stores per date
 * (`FajrMs`…), which are DST-safe and independent of the device timezone.
 * Exact alarms are used when permitted; otherwise an inexact allow-while-idle
 * alarm is set instead of crashing with SecurityException.
 */
object AdhanAlarmScheduler {
    
    const val TAG = "AdhanAlarmScheduler"
    private const val ALARM_REQUEST_CODE_BASE = 5000
    // Request code for the tomorrow-Fajr fallback alarm (kept separate from the
    // regular per-prayer codes so the real Fajr alarm doesn't overwrite it)
    private const val TOMORROW_FAJR_REQUEST_CODE = ALARM_REQUEST_CODE_BASE + 1000
    // Native prefs (shared with BootReceiver/MainActivity) used to remember
    // which date the fallback alarm targets, so it can be cancelled when a
    // real alarm for that same day is scheduled
    private const val KEY_FALLBACK_FAJR_DATE = "fallback_fajr_date"
    // Written by AdhanAlarmReceiver: the last occurrence that actually fired
    const val KEY_LAST_FIRED_OCCURRENCE = "last_fired_occurrence"
    
    // Prayer IDs for alarm identification
    const val PRAYER_FAJR = 0
    const val PRAYER_DHUHR = 1
    const val PRAYER_ASR = 2
    const val PRAYER_MAGHRIB = 3
    const val PRAYER_ISHA = 4
    
    private val prayerNames = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")
    
    /**
     * Check if exact alarms are allowed (Android 12+ requires permission)
     */
    fun isExactAlarmAllowed(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            alarmManager.canScheduleExactAlarms()
        } else {
            true // Always allowed on Android 11 and below
        }
    }
    
    /**
     * Arm [pendingIntent] at [triggerAtMillis] (RTC_WAKEUP, fires in Doze).
     * Uses an exact alarm when the app may schedule them, otherwise (Android 12+
     * with "Alarms & reminders" off, or Android 14+ default-denied) an inexact
     * allow-while-idle alarm — a few minutes late beats never, and beats the
     * SecurityException the exact call would throw.
     */
    fun setAlarmSafely(context: Context, triggerAtMillis: Long, pendingIntent: PendingIntent) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        try {
            if (isExactAlarmAllowed(context)) {
                alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
                return
            }
            Log.w(TAG, "Exact alarms not permitted - using inexact alarm for ${Date(triggerAtMillis)}")
        } catch (e: SecurityException) {
            Log.w(TAG, "Exact alarm refused (${e.message}) - using inexact alarm")
        }
        try {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pendingIntent)
        } catch (e: Exception) {
            Log.e(TAG, "Failed to set alarm: ${e.message}")
        }
    }

    /**
     * The adhan alarm itself. By default an alarm-clock alarm
     * (setAlarmClock): Android never defers it — no Doze quota, which the
     * pre-adhan / countdown alarms around Maghrib and Isha could use up and
     * delay the adhan past the 10-minute "late" limit (then only a quiet
     * notification appears) — and it wakes the phone fully, like an alarm
     * clock app. Cost: Android shows the alarm icon / "next alarm". Turned
     * off in the app (flutter.adhan_alarm_clock = false) it falls back to
     * setAlarmSafely. Needs the exact-alarm permission, like setExact*.
     */
    fun setPrayerAlarm(context: Context, triggerAtMillis: Long, pendingIntent: PendingIntent) {
        val useAlarmClock = try {
            NativePrefs.flutter(context).getBoolean(KEY_ALARM_CLOCK_MODE, true)
        } catch (_: Exception) {
            true
        }
        if (useAlarmClock && isExactAlarmAllowed(context)) {
            try {
                val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
                val show = Compat.openAppPendingIntent(context, 0)
                alarmManager.setAlarmClock(AlarmManager.AlarmClockInfo(triggerAtMillis, show), pendingIntent)
                return
            } catch (e: Exception) {
                Log.w(TAG, "setAlarmClock refused (${e.message}) - using a regular exact alarm")
            }
        }
        setAlarmSafely(context, triggerAtMillis, pendingIntent)
    }

    /** Flutter pref (default on): adhan alarms as alarm-clock alarms. */
    const val KEY_ALARM_CLOCK_MODE = "flutter.adhan_alarm_clock"

    /**
     * Get intent to open exact alarm settings (Android 12+)
     */
    fun getExactAlarmSettingsIntent(context: Context): Intent? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM).apply {
                data = android.net.Uri.parse("package:${context.packageName}")
            }
        } else {
            null
        }
    }
    
    /**
     * Get intent to open battery optimization settings
     */
    fun getBatteryOptimizationIntent(context: Context): Intent {
        // Direct per-app exemption dialog ("Allow Salati to run in background?")
        // instead of dumping the user in the global optimization list.
        val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
            data = android.net.Uri.parse("package:" + context.packageName)
        }
        return if (direct.resolveActivity(context.packageManager) != null) {
            direct
        } else {
            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
        }
    }

    /** Whether the app is already exempt from battery optimizations. */
    fun isIgnoringBatteryOptimizations(context: Context): Boolean {
        val pm = context.getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        return pm.isIgnoringBatteryOptimizations(context.packageName)
    }
    
    /**
     * Schedule the alarm for one prayer occurrence (replaces any pending alarm
     * for the same prayer id), plus its pre-adhan reminder.
     */
    fun scheduleAlarm(
        context: Context,
        prayerId: Int,
        prayerName: String,
        prayerTime: String,
        epochMillis: Long,
        occurrenceKey: String = "${prayerName}_${SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date(epochMillis))}"
    ) {
        val intent = Intent(context, AdhanAlarmReceiver::class.java).apply {
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_ID, prayerId)
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_NAME, prayerName)
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_TIME, prayerTime)
            putExtra(AdhanAlarmReceiver.EXTRA_SCHEDULED_TIME, epochMillis)
            putExtra(AdhanAlarmReceiver.EXTRA_OCCURRENCE_KEY, occurrenceKey)
        }

        val pendingIntent = PendingIntent.getBroadcast(
            context,
            ALARM_REQUEST_CODE_BASE + prayerId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        setPrayerAlarm(context, epochMillis, pendingIntent)
        Log.d(TAG, "Scheduled $prayerName alarm for ${Date(epochMillis)} ($occurrenceKey)")

        // Also schedule (or cancel) the pre-adhan reminder
        schedulePreAdhanIfEnabled(context, prayerId, prayerName, epochMillis)
    }

    /**
     * Cancel the tomorrow-Fajr fallback alarm unconditionally.
     */
    fun cancelTomorrowFajr(context: Context) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val intent = Intent(context, AdhanAlarmReceiver::class.java)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            TOMORROW_FAJR_REQUEST_CODE,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        alarmManager.cancel(pendingIntent)

        NativePrefs.native(context)
            .edit()
            .remove(KEY_FALLBACK_FAJR_DATE)
            .apply()
    }
    
    /**
     * Schedule pre-adhan reminder if the feature is enabled
     */
    private fun schedulePreAdhanIfEnabled(
        context: Context,
        prayerId: Int,
        prayerName: String,
        prayerEpochMillis: Long
    ) {
        val prefs = NativePrefs.flutter(context)
        
        // Check if pre-adhan is globally enabled. Default TRUE to match the
        // toggle's on-by-default display in the Controls screen (the key is not
        // written until the user flips the switch).
        val globalEnabled = prefs.getBoolean("flutter.pre_adhan_enabled", true)
        if (!globalEnabled) {
            Log.d(TAG, "Pre-adhan disabled globally, skipping for $prayerName")
            cancelPreAdhanAlarm(context, prayerId)
            return
        }

        // Check if this specific prayer has reminder enabled
        val prayerKey = prayerName.lowercase()
        val prayerEnabled = prefs.getBoolean("flutter.pre_adhan_$prayerKey", true)
        if (!prayerEnabled) {
            Log.d(TAG, "Pre-adhan disabled for $prayerName, skipping")
            cancelPreAdhanAlarm(context, prayerId)
            return
        }

        // Get reminder minutes (default 15). Flutter stores ints as Long, so
        // read as Long to avoid a ClassCastException if the value was set.
        val minutes = prefs.getLong("flutter.pre_adhan_minutes_$prayerKey", 15L).toInt()
        
        // Schedule the pre-adhan alarm
        schedulePreAdhanAlarm(context, prayerId, prayerName, prayerEpochMillis, minutes)
    }
    
    /**
     * Schedule a test alarm to fire after delayMs milliseconds
     * This allows testing adhan with app closed
     */
    fun scheduleTestAlarm(
        context: Context,
        prayerId: Int,
        prayerName: String,
        prayerTime: String,
        delayMs: Long
    ) {
        val triggerTime = System.currentTimeMillis() + delayMs
        
        // Use a special request code for test alarms to not interfere with real alarms
        val testRequestCode = ALARM_REQUEST_CODE_BASE + 100 + prayerId
        
        // Build occurrence key for mute checking
        val dateFormat = SimpleDateFormat("yyyy-MM-dd", Locale.US)
        val occurrenceKey = "TEST_${prayerName}_${dateFormat.format(Date(triggerTime))}"
        
        val intent = Intent(context, AdhanAlarmReceiver::class.java).apply {
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_ID, prayerId)
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_NAME, prayerName)
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_TIME, prayerTime)
            putExtra(AdhanAlarmReceiver.EXTRA_SCHEDULED_TIME, triggerTime)
            putExtra(AdhanAlarmReceiver.EXTRA_OCCURRENCE_KEY, occurrenceKey)
        }
        
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            testRequestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        
        // Same path as real adhans, so the in-app test exercises it
        setPrayerAlarm(context, triggerTime, pendingIntent)

        Log.d(TAG, "Scheduled TEST $prayerName alarm for ${Date(triggerTime)} (in ${delayMs}ms)")
    }
    
    // Request code offset for pre-adhan alarms
    private const val PRE_ADHAN_REQUEST_CODE_BASE = 6000
    
    /**
     * Schedule a pre-adhan reminder notification
     * @param minutesBefore How many minutes before the actual prayer time
     */
    fun schedulePreAdhanAlarm(
        context: Context,
        prayerId: Int,
        prayerName: String,
        prayerEpochMillis: Long,
        minutesBefore: Int
    ) {
        val reminderTime = prayerEpochMillis - (minutesBefore * 60 * 1000L)
        
        // Only schedule if the reminder time is in the future
        if (reminderTime <= System.currentTimeMillis()) {
            Log.d(TAG, "Pre-adhan time already passed for $prayerName, skipping")
            cancelPreAdhanAlarm(context, prayerId)
            return
        }
        
        val intent = Intent(context, PreAdhanReceiver::class.java).apply {
            putExtra(PreAdhanReceiver.EXTRA_PRAYER_ID, prayerId)
            putExtra(PreAdhanReceiver.EXTRA_PRAYER_NAME, prayerName)
            putExtra(PreAdhanReceiver.EXTRA_MINUTES_UNTIL, minutesBefore)
            putExtra(PreAdhanReceiver.EXTRA_PRAYER_EPOCH, prayerEpochMillis)
        }
        
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            PRE_ADHAN_REQUEST_CODE_BASE + prayerId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        
        setAlarmSafely(context, reminderTime, pendingIntent)

        Log.d(TAG, "Scheduled pre-adhan for $prayerName at ${Date(reminderTime)} ($minutesBefore min before)")
    }
    
    /**
     * Cancel a pre-adhan reminder alarm
     */
    fun cancelPreAdhanAlarm(context: Context, prayerId: Int) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        
        val intent = Intent(context, PreAdhanReceiver::class.java)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            PRE_ADHAN_REQUEST_CODE_BASE + prayerId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        
        alarmManager.cancel(pendingIntent)
        Log.d(TAG, "Cancelled pre-adhan alarm for prayer $prayerId")
    }
    
    /**
     * Cancel a specific prayer alarm
     */
    fun cancelAlarm(context: Context, prayerId: Int) {
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        
        val intent = Intent(context, AdhanAlarmReceiver::class.java)
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            ALARM_REQUEST_CODE_BASE + prayerId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        
        alarmManager.cancel(pendingIntent)
        Log.d(TAG, "Cancelled alarm for prayer $prayerId")
    }
    
    /**
     * Cancel all prayer alarms, including pre-adhan reminders and the
     * tomorrow-Fajr fallback
     */
    fun cancelAllAlarms(context: Context) {
        for (i in 0..4) {
            cancelAlarm(context, i)
            cancelPreAdhanAlarm(context, i)
        }
        cancelTomorrowFajr(context)
        Log.d(TAG, "Cancelled all prayer alarms")
    }
    
    /**
     * One calendar day of prayer times.
     * @param epochs absolute instants (ms) of Fajr..Isha, strictly increasing
     * @param labels display "HH:mm" wall-clock strings at the prayer location
     * @param isProjected true when the date wasn't in the multi-day cache and
     *        the legacy single-day times were projected onto it (stale data)
     */
    class PrayerDay(
        val dateKey: String,
        val epochs: LongArray,
        val labels: Array<String>,
        val sunriseEpoch: Long?,
        val nextFajrEpoch: Long?,
        val isProjected: Boolean,
        /** Display "HH:mm" sunrise, "" if unknown. */
        val sunriseLabel: String = ""
    )

    /** Calendar for today + [offsetDays] (device timezone). */
    fun dayOffset(offsetDays: Int): Calendar =
        Calendar.getInstance().apply { add(Calendar.DAY_OF_MONTH, offsetDays) }

    /**
     * Next occurrence of every prayer, chosen across yesterday/today/tomorrow.
     * Element i is (day, epoch) for prayer i, or null if unknown.
     */
    fun nextOccurrences(
        context: Context,
        now: Long = System.currentTimeMillis(),
        pending: Set<String> = emptySet()
    ): Array<Pair<PrayerDay, Long>?> {
        val days = (-1..1).mapNotNull { getPrayerDay(context, dayOffset(it)) }
        val lastFired = NativePrefs.native(context)
            .getString(KEY_LAST_FIRED_OCCURRENCE, null)
        return selectNextOccurrences(days, now, lastFired, pending)
    }

    /** How long an armed-but-undelivered alarm keeps its slot (late delivery). */
    const val OVERDUE_GRACE_MS = 10 * 60 * 1000L

    /** Pure core of [nextOccurrences] (unit-tested). */
    fun selectNextOccurrences(
        days: List<PrayerDay>,
        now: Long,
        lastFired: String?,
        pending: Set<String> = emptySet()
    ): Array<Pair<PrayerDay, Long>?> = Array(5) { i ->
        var best: Pair<PrayerDay, Long>? = null
        for (d in days) {
            val e = d.epochs[i]
            // A passed occurrence is kept only while its alarm is armed and
            // not yet delivered (inexact / deferred alarm, a few minutes
            // late): re-arming the slot for tomorrow would silently drop it.
            // It is re-armed for "now" and fires at once.
            if (e <= now &&
                !(occurrenceKey(i, d) in pending && e > now - OVERDUE_GRACE_MS)
            ) continue
            // An occurrence that already fired (e.g. an inexact alarm that
            // ran a little early) must not be re-armed.
            if (occurrenceKey(i, d) == lastFired) continue
            if (best == null || e < best.second) best = d to e
        }
        best
    }

    fun occurrenceKey(prayerId: Int, day: PrayerDay): String = "${prayerNames[prayerId]}_${day.dateKey}"

    /**
     * The CURRENT cached instant of prayer [prayerId] nearest to [around]
     * (the instant an alarm or reminder was armed for), looking at that day
     * and its neighbours; null when the cache can't say (no data, projected).
     * Receivers use it to spot an alarm armed for a time the cache no longer
     * has — the prayer moved after a recalculation (ported from 3.0.2).
     */
    fun currentEpochNear(context: Context, prayerId: Int, around: Long): Long? {
        if (prayerId !in 0..4 || around <= 0) return null
        var best: Long? = null
        for (offset in -1..1) {
            val cal = Calendar.getInstance().apply {
                timeInMillis = around
                add(Calendar.DAY_OF_MONTH, offset)
            }
            val day = getPrayerDay(context, cal) ?: continue
            if (day.isProjected) continue
            val e = day.epochs[prayerId]
            if (e <= 0) continue
            if (best == null || Math.abs(e - around) < Math.abs(best - around)) best = e
        }
        return best
    }

    /**
     * (Re)arm every prayer's alarm for its next occurrence, plus pre-adhan
     * reminders and the midnight refresh. Idempotent — call it from every
     * entry point (app open, each fired alarm, midnight, boot, time/timezone
     * change, exact-alarm permission change, app update).
     */
    fun scheduleUpcoming(context: Context): Int {
        var scheduled = 0
        try {
            val next = nextOccurrences(context, pending = MissedAdhanTracker.pendingKeys(context))
            val armed = HashMap<String, Long>()
            for (i in 0..4) {
                val occ = next[i]
                if (occ == null) {
                    cancelAlarm(context, i)
                    cancelPreAdhanAlarm(context, i)
                    continue
                }
                val (day, epoch) = occ
                scheduleAlarm(context, i, prayerNames[i], day.labels[i], epoch, occurrenceKey(i, day))
                armed[occurrenceKey(i, day)] = epoch
                scheduled++
            }
            MissedAdhanTracker.onArmed(context, armed)
            // Legacy separate tomorrow-Fajr fallback is superseded by the
            // per-prayer next-occurrence model; make sure an old one can't fire.
            cancelTomorrowFajr(context)
            Log.d(TAG, "scheduleUpcoming: $scheduled prayer alarms armed")
        } catch (e: Exception) {
            Log.e(TAG, "scheduleUpcoming failed: ${e.message}", e)
        }
        MidnightRefreshReceiver.scheduleMidnightAlarm(context)
        LiveNotification.scheduleWindowAlarm(context)
        // Keep a Direct Boot copy so a locked reboot can re-arm these
        NativePrefs.mirrorForDirectBoot(context)
        // Daily check that refills the prayer cache if the app goes unopened
        if (NativePrefs.isUserUnlocked(context)) {
            BackgroundRefreshJob.ensureScheduled(context)
            // Daily update check while the app isn't opened (sideload only)
            UpdateCheckJob.ensureScheduled(context)
        }
        return scheduled
    }

    /** Kept for existing callers: re-arms everything. */
    fun scheduleNextAlarm(context: Context) {
        scheduleUpcoming(context)
    }

    /**
     * Reschedule all alarms from cache (called on boot/time change)
     */
    fun rescheduleFromCache(context: Context) {
        Log.d(TAG, "Rescheduling all alarms from cache...")
        cancelAllAlarms(context)
        scheduleUpcoming(context)
    }

    /** Kept for existing callers: re-arms everything. */
    fun scheduleAllTodayAlarms(context: Context) {
        scheduleUpcoming(context)
    }

    /** Kept for existing callers: re-arms everything (Fajr included). */
    fun scheduleTomorrowFajr(context: Context) {
        scheduleUpcoming(context)
    }

    /**
     * Display timings ("HH:mm") for a calendar date, or null if nothing cached.
     */
    fun getTimingsForDate(context: Context, date: Calendar): Map<String, String>? {
        val day = getPrayerDay(context, date) ?: return null
        return prayerNames.indices.associate { prayerNames[it] to day.labels[it] }
    }

    /**
     * Prayer times for a calendar date.
     *
     * Primary source: the multi-day cache written by Flutter
     * (`flutter.cached_prayer_times_by_date`) with absolute instants
     * (`FajrMs`…). Older caches without instants are interpreted as wall-clock
     * times on that date. Fallback: the legacy single-day cache projected onto
     * the requested date (stale, flagged [PrayerDay.isProjected]).
     */
    fun getPrayerDay(context: Context, date: Calendar): PrayerDay? {
        val prefs = NativePrefs.flutter(context)
        val dateKey = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(date.time)

        val byDateJson = prefs.getString("flutter.cached_prayer_times_by_date", null)
        if (!byDateJson.isNullOrEmpty()) {
            try {
                val dayJson = parsedByDate(byDateJson).optJSONObject(dateKey)
                if (dayJson != null) {
                    val day = prayerDayFromJson(dateKey, date, dayJson, isProjected = false)
                    if (day != null) return day
                }
            } catch (e: Exception) {
                Log.e(TAG, "Error parsing multi-day cache: $e")
            }
        }

        val legacyJson = prefs.getString("flutter.cached_prayer_times_json", null)
        if (legacyJson.isNullOrEmpty()) return null
        return try {
            val root = JSONObject(legacyJson)
            val data = root.optJSONObject("data") ?: root
            val timings = data.optJSONObject("timings") ?: return null
            // Instants in the legacy blob belong to ITS day; for any other
            // date project the wall-clock strings instead.
            val legacyDayKey = prefs.getString("flutter.cached_prayer_times_date", null)
            val useInstants = legacyDayKey == dateKey
            prayerDayFromJson(dateKey, date, timings, isProjected = !useInstants, useInstants = useInstants)
        } catch (e: Exception) {
            Log.e(TAG, "Error parsing prayer times: $e")
            null
        }
    }

    // Parsed multi-day cache, reused while the stored string is unchanged
    // (~55 KB; read by the live notification every few seconds).
    private var parsedSource: String? = null
    private var parsedCache: JSONObject? = null

    @Synchronized
    private fun parsedByDate(json: String): JSONObject {
        val cached = parsedCache
        if (cached != null && json == parsedSource) return cached
        return JSONObject(json).also {
            parsedSource = json
            parsedCache = it
        }
    }

    /** Parse one cached day (public for unit tests). */
    fun prayerDayFromJson(
        dateKey: String,
        date: Calendar,
        json: JSONObject,
        isProjected: Boolean,
        useInstants: Boolean = true
    ): PrayerDay? {
        val labels = Array(5) { json.optString(prayerNames[it], "").trim() }
        if (labels.any { it.isEmpty() }) return null

        val instants = LongArray(5) { if (useInstants) json.optLong("${prayerNames[it]}Ms", -1L) else -1L }
        val epochs = if (instants.all { it > 0 }) {
            instants
        } else {
            // Wall-clock fallback: place each time on [date], rolling a time
            // forward a day when it doesn't come after the previous prayer
            // (Isha after midnight).
            val out = LongArray(5)
            var prev = Long.MIN_VALUE
            for (i in 0..4) {
                var e = wallClockEpoch(date, labels[i]) ?: return null
                if (e <= prev) e += 24 * 60 * 60 * 1000L
                out[i] = e
                prev = e
            }
            out
        }
        val sunrise = if (useInstants) json.optLong("SunriseMs", -1L).takeIf { it > 0 } else null
        val nextFajr = if (useInstants) json.optLong("NextFajrMs", -1L).takeIf { it > 0 } else null
        val sunriseLabel = json.optString("Sunrise", "").trim()
        return PrayerDay(dateKey, epochs, labels, sunrise ?: wallClockEpoch(date, sunriseLabel), nextFajr, isProjected, sunriseLabel)
    }

    /** "HH:mm" on the calendar date of [date] (device timezone), or null. */
    fun wallClockEpoch(date: Calendar, timeStr: String): Long? {
        return try {
            val parts = timeStr.trim().split(":")
            if (parts.size < 2) return null
            val h = parts[0].trim().toInt()
            val m = parts[1].trim().split(" ")[0].toInt()
            if (h !in 0..23 || m !in 0..59) return null
            (date.clone() as Calendar).apply {
                set(Calendar.HOUR_OF_DAY, h)
                set(Calendar.MINUTE, m)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }.timeInMillis
        } catch (e: Exception) {
            null
        }
    }
}
