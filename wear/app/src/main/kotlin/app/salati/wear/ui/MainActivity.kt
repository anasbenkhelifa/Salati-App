package app.salati.wear.ui

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import app.salati.wear.data.LocationUpdater
import app.salati.wear.data.WearSettings

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent { SalatiWearApp() }
    }

    override fun onResume() {
        super.onResume()
        // Quietly refresh an old fix when allowed; the times update if it moved.
        val location = WearSettings(this).location
        if (location == null || System.currentTimeMillis() - location.fixTimeMillis > STALE_LOCATION_MS) {
            LocationUpdater.refresh(this) { }
        }
    }

    private companion object {
        const val STALE_LOCATION_MS = 3L * 60 * 60 * 1000
    }
}
