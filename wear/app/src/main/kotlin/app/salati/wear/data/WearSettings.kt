package app.salati.wear.data

import android.content.Context
import android.content.SharedPreferences
import app.salati.wear.calc.CalculationConfig
import app.salati.wear.calc.CalculationMethodId
import app.salati.wear.calc.Madhab

/** Last good location fix (kept as the manual fallback when no new fix comes). */
data class SavedLocation(val latitude: Double, val longitude: Double, val fixTimeMillis: Long)

/**
 * Watch settings, persisted in SharedPreferences. The watch app is
 * standalone: these are independent of the phone app's settings.
 */
class WearSettings(context: Context) {
    private val prefs: SharedPreferences =
        context.applicationContext.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    var location: SavedLocation?
        get() {
            if (!prefs.contains(KEY_LAT) || !prefs.contains(KEY_LON)) return null
            return SavedLocation(
                latitude = Double.fromBits(prefs.getLong(KEY_LAT, 0L)),
                longitude = Double.fromBits(prefs.getLong(KEY_LON, 0L)),
                fixTimeMillis = prefs.getLong(KEY_FIX_TIME, 0L),
            )
        }
        set(value) {
            val e = prefs.edit()
            if (value == null) {
                e.remove(KEY_LAT).remove(KEY_LON).remove(KEY_FIX_TIME)
            } else {
                e.putLong(KEY_LAT, value.latitude.toRawBits())
                    .putLong(KEY_LON, value.longitude.toRawBits())
                    .putLong(KEY_FIX_TIME, value.fixTimeMillis)
            }
            e.apply()
        }

    var method: CalculationMethodId
        get() = CalculationMethodId.fromId(prefs.getInt(KEY_METHOD, CalculationMethodId.DEFAULT.id))
            ?: CalculationMethodId.DEFAULT
        set(value) = prefs.edit().putInt(KEY_METHOD, value.id).apply()

    var madhab: Madhab
        get() = Madhab.fromId(prefs.getInt(KEY_MADHAB, Madhab.SHAFI.id))
        set(value) = prefs.edit().putInt(KEY_MADHAB, value.id).apply()

    /** Notification at each prayer time. Off by default: the phone already notifies. */
    var alertsEnabled: Boolean
        get() = prefs.getBoolean(KEY_ALERTS, false)
        set(value) = prefs.edit().putBoolean(KEY_ALERTS, value).apply()

    /** Null until a location is known. */
    fun config(): CalculationConfig? {
        val loc = location ?: return null
        return CalculationConfig(loc.latitude, loc.longitude, method, madhab)
    }

    /** Calls [onChange] (main thread) after any setting changes; returns the unregister action. */
    fun observe(onChange: () -> Unit): () -> Unit {
        val listener = SharedPreferences.OnSharedPreferenceChangeListener { _, _ -> onChange() }
        prefs.registerOnSharedPreferenceChangeListener(listener) // held weakly by prefs
        return { prefs.unregisterOnSharedPreferenceChangeListener(listener) }
    }

    private companion object {
        const val FILE = "salati_wear"
        const val KEY_LAT = "latitude_bits"
        const val KEY_LON = "longitude_bits"
        const val KEY_FIX_TIME = "location_time_ms"
        const val KEY_METHOD = "calculation_method"
        const val KEY_MADHAB = "madhab"
        const val KEY_ALERTS = "prayer_alerts"
    }
}
