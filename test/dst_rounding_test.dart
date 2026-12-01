import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

/// The adhan package rounds times on the device clock; a prayer inside the
/// device's repeated autumn DST hour used to come out one hour off (phone in
/// New York, location Algiers: sunrise 06:11 instead of 07:11 on 2026-11-01).
/// Meaningful under a DST device timezone, so also run with
/// `TZ=America/New_York flutter test test/dst_rounding_test.dart`.
void main() {
  setUpAll(tz_data.initializeTimeZones);

  final service = PrayerTimesApiService();

  Future<List<int>> utcMinutesOfDay(double lat, double lng, DateTime d) async {
    final r = await service.fetchPrayerTimesByCoordinates(
      latitude: lat,
      longitude: lng,
      method: CalculationMethodId.values.first,
      madhab: MadhabId.shafi,
      date: d,
      verbose: false,
    );
    final t = r.timings;
    return [t.fajrMs, t.sunriseMs, t.dhuhrMs, t.asrMs, t.maghribMs, t.ishaMs]
        .map((ms) {
      final u = DateTime.fromMillisecondsSinceEpoch(ms!, isUtc: true);
      return u.hour * 60 + u.minute;
    }).toList();
  }

  // Locations whose prayers cross 05:00–07:00 UTC (New York's repeated hour)
  // or 00:00–02:00 UTC (Europe's), around both autumn transitions.
  final cases = <(String, double, double, DateTime)>[
    ('Algiers', 36.7538, 3.0588, DateTime(2026, 11, 1)),
    ('Riyadh', 24.7136, 46.6753, DateTime(2026, 11, 1)),
    ('Jakarta', -6.2088, 106.8456, DateTime(2026, 10, 25)),
    ('Karachi', 24.8607, 67.0011, DateTime(2026, 10, 25)),
  ];

  for (final (name, lat, lng, day) in cases) {
    test('$name: no hour jump around ${day.toIso8601String().substring(0, 10)}',
        () async {
      List<int>? prev;
      for (var o = -2; o <= 2; o++) {
        final d = DateTime(day.year, day.month, day.day + o);
        final cur = await utcMinutesOfDay(lat, lng, d);
        if (prev != null) {
          for (var i = 0; i < cur.length; i++) {
            final diff = ((cur[i] - prev[i] + 720) % 1440 - 720).abs();
            expect(diff, lessThan(10), reason: '$name $d prayer $i');
          }
        }
        prev = cur;
      }
    });
  }
}
