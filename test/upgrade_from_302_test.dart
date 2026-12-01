import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:adhan_app/data/services/prayer_times_cache_service.dart';
import 'package:adhan_app/data/services/timezone_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tzdata;

/// Users updating from 3.0.2 must keep their settings and get fresh times.
void main() {
  setUpAll(tzdata.initializeTimeZones);

  test('method ids saved by 3.0.2 map to the same methods', () {
    CalculationMethodId byId(int id) =>
        CalculationMethodId.values.firstWhere((m) => m.id == id);
    expect(byId(22), CalculationMethodId.morocco);
    expect(byId(23), CalculationMethodId.tunisia);
    expect(byId(14), CalculationMethodId.russia);
    // Every id is unique (they are persisted)
    final ids = CalculationMethodId.values.map((m) => m.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
  });

  test('schema v3 migration: 3.0.2 country carried over, old times cleared',
      () async {
    SharedPreferences.setMockInitialValues({
      'cache_schema_version': 2, // 3.0.2
      'cached_iso_country_code': 'dz', // 3.0.2's key
      'cached_prayer_times_json': '{}',
      'cached_prayer_times_by_date': '{}',
      'cached_prayer_times_date': '2026-11-30',
    });
    await PrayerTimesCacheService().migrateIfNeeded();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('cached_iso_country'), 'DZ');
    expect(prefs.getString('cached_prayer_times_json'), isNull);
    expect(prefs.getString('cached_prayer_times_by_date'), isNull);
    expect(prefs.getInt('cache_schema_version'), 3);
  });

  test('fresh install is only stamped', () async {
    SharedPreferences.setMockInitialValues({});
    await PrayerTimesCacheService().migrateIfNeeded();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('cache_schema_version'), 3);
  });

  test('northern Algeria resolves to Africa/Algiers, with or without ISO', () {
    // Algiers: the polygon lookup alone says Europe/Madrid (EU DST)
    expect(PrayerTimesApiService.timezoneNameFor(36.7538, 3.0588),
        'Africa/Algiers');
    expect(
        PrayerTimesApiService.timezoneNameFor(36.7538, 3.0588,
            isoCountryCode: 'DZ'),
        'Africa/Algiers');
    expect(TimezoneResolver.resolve(40.4168, -3.7038), 'Europe/Madrid');
  });
}
