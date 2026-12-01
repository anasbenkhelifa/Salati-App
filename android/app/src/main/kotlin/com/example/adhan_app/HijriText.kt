package com.example.adhan_app

import android.content.Context
import android.icu.util.IslamicCalendar
import android.icu.util.ULocale
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale

/**
 * Today's Hijri date for native surfaces (live notification title, widget).
 *
 * Source order:
 *  1. `flutter.hijri_by_date` — Flutter's offset-adjusted cache (same
 *     numbers the app shows);
 *  2. legacy per-day `flutter.hijri_date_YYYY-MM-DD` keys (older app versions);
 *  3. ICU's Umm al-Qura calendar + the user's Hijri offset — always correct to
 *     the same table, instead of the old fabricated "Rajab" fallback.
 */
object HijriText {
    private val monthsAr = arrayOf(
        "محرم", "صفر", "ربيع الأول", "ربيع الآخر",
        "جمادى الأولى", "جمادى الآخرة", "رجب", "شعبان",
        "رمضان", "شوال", "ذو القعدة", "ذو الحجة"
    )
    private val monthsEn = arrayOf(
        "Muharram", "Safar", "Rabi' al-Awwal", "Rabi' al-Thani",
        "Jumada al-Awwal", "Jumada al-Thani", "Rajab", "Sha'ban",
        "Ramadan", "Shawwal", "Dhu al-Qi'dah", "Dhu al-Hijjah"
    )

    data class Parts(val day: Int, val month: Int, val year: Int, val monthNameAr: String, val monthNameEn: String)

    fun today(context: Context): Parts {
        val prefs = NativePrefs.flutter(context)
        // Optional: the Islamic day begins at Maghrib (same rule as the app)
        var dayShift = 0
        if (prefs.getBoolean("flutter.hijri_maghrib_rollover", false)) {
            val maghrib = AdhanAlarmScheduler.getPrayerDay(context, Calendar.getInstance())?.epochs?.get(3)
            if (maghrib != null && System.currentTimeMillis() >= maghrib) dayShift = 1
        }
        val dayCal = Calendar.getInstance().apply { add(Calendar.DAY_OF_MONTH, dayShift) }
        val key = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(dayCal.time)

        fun parse(json: JSONObject?): Parts? {
            if (json == null) return null
            val d = json.optInt("day", 0)
            val m = json.optInt("month", 0)
            val y = json.optInt("year", 0)
            if (d <= 0 || m !in 1..12 || y <= 0) return null
            // Month names from our own lists (the app's hijriMonthN strings),
            // not the cached monthNameAr/En: those come from the Hijri
            // package ("جمادى الثاني", "Jumada Al-Thani") and differed from
            // what the app shows.
            return Parts(d, m, y, monthsAr[m - 1], monthsEn[m - 1])
        }

        try {
            prefs.getString("flutter.hijri_by_date", null)?.let { all ->
                parse(JSONObject(all).optJSONObject(key))?.let { return it }
            }
            prefs.getString("flutter.hijri_date_$key", null)?.let { one ->
                parse(JSONObject(one))?.let { return it }
            }
        } catch (_: Exception) {
        }

        // ICU fallback (API 24+), honouring the user's day offset
        val offset = try { prefs.getLong("flutter.hijri_offset", 0L).toInt() } catch (_: Exception) { 0 }
        val greg = Calendar.getInstance().apply { add(Calendar.DAY_OF_MONTH, offset + dayShift) }
        val ic = IslamicCalendar(ULocale("en@calendar=islamic-umalqura"))
        ic.calculationType = IslamicCalendar.CalculationType.ISLAMIC_UMALQURA
        ic.timeInMillis = greg.timeInMillis
        val m = ic.get(IslamicCalendar.MONTH) + 1
        return Parts(ic.get(IslamicCalendar.DAY_OF_MONTH), m, ic.get(IslamicCalendar.YEAR), monthsAr[m - 1], monthsEn[m - 1])
    }

    /** Display string: Arabic "3 رجب 1447" (with RLM marks) or "3 Rajab 1447 AH". */
    fun format(parts: Parts, isArabic: Boolean): String =
        if (isArabic) "‏${parts.day} ${parts.monthNameAr} ${parts.year}‏"
        else "${parts.day} ${parts.monthNameEn} ${parts.year} AH"
}
