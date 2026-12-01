package com.example.adhan_app

import android.widget.RemoteViews
import android.app.*
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.content.res.AssetFileDescriptor
import android.database.ContentObserver
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.Settings
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.media.VolumeProviderCompat
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.*

/**
 * Foreground Service for:
 * 1) Persistent live prayer countdown notification
 * 2) Adhan audio playback with ongoing "Adhan is playing" notification
 * Computes everything NATIVELY from SharedPreferences cache - no Flutter dependency
 */
class AdhanForegroundService : Service() {
    
    companion object {
        const val TAG = "AdhanForegroundService"
        // v2: importance DEFAULT (was LOW, which put the countdown in the
        // "Silent" section at the bottom of the shade). A channel's
        // importance can't be raised in place, hence a new id; the old one
        // is deleted when this one is created.
        const val CHANNEL_ID = "adhan_live_channel_v2"
        private const val OLD_CHANNEL_ID = "adhan_live_channel"
        const val CHANNEL_ID_PLAYING = "adhan_playing_channel"
        const val NOTIFICATION_ID = 1001
        const val NOTIFICATION_ID_PLAYING = 1002
        const val ACTION_STOP = "com.example.adhan_app.STOP_SERVICE"
        const val ACTION_START_ADHAN = "com.example.adhan_app.START_ADHAN"
        
        // For backward compatibility with MainActivity/NotificationDismissReceiver
        const val EXTRA_TITLE = "title"
        const val EXTRA_BODY = "body"
        const val EXTRA_PRAYER_NAME = "prayer_name"
        const val EXTRA_PRAYER_TIME = "prayer_time"
        const val EXTRA_IS_ARABIC = "is_arabic"
        const val EXTRA_OCCURRENCE_KEY = "occurrence_key"
        const val EXTRA_ADHAN_PATH = "adhan_path"
        const val EXTRA_IS_ASSET = "is_asset"
        /** Whether the screen was on when the alarm fired (see PowerKeyRule). */
        const val EXTRA_SCREEN_ON_AT_ALARM = "screen_on_at_alarm"
        /** SystemClock.elapsedRealtime() when the alarm fired. */
        const val EXTRA_ALARM_ELAPSED = "alarm_elapsed"
        
        // Grace window: 30 minutes after prayer
        const val GRACE_WINDOW_MINUTES = 30
        // Warning: last 20 minutes before prayer
        // Countdown turns red from 45 min before a prayer until 15 min after
        // it (as in 3.0.2)
        const val WARNING_MINUTES = 45
        const val POST_PRAYER_WARNING_MINUTES = 15
        const val WARNING_COLOR = 0xFFE53935.toInt()
        // State-change check interval for the live notification
        const val TICK_MS = 15_000L
        private const val KEY_SAVED_ALARM_VOLUME = "saved_alarm_volume"
        
        @Volatile
        private var instance: AdhanForegroundService? = null
        
        fun getInstance(): AdhanForegroundService? = instance

        /**
         * Restore an alarm volume left at max by a process killed mid-adhan
         * (force stop gives no sticky restart). Called from every entry point
         * so a morning alarm clock doesn't ring at max volume for hours.
         */
        fun restoreInterruptedAlarmVolume(context: Context) {
            if (instance?.isAdhanPlaying == true) return
            val native = NativePrefs.native(context)
            val saved = native.getInt(KEY_SAVED_ALARM_VOLUME, -1)
            if (saved < 0) return
            try {
                (context.getSystemService(Context.AUDIO_SERVICE) as AudioManager)
                    .setStreamVolume(AudioManager.STREAM_ALARM, saved, 0)
                Log.d(TAG, "Restored alarm volume $saved left by an interrupted adhan")
            } catch (e: Exception) {
                Log.e(TAG, "Could not restore alarm volume: ${e.message}")
            }
            native.edit().remove(KEY_SAVED_ALARM_VOLUME).apply()
        }
        fun isRunning(): Boolean = instance != null
    }
    
    private val handler = Handler(Looper.getMainLooper())
    private var tickerRunning = false
    // Resolved on each use: before the first unlock after a reboot this is
    // the Direct Boot mirror, afterwards Flutter's real prefs.
    private val prefs: SharedPreferences get() = NativePrefs.flutter(this)
    
    // Adhan playback state
    private var mediaPlayer: MediaPlayer? = null
    var isAdhanPlaying = false
        private set
    private var currentOccurrenceKey: String? = null
    private var currentPrayerName: String? = null
    private var currentPrayerTime: String? = null
    private var currentIsArabic: Boolean = false
    private var currentLanguageCode: String = "en"
    
    // Hardware stop listeners - for Power/Volume button detection
    private var screenOffReceiver: BroadcastReceiver? = null
    private var volumeObserver: ContentObserver? = null
    private var audioManager: AudioManager? = null
    
    // Multi-stream volume baseline tracking for robust detection
    private var baselineMusicVolume: Int = -1
    private var baselineAlarmVolume: Int = -1
    private var baselineRingVolume: Int = -1
    private var baselineRoute: String = ""

    /** Identity of the current audio outputs (detects BT/headset changes). */
    private fun outputRouteSignature(): String = try {
        (audioManager ?: getSystemService(Context.AUDIO_SERVICE) as AudioManager)
            .getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .map { it.type }.sorted().joinToString(",")
    } catch (e: Exception) { "" }
    private var volumeChangeDebounceRunnable: Runnable? = null
    private val VOLUME_DEBOUNCE_MS = 50L  // Debounce window
    
    // MediaSession for media button fallback (headset buttons, etc.)
    private var mediaSession: MediaSessionCompat? = null
    private var audioFocusRequest: AudioFocusRequest? = null
    
    // Max volume override
    private var maxVolumeOverrideEnabled = false
    private var savedAlarmVolume: Int = -1  // To restore after playback

    // Gentle start: the player's own gain ramps up (see AdhanFadeIn). Only
    // ever applied to the player it was started for, and cancelled on every
    // stop path; a new player always starts from an explicit gain.
    private var fadeInEnabled = false
    private var fadeInPlayer: MediaPlayer? = null
    private var fadeInStartedAt = 0L
    private val fadeInRunnable = object : Runnable {
        override fun run() {
            val player = fadeInPlayer ?: return
            if (!isAdhanPlaying || mediaPlayer !== player || !playerStarted) {
                fadeInPlayer = null
                return
            }
            // Driven by elapsed time, not step count: a late tick catches up
            val elapsed = android.os.SystemClock.elapsedRealtime() - fadeInStartedAt
            val gain = AdhanFadeIn.gainAt(elapsed)
            try {
                player.setVolume(gain, gain)
            } catch (e: IllegalStateException) {
                fadeInPlayer = null
                return
            }
            if (AdhanFadeIn.isRunning(elapsed)) {
                handler.postDelayed(this, AdhanFadeIn.STEP_MS)
            } else {
                fadeInPlayer = null
            }
        }
    }

    // Held from the adhan trigger until playback ends/fails, so the CPU
    // can't suspend between the alarm and the first audio frame.
    private var playbackWakeLock: android.os.PowerManager.WakeLock? = null
    // Fallback to the bundled adhan was already attempted for this playback
    private var triedBundledFallback = false
    // start() was called on the current player (isPlaying is illegal to
    // query once MediaPlayer is in its Error state)
    private var playerStarted = false
    // Power-button heuristic state
    private var playbackStartedAt = 0L
    private var screenOnAt = 0L
    private var userPresentSinceScreenOn = false
    /** Screen state when the alarm fired (set from the start intent). */
    private var screenOnAtAlarm = false
    /** elapsedRealtime of the alarm (0 = unknown, e.g. started from the app). */
    private var alarmElapsed = 0L
    /** When USER_PRESENT arrived (0 = not since the screen last lit). */
    private var userPresentAt = 0L
    /** The screen turned on during this adhan (else SCREEN_OFF can't be a timeout). */
    private var screenTurnedOnSinceStart = false
    
    // Prayer names
    private val prayerNamesEn = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")
    private val prayerNamesAr = arrayOf("الفجر", "الظهر", "العصر", "المغرب", "العشاء")
    private val prayerNamesFr = arrayOf("Fajr", "Dhuhr", "Asr", "Maghrib", "Isha")
    
    /**
     * The countdown itself is drawn by the system (notification chronometer),
     * so the notification is only re-posted when its state changes (next
     * prayer, grace window, language, city, Hijri day). This check runs every
     * [TICK_MS] of awake time: cheap, and catches up quickly after deep sleep.
     */
    private var lastPostedStateKey: String? = null
    private val tickerRunnable = object : Runnable {
        override fun run() {
            if (!isAdhanPlaying) {
                if (!LiveNotification.shouldShow(this@AdhanForegroundService)) {
                    // Dynamic mode outside its window, or turned off: hide
                    // and arm the alarm for the next window.
                    hideLiveNotification()
                    return
                }
                updateNotificationFromCache(force = false)
            }
            handler.postDelayed(this, nextTickDelay())
        }
    }

    /** Set by computeLiveContent while the countdown is text (DigitStyle). */
    private var textTimerAnchor: Long? = null
    private var textTimerCountsUp = false

    /** [TICK_MS], or less so a text countdown changes right on the minute. */
    private fun nextTickDelay(): Long {
        val anchor = textTimerAnchor ?: return TICK_MS
        val elapsed = Math.abs(anchor - System.currentTimeMillis()) % 60_000L
        val untilChange = if (textTimerCountsUp) 60_000L - elapsed else elapsed
        return (untilChange + 250L).coerceIn(1_000L, TICK_MS)
    }
    
    override fun onCreate() {
        super.onCreate()
        instance = this
        Log.d(TAG, "Service created")
        createNotificationChannel()
        createAdhanPlayingChannel()
        restorePersistedAlarmVolume()
        
        // Keep every prayer alarm (and the midnight refresh) armed. Idempotent
        // and never throws (exact-alarm permission is handled inside).
        AdhanAlarmScheduler.scheduleUpcoming(this)
    }
    
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "onStartCommand: action=${intent?.action}")
        
        when (intent?.action) {
            ACTION_STOP -> {
                Log.d(TAG, "Stopping service via ACTION_STOP")
                stopAdhanPlayback(isServiceStopping = true)
                stopTicker()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_START_ADHAN -> {
                Log.d(TAG, "Starting Adhan playback")
                // Must enter foreground state immediately: this service may have
                // been launched via startForegroundService() by the alarm receiver,
                // and skipping startForeground() (e.g. muted/duplicate occurrence)
                // would crash with ForegroundServiceDidNotStartInTimeException.
                // When an adhan is already playing we're foregrounded with the
                // "playing" notification - don't replace it with the countdown.
                if (!isAdhanPlaying) {
                    if (!startForegroundWithCachedData()) {
                        stopSelf()
                        return START_NOT_STICKY
                    }
                }

                val prayerName = intent.getStringExtra(EXTRA_PRAYER_NAME) ?: ""
                val prayerTime = intent.getStringExtra(EXTRA_PRAYER_TIME) ?: ""
                val isArabic = intent.getBooleanExtra(EXTRA_IS_ARABIC, false)
                val occurrenceKey = intent.getStringExtra(EXTRA_OCCURRENCE_KEY) ?: ""
                val adhanPath = intent.getStringExtra(EXTRA_ADHAN_PATH) ?: "assets/audio/adhan.mp3"
                val isAsset = intent.getBooleanExtra(EXTRA_IS_ASSET, true)
                // Only for a new adhan: a duplicate START mid-adhan must not
                // change the rule for the one already playing
                if (!isAdhanPlaying) {
                    screenOnAtAlarm = if (intent.hasExtra(EXTRA_SCREEN_ON_AT_ALARM)) {
                        intent.getBooleanExtra(EXTRA_SCREEN_ON_AT_ALARM, false)
                    } else {
                        (getSystemService(Context.POWER_SERVICE) as android.os.PowerManager).isInteractive
                    }
                    alarmElapsed = intent.getLongExtra(EXTRA_ALARM_ELAPSED, 0L)
                }
                startAdhanPlayback(prayerName, prayerTime, isArabic, occurrenceKey, adhanPath, isAsset)

                if (isLiveNotificationEnabled()) {
                    // Keep the countdown ticking once playback ends
                    startTicker()
                } else if (!isAdhanPlaying) {
                    // Playback was skipped (muted/duplicate/error) and the user
                    // doesn't want the live notification - don't linger
                    stopForegroundCompat()
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
            else -> {
                // Plain (re)start: app launch, boot, midnight, sticky restart.
                if (isAdhanPlaying) {
                    // Keep the "Adhan playing" notification (with its Stop
                    // action) in the foreground — swapping in the countdown
                    // here used to remove the Stop button mid-adhan.
                    updateToPlayingNotification()
                    return START_STICKY
                }
                if (!isLiveNotificationEnabled()) {
                    // Turned off, or dynamic mode outside its window: a sticky
                    // restart, midnight refresh or stale start must not show
                    // it. startForegroundService() still requires a
                    // startForeground() call before stopping.
                    startForegroundWithCachedData()
                    hideLiveNotification()
                    return START_NOT_STICKY
                }
                if (!startForegroundWithCachedData()) {
                    stopSelf()
                    return START_NOT_STICKY
                }
                startTicker()
            }
        }
        
        return START_STICKY
    }

    /**
     * startForeground() with an explicit service type. Android 14+ requires
     * one, and on Android 15+ a service started from BOOT_COMPLETED may NOT
     * use mediaPlayback — the two-argument form used the manifest's combined
     * "specialUse|mediaPlayback" types and crashed at boot. The countdown is
     * specialUse; mediaPlayback is used only while the adhan audio plays.
     * Returns false if the system refused (e.g. background-start restrictions).
     */
    private fun startForegroundTyped(id: Int, notification: Notification, mediaPlayback: Boolean): Boolean {
        return try {
            when {
                Build.VERSION.SDK_INT >= 34 -> startForeground(
                    id, notification,
                    if (mediaPlayback) android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                    else android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                )
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && mediaPlayback -> startForeground(
                    id, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
                )
                else -> startForeground(id, notification)
            }
            true
        } catch (e: Exception) {
            // ForegroundServiceStartNotAllowedException / InvalidForegroundServiceTypeException
            Log.e(TAG, "startForeground refused: ${e.javaClass.simpleName}: ${e.message}")
            false
        }
    }

    private fun stopForegroundCompat() {
        stopForeground(Service.STOP_FOREGROUND_REMOVE)
    }
    
    override fun onBind(intent: Intent?): IBinder? = null
    
    override fun onDestroy() {
        Log.d(TAG, "Service destroyed")
        stopAdhanPlayback(isServiceStopping = true)
        stopTicker()
        instance = null
        super.onDestroy()
    }

    /**
     * Whether the live countdown should be visible now (mode Off / Always /
     * Dynamic window — see [LiveNotification]).
     */
    private fun isLiveNotificationEnabled(): Boolean = LiveNotification.shouldShow(this)

    /** Leave the foreground, remove the countdown and stop (dynamic/off). */
    private fun hideLiveNotification() {
        Log.d(TAG, "Hiding live notification (mode/window)")
        stopTicker()
        stopForegroundCompat()
        getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
        lastPostedStateKey = null
        LiveNotification.scheduleWindowAlarm(this)
        stopSelf()
    }
    
    private fun startTicker() {
        if (tickerRunning) {
            Log.d(TAG, "Ticker already running, skipping")
            return
        }
        tickerRunning = true
        handler.post(tickerRunnable)
        Log.d(TAG, "Ticker started")
    }
    
    private fun stopTicker() {
        tickerRunning = false
        lastPostedStateKey = null
        handler.removeCallbacks(tickerRunnable)
        Log.d(TAG, "Ticker stopped")
    }
    
    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val lang = prefs.getString("flutter.app_language", "ar") ?: "ar"
            val (name, desc) = when (lang) {
                "ar" -> "العد التنازلي للصلاة" to "الصلاة القادمة والوقت المتبقي، دائمًا في أعلى الإشعارات"
                "fr" -> "Compte à rebours de la prière" to "Prochaine prière et temps restant, toujours en haut des notifications"
                else -> "Prayer countdown" to "Next prayer and time left, always at the top of your notifications"
            }
            // DEFAULT: ranked with the alerting notifications at the top of
            // the shade. It never sounds or vibrates: no sound on the
            // channel, and every post is onlyAlertOnce.
            val channel = NotificationChannel(
                CHANNEL_ID,
                name,
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = desc
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                enableLights(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
            manager.deleteNotificationChannel(OLD_CHANNEL_ID)
            Log.d(TAG, "Notification channel created")
        }
    }
    
    private fun createAdhanPlayingChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID_PLAYING,
                "Adhan Playing",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Notification shown while Adhan is playing"
                setShowBadge(true)
                setSound(null, null) // We play our own audio
                enableVibration(false) // We handle vibration ourselves
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
            Log.d(TAG, "Adhan playing channel created")
        }
    }
    
    // ==================== ADHAN PLAYBACK ====================
    
    /**
     * Start Adhan playback with notification
     */
    fun startAdhanPlayback(prayerName: String, prayerTime: String, isArabic: Boolean, occurrenceKey: String, adhanPath: String = "assets/audio/adhan.mp3", isAsset: Boolean = true) {
        Log.d(TAG, "startAdhanPlayback: $prayerName at $prayerTime, key=$occurrenceKey, path=$adhanPath, isAsset=$isAsset")
        
        // Guard: adhan already playing — reject duplicate trigger from any source
        if (isAdhanPlaying) {
            Log.d(TAG, "Adhan already playing ($currentOccurrenceKey), ignoring duplicate trigger for $occurrenceKey")
            return
        }

        // Never play over a phone/VoIP call
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        if (am.mode == AudioManager.MODE_IN_CALL || am.mode == AudioManager.MODE_IN_COMMUNICATION) {
            Log.d(TAG, "In a call - not playing the adhan")
            return
        }

        // Store current playback info
        isAdhanPlaying = true
        triedBundledFallback = false
        currentOccurrenceKey = occurrenceKey
        currentPrayerName = prayerName
        currentPrayerTime = prayerTime
        currentIsArabic = isArabic
        currentLanguageCode = prefs.getString("flutter.app_language", if (isArabic) "ar" else "en") ?: "en"
        acquirePlaybackWakeLock()

        // Audio focus BEFORE playing: pauses music (it resumes afterwards) and
        // tells us about calls. Refused focus → don't start.
        if (!requestAdhanAudioFocus()) {
            Log.w(TAG, "Audio focus refused - not playing the adhan")
            isAdhanPlaying = false
            currentOccurrenceKey = null
            currentPrayerName = null
            currentPrayerTime = null
            releasePlaybackWakeLock()
            return
        }

        // Gentle start (player gain ramp; independent of the override below)
        fadeInEnabled = prefs.getBoolean(AdhanFadeIn.PREF_KEY, false)

        // Check max volume override setting
        maxVolumeOverrideEnabled = prefs.getBoolean("flutter.max_volume_override", false)
        if (maxVolumeOverrideEnabled) {
            try {
                savedAlarmVolume = am.getStreamVolume(AudioManager.STREAM_ALARM)
                // Persist so a crash/kill mid-adhan can't leave alarms at max
                NativePrefs.native(this).edit().putInt(KEY_SAVED_ALARM_VOLUME, savedAlarmVolume).apply()
                am.setStreamVolume(AudioManager.STREAM_ALARM, am.getStreamMaxVolume(AudioManager.STREAM_ALARM), 0)
                Log.d(TAG, "Max volume override enabled: saved=$savedAlarmVolume")
            } catch (e: Exception) {
                Log.e(TAG, "Max volume override failed: ${e.message}")
                savedAlarmVolume = -1
            }
        }

        // Vibrate first
        vibrateForAdhan()

        if (!preparePlayer(adhanPath, isAsset)) {
            // Unreadable custom file / bad codec → bundled adhan
            if (!preparePlayer(AdhanAlarmReceiver.MEDINA_ADHAN, true)) {
                Log.e(TAG, "Error starting Adhan playback (bundled fallback failed too)")
                isAdhanPlaying = false
                currentOccurrenceKey = null
                currentPrayerName = null
                currentPrayerTime = null
                restoreAlarmVolumeIfOverridden()
                abandonAdhanAudioFocus()
                releasePlaybackWakeLock()
                return
            }
            triedBundledFallback = true
        }

        // Update notification to "Adhan is playing" mode
        updateToPlayingNotification()

        // Register hardware stop listeners (power button, volume buttons)
        registerHardwareStopListeners()
    }

    /**
     * Create and asynchronously prepare the MediaPlayer for [path]. Returns
     * false if the source can't even be opened. Errors during preparation
     * (e.g. unsupported codec) fall back to the bundled adhan once.
     */
    private fun preparePlayer(path: String, isAsset: Boolean): Boolean {
        cancelFadeIn()
        mediaPlayer?.release()
        mediaPlayer = null
        val player = MediaPlayer()
        playerStarted = false
        try {
            if (isAsset) {
                val assetPath = if (path.startsWith("assets/")) "flutter_assets/$path"
                                else "flutter_assets/${AdhanAlarmReceiver.MEDINA_ADHAN}"
                assets.openFd(assetPath).use { afd ->
                    player.setDataSource(afd.fileDescriptor, afd.startOffset, afd.length)
                }
            } else {
                player.setDataSource(path)
            }
            player.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            // Keep the CPU awake while the adhan plays with the screen off
            player.setWakeMode(this, android.os.PowerManager.PARTIAL_WAKE_LOCK)
            player.setOnPreparedListener {
                // Small delay lets audio routing and focus settle (avoids a
                // stutter on the first syllable); the wake lock covers it.
                handler.postDelayed({
                    try {
                        if (isAdhanPlaying && mediaPlayer === player) {
                            // Explicit start gain either way: quiet for the
                            // gentle start, full otherwise
                            val startGain = if (fadeInEnabled) AdhanFadeIn.START_GAIN else 1f
                            player.setVolume(startGain, startGain)
                            player.start()
                            playerStarted = true
                            if (fadeInEnabled) startFadeIn(player)
                        }
                    } catch (e: Exception) {
                        Log.e(TAG, "Error starting playback after delay: ${e.message}")
                        stopAdhanPlayback()
                    }
                }, 300)
            }
            player.setOnCompletionListener {
                Log.d(TAG, "Adhan playback completed")
                stopAdhanPlayback()
            }
            player.setOnErrorListener { _, what, extra ->
                Log.e(TAG, "MediaPlayer error: what=$what, extra=$extra")
                if (isAdhanPlaying && !triedBundledFallback && !playerStarted) {
                    triedBundledFallback = true
                    handler.post {
                        if (!preparePlayer(AdhanAlarmReceiver.MEDINA_ADHAN, true)) stopAdhanPlayback()
                    }
                } else {
                    stopAdhanPlayback()
                }
                true
            }
            mediaPlayer = player
            player.prepareAsync()
            return true
        } catch (e: Exception) {
            Log.e(TAG, "Cannot open adhan source $path: ${e.message}")
            try { player.release() } catch (_: Exception) {}
            if (mediaPlayer === player) mediaPlayer = null
            return false
        }
    }

    private fun startFadeIn(player: MediaPlayer) {
        cancelFadeIn()
        fadeInPlayer = player
        fadeInStartedAt = android.os.SystemClock.elapsedRealtime()
        handler.postDelayed(fadeInRunnable, AdhanFadeIn.STEP_MS)
    }

    /**
     * Stop the gain ramp. If its player is still the live, started one, it
     * jumps to full gain so a cancelled ramp can never leave the adhan quiet.
     */
    private fun cancelFadeIn() {
        handler.removeCallbacks(fadeInRunnable)
        val player = fadeInPlayer ?: return
        fadeInPlayer = null
        if (player === mediaPlayer && playerStarted) {
            try { player.setVolume(1f, 1f) } catch (_: IllegalStateException) {}
        }
    }

    private fun acquirePlaybackWakeLock() {
        if (playbackWakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        playbackWakeLock = pm.newWakeLock(android.os.PowerManager.PARTIAL_WAKE_LOCK, "Salati::AdhanPlayback").apply {
            setReferenceCounted(false)
            acquire(12 * 60 * 1000L) // hard cap: longer than any adhan
        }
    }

    private fun releasePlaybackWakeLock() {
        try {
            playbackWakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        playbackWakeLock = null
    }

    // Legacy (API 24/25) focus listener, kept so it can be abandoned
    private val legacyFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        Log.d(TAG, "Audio focus change (legacy): $change")
        if (change == AudioManager.AUDIOFOCUS_LOSS ||
            change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            if (isAdhanPlaying) handler.post { stopAdhanPlayback() }
        }
    }

    /** Request transient focus; false if refused (e.g. during a call). */
    private fun requestAdhanAudioFocus(): Boolean {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        audioManager = am
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            return am.requestAudioFocus(
                legacyFocusListener, AudioManager.STREAM_ALARM,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
            ) != AudioManager.AUDIOFOCUS_REQUEST_FAILED
        }
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
            .build()
        val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
            .setAudioAttributes(attrs)
            .setOnAudioFocusChangeListener({ change ->
                Log.d(TAG, "Audio focus change: $change")
                if (change == AudioManager.AUDIOFOCUS_LOSS ||
                    change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    // Incoming call or another alarm took over
                    if (isAdhanPlaying) stopAdhanPlayback()
                }
            }, handler)
            .build()
        audioFocusRequest = request
        return am.requestAudioFocus(request) != AudioManager.AUDIOFOCUS_REQUEST_FAILED
    }

    private fun abandonAdhanAudioFocus() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            @Suppress("DEPRECATION")
            audioManager?.abandonAudioFocus(legacyFocusListener)
            return
        }
        audioFocusRequest?.let { audioManager?.abandonAudioFocusRequest(it) }
        audioFocusRequest = null
    }

    /** Restore an alarm volume saved by a process that died mid-adhan. */
    private fun restorePersistedAlarmVolume() = restoreInterruptedAlarmVolume(this)

    /**
     * Stop Adhan playback and revert notification
     */
    fun stopAdhanPlayback(isServiceStopping: Boolean = false) {
        Log.d(TAG, "stopAdhanPlayback")
        
        // Unregister hardware stop listeners first
        unregisterHardwareStopListeners()
        cancelFadeIn()
        
        val player = mediaPlayer
        mediaPlayer = null
        if (player != null) {
            // stop() is illegal while still Preparing / in Error; always release
            try {
                if (playerStarted) player.stop()
            } catch (e: Exception) {
                Log.e(TAG, "Error stopping MediaPlayer: ${e.message}")
            } finally {
                try { player.release() } catch (_: Exception) {}
            }
        }
        playerStarted = false
        
        isAdhanPlaying = false
        currentOccurrenceKey = null
        currentPrayerName = null
        currentPrayerTime = null

        restoreAlarmVolumeIfOverridden()
        abandonAdhanAudioFocus()
        releasePlaybackWakeLock()

        // Cancel the playing notification
        val manager = getSystemService(NotificationManager::class.java)
        manager.cancel(NOTIFICATION_ID_PLAYING)

        if (!isServiceStopping) {
            if (isLiveNotificationEnabled()) {
                try {
                    // Revert to normal countdown notification using startForeground
                    val content = computeLiveContent()
                    val notification = buildNotification(content)
                    if (startForegroundTyped(NOTIFICATION_ID, notification, mediaPlayback = false)) {
                        lastPostedStateKey = content.stateKey
                        startTicker()
                        Log.d(TAG, "Reverted to countdown notification")
                    } else {
                        // Android 12+ can refuse a background startForeground
                        // when the adhan ends with the screen off. Keep the
                        // countdown visible as a plain notification (its
                        // chronometer ticks by itself); the next alarm brings
                        // the service back and takes it over.
                        manager.notify(NOTIFICATION_ID, notification)
                        LiveNotification.scheduleWindowAlarm(this)
                        stopTicker()
                        stopSelf()
                    }
                } catch (e: Exception) {
                    Log.e(TAG, "Error reverting notification: ${e.message}")
                }
            } else {
                // User has the live notification disabled - don't leave a stale
                // countdown behind after the Adhan finishes
                Log.d(TAG, "Live notification disabled - stopping service after Adhan")
                stopTicker()
                stopForegroundCompat()
                manager.cancel(NOTIFICATION_ID)
                stopSelf()
            }
        }
    }

    /**
     * Restore the user's alarm volume if the max-volume override changed it
     */
    private fun restoreAlarmVolumeIfOverridden() {
        if (maxVolumeOverrideEnabled && savedAlarmVolume >= 0) {
            try {
                val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                am.setStreamVolume(AudioManager.STREAM_ALARM, savedAlarmVolume, 0)
                Log.d(TAG, "Restored alarm volume to $savedAlarmVolume")
            } catch (e: Exception) {
                Log.e(TAG, "Error restoring volume: ${e.message}")
            }
            savedAlarmVolume = -1
            NativePrefs.native(this).edit().remove(KEY_SAVED_ALARM_VOLUME).apply()
        }
    }
    
    /**
     * Vibrate for Adhan (3 pulses)
     */
    private fun vibrateForAdhan() {
        PrayerTimeNotifier.vibrateAlarm(this)
    }

    /**
     * Register listeners for hardware button stop (power button via screen off, volume buttons)
     * Uses multi-stream ContentObserver for robust volume key detection
     */
    private fun registerHardwareStopListeners() {
        Log.d(TAG, "Registering hardware stop listeners with multi-stream volume observer")
        
        // Initialize AudioManager
        if (audioManager == null) audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        
        // Store baseline volumes for ALL relevant streams
        baselineMusicVolume = audioManager?.getStreamVolume(AudioManager.STREAM_MUSIC) ?: -1
        baselineAlarmVolume = audioManager?.getStreamVolume(AudioManager.STREAM_ALARM) ?: -1
        baselineRingVolume = audioManager?.getStreamVolume(AudioManager.STREAM_RING) ?: -1
        baselineRoute = outputRouteSignature()
        Log.d(TAG, "Baseline volumes - Music: $baselineMusicVolume, Alarm: $baselineAlarmVolume, Ring: $baselineRingVolume")
        
        // Initialize MediaSession (callback only, no VolumeProvider)
        initMediaSession()
        
        // Power-button stop. SCREEN_OFF alone can't tell a power press from a
        // timeout: PowerKeyRule decides, from whether the screen was on when
        // the alarm fired (the receiver records it, before the notification
        // can wake the screen) and how soon the screen went off again.
        playbackStartedAt = android.os.SystemClock.elapsedRealtime()
        val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
        // Lit by a notification before playback began (the screen-on
        // broadcast was missed): count from the alarm — the latest it can
        // have lit — not from now, so slow cold starts don't shrink the
        // "quick press" window and turn the lock-screen timeout into a press
        screenTurnedOnSinceStart = pm.isInteractive && !screenOnAtAlarm
        screenOnAt = when {
            !pm.isInteractive -> 0L
            screenTurnedOnSinceStart && alarmElapsed in 1..playbackStartedAt -> alarmElapsed
            else -> playbackStartedAt
        }
        userPresentSinceScreenOn = false
        userPresentAt = 0L
        screenOffReceiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                if (!isAdhanPlaying) return
                val now = android.os.SystemClock.elapsedRealtime()
                when (intent?.action) {
                    Intent.ACTION_SCREEN_ON -> {
                        screenOnAt = now
                        screenTurnedOnSinceStart = true
                        userPresentSinceScreenOn = false
                    }
                    Intent.ACTION_USER_PRESENT -> {
                        userPresentSinceScreenOn = true
                        userPresentAt = now
                    }
                    Intent.ACTION_SCREEN_OFF -> {
                        val sinceOn = if (screenTurnedOnSinceStart && screenOnAt > 0) now - screenOnAt else null
                        // With no screen lock (or face unlock skipping the lock
                        // screen) Android reports "unlocked" on every wake, right
                        // as the screen lights: that is not a deliberate unlock
                        val unlocked = userPresentSinceScreenOn &&
                            PowerKeyRule.isDeliberateUnlock(screenOnAt, userPresentAt)
                        if (!PowerKeyRule.shouldStop(screenOnAtAlarm, unlocked, sinceOn)) {
                            Log.d(TAG, "Screen timed out (not a power press) - keep playing")
                            return
                        }
                        Log.d(TAG, "Screen off (power button) - stopping Adhan")
                        handler.post { stopAdhanPlayback() }
                    }
                }
            }
        }
        val screenFilter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(screenOffReceiver, screenFilter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(screenOffReceiver, screenFilter)
        }
        Log.d(TAG, "Screen receivers registered")

        // Register robust multi-stream volume observer
        // This observes Settings.System for ANY volume change (Music, Alarm, Ring)
        // Only stops adhan when volume VALUES actually change (button press)
        volumeObserver = object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean) {
                if (!isAdhanPlaying) return
                
                // Check all volume streams
                val currentMusic = audioManager?.getStreamVolume(AudioManager.STREAM_MUSIC) ?: baselineMusicVolume
                val currentAlarm = audioManager?.getStreamVolume(AudioManager.STREAM_ALARM) ?: baselineAlarmVolume
                val currentRing = audioManager?.getStreamVolume(AudioManager.STREAM_RING) ?: baselineRingVolume
                
                // Bluetooth headphones/car connecting mid-adhan changes the
                // MUSIC index by itself — only treat it as a key press when
                // no audio device change explains it (alarm/ring changed, or
                // music changed while the output route stayed the same).
                val routeChanged = outputRouteSignature() != baselineRoute
                val musicChanged = currentMusic != baselineMusicVolume && !routeChanged
                val alarmChanged = currentAlarm != baselineAlarmVolume
                val ringChanged = currentRing != baselineRingVolume
                
                // Only stop if actual volume value changed (not just observer triggered)
                if (musicChanged || alarmChanged || ringChanged) {
                    val changeInfo = buildString {
                        if (musicChanged) append("Music: $baselineMusicVolume→$currentMusic ")
                        if (alarmChanged) append("Alarm: $baselineAlarmVolume→$currentAlarm ")
                        if (ringChanged) append("Ring: $baselineRingVolume→$currentRing ")
                    }
                    Log.d(TAG, "Volume change detected: $changeInfo")
                    
                    // Debounce to avoid multiple rapid triggers
                    volumeChangeDebounceRunnable?.let { handler.removeCallbacks(it) }
                    volumeChangeDebounceRunnable = Runnable {
                        if (isAdhanPlaying) {
                            Log.d(TAG, "Debounced volume change - stopping Adhan")
                            stopAdhanPlayback()
                        }
                    }
                    handler.postDelayed(volumeChangeDebounceRunnable!!, VOLUME_DEBOUNCE_MS)
                }
            }
        }
        
        // Register on Settings.System.CONTENT_URI with notifyForDescendants=true
        // This catches changes to VOLUME_MUSIC, VOLUME_ALARM, VOLUME_RING, etc.
        contentResolver.registerContentObserver(
            Settings.System.CONTENT_URI,
            true,  // notifyForDescendants - important for catching all volume changes
            volumeObserver!!
        )
        Log.d(TAG, "Multi-stream volume observer registered")
    }
    
    /**
     * Initialize MediaSession with callback for media button events (headset buttons, etc.)
     * Does NOT use VolumeProvider as it's unreliable for volume key interception
     */
    private fun initMediaSession() {
        mediaSession = MediaSessionCompat(this, "AdhanSession").apply {
            // Set playback state to PLAYING so system knows we're active
            val playbackState = PlaybackStateCompat.Builder()
                .setState(PlaybackStateCompat.STATE_PLAYING, 0, 1f)
                .setActions(
                    PlaybackStateCompat.ACTION_STOP or
                    PlaybackStateCompat.ACTION_PAUSE or
                    PlaybackStateCompat.ACTION_PLAY_PAUSE
                )
                .build()
            setPlaybackState(playbackState)
            
            // Set callback for media button events (play/pause hardware buttons, headsets)
            setCallback(object : MediaSessionCompat.Callback() {
                override fun onStop() {
                    Log.d(TAG, "MediaSession onStop - stopping Adhan")
                    handler.post { stopAdhanPlayback() }
                }
                
                override fun onPause() {
                    Log.d(TAG, "MediaSession onPause - stopping Adhan")
                    handler.post { stopAdhanPlayback() }
                }
                
                override fun onPlay() {
                    // Ignore play commands
                    Log.d(TAG, "MediaSession onPlay - ignored")
                }
                
                override fun onMediaButtonEvent(mediaButtonEvent: Intent?): Boolean {
                    Log.d(TAG, "MediaSession media button event: ${mediaButtonEvent?.action}")
                    // Let default handling occur
                    return super.onMediaButtonEvent(mediaButtonEvent)
                }
            })
            
            // Use local playback (not remote) - let system handle volume normally
            // This allows our ContentObserver to detect volume changes
            setPlaybackToLocal(AudioManager.STREAM_ALARM)
            
            // Activate the session
            isActive = true
            Log.d(TAG, "MediaSession initialized (callback-only, no VolumeProvider)")
        }
    }
    
    /**
     * Unregister hardware stop listeners
     */
    private fun unregisterHardwareStopListeners() {
        Log.d(TAG, "Unregistering hardware stop listeners")
        
        // Cancel any pending debounce
        volumeChangeDebounceRunnable?.let { handler.removeCallbacks(it) }
        volumeChangeDebounceRunnable = null
        
        // Release MediaSession
        mediaSession?.let {
            try {
                it.isActive = false
                it.release()
                Log.d(TAG, "MediaSession released")
            } catch (e: Exception) {
                Log.e(TAG, "Error releasing MediaSession: ${e.message}")
            }
        }
        mediaSession = null
        
        // Unregister screen off receiver
        screenOffReceiver?.let {
            try {
                unregisterReceiver(it)
                Log.d(TAG, "Screen off receiver unregistered")
            } catch (e: Exception) {
                Log.e(TAG, "Error unregistering screen off receiver: ${e.message}")
            }
        }
        screenOffReceiver = null
        
        // Unregister volume observer
        volumeObserver?.let {
            try {
                contentResolver.unregisterContentObserver(it)
                Log.d(TAG, "Volume observer unregistered")
            } catch (e: Exception) {
                Log.e(TAG, "Error unregistering volume observer: ${e.message}")
            }
        }
        volumeObserver = null
        
        // Reset baselines
        baselineMusicVolume = -1
        baselineAlarmVolume = -1
        baselineRingVolume = -1
    }
    
    /**
     * Update notification to "Adhan is playing" mode with premium UX
     * Features (no full-screen intent: USE_FULL_SCREEN_INTENT isn't declared
     * — Play restricts it to calling/alarm-clock apps — so it was ignored):
     * - MediaStyle for prominent action buttons
     * - Colored notification for visual distinction
     * - Large icon with mosque imagery
     * - Prominent STOP button
     */
    private fun updateToPlayingNotification() {
        val prayerEmoji = when (currentPrayerName?.lowercase()) {
            "fajr", "الفجر" -> "🌅"
            "dhuhr", "الظهر" -> "☀️"
            "asr", "العصر" -> "🌤️"
            "maghrib", "المغرب" -> "🌇"
            "isha", "العشاء" -> "🌙"
            else -> "🕌"
        }
        
        val translatedPrayerName = run {
            val idx = prayerNamesEn.indexOfFirst { it.equals(currentPrayerName, ignoreCase = true) }
            when (currentLanguageCode) {
                "ar" -> if (idx != -1) prayerNamesAr[idx] else currentPrayerName
                "fr" -> if (idx != -1) prayerNamesFr[idx] else currentPrayerName
                else -> currentPrayerName
            }
        }
        
        val title = when (currentLanguageCode) {
            "ar" -> "$prayerEmoji حان وقت صلاة $translatedPrayerName"
            "fr" -> "$prayerEmoji C'est l'heure de $translatedPrayerName"
            else -> "$prayerEmoji Time for $currentPrayerName Prayer"
        }
        
        val shownTime = TimeLabels.format(this, currentPrayerTime ?: "", currentLanguageCode)
        val body = if (currentIsArabic) "⁧$shownTime⁩" else shownTime
        
        val subText = when (currentLanguageCode) {
            "ar" -> "زر الصوت أو «إيقاف» لإيقاف الأذان"
            "fr" -> "Touche volume ou « Arrêter » pour couper"
            else -> "Volume key or Stop to silence"
        }
        
        // Create STOP action with more visible icon
        val stopIntent = Intent(this, AdhanActionReceiver::class.java).apply {
            action = AdhanActionReceiver.ACTION_STOP_ADHAN
        }
        val stopPendingIntent = PendingIntent.getBroadcast(
            this, 200, stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val stopLabel = when (currentLanguageCode) {
            "ar" -> "⏹ إيقاف"
            "fr" -> "⏹ Arrêter"
            else -> "⏹ Stop"
        }
        
        // Open app intent
        val openAppPendingIntent = Compat.openAppPendingIntent(this, 0)
        

        // Use BigTextStyle for expanded view
        val bigTextStyle = NotificationCompat.BigTextStyle()
            .setBigContentTitle(title)
            .bigText(body)
            .setSummaryText(subText)
        
        // Build enhanced notification
        val notification = NotificationCompat.Builder(this, CHANNEL_ID_PLAYING)
            .setContentTitle(title)
            .setContentText(body)
            .setSubText(subText)
            .setStyle(bigTextStyle)
            .setSmallIcon(R.drawable.ic_stat_adhan)
            .setColor(0xFF1565C0.toInt()) // Blue color for notification accent
            .setColorized(true) // Enable colored notification background
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setContentIntent(openAppPendingIntent)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, stopLabel, stopPendingIntent)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setDeleteIntent(stopPendingIntent) // Stop when notification dismissed
            .setTimeoutAfter(10 * 60 * 1000) // Auto-dismiss after 10 minutes as safety
            .build()
        
        // Use startForeground to make this an ongoing foreground notification
        if (startForegroundTyped(NOTIFICATION_ID_PLAYING, notification, mediaPlayback = true)) {
            Log.d(TAG, "Enhanced playing notification started: $title | $body")
            // The countdown used to enter the foreground (required before the
            // adhan starts) stays posted when the foreground id changes —
            // remove it if the user doesn't want the live countdown.
            if (!isLiveNotificationEnabled()) {
                getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
            }
        } else {
            // Not allowed to hold a mediaPlayback foreground service here;
            // still show the notification so the user can stop the adhan.
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID_PLAYING, notification)
        }
    }

    /** Enter the foreground with the countdown notification. */
    private fun startForegroundWithCachedData(): Boolean {
        val content = computeLiveContent()
        val notification = buildNotification(content)
        val ok = startForegroundTyped(NOTIFICATION_ID, notification, mediaPlayback = false)
        if (ok) lastPostedStateKey = content.stateKey
        Log.d(TAG, "Started foreground ($ok): ${content.title} | ${content.body}")
        return ok
    }

    private fun updateNotificationFromCache(force: Boolean = true) {
        val content = computeLiveContent()
        if (!force && content.stateKey == lastPostedStateKey) return
        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, buildNotification(content))
        lastPostedStateKey = content.stateKey
    }

    /**
     * Public method for backward compatibility with MainActivity
     * Still uses native cache computation - ignores parameters
     */
    fun updateNotificationContent(title: String, body: String) {
        Log.d(TAG, "updateNotificationContent called (using cache instead)")
        updateNotificationFromCache()
    }
    
    /**
     * Public method to refresh notification after Hijri date cache is updated
     * Called from Flutter via MethodChannel when date changes
     */
    fun refreshPrayerNotification() {
        Log.d(TAG, "refreshPrayerNotification called - re-reading cache")
        if (isAdhanPlaying) return
        if (!isLiveNotificationEnabled()) {
            hideLiveNotification()
            return
        }
        updateNotificationFromCache()
        startTicker()
    }
    
    /** What the live notification shows; [stateKey] changes only when it must be re-posted. */
    data class LiveContent(
        val title: String,
        val body: String,
        /** Chronometer reference instant, or null for no timer. */
        val whenMillis: Long?,
        val countDown: Boolean,
        val stateKey: String,
        /** Promote as an Android 16 Live Update (opt-in, last minutes only). */
        val promoted: Boolean = false,
        val lang: String = "en",
        /** False on phones whose locale draws non-Latin digits: the
         *  countdown is then text (see DigitStyle), not a chronometer. */
        val useChronometer: Boolean = true,
        /** Parts of the countdown row (null: plain template, e.g. setup). */
        val prayerName: String? = null,
        val prayerTime: String = "",
        /** Text-mode countdown ("-1:05"), when [useChronometer] is false. */
        val countdownText: String = "",
        /** " • adhan muted" and similar, shown after the countdown. */
        val extra: String = "",
        val isWarning: Boolean = false
    )

    /**
     * Compute notification content from the SharedPreferences cache. The
     * ticking countdown is a system chronometer anchored at [LiveContent.whenMillis].
     */
    private fun computeLiveContent(): LiveContent {
        val lang = prefs.getString("flutter.app_language", "ar") ?: "ar"
        val isArabic = lang == "ar"
        val cityAr = prefs.getString("flutter.cached_city_ar", "") ?: ""
        val cityEn = prefs.getString("flutter.cached_city_en", "") ?: ""

        val now = System.currentTimeMillis()
        val occurrences = AdhanAlarmScheduler.nextOccurrences(this, now)

        if (occurrences.all { it == null }) {
            val (t, b) = when (lang) {
                "ar" -> "افتح التطبيق لإكمال الإعداد" to "لم يتم تحديد الموقع وأوقات الصلاة"
                "fr" -> "Ouvrez l'application pour terminer la configuration" to "Lieu et horaires pas encore enregistrés"
                else -> "Open the app to finish setup" to "Location & prayer times not cached yet"
            }
            return LiveContent(t, b, null, false, "setup|$lang")
        }

        // Title: city + hijri date
        val city = if (isArabic) cityAr.ifEmpty { cityEn } else cityEn.ifEmpty { cityAr }
        val hijriDate = getHijriDateString(isArabic)
        val title = if (city.isNotEmpty()) "$city • $hijriDate" else hijriDate

        val status = computePrayerStatus(now, lang, occurrences)
        // Body: prayer name + time (the countdown is the chronometer)
        var body = "${status.prayerName} ${status.prayerTime}"
        val bodyBase = body
        // During the grace window the body names the PREVIOUS prayer
        if (!status.isGrace && NextAdhanTileService.isNextMuted(this)) {
            body += when (lang) {
                "ar" -> " • الأذان مكتوم"
                "fr" -> " • adhan coupé"
                else -> " • adhan muted"
            }
        }
        // Past the pre-calculated horizon the times are projected from an old
        // day (they drift and ignore DST) — say so instead of being silently wrong.
        if (occurrences.any { it?.first?.isProjected == true }) {
            body += when (lang) {
                "ar" -> " • افتح التطبيق لتحديث المواقيت"
                "fr" -> " • Ouvrez l'app pour actualiser"
                else -> " • Open the app to update times"
            }
        }
        // The system chronometer would draw the device locale's digits
        // (Arabic-Indic on e.g. ar-EG); the app always shows 0-9. Write the
        // countdown into the text instead: it changes once a minute, so the
        // ticker re-posts it then (it is part of the state key).
        val extra = body.removePrefix(bodyBase)
        val anchor = status.anchorMillis
        val useChronometer = anchor == null || DigitStyle.systemUsesWesternDigits()
        textTimerAnchor = if (useChronometer) null else anchor
        textTimerCountsUp = status.isGrace
        var countdownText = ""
        if (!useChronometer && anchor != null) {
            countdownText = DigitStyle.countdownText(
                if (status.isGrace) now - anchor else anchor - now,
                countUp = status.isGrace
            )
            body += " • $countdownText"
        }
        val promoted = LiveUpdate.shouldPromote(this, status.anchorMillis, status.isGrace, now)
        return LiveContent(
            title = title,
            body = body,
            whenMillis = status.anchorMillis,
            countDown = !status.isGrace,
            stateKey = "$title|$body|${status.anchorMillis}|${status.isGrace}|$promoted|${status.isWarning}",
            promoted = promoted,
            lang = lang,
            useChronometer = useChronometer,
            prayerName = status.prayerName,
            prayerTime = status.prayerTime,
            countdownText = countdownText,
            extra = extra,
            isWarning = status.isWarning
        )
    }

    /** Today's Hijri date (Flutter cache → ICU Umm al-Qura fallback). */
    private fun getHijriDateString(isArabic: Boolean): String =
        HijriText.format(HijriText.today(this), isArabic)

    /**
     * Compute prayer status: name, time, countdown, color indicator.
     * Works on absolute instants, so Isha after midnight, DST days and a
     * device timezone different from the location's are all handled.
     */
    private fun computePrayerStatus(
        now: Long,
        lang: String,
        occurrences: Array<Pair<AdhanAlarmScheduler.PrayerDay, Long>?>
    ): PrayerStatus {
        val isArabic = lang == "ar"
        val prayerNames = when (lang) {
            "ar" -> prayerNamesAr
            "fr" -> prayerNamesFr
            else -> prayerNamesEn
        }

        // Most recent prayer that already started (for the grace window):
        // scan yesterday/today for the latest instant <= now.
        var lastIndex = -1
        var lastEpoch = Long.MIN_VALUE
        var lastLabel = ""
        for (offset in -1..0) {
            val day = AdhanAlarmScheduler.getPrayerDay(this, AdhanAlarmScheduler.dayOffset(offset)) ?: continue
            for (i in 0..4) {
                val e = day.epochs[i]
                if (e <= now && e > lastEpoch) {
                    lastIndex = i
                    lastEpoch = e
                    lastLabel = day.labels[i]
                }
            }
        }

        if (lastIndex >= 0) {
            val elapsed = now - lastEpoch
            if (elapsed < GRACE_WINDOW_MINUTES * 60_000L) {
                return PrayerStatus(
                    prayerName = prayerNames[lastIndex],
                    prayerTime = formatPrayerTime(lastLabel, isArabic),
                    countdown = formatDuration(elapsed, isPositive = true),
                    isGrace = true,
                    isWarning = elapsed < POST_PRAYER_WARNING_MINUTES * 60_000L,
                    anchorMillis = lastEpoch
                )
            }
        }

        // Next upcoming prayer = earliest next occurrence
        var nextIndex = -1
        for (i in occurrences.indices) {
            val o = occurrences[i] ?: continue
            if (nextIndex < 0 || o.second < occurrences[nextIndex]!!.second) nextIndex = i
        }
        if (nextIndex < 0) {
            return PrayerStatus(prayerNames[0], "--:--", "", isGrace = false, isWarning = false, anchorMillis = null)
        }
        val (day, epoch) = occurrences[nextIndex]!!
        val remaining = (epoch - now).coerceAtLeast(0L)
        return PrayerStatus(
            prayerName = prayerNames[nextIndex],
            prayerTime = formatPrayerTime(day.labels[nextIndex], isArabic),
            countdown = formatDuration(remaining, isPositive = false),
            isGrace = false,
            isWarning = remaining / 60000 < WARNING_MINUTES,
            anchorMillis = epoch
        )
    }

    /**
     * Format duration with sign and hide hours when 0
     */
    private fun formatDuration(millis: Long, isPositive: Boolean): String {
        val totalSeconds = kotlin.math.abs(millis / 1000)
        val hours = totalSeconds / 3600
        val minutes = (totalSeconds % 3600) / 60
        val seconds = totalSeconds % 60
        
        val sign = if (isPositive) "+" else "-"
        
        return if (hours > 0) {
            String.format(Locale.US, "%s %02d:%02d:%02d", sign, hours, minutes, seconds)
        } else {
            String.format(Locale.US, "%s %02d:%02d", sign, minutes, seconds)
        }
    }
    
    /** Location wall-clock "HH:mm" → phone's 12/24-hour style, Latin digits. */
    private fun formatPrayerTime(label: String, isArabic: Boolean): String =
        TimeLabels.format(this, label, if (isArabic) "ar" else (prefs.getString("flutter.app_language", "en") ?: "en"))

    private fun buildNotification(content: LiveContent): Notification {
        val openAppPendingIntent = Compat.openAppPendingIntent(this, 0)

        val dismissIntent = Intent(this, NotificationDismissReceiver::class.java).apply {
            action = "com.example.adhan_app.NOTIFICATION_DISMISSED"
            putExtra(NotificationDismissReceiver.EXTRA_PROMOTED, content.promoted)
        }
        val dismissPendingIntent = PendingIntent.getBroadcast(
            this,
            100,
            dismissIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(content.title)
            .setContentText(content.body)
            .setSmallIcon(R.drawable.ic_stat_adhan)
            .setOngoing(true)
            .setAutoCancel(false)
            // NOT setSilent(): that files it in the "silent" section, which
            // ranks it below other notifications and hides its status-bar
            // icon. It stays quiet anyway (no sound/vibration on the channel,
            // onlyAlertOnce).
            .setOnlyAlertOnce(true)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(openAppPendingIntent)
            .setDeleteIntent(dismissPendingIntent)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)

        val anchor = content.whenMillis
        val customRow = anchor != null && content.prayerName != null && !content.promoted
        if (customRow) {
            // "Prayer 18:48 | -01:07:01" on one row, time and countdown bold,
            // red near the prayer (the 3.0.2 design). The countdown is a
            // Chronometer inside the layout, so it ticks without re-posting.
            // setContentText above stays as the fallback for minimal views.
            val isArabic = content.lang == "ar"
            val views = RemoteViews(
                packageName,
                if (isArabic) R.layout.notification_prayer_status_rtl
                else R.layout.notification_prayer_status
            ).apply {
                setTextViewText(R.id.notif_title, content.title)
                setTextViewText(R.id.notif_prayer, content.prayerName)
                setTextViewText(R.id.notif_time, content.prayerTime)
                if (content.useChronometer) {
                    val delta = anchor!! - System.currentTimeMillis()
                    setChronometer(
                        R.id.notif_chrono,
                        android.os.SystemClock.elapsedRealtime() + delta,
                        if (content.countDown) "-%s" else "+%s",
                        true
                    )
                    setChronometerCountDown(R.id.notif_chrono, content.countDown)
                    if (content.isWarning) setTextColor(R.id.notif_chrono, WARNING_COLOR)
                } else {
                    setViewVisibility(R.id.notif_chrono, android.view.View.GONE)
                    setViewVisibility(R.id.notif_countdown, android.view.View.VISIBLE)
                    setTextViewText(R.id.notif_countdown, content.countdownText)
                    if (content.isWarning) setTextColor(R.id.notif_countdown, WARNING_COLOR)
                }
                if (content.extra.isNotEmpty()) {
                    setViewVisibility(R.id.notif_extra, android.view.View.VISIBLE)
                    setTextViewText(R.id.notif_extra, content.extra)
                }
            }
            builder.setShowWhen(false)
                .setCustomContentView(views)
                .setStyle(NotificationCompat.DecoratedCustomViewStyle())
        } else if (anchor != null && content.useChronometer) {
            // Promoted Live Update (must use the standard template):
            // system-drawn timer in the header
            builder.setWhen(anchor)
                .setShowWhen(true)
                .setUsesChronometer(true)
                .setChronometerCountDown(content.countDown)
        } else {
            builder.setShowWhen(false)
        }
        if (content.promoted && anchor != null) {
            LiveUpdate.promote(this, builder, anchor, content.lang)
        }
        return builder.build()
    }

    /**
     * Data class for prayer status
     */
    data class PrayerStatus(
        val prayerName: String,
        val prayerTime: String,
        val countdown: String,
        val isGrace: Boolean,
        val isWarning: Boolean,
        /** Instant the chronometer counts down to (or up from, in grace). */
        val anchorMillis: Long?
    )
}
