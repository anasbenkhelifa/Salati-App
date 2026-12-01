package app.salati.wear.data

import android.content.ComponentName
import android.content.Context
import android.util.Log
import androidx.wear.tiles.TileService
import androidx.wear.watchface.complications.datasource.ComplicationDataSourceUpdateRequester
import app.salati.wear.alerts.PrayerAlerts
import app.salati.wear.complication.PrayerComplicationService
import app.salati.wear.tile.PrayerTileService

/**
 * Called whenever something that affects the times changes (location,
 * method, Asr school, timezone/clock, reboot): pushes fresh data to the
 * complication and the tile and re-arms the optional alert.
 */
object WearRefresh {
    fun all(context: Context) {
        val app = context.applicationContext
        try {
            ComplicationDataSourceUpdateRequester
                .create(app, ComponentName(app, PrayerComplicationService::class.java))
                .requestUpdateAll()
        } catch (e: RuntimeException) {
            Log.w(TAG, "Complication update request failed", e)
        }
        try {
            TileService.getUpdater(app).requestUpdate(PrayerTileService::class.java)
        } catch (e: RuntimeException) {
            Log.w(TAG, "Tile update request failed", e)
        }
        PrayerAlerts.schedule(app)
    }

    private const val TAG = "SalatiWear"
}
