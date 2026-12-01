package com.example.adhan_app

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the pre-calculated prayer times from running out when the app isn't
 * opened for months. A daily job checks how many cached days remain; when
 * fewer than [REFRESH_BELOW_DAYS] are left it starts a headless Flutter
 * engine running `backgroundRefreshMain` (lib/main.dart), which recomputes
 * the 180-day cache from the saved settings with the very same Dart code the
 * app uses, then re-arms the alarms. Opening the app normally keeps the cache
 * full, so this only runs for people who never open it.
 */
class BackgroundRefreshJob : JobService() {

    companion object {
        private const val TAG = "BackgroundRefreshJob"
        private const val JOB_ID = 7301
        const val REFRESH_BELOW_DAYS = 150
        private const val TIMEOUT_MS = 60_000L
        private const val CHANNEL = "com.example.adhan_app/background"

        /** Idempotent: schedules the daily check unless already pending. */
        fun ensureScheduled(context: Context) {
            try {
                val js = context.getSystemService(JobScheduler::class.java) ?: return
                if (js.getPendingJob(JOB_ID) != null) return
                val builder = JobInfo.Builder(JOB_ID, ComponentName(context, BackgroundRefreshJob::class.java))
                    .setPeriodic(24 * 60 * 60 * 1000L)
                    .setPersisted(true) // survives reboot (RECEIVE_BOOT_COMPLETED)
                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                    builder.setRequiresBatteryNotLow(true)
                }
                val job = builder.build()
                js.schedule(job)
            } catch (e: Exception) {
                Log.w(TAG, "Could not schedule: ${e.message}")
            }
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var params: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (!NativePrefs.isUserUnlocked(this)) return false
        val daysLeft = Diagnostics.cacheDaysLeft(this)
        val hasLocation = NativePrefs.flutter(this).contains("flutter.cached_lat")
        if (!hasLocation || daysLeft >= REFRESH_BELOW_DAYS) return false
        if (engine != null) return true
        Log.d(TAG, "Only $daysLeft cached days left - refreshing in the background")
        this.params = params
        return try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val e = FlutterEngine(applicationContext) // registers plugins
            engine = e
            MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                if (call.method == "done") {
                    result.success(null)
                    finish(call.arguments == true)
                } else {
                    result.notImplemented()
                }
            }
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "backgroundRefreshMain")
            )
            handler.postDelayed({ finish(false) }, TIMEOUT_MS)
            true
        } catch (e: Exception) {
            Log.e(TAG, "Headless refresh failed to start: ${e.message}")
            cleanup()
            false
        }
    }

    private fun finish(ok: Boolean) {
        val p = params ?: return
        params = null
        handler.removeCallbacksAndMessages(null)
        Log.d(TAG, "Background refresh finished (ok=$ok)")
        if (ok) {
            // Fresh data: re-arm alarms, rebase widget and countdown
            AdhanAlarmScheduler.scheduleUpcoming(this)
            PrayerWidgetProvider.updateAll(this)
            AdhanForegroundService.getInstance()?.refreshPrayerNotification()
        }
        cleanup()
        jobFinished(p, !ok) // retry with back-off if it failed
    }

    private fun cleanup() {
        try {
            engine?.destroy()
        } catch (_: Exception) {
        }
        engine = null
    }

    override fun onStopJob(params: JobParameters): Boolean {
        handler.removeCallbacksAndMessages(null)
        this.params = null
        cleanup()
        return true // reschedule
    }
}
