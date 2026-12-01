import 'dart:isolate';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'hijri_date_service.dart';
import 'prayer_times_api_service.dart';
import 'prayer_times_cache_service.dart';

/// Builds the multi-day prayer cache (`cached_prayer_times_by_date`) that the
/// native alarms, live notification and widget read. Used by the app (on a
/// background isolate) and by the headless background refresh, so both
/// produce identical data from the same settings.

/// [computePrayerTimesByDate] on a background isolate (keeps the UI thread
/// free). Top-level so the closure captures only sendable primitives.
Future<Map<String, Map<String, dynamic>>> computePrayerTimesByDateInBackground({
  required double lat,
  required double lng,
  required CalculationMethodId method,
  required MadhabId madhab,
  required double elevation,
  required DateTime startDay,
  required int days,
  int hijriOffsetDays = 0,
  HighLatitudeRuleSetting highLatitudeRule = HighLatitudeRuleSetting.auto,
  Map<String, int> adjustments = const {},
}) =>
    Isolate.run(() => computePrayerTimesByDate(
          lat: lat,
          lng: lng,
          method: method,
          madhab: madhab,
          elevation: elevation,
          startDay: startDay,
          days: days,
          hijriOffsetDays: hijriOffsetDays,
          highLatitudeRule: highLatitudeRule,
          adjustments: adjustments,
        ));

/// Compute [days] days of prayer times starting at [startDay] (calendar
/// date), keyed 'yyyy-MM-dd'. Each entry has display "HH:mm" strings plus
/// absolute instants (FajrMs…, NextFajrMs). Top-level so it can run in a
/// background isolate (it initializes its own timezone database).
Future<Map<String, Map<String, dynamic>>> computePrayerTimesByDate({
  required double lat,
  required double lng,
  required CalculationMethodId method,
  required MadhabId madhab,
  required double elevation,
  required DateTime startDay,
  required int days,
  int hijriOffsetDays = 0,
  HighLatitudeRuleSetting highLatitudeRule = HighLatitudeRuleSetting.auto,
  Map<String, int> adjustments = const {},
}) async {
  tz_data.initializeTimeZones();
  final service = PrayerTimesApiService();
  final dateFormat = DateFormat('yyyy-MM-dd', 'en_US');
  final byDate = <String, Map<String, dynamic>>{};
  for (int i = 0; i < days; i++) {
    final date = DateTime(startDay.year, startDay.month, startDay.day + i);
    final response = await service.fetchPrayerTimesByCoordinates(
      latitude: lat,
      longitude: lng,
      method: method,
      madhab: madhab,
      date: date,
      elevation: elevation,
      verbose: false,
      hijriOffsetDays: hijriOffsetDays,
      highLatitudeRule: highLatitudeRule,
      adjustments: PrayerTimeAdjustments(adjustments),
    );
    byDate[dateFormat.format(date)] = response.timings.toJsonMap()
      ..remove('Imsak')
      ..remove('Midnight');
  }
  return byDate;
}

/// Days the cache covers ahead of today (plus yesterday).
const int prayerCacheDaysAhead = 180;

/// Recompute the multi-day cache (and Hijri cache) from the SAVED location
/// and calculation settings, without any UI. Used by the native background
/// job when the app hasn't been opened for a long time. Returns false when
/// there is nothing to compute (no saved location) or it failed.
Future<bool> refreshPrayerCacheFromSavedSettings({DateTime? now}) async {
  try {
    final stampBefore = await _settingsStamp();
    final cache = PrayerTimesCacheService();
    final state = await cache.loadAppState();
    if (state == null) return false;
    final elevationOn = await cache.loadElevationCorrection();
    final today = now ?? DateTime.now();
    final byDate = await computePrayerTimesByDate(
      lat: state.latitude,
      lng: state.longitude,
      method: state.method,
      madhab: state.madhab,
      elevation: elevationOn ? state.elevation : 0,
      startDay: DateTime(today.year, today.month, today.day - 1),
      days: prayerCacheDaysAhead + 1,
      hijriOffsetDays: await HijriDateService().getHijriOffset(),
      highLatitudeRule: await cache.loadHighLatitudeRule(),
      adjustments: (await cache.loadAdjustments()).minutes,
    );
    // The app may have been opened meanwhile (new city, method…) and already
    // written a fresh cache: never overwrite it with the old settings.
    if (await _settingsStamp() != stampBefore) {
      debugPrint('[PrayerCacheBuilder] Settings changed during refresh - skipped');
      return false;
    }
    await cache.savePrayerTimesByDate(byDate);

    // Keep the single-day "today" entry current too
    final todayKey = DateFormat('yyyy-MM-dd', 'en_US').format(today);
    final todayTimings = byDate[todayKey];
    if (todayTimings != null && state.prayerTimes != null) {
      await cache.updatePrayerTimes(
        prayerTimes: AlAdhanResponse(
          timings: AlAdhanTimings.fromJson(todayTimings),
          meta: state.prayerTimes!.meta,
          dateReadable: DateFormat('dd MMM yyyy', 'en_US').format(today),
        ),
        prayerTimesDate: todayKey,
      );
    }
    await HijriDateService().cacheUpcomingDays();
    return true;
  } catch (e) {
    debugPrint('[PrayerCacheBuilder] Background refresh failed: $e');
    return false;
  }
}

/// Everything the cache depends on, re-read from disk (the app runs in
/// another engine, so the in-memory copy may be stale).
Future<String> _settingsStamp() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  const keys = [
    'cached_updated_at', 'cached_lat', 'cached_lng', 'cached_elevation',
    'cached_method_id', 'cached_madhab_id', 'high_latitude_rule',
    'prayer_adjustments', 'hijri_offset', 'elevation_correction_enabled',
  ];
  return keys.map((k) => '${prefs.get(k)}').join('|');
}
