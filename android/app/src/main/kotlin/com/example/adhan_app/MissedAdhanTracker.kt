package com.example.adhan_app

import android.content.Context
import android.os.SystemClock
import org.json.JSONArray
import org.json.JSONObject

/**
 * Detects adhan alarms that were armed but never delivered (killed by a
 * phone maker's battery saver, force stop, …) — without false alarms when
 * the user merely changes their settings, travels, or restores a backup:
 * only an occurrence this device actually armed, whose time passed while the
 * phone was on, and that never reached [AdhanAlarmReceiver] counts.
 */
object MissedAdhanTracker {
    private const val KEY_ARMED = "armed_occurrences"      // {occurrenceKey: epoch}
    private const val KEY_FIRED = "recent_fired_keys"      // [occurrenceKey…]
    const val KEY_LAST_MISSED_AT = "last_missed_at"
    private const val GRACE_MS = 5 * 60 * 1000L
    private const val KEEP_MS = 2 * 24 * 60 * 60 * 1000L
    private const val MAX_FIRED = 12

    /** Pure core (unit-tested): armed occurrences that passed without firing. */
    fun findMissed(
        armed: Map<String, Long>,
        fired: Set<String>,
        now: Long,
        bootTime: Long
    ): List<Pair<String, Long>> = armed.entries
        .filter { (key, epoch) ->
            epoch <= now - GRACE_MS && // late inexact alarms still get a chance
                epoch > bootTime &&    // phone was off/rebooting at the time
                key !in fired
        }
        .map { it.key to it.value }

    private fun readArmed(json: String?): MutableMap<String, Long> {
        val out = HashMap<String, Long>()
        if (json == null) return out
        try {
            val o = JSONObject(json)
            for (k in o.keys()) out[k] = o.optLong(k)
        } catch (_: Exception) {
        }
        return out
    }

    private fun readFired(json: String?): MutableList<String> {
        val out = mutableListOf<String>()
        if (json == null) return out
        try {
            val a = JSONArray(json)
            for (i in 0 until a.length()) out += a.optString(i)
        } catch (_: Exception) {
        }
        return out
    }

    /** Occurrences armed earlier and not delivered yet (may be overdue). */
    fun pendingKeys(context: Context): Set<String> {
        val prefs = NativePrefs.native(context)
        val fired = readFired(prefs.getString(KEY_FIRED, null)).toSet()
        return readArmed(prefs.getString(KEY_ARMED, null)).keys - fired
    }

    /** Called by [AdhanAlarmReceiver] for every delivered occurrence. */
    fun recordFired(context: Context, key: String) {
        val prefs = NativePrefs.native(context)
        val fired = readFired(prefs.getString(KEY_FIRED, null))
        fired.remove(key)
        fired += key
        while (fired.size > MAX_FIRED) fired.removeAt(0)
        prefs.edit().putString(KEY_FIRED, JSONArray(fired).toString()).apply()
    }

    /**
     * Resolve passed occurrences: record the newest missed one, forget the
     * resolved ones. Returns the last missed epoch (or null).
     */
    fun check(context: Context, now: Long = System.currentTimeMillis()): Long? {
        val prefs = NativePrefs.native(context)
        val armed = readArmed(prefs.getString(KEY_ARMED, null))
        val fired = readFired(prefs.getString(KEY_FIRED, null)).toSet()
        val bootTime = now - SystemClock.elapsedRealtime()
        val missed = findMissed(armed, fired, now, bootTime)
        val edit = prefs.edit()
        missed.maxOfOrNull { it.second }?.let { latest ->
            if (latest > prefs.getLong(KEY_LAST_MISSED_AT, 0L)) edit.putLong(KEY_LAST_MISSED_AT, latest)
        }
        // Keep only occurrences still pending (future or within the grace)
        val pending = armed.filter { (key, epoch) ->
            epoch > now - GRACE_MS && key !in fired && epoch > now - KEEP_MS
        }
        edit.putString(KEY_ARMED, JSONObject(pending as Map<*, *>).toString()).apply()
        val last = prefs.getLong(KEY_LAST_MISSED_AT, 0L)
        return if (last > 0) last else null
    }

    /** Called by [AdhanAlarmScheduler.scheduleUpcoming] with what it just armed. */
    fun onArmed(context: Context, armedNow: Map<String, Long>, now: Long = System.currentTimeMillis()) {
        check(context, now)
        val prefs = NativePrefs.native(context)
        val armed = readArmed(prefs.getString(KEY_ARMED, null))
        // A prayer re-armed for a new occurrence replaces its older pending
        // one only if that one is still in the future (settings changed);
        // past-but-unresolved entries stay until delivered or flagged.
        val prefixes = armedNow.keys.map { it.substringBefore('_') }.toSet()
        armed.entries.removeAll { (key, epoch) -> key.substringBefore('_') in prefixes && epoch > now }
        armed.putAll(armedNow)
        prefs.edit().putString(KEY_ARMED, JSONObject(armed as Map<*, *>).toString()).apply()
    }
}
