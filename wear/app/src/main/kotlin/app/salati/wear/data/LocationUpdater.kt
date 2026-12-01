package app.salati.wear.data

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import androidx.core.content.ContextCompat
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource

/**
 * One-shot coarse location through the fused provider. On Wear OS it uses the
 * watch's own sensors or, when the watch has no GPS, the paired phone's
 * location. A failed request keeps the last good coordinates (the manual
 * fallback): prayer times only need ~10 km accuracy.
 */
object LocationUpdater {

    enum class Result { UPDATED, NO_FIX, NO_PERMISSION }

    fun hasPermission(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    /** Requests a fresh fix (falls back to the provider's last known one). [onResult] runs on the main thread. */
    @SuppressLint("MissingPermission") // checked by hasPermission()
    fun refresh(context: Context, onResult: (Result) -> Unit) {
        val app = context.applicationContext
        if (!hasPermission(app)) {
            onResult(Result.NO_PERMISSION)
            return
        }
        val client = LocationServices.getFusedLocationProviderClient(app)

        fun useLastKnown() {
            client.lastLocation
                .addOnSuccessListener { last: Location? -> onResult(save(app, last)) }
                .addOnFailureListener { onResult(Result.NO_FIX) }
        }

        client.getCurrentLocation(Priority.PRIORITY_BALANCED_POWER_ACCURACY, CancellationTokenSource().token)
            .addOnSuccessListener { current: Location? ->
                if (current != null) onResult(save(app, current)) else useLastKnown()
            }
            .addOnFailureListener { useLastKnown() }
    }

    private fun save(context: Context, location: Location?): Result {
        if (location == null) return Result.NO_FIX
        val settings = WearSettings(context)
        val previous = settings.location
        settings.location = SavedLocation(location.latitude, location.longitude, location.time)
        // Only a move of more than ~1 km changes the times; skip needless refreshes.
        if (previous == null || distanceKm(previous, location) > 1.0) WearRefresh.all(context)
        return Result.UPDATED
    }

    private fun distanceKm(a: SavedLocation, b: Location): Double {
        val out = FloatArray(1)
        Location.distanceBetween(a.latitude, a.longitude, b.latitude, b.longitude, out)
        return out[0] / 1000.0
    }
}
