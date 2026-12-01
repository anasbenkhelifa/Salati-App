import 'package:flutter_test/flutter_test.dart';
import 'package:adhan/adhan.dart';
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

  // Exact UTC instants (Muslim World League), from a run with TZ=UTC where
  // the library's device-clock rounding can't go wrong. Under a DST device
  // timezone (New York, Paris, Sydney, Lord Howe, Anchorage…) each of these
  // used to come out one hour (or 30 min) off: a time inside the repeated
  // autumn hour, one rounding over its end (01:59:40 → "02:00"), and polar
  // latitudes on their fallback. A 2026 sweep of every 4° x 15° grid point
  // around all transitions matched UTC exactly under seven timezones.
  final golden = <(double, double, DateTime, List<int>)>[
    (-88, -150, DateTime(2026, 10, 24), [1792840980000, 1792849680000, 1792878300000, 1792892820000, 1792906980000, 1792915140000]),
    (-72, 0, DateTime(2026, 10, 25), [1792890000000, 1792896240000, 1792928700000, 1792943520000, 1792961280000, 1792967220000]),
    (-68, 150, DateTime(2026, 11, 1), [1793458980000, 1793465760000, 1793497500000, 1793512800000, 1793529300000, 1793535720000]),
    (-16, 45, DateTime(2026, 4, 4), [1775267700000, 1775271960000, 1775293440000, 1775305440000, 1775314800000, 1775318820000]),
    (-12, 120, DateTime(2026, 11, 1), [1793477640000, 1793482080000, 1793504700000, 1793515980000, 1793527200000, 1793531340000]),
    (0, -150, DateTime(2026, 4, 4), [1775314260000, 1775318400000, 1775340240000, 1775351520000, 1775361960000, 1775365860000]),
    (48, -15, DateTime(2026, 11, 1), [1793512800000, 1793519100000, 1793537100000, 1793546100000, 1793554920000, 1793560860000]),
    (60, -75, DateTime(2026, 11, 1), [1793527200000, 1793535780000, 1793551500000, 1793557860000, 1793567040000, 1793575080000]),
  ];

  for (final (lat, lng, day, expected) in golden) {
    test('exact instants at $lat,$lng on ${day.month}/${day.day}', () {
      final u = PrayerTimesApiService.computeUtc(
          lat, lng, day, CalculationMethod.muslim_world_league.getParameters());
      expect(
        [u.fajr, u.sunrise, u.dhuhr, u.asr, u.maghrib, u.isha]
            .map((t) => t.millisecondsSinceEpoch)
            .toList(),
        expected,
      );
    });
  }
}
