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
 * Uses setExactAndAllowWhileIdle() for reliable firing even in Doze mode.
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
    private const val NATIVE_PREFS_NAME = "adhan_live_prefs"
    private const val KEY_FALLBACK_FAJR_DATE = "fallback_fajr_date"
    /** Set when the OS refuses exact alarms, so the UI can explain the silence. */
    const val KEY_EXACT_ALARM_BLOCKED = "exact_alarm_blocked"
    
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
     * Schedule alarm for a specific prayer
     */
    fun scheduleAlarm(
        context: Context,
        prayerId: Int,
        prayerName: String,
        prayerTime: String,
        epochMillis: Long
    ) {
        if (!isExactAlarmAllowed(context)) {
            Log.w(TAG, "Exact alarms not allowed, cannot schedule $prayerName")
            return
        }
        
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        
        // Build occurrence key for mute checking
        val occurrenceKey = "${prayerName}_${dateKeyOf(context, Date(epochMillis))}"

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
        
        // Use setExactAndAllowWhileIdle for reliable firing in Doze
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarmManager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                epochMillis,
                pendingIntent
            )
        } else {
            alarmManager.setExact(
                AlarmManager.RTC_WAKEUP,
                epochMillis,
                pendingIntent
            )
        }
        
        Log.d(TAG, "Scheduled $prayerName alarm for ${Date(epochMillis)}")

        // A real Fajr alarm supersedes the tomorrow-Fajr fallback for the same
        // day. Cancel the fallback so it can't fire a second Adhan at
        // yesterday's (slightly drifted) Fajr time.
        if (prayerId == PRAYER_FAJR) {
            cancelTomorrowFajrIfSameDay(context, epochMillis)
        }

        // Also schedule pre-adhan reminder if enabled
        schedulePreAdhanIfEnabled(context, prayerId, prayerName, epochMillis)
    }

    /**
     * Cancel the tomorrow-Fajr fallback alarm if it targets the same day as a
     * real Fajr alarm that was just scheduled.
     */
    private fun cancelTomorrowFajrIfSameDay(context: Context, realFajrEpochMillis: Long) {
        val prefs = context.getSharedPreferences(NATIVE_PREFS_NAME, Context.MODE_PRIVATE)
        val fallbackDate = prefs.getString(KEY_FALLBACK_FAJR_DATE, null) ?: return

        val realAlarmDate = dateKeyOf(context, Date(realFajrEpochMillis))

        if (fallbackDate == realAlarmDate) {
            cancelTomorrowFajr(context)
            Log.d(TAG, "Cancelled tomorrow-Fajr fallback for $fallbackDate (real Fajr alarm scheduled)")
        }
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

        context.getSharedPreferences(NATIVE_PREFS_NAME, Context.MODE_PRIVATE)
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
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        
        // Check if pre-adhan is globally enabled. Default TRUE to match the
        // toggle's on-by-default display in the Controls screen (the key is not
        // written until the user flips the switch).
        val globalEnabled = prefs.getBoolean("flutter.pre_adhan_enabled", true)
        if (!globalEnabled) {
            Log.d(TAG, "Pre-adhan disabled globally, skipping for $prayerName")
            return
        }

        // Check if this specific prayer has reminder enabled
        val prayerKey = prayerName.lowercase()
        val prayerEnabled = prefs.getBoolean("flutter.pre_adhan_$prayerKey", true)
        if (!prayerEnabled) {
            Log.d(TAG, "Pre-adhan disabled for $prayerName, skipping")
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
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val triggerTime = System.currentTimeMillis() + delayMs
        
        // Use a special request code for test alarms to not interfere with real alarms
        val testRequestCode = ALARM_REQUEST_CODE_BASE + 100 + prayerId
        
        // Build occurrence key for mute checking
        val occurrenceKey = "TEST_${prayerName}_${dateKeyOf(context, Date(triggerTime))}"
        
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
        
        // Use setExactAndAllowWhileIdle for reliable firing in Doze
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarmManager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                triggerTime,
                pendingIntent
            )
        } else {
            alarmManager.setExact(
                AlarmManager.RTC_WAKEUP,
                triggerTime,
                pendingIntent
            )
        }
        
        Log.d(TAG, "Scheduled TEST $prayerName alarm for ${Date(triggerTime)} (in ${delayMs}ms)")
    }
    
    // Request code offset for pre-adhan alarms. Deliberately clear of the
    // tomorrow-Fajr fallback at 6000: those only stayed distinct because their
    // target components differ, which is far too subtle a thing to rely on.
    private const val PRE_ADHAN_REQUEST_CODE_BASE = 7000
    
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
        if (!isExactAlarmAllowed(context)) {
            Log.w(TAG, "Exact alarms not allowed, cannot schedule pre-adhan for $prayerName")
            return
        }
        
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val reminderTime = prayerEpochMillis - (minutesBefore * 60 * 1000L)
        
        // Only schedule if the reminder time is in the future
        if (reminderTime <= System.currentTimeMillis()) {
            Log.d(TAG, "Pre-adhan time already passed for $prayerName, skipping")
            return
        }
        
        val intent = Intent(context, PreAdhanReceiver::class.java).apply {
            putExtra(PreAdhanReceiver.EXTRA_PRAYER_ID, prayerId)
            putExtra(PreAdhanReceiver.EXTRA_PRAYER_NAME, prayerName)
            putExtra(PreAdhanReceiver.EXTRA_MINUTES_UNTIL, minutesBefore)
        }
        
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            PRE_ADHAN_REQUEST_CODE_BASE + prayerId,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarmManager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                reminderTime,
                pendingIntent
            )
        } else {
            alarmManager.setExact(
                AlarmManager.RTC_WAKEUP,
                reminderTime,
                pendingIntent
            )
        }
        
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
     * How far an alarm may fire from the time the cache currently gives for
     * that prayer before it is treated as a leftover from an old set of times.
     *
     * Generous on the late side because Doze and OEM battery managers routinely
     * defer exact alarms by a few minutes; AlarmManager never fires early, so
     * anything meaningfully early is already suspect.
     */
    private const val STALE_ALARM_LATE_TOLERANCE_MS = 30 * 60 * 1000L
    private const val STALE_ALARM_EARLY_TOLERANCE_MS = 2 * 60 * 1000L


    /**
     * Whether a firing alarm still agrees with the cached prayer times.
     *
     * An alarm is armed minutes-to-hours ahead, and the times underneath it can
     * change in between (timezone correction, method change, a location update,
     * a refreshed cache). A leftover alarm from the old set would otherwise play
     * a full Adhan at a time that is not a prayer time at all. Checks yesterday,
     * today and tomorrow because the tomorrow-Fajr fallback deliberately targets
     * the next day.
     */
    /**
     * The cached epoch for [prayerId] closest to [nearInstant], or null when no
     * cached time exists. Checks yesterday, today and tomorrow because the
     * tomorrow-Fajr fallback deliberately targets the next day.
     */
    fun resolvePrayerEpoch(context: Context, prayerId: Int, nearInstant: Long): Long? {
        if (prayerId !in 0..4) return null
        val prayerName = prayerNames[prayerId]

        // Resolve the zone once. This runs inside a broadcast with a ~10s
        // budget, and the naive version re-read prefs and re-parsed the 30-day
        // JSON for every one of the three days it checks.
        val zone = prayerTimeZone(context)
        var closest: Long? = null

        for (dayOffset in -1..1) {
            val cal = Calendar.getInstance(zone).apply {
                add(Calendar.DAY_OF_MONTH, dayOffset)
            }
            val timings = getTimingsForDate(context, cal) ?: continue
            val timeStr = timings[prayerName]
            if (timeStr.isNullOrEmpty()) continue

            val parts = timeStr.split(":")
            if (parts.size < 2) continue
            val hour = parts[0].trim().split(" ")[0].toIntOrNull() ?: continue
            val minute = parts[1].trim().split(" ")[0].toIntOrNull() ?: continue

            val target = (cal.clone() as Calendar).apply {
                set(Calendar.HOUR_OF_DAY, hour)
                set(Calendar.MINUTE, minute)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }.timeInMillis

            val best = closest
            if (best == null ||
                kotlin.math.abs(nearInstant - target) < kotlin.math.abs(nearInstant - best)
            ) {
                closest = target
            }
        }
        return closest
    }

    fun isAlarmStillValid(context: Context, prayerId: Int, firedAt: Long): Boolean {
        if (prayerId !in 0..4) return true

        val target = resolvePrayerEpoch(context, prayerId, firedAt)
        if (target == null) {
            // No cached time to check against — don't suppress a real Adhan.
            Log.d(TAG, "No cached time for ${prayerNames[prayerId]}, allowing alarm")
            return true
        }

        val delta = firedAt - target
        val valid = delta <= STALE_ALARM_LATE_TOLERANCE_MS &&
            delta >= -STALE_ALARM_EARLY_TOLERANCE_MS
        if (!valid) {
            Log.w(
                TAG,
                "Stale alarm for ${prayerNames[prayerId]}: ${delta / 60000} min " +
                    "from the cached time, suppressing"
            )
        }
        return valid
    }

    /**
     * Reschedule from cache after boot, a clock change or an app update.
     *
     * Cancels first because a time or timezone change can leave alarms armed at
     * instants that no longer correspond to any prayer, and those slots would
     * otherwise survive untouched if the new schedule happens not to write to
     * them.
     */
    fun rescheduleFromCache(context: Context) {
        Log.d(TAG, "Rescheduling all alarms from cache...")
        cancelAllAlarms(context)
        syncAlarms(context)
    }
    
    /**
     * Bring the whole alarm set in line with the cached prayer times.
     *
     * This is the single entry point for scheduling, and it is idempotent: call
     * it as often as you like, from anywhere, and the pending alarms afterwards
     * are exactly "every remaining prayer today, plus tomorrow's Fajr".
     *
     * It deliberately arms ALL remaining prayers rather than just the next one.
     * The old design chained each prayer off the previous one firing, so a
     * single dropped alarm — an OEM battery sweep, a force-stop, a staleness
     * rejection — silently killed every prayer for the rest of the day. Arming
     * the full set means any one surviving alarm restores the others.
     */
    fun syncAlarms(context: Context) {
        Log.d(TAG, "Syncing alarms from cache...")

        val timings = getTimingsForDate(context, nowInPrayerZone(context))
        if (timings == null) {
            Log.w(TAG, "No cached prayer times — nothing to sync")
            return
        }

        if (!isExactAlarmAllowed(context)) {
            // Nothing below can succeed. Record it so the UI can tell the user
            // why the Adhan is silent instead of leaving them guessing.
            Log.e(TAG, "Exact alarms are NOT permitted — no Adhan can be scheduled")
            context.getSharedPreferences(NATIVE_PREFS_NAME, Context.MODE_PRIVATE)
                .edit().putBoolean(KEY_EXACT_ALARM_BLOCKED, true).apply()
            return
        }
        context.getSharedPreferences(NATIVE_PREFS_NAME, Context.MODE_PRIVATE)
            .edit().putBoolean(KEY_EXACT_ALARM_BLOCKED, false).apply()

        val now = System.currentTimeMillis()
        var scheduledCount = 0
        var clearedCount = 0

        for (i in 0..4) {
            val prayerName = prayerNames[i]
            val timeStr = timings[prayerName] ?: continue
            val prayerEpoch = parseTimeToEpoch(context, timeStr)

            if (prayerEpoch > now) {
                // FLAG_UPDATE_CURRENT replaces the slot in place, so re-arming
                // never leaves a gap.
                scheduleAlarm(context, i, prayerName, timeStr, prayerEpoch)
                scheduledCount++
            } else {
                // This prayer has passed, so it must NOT stay armed. Times can
                // move between two runs — a stale cache, a corrected timezone, a
                // method change — and this loop used to just skip past prayers,
                // leaving whatever was armed for them in the old frame alive.
                // That is what fired an Adhan at 17:41 for an Asr the cache
                // placed at 16:28, with its pre-Adhan 15 minutes earlier.
                cancelAlarm(context, i)
                cancelPreAdhanAlarm(context, i)
                clearedCount++
            }
        }

        Log.d(TAG, "Synced: $scheduledCount armed for today, $clearedCount cleared")

        // Covers the gap between the last prayer tonight and the first tomorrow.
        scheduleTomorrowFajr(context)
    }

    
    /**
     * Get the five prayer timings for a specific calendar date.
     *
     * Primary source: the multi-day cache written by Flutter
     * (`flutter.cached_prayer_times_by_date`, ~30 days of exact per-date
     * times) so alarms stay accurate for weeks while fully offline.
     * Fallback: the legacy single-day cache projected onto the requested
     * date (the pre-multi-day behavior, ~1 min drift per unopened day).
     */
    /**
     * The timezone the cached prayer times were calculated for.
     *
     * Flutter writes wall-clock "HH:mm" strings for the *location's* zone. The
     * device zone is usually the same, but not for a manually picked city or a
     * traveller, and building Calendars with the device default put alarms and
     * the countdown hours out. Falls back to the device zone when the key is
     * missing (pre-v2 cache).
     */
    fun prayerTimeZone(context: Context): TimeZone {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val name = prefs.getString("flutter.cached_timezone", null)
        if (name.isNullOrEmpty()) return TimeZone.getDefault()
        val zone = TimeZone.getTimeZone(name)
        // getTimeZone() silently returns GMT for an unknown id — don't let that
        // masquerade as a real answer.
        if (zone.id == "GMT" && name != "GMT" && name != "UTC") {
            Log.w(TAG, "Unknown timezone id '$name', using device default")
            return TimeZone.getDefault()
        }
        return zone
    }

    /** `Calendar.getInstance()` in the prayer-times zone. */
    fun nowInPrayerZone(context: Context): Calendar =
        Calendar.getInstance(prayerTimeZone(context))

    /**
     * `yyyy-MM-dd` in the prayer-times zone — the single source of truth for
     * every date string in this system: occurrence keys, the fired-set prune
     * window, the multi-day cache lookup and the Fajr fallback marker.
     *
     * These used to be formatted in the device's default zone. For anyone whose
     * device zone differs from their prayer location the day could disagree,
     * so a dedup key written by one path would not match the key another path
     * looked up.
     */
    fun dateKey(context: Context, dayOffset: Int = 0): String {
        val cal = nowInPrayerZone(context).apply {
            add(Calendar.DAY_OF_MONTH, dayOffset)
        }
        return dateKeyOf(context, cal.time)
    }

    /** `yyyy-MM-dd` of an instant, in the prayer-times zone. */
    fun dateKeyOf(context: Context, date: Date): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.US)
            .apply { timeZone = prayerTimeZone(context) }
            .format(date)

    // Parsing the ~30-day blob is the most expensive thing this object does and
    // a single broadcast asks for several dates. Memoise on the raw string, so
    // the parse happens once per distinct cache content.
    private var memoRaw: String? = null
    private var memoParsed: JSONObject? = null

    @Synchronized
    private fun parseByDate(raw: String): JSONObject? {
        if (raw == memoRaw) return memoParsed
        return try {
            JSONObject(raw).also {
                memoRaw = raw
                memoParsed = it
            }
        } catch (e: Exception) {
            Log.e(TAG, "Error parsing multi-day cache: $e")
            memoRaw = raw
            memoParsed = null
            null
        }
    }

    fun getTimingsForDate(context: Context, date: Calendar): Map<String, String>? {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val dateKey = dateKeyOf(context, date.time)

        val byDateJson = prefs.getString("flutter.cached_prayer_times_by_date", null)
        if (!byDateJson.isNullOrEmpty()) {
            try {
                val dayJson = parseByDate(byDateJson)?.optJSONObject(dateKey)
                if (dayJson != null) {
                    val timings = mapOf(
                        "Fajr" to dayJson.optString("Fajr", ""),
                        "Dhuhr" to dayJson.optString("Dhuhr", ""),
                        "Asr" to dayJson.optString("Asr", ""),
                        "Maghrib" to dayJson.optString("Maghrib", ""),
                        "Isha" to dayJson.optString("Isha", "")
                    )
                    if (timings.values.none { it.isEmpty() }) {
                        return timings
                    }
                }
                Log.d(TAG, "No multi-day entry for $dateKey, using legacy cache")
            } catch (e: Exception) {
                Log.e(TAG, "Error parsing multi-day cache: $e")
            }
        }

        val legacyJson = prefs.getString("flutter.cached_prayer_times_json", null)
        if (legacyJson.isNullOrEmpty()) return null
        return parsePrayerTimes(legacyJson)
    }

    /**
     * Parse prayer times JSON to map
     */
    private fun parsePrayerTimes(json: String): Map<String, String>? {
        return try {
            val root = JSONObject(json)
            val data = root.optJSONObject("data") ?: root
            val timings = data.optJSONObject("timings") ?: return null
            
            mapOf(
                "Fajr" to (timings.optString("Fajr", "") ?: ""),
                "Dhuhr" to (timings.optString("Dhuhr", "") ?: ""),
                "Asr" to (timings.optString("Asr", "") ?: ""),
                "Maghrib" to (timings.optString("Maghrib", "") ?: ""),
                "Isha" to (timings.optString("Isha", "") ?: "")
            )
        } catch (e: Exception) {
            Log.e(TAG, "Error parsing prayer times: $e")
            null
        }
    }
    
    /**
     * Parse time string (HH:mm) to epoch millis for today
     */
    private fun parseTimeToEpoch(context: Context, timeStr: String): Long {
        return try {
            val parts = timeStr.split(":")
            if (parts.size < 2) return 0
            
            val cal = nowInPrayerZone(context)
            cal.set(Calendar.HOUR_OF_DAY, parts[0].toInt())
            cal.set(Calendar.MINUTE, parts[1].toInt())
            cal.set(Calendar.SECOND, 0)
            cal.set(Calendar.MILLISECOND, 0)
            
            cal.timeInMillis
        } catch (e: Exception) {
            Log.e(TAG, "Error parsing time $timeStr: $e")
            0
        }
    }
    
    /**
     * Parse time string (HH:mm) to epoch millis for tomorrow
     */
    private fun parseTimeToTomorrowEpoch(context: Context, timeStr: String): Long {
        return try {
            val parts = timeStr.split(":")
            if (parts.size < 2) return 0
            
            val cal = nowInPrayerZone(context)
            cal.add(Calendar.DAY_OF_MONTH, 1) // Tomorrow
            cal.set(Calendar.HOUR_OF_DAY, parts[0].toInt())
            cal.set(Calendar.MINUTE, parts[1].toInt())
            cal.set(Calendar.SECOND, 0)
            cal.set(Calendar.MILLISECOND, 0)
            
            cal.timeInMillis
        } catch (e: Exception) {
            Log.e(TAG, "Error parsing tomorrow time $timeStr: $e")
            0
        }
    }
    
    /**
     * Schedule tomorrow's Fajr alarm using today's cached Fajr time.
     * This ensures Fajr fires even when phone is offline overnight.
     */
    fun scheduleTomorrowFajr(context: Context) {
        Log.d(TAG, "Scheduling tomorrow's Fajr alarm...")

        // Use tomorrow's exact entry from the multi-day cache when available;
        // the legacy fallback inside getTimingsForDate projects today's time
        val tomorrowCal = nowInPrayerZone(context).apply { add(Calendar.DAY_OF_MONTH, 1) }
        val timings = getTimingsForDate(context, tomorrowCal)
        if (timings == null) {
            Log.w(TAG, "No cached prayer times for tomorrow's Fajr")
            return
        }

        val fajrTimeStr = timings["Fajr"]
        if (fajrTimeStr.isNullOrEmpty()) {
            Log.e(TAG, "No Fajr time in cache")
            return
        }
        
        val tomorrowFajrEpoch = parseTimeToTomorrowEpoch(context, fajrTimeStr)
        if (tomorrowFajrEpoch <= System.currentTimeMillis()) {
            Log.w(TAG, "Tomorrow's Fajr time calculation failed")
            return
        }
        
        val requestCode = TOMORROW_FAJR_REQUEST_CODE

        val tomorrowKey = dateKey(context, 1)
        val occurrenceKey = "Fajr_$tomorrowKey"
        
        val intent = Intent(context, AdhanAlarmReceiver::class.java).apply {
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_ID, PRAYER_FAJR)
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_NAME, "Fajr")
            putExtra(AdhanAlarmReceiver.EXTRA_PRAYER_TIME, fajrTimeStr)
            putExtra(AdhanAlarmReceiver.EXTRA_SCHEDULED_TIME, tomorrowFajrEpoch)
            putExtra(AdhanAlarmReceiver.EXTRA_OCCURRENCE_KEY, occurrenceKey)
        }
        
        val pendingIntent = PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        
        val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            alarmManager.setExactAndAllowWhileIdle(
                AlarmManager.RTC_WAKEUP,
                tomorrowFajrEpoch,
                pendingIntent
            )
        } else {
            alarmManager.setExact(
                AlarmManager.RTC_WAKEUP,
                tomorrowFajrEpoch,
                pendingIntent
            )
        }
        
        // Remember which day this fallback targets so it can be cancelled when
        // a real Fajr alarm for the same day is scheduled (prevents double Adhan)
        context.getSharedPreferences(NATIVE_PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_FALLBACK_FAJR_DATE, tomorrowKey)
            .apply()

        Log.d(TAG, "Scheduled tomorrow's Fajr for ${Date(tomorrowFajrEpoch)} (key: $occurrenceKey)")
    }
}
