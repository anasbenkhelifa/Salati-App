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
 * Daily update check while the app is NOT opened.
 *
 * The in-app check only runs on launch, so someone who rarely opens Salati
 * (the adhan works without opening it) never learned an update existed.
 * Once a day, with a network, this starts a headless Flutter engine on
 * `backgroundUpdateCheckMain` (main.dart), which reads Remote Config and posts
 * the localized "update available" notification once per version — the same
 * code the app runs on launch. Not scheduled for store installs.
 */
class UpdateCheckJob : JobService() {

    companion object {
        private const val TAG = "UpdateCheckJob"
        private const val JOB_ID = 7302
        private const val TIMEOUT_MS = 60_000L
        private const val CHANNEL = "com.example.adhan_app/update_check"
        private const val UPDATER_CHANNEL = "com.example.adhan_app/updater"

        /** Idempotent: schedules the daily check unless already pending. */
        fun ensureScheduled(context: Context) {
            try {
                val js = context.getSystemService(JobScheduler::class.java) ?: return
                if (!SelfUpdate.isSupported(context)) {
                    js.cancel(JOB_ID)
                    return
                }
                if (js.getPendingJob(JOB_ID) != null) return
                val job = JobInfo.Builder(JOB_ID, ComponentName(context, UpdateCheckJob::class.java))
                    .setPeriodic(24 * 60 * 60 * 1000L)
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setRequiresBatteryNotLow(true)
                    .setPersisted(true)
                    .build()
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
        if (!NativePrefs.isUserUnlocked(this) || !SelfUpdate.isSupported(this)) return false
        if (engine != null) return true
        this.params = params
        return try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val e = FlutterEngine(applicationContext) // registers plugins
            engine = e
            MethodChannel(e.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                if (call.method == "done") {
                    Log.i(TAG, "Update check finished")
                    result.success(null)
                    finish()
                } else {
                    result.notImplemented()
                }
            }
            // The update check asks whether self-update is allowed
            MethodChannel(e.dartExecutor.binaryMessenger, UPDATER_CHANNEL).setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSelfUpdateSupported" -> result.success(SelfUpdate.isSupported(this))
                    "installerPackage" -> result.success(SelfUpdate.installerPackage(this))
                    else -> result.notImplemented()
                }
            }
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "backgroundUpdateCheckMain")
            )
            Log.i(TAG, "Update check started")
            handler.postDelayed({ finish() }, TIMEOUT_MS)
            true
        } catch (e: Exception) {
            Log.e(TAG, "Headless update check failed to start: ${e.message}")
            cleanup()
            false
        }
    }

    private fun finish() {
        val p = params ?: return
        params = null
        handler.removeCallbacksAndMessages(null)
        cleanup()
        jobFinished(p, false)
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
        return true // try again later
    }
}
