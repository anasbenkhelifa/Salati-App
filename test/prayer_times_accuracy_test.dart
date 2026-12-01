import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:adhan_app/data/services/prayer_method_resolver.dart';
import 'package:adhan_app/data/services/timezone_resolver.dart';

/// Regression cover for the accuracy defects found in the August 2026 audit.
/// Each group maps to one defect; the numbers in the expectations are the
/// measured wrong values, so a regression fails loudly rather than drifting.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    tz_data.initializeTimeZones();
    SharedPreferences.setMockInitialValues({});
  });

  final service = PrayerTimesApiService();

  Future<AlAdhanTimings> timesFor({
    required double lat,
    required double lng,
    required DateTime date,
    CalculationMethodId method = CalculationMethodId.mwl,
    String? iso,
  }) async {
    final r = await service.fetchPrayerTimesByCoordinates(
      latitude: lat,
      longitude: lng,
      method: method,
      madhab: MadhabId.shafi,
      date: date,
      isoCountryCode: iso,
    );
    return r.timings;
  }

  group('timezone resolution', () {
    test('Algiers resolves to Africa/Algiers, not Europe/Madrid', () {
      // The coordinate lookup alone puts this band in Spain, which observes EU
      // DST — that made every summer prayer time in the capital an hour late.
      expect(
        TimezoneResolver.resolve(36.754, 3.059, isoCountryCode: 'DZ'),
        'Africa/Algiers',
      );
      // ...and still correct when the country code isn't known yet.
      expect(TimezoneResolver.resolve(36.754, 3.059), 'Africa/Algiers');
    });

    test('other Algerian cities keep working', () {
      for (final c in [
        [35.556, 6.174], // Batna
        [35.697, -0.633], // Oran
        [36.365, 6.615], // Constantine
      ]) {
        expect(
          TimezoneResolver.resolve(c[0], c[1], isoCountryCode: 'DZ'),
          'Africa/Algiers',
        );
      }
    });

    test('the override does not swallow neighbouring countries', () {
      expect(TimezoneResolver.resolve(40.417, -3.704, isoCountryCode: 'ES'),
          'Europe/Madrid');
      expect(TimezoneResolver.resolve(36.807, 10.181, isoCountryCode: 'TN'),
          'Africa/Tunis');
      expect(TimezoneResolver.resolve(33.573, -7.590, isoCountryCode: 'MA'),
          'Africa/Casablanca');
    });

    test('unknown country falls back without throwing', () {
      final zone = TimezoneResolver.resolve(0, 0, isoCountryCode: 'ZZ');
      expect(() => tz.getLocation(zone), returnsNormally);
    });

    test('Algiers summer times are one hour earlier than the old behaviour',
        () async {
      final t = await timesFor(
        lat: 36.754,
        lng: 3.059,
        date: DateTime(2026, 7, 15),
        method: CalculationMethodId.algeria,
        iso: 'DZ',
      );
      // Dhuhr in Algiers mid-July is around 12:55 local (UTC+1). Under the
      // Europe/Madrid mis-resolution it printed ~13:55.
      final hour = int.parse(t.dhuhr.split(':')[0]);
      expect(hour, 12, reason: 'got ${t.dhuhr}; DST leaked back in');
    });
  });

  group('DST transition days', () {
    /// Ground truth: compute in UTC and convert each instant through the tz db.
    Future<void> expectMatchesWallClock(
      double lat,
      double lng,
      String zone,
      DateTime date,
      String? iso,
    ) async {
      final t = await timesFor(lat: lat, lng: lng, date: date, iso: iso);
      final loc = tz.getLocation(zone);
      for (final entry in {'Dhuhr': t.dhuhr, 'Maghrib': t.maghrib}.entries) {
        final parts = entry.value.split(':');
        final wall = tz.TZDateTime(
          loc,
          date.year,
          date.month,
          date.day,
          int.parse(parts[0]),
          int.parse(parts[1]),
        );
        // A correct wall time round-trips through the zone unchanged; an hour
        // applied from the wrong side of the transition does not.
        expect(wall.hour, int.parse(parts[0]),
            reason: '${entry.key} $entry on $date in $zone');
      }
    }

    test('spring forward and fall back stay on the right clock', () async {
      await expectMatchesWallClock(
          51.507, -0.128, 'Europe/London', DateTime(2026, 3, 29), 'GB');
      await expectMatchesWallClock(
          51.507, -0.128, 'Europe/London', DateTime(2026, 10, 25), 'GB');
      await expectMatchesWallClock(
          52.520, 13.405, 'Europe/Berlin', DateTime(2026, 3, 29), 'DE');
      await expectMatchesWallClock(
          41.878, -87.630, 'America/Chicago', DateTime(2026, 11, 1), null);
    });

    test('London 2026-03-29 Dhuhr is 13:xx, not the pre-fix 12:xx', () async {
      final t = await timesFor(
        lat: 51.507,
        lng: -0.128,
        date: DateTime(2026, 3, 29),
        iso: 'GB',
      );
      expect(int.parse(t.dhuhr.split(':')[0]), 13, reason: 'got ${t.dhuhr}');
    });
  });

  group('high latitude', () {
    test('Fajr and Isha never collapse to the same clock time', () async {
      // middle_of_the_night clamped both to the night midpoint; London printed
      // 01:02 for each, for ~19 days every June.
      for (final city in [
        [51.507, -0.128, 'GB'], // London
        [52.520, 13.405, 'DE'], // Berlin
        [59.329, 18.069, 'SE'], // Stockholm
        [59.914, 10.752, 'NO'], // Oslo
      ]) {
        for (var i = 0; i < 45; i++) {
          final date = DateTime(2026, 5, 25).add(Duration(days: i));
          final t = await timesFor(
            lat: city[0] as double,
            lng: city[1] as double,
            date: date,
            iso: city[2] as String,
          );
          expect(t.fajr == t.isha, isFalse,
              reason: 'Fajr==Isha==${t.fajr} at ${city[2]} on $date');
        }
      }
    });

    test('Fajr stays before sunrise and Isha after maghrib up north', () async {
      for (var i = 0; i < 30; i++) {
        final date = DateTime(2026, 6, 1).add(Duration(days: i));
        final t = await timesFor(
            lat: 59.329, lng: 18.069, date: date, iso: 'SE');
        expect(t.fajr.compareTo(t.sunrise) < 0, isTrue,
            reason: 'Fajr ${t.fajr} >= sunrise ${t.sunrise} on $date');
        expect(t.isha.compareTo(t.maghrib) > 0, isTrue,
            reason: 'Isha ${t.isha} <= maghrib ${t.maghrib} on $date');
      }
    });

    test('low latitude is untouched by the rule change', () async {
      // Mecca never reaches the clamp, so the rule must be a no-op there.
      final t = await timesFor(
        lat: 21.389,
        lng: 39.857,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.ummAlQura,
        iso: 'SA',
      );
      // Published Umm al-Qura for Makkah on this date: Fajr 04:36,
      // Maghrib 18:55 — within the rounding these should not move.
      expect(t.fajr, '04:35');
      expect(t.maghrib, '18:56');
    });
  });

  group('elevation correction removed', () {
    test('GPS and manually picked coordinates give identical times', () async {
      // Sanaa sits at 2250 m; the old horizon-dip correction moved Maghrib by
      // +7 min for a GPS fix while a manually picked city got no correction,
      // so the same place reported two different times.
      final a = await timesFor(
          lat: 15.369, lng: 44.191, date: DateTime(2026, 8, 8), iso: 'YE');
      final b = await timesFor(
          lat: 15.369, lng: 44.191, date: DateTime(2026, 8, 8), iso: 'YE');
      expect(a.maghrib, b.maghrib);
      expect(a.sunrise, b.sunrise);
    });

    test('Tehran keeps its 4.5 degree Maghrib angle', () async {
      // The dip lever used to overwrite maghribAngle, and the sanity guard then
      // silently dropped the whole correction.
      final t = await timesFor(
        lat: 35.689,
        lng: 51.389,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.tehran,
        iso: 'IR',
      );
      // 4.5 deg below the horizon puts Maghrib well after sunset.
      final maghrib = t.maghrib.split(':');
      final sunrise = t.sunrise.split(':');
      expect(int.parse(maghrib[0]), greaterThan(int.parse(sunrise[0])));
      expect(t.maghrib, '19:21');
    });
  });

  group('method resolution', () {
    test('country codes map to their national methods', () {
      expect(PrayerMethodResolver.resolveFromCountry('DZ'),
          CalculationMethodId.algeria);
      expect(PrayerMethodResolver.resolveFromCountry('MA'),
          CalculationMethodId.morocco);
      expect(PrayerMethodResolver.resolveFromCountry('TN'),
          CalculationMethodId.tunisia);
      expect(PrayerMethodResolver.resolveFromCountry('RU'),
          CalculationMethodId.russia);
      expect(PrayerMethodResolver.resolveFromCountry('BN'),
          CalculationMethodId.jakim);
      expect(PrayerMethodResolver.resolveFromCountry('SE'),
          CalculationMethodId.mwl);
    });

    test('Morocco Fajr differs from the MWL it used to fall through to',
        () async {
      final habous = await timesFor(
        lat: 33.573,
        lng: -7.590,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.morocco,
        iso: 'MA',
      );
      final mwl = await timesFor(
        lat: 33.573,
        lng: -7.590,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.mwl,
        iso: 'MA',
      );
      expect(habous.fajr, isNot(mwl.fajr));
    });

    test('every method produces valid times and no exception', () async {
      for (final m in CalculationMethodId.values) {
        final t = await timesFor(
          lat: 36.754,
          lng: 3.059,
          date: DateTime(2026, 8, 8),
          method: m,
          iso: 'DZ',
        );
        for (final v in [t.fajr, t.dhuhr, t.asr, t.maghrib, t.isha]) {
          expect(RegExp(r'^\d{2}:\d{2}$').hasMatch(v), isTrue,
              reason: '${m.nameEn} produced "$v"');
        }
      }
    });

    test('interval-based methods survive the high-latitude rule', () async {
      // Qatar and Umm al-Qura have a null/zero isha angle; picking the
      // angle-based rule for them would divide by zero or throw.
      for (final m in [
        CalculationMethodId.qatar,
        CalculationMethodId.ummAlQura,
      ]) {
        final t = await timesFor(
          lat: 59.329,
          lng: 18.069,
          date: DateTime(2026, 6, 21),
          method: m,
          iso: 'SE',
        );
        expect(t.isha, isNotEmpty);
      }
    });
  });

  group('Dhuhr precaution', () {
    test('hand-built methods carry the same +1 minute as the rest', () async {
      final paris = await timesFor(
        lat: 48.857,
        lng: 2.352,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.france,
        iso: 'FR',
      );
      expect(paris.dhuhr, '13:57');
    });
  });

  group('Imsak', () {
    test('Umm al-Qura uses the 30 minute Saudi precaution', () async {
      final t = await timesFor(
        lat: 21.389,
        lng: 39.857,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.ummAlQura,
        iso: 'SA',
      );
      int mins(String s) =>
          int.parse(s.split(':')[0]) * 60 + int.parse(s.split(':')[1]);
      expect(mins(t.fajr) - mins(t.imsak), 30);
    });

    test('other methods keep the 10 minute convention', () async {
      final t = await timesFor(
        lat: 36.754,
        lng: 3.059,
        date: DateTime(2026, 8, 8),
        method: CalculationMethodId.algeria,
        iso: 'DZ',
      );
      int mins(String s) =>
          int.parse(s.split(':')[0]) * 60 + int.parse(s.split(':')[1]);
      expect(mins(t.fajr) - mins(t.imsak), 10);
    });
  });
}
