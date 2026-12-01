import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:intl/intl.dart';
import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:adhan_app/data/services/prayer_schedule.dart';
import 'package:adhan_app/data/services/prayer_method_resolver.dart';
import 'package:adhan_app/domain/providers/prayer_times_api_provider.dart'
    show computePrayerTimesByDateInBackground;

/// Regression tests for the critical calculation bugs: DST-day offsets,
/// high-latitude Isha/Fajr collapse, polar crashes, renamed timezones, and
/// the shared instant-based schedule.
void main() {
  setUpAll(() => tz_data.initializeTimeZones());

  final service = PrayerTimesApiService();

  Future<AlAdhanResponse> calc(
    double lat,
    double lng,
    DateTime date, {
    CalculationMethodId method = CalculationMethodId.mwl,
  }) =>
      service.fetchPrayerTimesByCoordinates(
        latitude: lat,
        longitude: lng,
        method: method,
        madhab: MadhabId.shafi,
        date: date,
      );

  List<int> instants(AlAdhanTimings t) =>
      [t.fajrMs!, t.sunriseMs!, t.dhuhrMs!, t.asrMs!, t.maghribMs!, t.ishaMs!];

  void expectStrictlyOrdered(AlAdhanTimings t) {
    final xs = instants(t);
    for (var i = 1; i < xs.length; i++) {
      expect(xs[i], greaterThan(xs[i - 1]),
          reason: 'prayer $i must come after prayer ${i - 1}');
    }
    expect(t.nextFajrMs, greaterThan(t.ishaMs!));
  }

  group('DST-change days (labels use the offset in force at each prayer)', () {
    const parisLat = 48.8566, parisLng = 2.3522;
    String wall(int ms) => DateFormat('HH:mm', 'en_US').format(tz.TZDateTime.from(
        DateTime.fromMillisecondsSinceEpoch(ms), tz.getLocation('Europe/Paris')));

    test('Paris, autumn change (2026-10-25): Dhuhr in winter time', () async {
      final r = await calc(parisLat, parisLng, DateTime(2026, 10, 25));
      // Solar noon in Paris on 25 Oct is ≈ 12:35 CET (would be 13:35 if the
      // pre-change CEST offset were wrongly applied to the whole day).
      expect(r.timings.dhuhr.startsWith('12:'), isTrue, reason: r.timings.dhuhr);
      expect(r.timings.dhuhr, wall(r.timings.dhuhrMs!));
      expect(r.timings.maghrib, wall(r.timings.maghribMs!));
    });

    test('Paris, spring change (2026-03-29): Dhuhr in summer time', () async {
      final r = await calc(parisLat, parisLng, DateTime(2026, 3, 29));
      // ≈ 13:56 CEST (12:56 if the pre-change CET offset were used)
      expect(r.timings.dhuhr.startsWith('13:'), isTrue, reason: r.timings.dhuhr);
      expect(r.timings.fajr, wall(r.timings.fajrMs!));
    });

    test('day before and after the change are both consistent', () async {
      for (final d in [DateTime(2026, 10, 24), DateTime(2026, 10, 26)]) {
        final r = await calc(parisLat, parisLng, d);
        expect(r.timings.dhuhr, wall(r.timings.dhuhrMs!));
      }
    });
  });

  group('high latitudes', () {
    test('London at the summer solstice: Isha ≠ Fajr, strictly ordered',
        () async {
      final r = await calc(51.5074, -0.1278, DateTime(2026, 6, 21));
      expect(r.timings.isha, isNot(r.timings.fajr));
      expectStrictlyOrdered(r.timings);
    });

    test('Edmonton (ISNA) at the solstice stays ordered', () async {
      final r = await calc(53.5461, -113.4938, DateTime(2026, 6, 21),
          method: CalculationMethodId.isna);
      expectStrictlyOrdered(r.timings);
    });

    test('Umm al-Qura (interval Isha) at high latitude does not throw',
        () async {
      final r = await calc(59.33, 18.07, DateTime(2026, 6, 21),
          method: CalculationMethodId.ummAlQura);
      expectStrictlyOrdered(r.timings);
    });
  });

  group('polar regions (no sunrise/sunset)', () {
    for (final date in [DateTime(2026, 6, 21), DateTime(2026, 12, 21)]) {
      test('Tromsø on ${DateFormat('yyyy-MM-dd').format(date)} computes',
          () async {
        final r = await calc(69.6492, 18.9553, date);
        expectStrictlyOrdered(r.timings);
      });
    }
    test('Longyearbyen (78°N) computes', () async {
      final r = await calc(78.2232, 15.6267, DateTime(2026, 6, 21));
      expectStrictlyOrdered(r.timings);
    });
  });

  group('timezone resolution', () {
    test('Kyiv (renamed zone "Europe/Kiev") computes', () async {
      final r = await calc(50.4501, 30.5234, DateTime(2026, 6, 21));
      expectStrictlyOrdered(r.timings);
      // Solar noon ≈ 10:00 UTC → 13:00 EEST (UTC+3)
      expect(r.timings.dhuhr.startsWith('13:'), isTrue, reason: r.timings.dhuhr);
      expect(r.meta.timezone, anyOf('Europe/Kiev', 'Europe/Kyiv'));
    });

    test('every looked-up zone from a world grid resolves', () {
      final unresolved = <String>{};
      for (var lat = -60.0; lat <= 75; lat += 7.5) {
        for (var lng = -175.0; lng <= 180; lng += 7.5) {
          final name = PrayerTimesApiService.timezoneNameFor(lat, lng);
          if (PrayerTimesApiService.locationFor(name) == null) {
            unresolved.add(name);
          }
        }
      }
      expect(unresolved, isEmpty);
    });
  });

  group('PrayerSchedule', () {
    test('uses instants: after Isha the next prayer is tomorrow\'s Fajr',
        () async {
      final r = await calc(21.4225, 39.8262, DateTime(2026, 6, 15));
      final s = PrayerSchedule.fromTimings(r.timings)!;
      final afterIsha = s.times[4].add(const Duration(minutes: 5));
      final next = s.next(afterIsha);
      expect(next.index, PrayerSchedule.fajr);
      expect(next.time.millisecondsSinceEpoch, r.timings.nextFajrMs);
      expect(s.previous(afterIsha).index, PrayerSchedule.isha);
    });

    test('Isha after midnight is still "next" late in the evening', () async {
      final r = await calc(51.5074, -0.1278, DateTime(2026, 6, 21));
      final s = PrayerSchedule.fromTimings(r.timings)!;
      final afterMaghrib = s.times[3].add(const Duration(minutes: 10));
      expect(s.next(afterMaghrib).index, PrayerSchedule.isha);
    });

    test('legacy HH:mm caches roll an after-midnight Isha to the next day', () {
      final t = AlAdhanTimings(
        fajr: '02:40', sunrise: '04:43', dhuhr: '13:03', asr: '17:25',
        maghrib: '21:22', isha: '00:35', imsak: '', midnight: '',
      );
      final s = PrayerSchedule.fromTimings(t, baseDate: DateTime(2026, 6, 21))!;
      expect(s.times[4].isAfter(s.times[3]), isTrue);
      expect(s.times[4].day, 22);
      expect(s.next(DateTime(2026, 6, 21, 23)).index, PrayerSchedule.isha);
    });

    test('stale schedule still yields a future next prayer', () {
      final t = AlAdhanTimings(
        fajr: '05:00', sunrise: '06:30', dhuhr: '12:30', asr: '16:00',
        maghrib: '19:00', isha: '20:30', imsak: '', midnight: '',
      );
      final s = PrayerSchedule.fromTimings(t, baseDate: DateTime(2026, 6, 1))!;
      final now = DateTime(2026, 6, 4, 13);
      final next = s.next(now);
      expect(next.time.isAfter(now), isTrue);
      expect(next.index, PrayerSchedule.asr);
    });

    test('rejects corrupt timings', () {
      final t = AlAdhanTimings(
        fajr: 'xx', sunrise: '', dhuhr: '', asr: '', maghrib: '', isha: '',
        imsak: '', midnight: '',
      );
      expect(PrayerSchedule.fromTimings(t), isNull);
    });
  });

  test('instants survive the JSON roundtrip used by the native cache', () async {
    final r = await calc(36.75, 3.06, DateTime(2026, 6, 21));
    final back = AlAdhanTimings.fromJson(r.timings.toJsonMap());
    expect(back.fajrMs, r.timings.fajrMs);
    expect(back.ishaMs, r.timings.ishaMs);
    expect(back.nextFajrMs, r.timings.nextFajrMs);
    expect(back.hasInstants, isTrue);
  });

  test('notification strings are real UTF-8 (no mojibake)', () {
    final src =
        File('lib/data/services/notification_service.dart').readAsStringSync();
    expect(RegExp(r'Ø[\u0080-ÿ]|Ù[\u0080-ÿ]|Ã[\u0080-¿]|ðŸ')
        .hasMatch(src), isFalse);
    expect(src.contains('جمعة مباركة'), isTrue);
  });

  test('multi-day cache builds on a background isolate', () async {
    final byDate = await computePrayerTimesByDateInBackground(
      lat: 36.75,
      lng: 3.06,
      method: CalculationMethodId.algeria,
      madhab: MadhabId.shafi,
      elevation: 0,
      startDay: DateTime(2026, 3, 1),
      days: 40,
    );
    expect(byDate.length, 40);
    final first = AlAdhanTimings.fromJson(byDate['2026-03-01']!);
    expect(first.hasInstants, isTrue);
    expect(byDate['2026-04-09'], isNotNull);
  });

  group('country defaults', () {
    test('methods', () {
      expect(PrayerMethodResolver.resolveFromCountry('ma'),
          CalculationMethodId.morocco);
      expect(PrayerMethodResolver.resolveFromCountry('TN'),
          CalculationMethodId.tunisia);
      expect(PrayerMethodResolver.resolveFromCountry('AE'),
          CalculationMethodId.dubai);
      expect(PrayerMethodResolver.resolveFromCountry('KW'),
          CalculationMethodId.kuwait);
      expect(PrayerMethodResolver.resolveFromCountry('QA'),
          CalculationMethodId.qatar);
      expect(PrayerMethodResolver.resolveFromCountry('SA'),
          CalculationMethodId.ummAlQura);
      expect(PrayerMethodResolver.resolveFromCountry('DZ'),
          CalculationMethodId.algeria);
      expect(PrayerMethodResolver.resolveFromCountry(''),
          CalculationMethodId.mwl);
    });

    test('Asr school', () {
      expect(PrayerMethodResolver.resolveMadhab('PK'), MadhabId.hanafi);
      expect(PrayerMethodResolver.resolveMadhab('uz'), MadhabId.hanafi);
      expect(PrayerMethodResolver.resolveMadhab('DZ'), MadhabId.shafi);
      expect(PrayerMethodResolver.resolveMadhab(''), MadhabId.shafi);
    });

    test('method ids are unique (they are persisted)', () {
      final ids = CalculationMethodId.values.map((m) => m.id).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('every method computes a well-ordered day', () async {
      for (final m in CalculationMethodId.values) {
        final r = await calc(33.57, -7.59, DateTime(2026, 6, 21), method: m);
        expectStrictlyOrdered(r.timings);
      }
    });
  });

  test('Umm al-Qura Ramadan Isha follows the Hijri offset', () async {
    // 2026-02-18 ≈ 1 Ramadan 1447 (Umm al-Qura). The day before is still
    // Sha'ban (Isha = Maghrib + 90) unless the user shifts Hijri by +1.
    final eve = DateTime(2026, 2, 17);
    int ishaGap(AlAdhanTimings t) =>
        (t.ishaMs! - t.maghribMs!) ~/ Duration.millisecondsPerMinute;
    final plain = await service.fetchPrayerTimesByCoordinates(
      latitude: 21.42, longitude: 39.83,
      method: CalculationMethodId.ummAlQura, madhab: MadhabId.shafi,
      date: eve,
    );
    final shifted = await service.fetchPrayerTimesByCoordinates(
      latitude: 21.42, longitude: 39.83,
      method: CalculationMethodId.ummAlQura, madhab: MadhabId.shafi,
      date: eve, hijriOffsetDays: 1,
    );
    expect(ishaGap(plain.timings), 90);
    expect(ishaGap(shifted.timings), 120);
  });

  test("previous day's after-midnight Isha is next early in the morning",
      () async {
    // Paris, late June: Isha (angle-based) falls after midnight
    final d20 = await calc(48.8566, 2.3522, DateTime(2026, 6, 20));
    final d21 = await calc(48.8566, 2.3522, DateTime(2026, 6, 21));
    final prevIsha =
        DateTime.fromMillisecondsSinceEpoch(d20.timings.ishaMs!);
    // Sanity: that Isha really is on the 21st (after midnight)
    final todayFajr =
        DateTime.fromMillisecondsSinceEpoch(d21.timings.fajrMs!);
    expect(prevIsha.isBefore(todayFajr), isTrue);

    final s = PrayerSchedule.fromTimings(d21.timings,
        previousDay: d20.timings)!;
    final justBefore = prevIsha.subtract(const Duration(minutes: 5));
    expect(s.next(justBefore).index, PrayerSchedule.isha);
    expect(s.next(justBefore).time, prevIsha);
    expect(s.previous(justBefore).index, PrayerSchedule.maghrib);
    final p = s.progress(justBefore);
    expect(p, greaterThan(0.5));
    expect(p, lessThan(1.0));
    // After it, today's Fajr is next and yesterday's Isha is "previous"
    final justAfter = prevIsha.add(const Duration(minutes: 5));
    expect(s.next(justAfter).index, PrayerSchedule.fajr);
    expect(s.previous(justAfter).time, prevIsha);
  });

  group('calculation options', () {
    test('per-prayer adjustments shift exactly those prayers', () async {
      final base = await calc(36.75, 3.06, DateTime(2026, 5, 10));
      final tuned = await service.fetchPrayerTimesByCoordinates(
        latitude: 36.75, longitude: 3.06,
        method: CalculationMethodId.mwl, madhab: MadhabId.shafi,
        date: DateTime(2026, 5, 10),
        adjustments: const PrayerTimeAdjustments({'fajr': 2, 'isha': -3}),
      );
      int diffMin(int a, int b) => (a - b) ~/ Duration.millisecondsPerMinute;
      expect(diffMin(tuned.timings.fajrMs!, base.timings.fajrMs!), 2);
      expect(diffMin(tuned.timings.ishaMs!, base.timings.ishaMs!), -3);
      expect(tuned.timings.dhuhrMs, base.timings.dhuhrMs);
    });

    test('adjustments are clamped and round-trip through JSON', () {
      final a = const PrayerTimeAdjustments().copyWith('asr', 99);
      expect(a['asr'], PrayerTimeAdjustments.maxAbs);
      final back = PrayerTimeAdjustments.fromJson(a.toJson());
      expect(back['asr'], PrayerTimeAdjustments.maxAbs);
      expect(back['fajr'], 0);
      expect(const PrayerTimeAdjustments().isEmpty, isTrue);
    });

    test('high-latitude rule setting changes London summer Fajr/Isha',
        () async {
      Future<AlAdhanTimings> london(HighLatitudeRuleSetting r) async =>
          (await service.fetchPrayerTimesByCoordinates(
            latitude: 51.5074, longitude: -0.1278,
            method: CalculationMethodId.mwl, madhab: MadhabId.shafi,
            date: DateTime(2026, 6, 21), highLatitudeRule: r,
          )).timings;
      final angle = await london(HighLatitudeRuleSetting.twilightAngle);
      final seventh = await london(HighLatitudeRuleSetting.seventhOfTheNight);
      final auto = await london(HighLatitudeRuleSetting.auto);
      expect(auto.fajrMs, angle.fajrMs); // auto = angle-based above 48°
      expect(seventh.fajrMs, isNot(angle.fajrMs));
      for (final t in [angle, seventh]) {
        expectStrictlyOrdered(t);
      }
    });

    test('setting ids are stable (persisted)', () {
      expect(HighLatitudeRuleSetting.fromId(null), HighLatitudeRuleSetting.auto);
      expect(HighLatitudeRuleSetting.fromId(2),
          HighLatitudeRuleSetting.seventhOfTheNight);
    });
  });
}
