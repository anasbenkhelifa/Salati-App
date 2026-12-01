import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:adhan_app/data/services/prayer_cache_builder.dart';
import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:adhan_app/data/services/prayer_times_cache_service.dart';

/// The headless refresh (run by the native background job) must rebuild the
/// cache from saved settings exactly like the app does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => tz_data.initializeTimeZones());

  test('returns false with no saved location', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await refreshPrayerCacheFromSavedSettings(), isFalse);
  });

  test('rebuilds 181 days from saved settings, honouring options', () async {
    SharedPreferences.setMockInitialValues({
      'cached_lat': 36.75,
      'cached_lng': 3.06,
      'cached_method_id': CalculationMethodId.algeria.id,
      'cached_madhab_id': MadhabId.shafi.id,
      'prayer_adjustments': jsonEncode({'fajr': 3}),
    });
    final now = DateTime(2026, 3, 10, 9);
    expect(await refreshPrayerCacheFromSavedSettings(now: now), isTrue);

    final byDate = await PrayerTimesCacheService().loadPrayerTimesByDate();
    expect(byDate, isNotNull);
    expect(byDate!.length, prayerCacheDaysAhead + 1);
    expect(byDate.containsKey('2026-03-09'), isTrue); // yesterday
    expect(byDate['2026-03-10']!.hasInstants, isTrue);

    // Same numbers as a direct calculation with the same options
    final direct = await PrayerTimesApiService().fetchPrayerTimesByCoordinates(
      latitude: 36.75,
      longitude: 3.06,
      method: CalculationMethodId.algeria,
      madhab: MadhabId.shafi,
      date: DateTime(2026, 3, 10),
      adjustments: const PrayerTimeAdjustments({'fajr': 3}),
      verbose: false,
    );
    expect(byDate['2026-03-10']!.fajrMs, direct.timings.fajrMs);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('hijri_by_date'), isNotNull);
  });
}
