package com.example.adhan_app

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        const val CHANNEL = "com.example.adhan_app/foreground_service"
        const val ADHAN_CHANNEL = "com.example.adhan_app/adhan"
        const val ALARM_CHANNEL = "com.example.adhan_app/alarm"
        const val UPDATER_CHANNEL = "com.example.adhan_app/updater"
        const val NAVIGATION_CHANNEL = "com.example.adhan_app/navigation"
        const val EXTRA_PAGE = "salati_page"
        const val PREFS_NAME = "adhan_live_prefs"
        const val KEY_ENABLED = "live_notification_enabled"
    }

    override fun onPause() {
        super.onPause()
        // Settings changed in the app (alert modes, adhan choice, language…)
        // must also reach the Direct Boot copy used before the first unlock.
        NativePrefs.mirrorForDirectBoot(this)
    }

    private var navigationChannel: MethodChannel? = null

    /** Page requested by a launcher shortcut, until Dart has read it. */
    private var pendingPage: String? = null
    private var initialPageRead = false

    private fun pageFrom(intent: Intent?): String? = intent?.getStringExtra(EXTRA_PAGE)

    override fun onCreate(savedInstanceState: Bundle?) {
        // A restored activity (process death) or one relaunched from Recents
        // gets the task's ORIGINAL intent back: don't replay its shortcut.
        val fromHistory = (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !fromHistory) pendingPage = pageFrom(intent)
        super.onCreate(savedInstanceState)
        AdhanForegroundService.restoreInterruptedAlarmVolume(this)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        val page = pageFrom(intent) ?: return
        if (initialPageRead) {
            navigationChannel?.invokeMethod("openPage", page) // app already running
        } else {
            pendingPage = page
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Launcher shortcuts → in-app navigation
        navigationChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NAVIGATION_CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "initialPage" -> {
                        initialPageRead = true
                        result.success(pendingPage)
                        pendingPage = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        
        // Foreground service channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "startService" -> {
                    // Live countdown requested (mode Always/Dynamic). The
                    // native side decides visibility itself (dynamic window).
                    setEnabled(true)
                    AdhanAlarmScheduler.scheduleUpcoming(this) // also arms the dynamic-window alarm
                    LiveNotification.ensureShown(this)
                    result.success(true)
                }
                "stopService" -> {
                    setEnabled(false)
                    stopForegroundService()
                    LiveNotification.scheduleWindowAlarm(this)
                    result.success(true)
                }
                "updateNotification" -> {
                    // Title/body from Dart are ignored: the native service
                    // computes the content from the shared cache.
                    LiveNotification.ensureShown(this)
                    result.success(true)
                }
                "isServiceRunning" -> {
                    result.success(AdhanForegroundService.isRunning())
                }
                "isEnabled" -> {
                    result.success(isEnabled())
                }
                "setEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    setEnabled(enabled)
                    result.success(true)
                }
                "refreshNotification" -> {
                    // Re-read cached data and update notification
                    val service = AdhanForegroundService.getInstance()
                    if (service != null) {
                        service.refreshPrayerNotification()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
        
        // In-app self-update channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "installerPackage" -> result.success(installerPackage())
                "isSelfUpdateSupported" -> {
                    // Never for store installs (Play forbids self-updating;
                    // the store delivers updates) and only when this build
                    // declares REQUEST_INSTALL_PACKAGES (Play builds don't).
                    val installer = installerPackage()
                    val fromStore = installer in setOf(
                        "com.android.vending", "com.google.android.feedback"
                    )
                    result.success(!fromStore && declaresPermission(android.Manifest.permission.REQUEST_INSTALL_PACKAGES))
                }
                "canRequestPackageInstalls" -> {
                    result.success(
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                            packageManager.canRequestPackageInstalls()
                        else true
                    )
                }
                "openInstallPermissionSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        try {
                            startActivity(
                                Intent(
                                    android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    android.net.Uri.parse("package:$packageName")
                                )
                            )
                        } catch (e: Exception) {
                            // Screen missing on some builds: app details instead
                            Diagnostics.open(this, "app")
                        }
                    }
                    result.success(true)
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        val uri = androidx.core.content.FileProvider.getUriForFile(
                            this, "$packageName.fileprovider", java.io.File(path)
                        )
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(intent)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Adhan playback channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ADHAN_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "playAdhan" -> {
                    val prayerName = call.argument<String>("prayerName") ?: ""
                    val prayerTime = call.argument<String>("prayerTime") ?: ""
                    val isArabic = call.argument<Boolean>("isArabic") ?: false
                    val adhanPath = call.argument<String>("adhanPath") ?: "assets/audio/adhan.mp3"
                    val isAsset = call.argument<Boolean>("isAsset") ?: true
                    
                    val intent = Intent(this, AdhanForegroundService::class.java).apply {
                        action = AdhanForegroundService.ACTION_START_ADHAN
                        putExtra(AdhanForegroundService.EXTRA_PRAYER_NAME, prayerName)
                        putExtra(AdhanForegroundService.EXTRA_PRAYER_TIME, prayerTime)
                        putExtra(AdhanForegroundService.EXTRA_IS_ARABIC, isArabic)
                        putExtra(AdhanForegroundService.EXTRA_ADHAN_PATH, adhanPath)
                        putExtra(AdhanForegroundService.EXTRA_IS_ASSET, isAsset)
                    }
                    
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                }
                "stopAdhan" -> {
                    AdhanForegroundService.getInstance()?.stopAdhanPlayback()
                    result.success(true)
                }
                "isAdhanPlaying" -> {
                    val service = AdhanForegroundService.getInstance()
                    result.success(service != null && service.isAdhanPlaying)
                }
                else -> result.notImplemented()
            }
        }
        
        // Alarm scheduling channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ALARM_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleAllAlarms" -> {
                    AdhanAlarmScheduler.scheduleUpcoming(this)
                    PrayerWidgetProvider.updateAll(this)
                    AdhanForegroundService.getInstance()?.refreshPrayerNotification()
                    result.success(true)
                }
                "cancelAllAlarms" -> {
                    AdhanAlarmScheduler.cancelAllAlarms(this)
                    result.success(true)
                }
                "rescheduleFromCache" -> {
                    AdhanAlarmScheduler.rescheduleFromCache(this)
                    result.success(true)
                }
                "isExactAlarmAllowed" -> {
                    result.success(AdhanAlarmScheduler.isExactAlarmAllowed(this))
                }
                "openExactAlarmSettings" -> {
                    val intent = AdhanAlarmScheduler.getExactAlarmSettingsIntent(this)
                    if (intent != null) {
                        // Falls back to app details where the screen is missing
                        result.success(Diagnostics.open(this, "exactAlarms"))
                    } else {
                        result.success(false) // Not needed on older Android
                    }
                }
                "openBatterySettings" -> {
                    result.success(Diagnostics.open(this, "battery"))
                }
                "getDiagnostics" -> result.success(Diagnostics.collect(this))
                "openSettings" -> {
                    val target = call.argument<String>("target") ?: "app"
                    result.success(Diagnostics.open(this, target))
                }
                "isIgnoringBatteryOptimizations" -> {
                    result.success(
                        AdhanAlarmScheduler.isIgnoringBatteryOptimizations(this)
                    )
                }
                "scheduleTestAdhan" -> {
                    // Schedule a test adhan alarm to fire in 5 seconds
                    val prayerIndex = call.argument<Int>("prayerIndex") ?: 0
                    val prayerName = call.argument<String>("prayerName") ?: "Fajr"
                    val prayerTime = call.argument<String>("prayerTime") ?: ""
                    AdhanAlarmScheduler.scheduleTestAlarm(this, prayerIndex, prayerName, prayerTime, 5000L)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun installerPackage(): String? = try {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            packageManager.getInstallSourceInfo(packageName).installingPackageName
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstallerPackageName(packageName)
        }
    } catch (e: Exception) {
        null
    }

    private fun declaresPermission(permission: String): Boolean = try {
        val info = if (Build.VERSION.SDK_INT >= 33) {
            packageManager.getPackageInfo(
                packageName,
                android.content.pm.PackageManager.PackageInfoFlags.of(
                    android.content.pm.PackageManager.GET_PERMISSIONS.toLong()
                )
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getPackageInfo(packageName, android.content.pm.PackageManager.GET_PERMISSIONS)
        }
        info.requestedPermissions?.contains(permission) == true
    } catch (e: Exception) {
        false
    }

    /** Stop the countdown without (re)creating the service just to stop it. */
    private fun stopForegroundService() {
        val service = AdhanForegroundService.getInstance() ?: return
        if (service.isAdhanPlaying) {
            // Let the adhan finish; the service stops itself afterwards
            // because the live notification is now disabled.
            return
        }
        stopService(Intent(this, AdhanForegroundService::class.java))
    }

    private fun isEnabled(): Boolean {
        return NativePrefs.native(this)
            .getBoolean(KEY_ENABLED, false)
    }

    private fun setEnabled(enabled: Boolean) {
        NativePrefs.native(this)
            .edit()
            .putBoolean(KEY_ENABLED, enabled)
            .apply()
    }
}
