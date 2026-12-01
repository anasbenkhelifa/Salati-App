package com.example.adhan_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import android.util.Log

/**
 * BroadcastReceiver that fires from AlarmManager exact alarms.
 * Immediately starts AdhanForegroundService for Adhan playback.
 */
class AdhanAlarmReceiver : BroadcastReceiver() {
    
    companion object {
        const val TAG = "AdhanAlarmReceiver"
        const val EXTRA_PRAYER_ID = "prayer_id"
        const val EXTRA_PRAYER_NAME = "prayer_name"
        const val EXTRA_PRAYER_TIME = "prayer_time"
        const val EXTRA_SCHEDULED_TIME = "scheduled_time"
        const val EXTRA_OCCURRENCE_KEY = "occurrence_key"

        const val MECCA_ADHAN = "assets/audio/adhan.mp3"
        // Alarms delivered later than this are treated as missed (no audio)
        private const val LATE_THRESHOLD_MS = 10 * 60 * 1000L
        // An alarm firing this long before the prayer's current cached time
        // was armed for an outdated time (see onReceive)
        private const val EARLY_TOLERANCE_MS = 2 * 60 * 1000L
        const val MEDINA_ADHAN = "assets/audio/medina_adhan.mp3"
        private const val KEY_LAST_FIRED_OCCURRENCE = AdhanAlarmScheduler.KEY_LAST_FIRED_OCCURRENCE
        // When the last real (non-test) prayer alarm was delivered (diagnostics)
        const val KEY_LAST_FIRED_AT = "last_fired_at"
    }
    
    override fun onReceive(context: Context, intent: Intent?) {
        // Before anything posts a notification that could wake the screen
        val screenOnAtAlarm = (context.getSystemService(Context.POWER_SERVICE) as PowerManager).isInteractive
        val alarmElapsed = android.os.SystemClock.elapsedRealtime()
        val prayerId = intent?.getIntExtra(EXTRA_PRAYER_ID, -1) ?: -1
        val prayerName = intent?.getStringExtra(EXTRA_PRAYER_NAME) ?: ""
        val prayerTime = intent?.getStringExtra(EXTRA_PRAYER_TIME) ?: ""
        val occurrenceKey = intent?.getStringExtra(EXTRA_OCCURRENCE_KEY) ?: ""
        val scheduledTime = intent?.getLongExtra(EXTRA_SCHEDULED_TIME, 0) ?: 0
        
        Log.d(TAG, "======== ADHAN ALARM FIRED ========")
        Log.d(TAG, "Prayer: $prayerName ($prayerId)")
        Log.d(TAG, "Time: $prayerTime")
        Log.d(TAG, "Occurrence: $occurrenceKey")
        Log.d(TAG, "Scheduled: $scheduledTime, Now: ${System.currentTimeMillis()}")
        Log.d(TAG, "===================================")
        
        if (prayerId < 0 || prayerName.isEmpty()) {
            Log.e(TAG, "Invalid alarm data, ignoring")
            return
        }

        // A leftover alarm armed for a time the cache no longer has (the
        // prayer moved later after a recalculation) must not play early — and
        // must NOT mark the occurrence as handled: the scheduler skips the
        // last fired occurrence, so the real adhan would be dropped (the
        // 3.0.2 "missed adhan" fault). Re-arm instead. Every alarm API used
        // here fires at or after its trigger, so a genuine alarm is never
        // more than clock-skew early.
        if (occurrenceKey.isNotEmpty() && !occurrenceKey.startsWith("TEST_") &&
            scheduledTime > 0) {
            val current = AdhanAlarmScheduler.currentEpochNear(context, prayerId, scheduledTime)
            val early = if (current != null) current - System.currentTimeMillis() else 0L
            if (early > EARLY_TOLERANCE_MS) {
                Log.w(TAG, "Stale alarm for $prayerName: prayer now ${early / 60000} min away - re-arming")
                AdhanAlarmScheduler.scheduleNextAlarm(context)
                return
            }
        }

        // Deduplicate: an occurrence must only be handled once (e.g. an inexact
        // alarm re-armed for the same occurrence, or a legacy fallback alarm).
        // The occurrence key is date-scoped, so a repeat means it was handled.
        // TEST_ alarms are exempt so repeated manual tests still work.
        val nativePrefs = NativePrefs.native(context)
        if (occurrenceKey.isNotEmpty() && !occurrenceKey.startsWith("TEST_")) {
            val lastFired = nativePrefs.getString(KEY_LAST_FIRED_OCCURRENCE, null)
            if (lastFired == occurrenceKey) {
                Log.d(TAG, "Occurrence $occurrenceKey already fired, skipping duplicate alarm")
                // Still keep the alarm chain alive
                AdhanAlarmScheduler.scheduleNextAlarm(context)
                return
            }
            nativePrefs.edit()
                .putString(KEY_LAST_FIRED_OCCURRENCE, occurrenceKey)
                .putLong(KEY_LAST_FIRED_AT, System.currentTimeMillis())
                .apply()
            MissedAdhanTracker.recordFired(context, occurrenceKey)
        }

        // Acquire a partial wake lock to ensure we complete our work
        val powerManager = context.getSystemService(Context.POWER_SERVICE) as PowerManager
        val wakeLock = powerManager.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "AdhanApp::AlarmWakeLock"
        )
        wakeLock.acquire(10 * 1000L) // 10 seconds max
        
        try {
            // Get language preference from SharedPreferences
            val prefs = NativePrefs.flutter(context)
            val isArabic = prefs.getString("flutter.app_language", "ar") == "ar"
            
            // Get the prayer key from prayer ID (0=fajr, 1=dhuhr, etc.)
            val prayerKeys = arrayOf("fajr", "dhuhr", "asr", "maghrib", "isha")
            val prayerKey = if (prayerId in 0..4) prayerKeys[prayerId] else "fajr"
            
            // Read adhan selection from SharedPreferences
            // The selection is stored as JSON: {"fajr":"default","dhuhr":"custom_123",...}
            // Default (nothing chosen yet) is the Medina adhan — the same
            // default the Flutter UI shows as selected.
            val selectionsJson = prefs.getString("flutter.adhan_selections", null)
            var adhanPath = MEDINA_ADHAN
            var isAsset = true

            if (selectionsJson != null) {
                try {
                    val selections = org.json.JSONObject(selectionsJson)
                    val selectedAdhanId = selections.optString(prayerKey, "medina")
                    Log.d(TAG, "Selected adhan for $prayerKey: $selectedAdhanId")
                    
                    when {
                        selectedAdhanId == "default" -> {
                            adhanPath = MECCA_ADHAN
                            isAsset = true
                        }
                        selectedAdhanId == "medina" -> {
                            adhanPath = MEDINA_ADHAN
                            isAsset = true
                            Log.d(TAG, "Using bundled medina adhan")
                        }
                        selectedAdhanId != "default" && selectedAdhanId.startsWith("custom_") -> {
                            // Custom adhan - read from custom adhans list
                            val customAdhansJson = prefs.getString("flutter.custom_adhans", null)
                            if (customAdhansJson != null) {
                                val customAdhans = org.json.JSONArray(customAdhansJson)
                                for (i in 0 until customAdhans.length()) {
                                    val adhan = customAdhans.getJSONObject(i)
                                    if (adhan.getString("id") == selectedAdhanId) {
                                        val path = adhan.getString("filePath")
                                        val asset = adhan.optBoolean("isAsset", false)
                                        // A deleted/unreadable custom file must not
                                        // mean silence: keep the bundled default.
                                        if (asset || java.io.File(path).canRead()) {
                                            adhanPath = path
                                            isAsset = asset
                                            Log.d(TAG, "Found custom adhan: $adhanPath")
                                        } else {
                                            Log.w(TAG, "Custom adhan missing ($path), using default")
                                        }
                                        break
                                    }
                                }
                            }
                        }
                        selectedAdhanId != "default" -> {
                            Log.w(TAG, "Unknown adhan id '$selectedAdhanId', falling back to default")
                        }
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "Error parsing adhan selection: ${e.message}")
                }
            }
            
            Log.d(TAG, "Final adhan path: $adhanPath, isAsset: $isAsset")
            
            // Check alert mode for this prayer (0=sound, 1=vibrate, 2=silent)
            // Flutter saves as: flutter.prayer_alert_mode_fajr = 0, 1, or 2
            val alertModeKey = "flutter.prayer_alert_mode_$prayerKey"
            val alertModeInt = prefs.getLong(alertModeKey, 0L).toInt()
            val alertMode = when (alertModeInt) {
                1 -> "vibrate"
                2 -> "silent"
                else -> "sound"
            }
            Log.d(TAG, "Alert mode for $prayerKey: $alertMode (raw: $alertModeInt from key: $alertModeKey)")
            
            // Muted from the Quick Settings tile: this one occurrence only
            // (checked first: a muted adhan stays quiet even when late)
            if (NextAdhanTileService.isMuted(context, occurrenceKey)) {
                Log.d(TAG, "Adhan for $occurrenceKey muted from the tile")
                NativePrefs.native(context).edit().remove("muted_next_occurrence").apply()
                if (alertMode != "silent") {
                    PrayerTimeNotifier.post(context, prayerId, prayerTime, headsUp = false)
                }
                NextAdhanTileService.requestUpdate(context)
                return
            }
            NextAdhanTileService.requestUpdate(context)

            // An alarm delivered long after its time (device asleep under an
            // aggressive OEM battery saver, or the clock jumped forward) must
            // not blast a full adhan at the wrong time: notify quietly instead.
            val lateness = if (scheduledTime > 0) System.currentTimeMillis() - scheduledTime else 0L
            if (lateness > LATE_THRESHOLD_MS) {
                Log.w(TAG, "Alarm for $prayerName is ${lateness / 60000} min late - notifying only")
                if (alertMode != "silent") {
                    PrayerTimeNotifier.post(context, prayerId, prayerTime, headsUp = true, late = true)
                }
                return
            }

            // Handle based on alert mode
            when (alertMode) {
                "silent" -> {
                    // Silent mode - no adhan, no vibration
                    Log.d(TAG, "Prayer $prayerName is set to silent, skipping adhan")
                    return
                }
                "vibrate" -> {
                    // Vibrate only (with ALARM usage so Android 12+ doesn't
                    // drop it in the background) + a visible notification
                    Log.d(TAG, "Prayer $prayerName is set to vibrate only")
                    PrayerTimeNotifier.vibrateAlarm(context)
                    PrayerTimeNotifier.post(context, prayerId, prayerTime, headsUp = true)
                    return
                }
                // "sound" - continue to full adhan playback
            }

            // Quiet one-shot companion (mirrors to smartwatches)
            PrayerTimeNotifier.post(context, prayerId, prayerTime, headsUp = false)

            // Start the foreground service for Adhan playback (sound mode only)
            val serviceIntent = Intent(context, AdhanForegroundService::class.java).apply {
                action = AdhanForegroundService.ACTION_START_ADHAN
                putExtra(AdhanForegroundService.EXTRA_PRAYER_NAME, prayerName)
                putExtra(AdhanForegroundService.EXTRA_PRAYER_TIME, prayerTime)
                putExtra(AdhanForegroundService.EXTRA_IS_ARABIC, isArabic)
                putExtra(AdhanForegroundService.EXTRA_OCCURRENCE_KEY, occurrenceKey)
                putExtra(AdhanForegroundService.EXTRA_ADHAN_PATH, adhanPath)
                putExtra(AdhanForegroundService.EXTRA_IS_ASSET, isAsset)
                putExtra(AdhanForegroundService.EXTRA_SCREEN_ON_AT_ALARM, screenOnAtAlarm)
                putExtra(AdhanForegroundService.EXTRA_ALARM_ELAPSED, alarmElapsed)
            }
            
            try {
                Compat.startForegroundService(context, serviceIntent)
                Log.d(TAG, "AdhanForegroundService started for $prayerName with adhan: $adhanPath")
            } catch (e: Exception) {
                // Android 12+ only lets an EXACT alarm start a foreground
                // service from the background. With exact alarms not allowed
                // (inexact fallback) the adhan can't play — alert visibly.
                Log.e(TAG, "Cannot start adhan service (${e.javaClass.simpleName}) - heads-up instead")
                PrayerTimeNotifier.vibrateAlarm(context)
                PrayerTimeNotifier.post(context, prayerId, prayerTime, headsUp = true)
            }

        } catch (e: Exception) {
            Log.e(TAG, "Error starting Adhan service: ${e.message}", e)
        } finally {
            // Bookkeeping AFTER the adhan has been started (it re-parses the
            // whole cache and redraws three widgets — slow on a cold start of
            // a low-end phone). In `finally`, so it also runs after every
            // early return (silent, vibrate, muted, late): the alarm chain
            // stays alive whatever the alert mode.
            //
            // Off the main thread: the adhan service cannot even be created
            // until onReceive returns, and this work (a dozen AlarmManager
            // calls, JSON parsing, three widgets) used to run first — late
            // audio, and a risk of missing the foreground-start deadline on
            // a slow phone. goAsync keeps the broadcast (and our wake lock)
            // alive until the bookkeeping is done.
            val appContext = context.applicationContext
            val pending = goAsync()
            Thread({
                try {
                    AdhanAlarmScheduler.scheduleNextAlarm(appContext)
                    PrayerWidgetProvider.updateAll(appContext)
                } catch (e: Exception) {
                    Log.e(TAG, "Re-arming after the alarm failed: ${e.message}", e)
                } finally {
                    if (wakeLock.isHeld) {
                        wakeLock.release()
                    }
                    pending.finish()
                }
            }, "salati-alarm-bookkeeping").start()
        }
    }
}
