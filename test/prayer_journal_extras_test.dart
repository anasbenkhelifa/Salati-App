// Voluntary prayers (sunnah, Duha, Qiyam, Witr) in the prayer journal:
// stored in the same day record, invisible to every obligatory-prayer
// count, streak and "missed" rule.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adhan_app/core/localization/strings.dart';
import 'package:adhan_app/data/services/prayer_log_service.dart';

String _key(DateTime d) =>
    'prayer_log_${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DateTime _daysAgo(int n) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - n);
}

const _allFive = {
  'fajr': true, 'dhuhr': true, 'asr': true, 'maghrib': true, 'isha': true,
};

void main() {
  final log = PrayerLogService.instance;

  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('day records', () {
    test('extras are stored next to the prayers and load back', () async {
      final day = _daysAgo(2);
      await log.setPrayed(day, 'fajr', true);
      await log.setExtraDone(day, 'qiyam', true);
      await log.setExtraDone(day, 'sunnah_fajr', true);
      await log.setPrayed(day, 'dhuhr', false);

      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(_key(day))!) as Map;
      expect(raw, {
        'fajr': true,
        'qiyam': true,
        'sunnah_fajr': true,
        'dhuhr': false,
      });
      expect(await log.loadDay(day), {
        'fajr': true,
        'qiyam': true,
        'sunnah_fajr': true,
        'dhuhr': false,
      });
    });

    test('unchecking an extra removes it (never "missed")', () async {
      final day = _daysAgo(1);
      await log.setPrayed(day, 'asr', true);
      await log.setExtraDone(day, 'witr', true);
      await log.setExtraDone(day, 'witr', false);
      expect(await log.loadDay(day), {'asr': true});

      // A record left with nothing is dropped altogether
      final other = _daysAgo(3);
      await log.setExtraDone(other, 'duha', true);
      await log.setExtraDone(other, 'duha', false);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(_key(other)), isFalse);
    });

    test('records written before extras existed load unchanged', () async {
      final day = _daysAgo(4);
      const old = '{"fajr":true,"dhuhr":false,"asr":true,"maghrib":true,"isha":false}';
      SharedPreferences.setMockInitialValues({_key(day): old});
      expect(await log.loadDay(day), {
        'fajr': true,
        'dhuhr': false,
        'asr': true,
        'maghrib': true,
        'isha': false,
      });
      // Changing a prayer keeps the other keys as they were
      await log.setPrayed(day, 'isha', true);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(_key(day))!), {
        'fajr': true,
        'dhuhr': false,
        'asr': true,
        'maghrib': true,
        'isha': true,
      });
    });

    test('reconcile marks only obligatory prayers missed and keeps extras',
        () async {
      final day = _daysAgo(1);
      SharedPreferences.setMockInitialValues({
        'prayer_journal_since': '2000-01-01',
        _key(day): jsonEncode({'fajr': true, 'qiyam': true}),
      });
      await log.reconcile();
      expect(await log.loadDay(day), {
        'fajr': true,
        'qiyam': true,
        'dhuhr': false,
        'asr': false,
        'maghrib': false,
        'isha': false,
      });
    });
  });

  group('counts and streak ignore extras', () {
    test('countPrayedSince counts the five prayers only', () async {
      final day = _daysAgo(1);
      await log.setPrayed(day, 'fajr', true);
      await log.setPrayed(day, 'maghrib', true);
      for (final k in PrayerLogService.extraKeys) {
        await log.setExtraDone(day, k, true);
      }
      expect(await log.countPrayedSince(_daysAgo(1)), 2);
    });

    test('extras neither complete nor break a day', () async {
      // Yesterday: all extras, four prayers → not complete
      final yesterday = _daysAgo(1);
      for (final k in ['fajr', 'dhuhr', 'asr', 'maghrib']) {
        await log.setPrayed(yesterday, k, true);
      }
      for (final k in PrayerLogService.extraKeys) {
        await log.setExtraDone(yesterday, k, true);
      }
      expect(await log.currentStreak(), 0);
      expect(PrayerLogService.isDayComplete(await log.loadDay(yesterday)),
          isFalse);

      // All five → complete, whatever the extras say
      await log.setPrayed(yesterday, 'isha', true);
      await log.setPrayed(_daysAgo(2), 'fajr', true);
      expect(await log.currentStreak(), 1);
      await log.setExtraDone(yesterday, 'qiyam', false);
      expect(await log.currentStreak(), 1);
    });

    test('prayedCount looks at the five prayers only', () {
      expect(
        PrayerLogService.prayedCount(
            {'fajr': true, 'qiyam': true, 'witr': true, 'isha': false}),
        1,
      );
    });
  });

  group('month aggregation', () {
    test('loadMonth returns every day of the month, day 1 first', () async {
      SharedPreferences.setMockInitialValues({
        _key(DateTime(2026, 2, 1)): jsonEncode({'fajr': true}),
        _key(DateTime(2026, 2, 28)): jsonEncode({'qiyam': true}),
      });
      final feb = await log.loadMonth(2026, 2);
      expect(feb.length, 28);
      expect(feb.first, {'fajr': true});
      expect(feb.last, {'qiyam': true});
      expect((await log.loadMonth(2028, 2)).length, 29); // leap year
      expect((await log.loadMonth(2026, 12)).length, 31);
    });

    test('summarize totals prayers, complete days and each extra', () {
      final stats = PrayerLogService.summarize([
        {..._allFive, 'qiyam': true, 'witr': true, 'sunnah_fajr': true},
        {'fajr': true, 'dhuhr': false, 'qiyam': true, 'sunnah_isha': true},
        {},
        {..._allFive, 'duha': true, 'sunnah_dhuhr_before': true,
          'sunnah_dhuhr_after': true},
      ]);
      expect(stats.prayers, 11);
      expect(stats.completeDays, 2);
      expect(stats.extras['qiyam'], 2);
      expect(stats.extras['witr'], 1);
      expect(stats.extras['duha'], 1);
      expect(stats.rawatib, 4);
      expect(stats.extras['sunnah_maghrib'], 0);
    });
  });

  group('tracked voluntary prayers', () {
    test('Qiyam and Witr are tracked until the user chooses', () async {
      expect(await log.loadTrackedExtras(), {'qiyam', 'witr'});
    });

    test('choices persist; unknown names are ignored', () async {
      await log.setExtraTracked('rawatib', true);
      await log.setExtraTracked('witr', false);
      expect(await log.loadTrackedExtras(), {'rawatib', 'qiyam'});

      // Everything off stays off (not back to the defaults)
      await log.setExtraTracked('rawatib', false);
      await log.setExtraTracked('qiyam', false);
      expect(await log.loadTrackedExtras(), isEmpty);

      SharedPreferences.setMockInitialValues({
        PrayerLogService.trackedExtrasPref: ['duha', 'tarawih'],
      });
      expect(await log.loadTrackedExtras(), {'duha'});
    });

    test('groups expand to day keys in display order', () {
      expect(PrayerLogService.keysForGroups({'witr', 'rawatib', 'qiyam'}), [
        ...PrayerLogService.rawatibKeys,
        'qiyam',
        'witr',
      ]);
      expect(PrayerLogService.keysForGroups({}), isEmpty);
    });

    test('every extra and group has a name in ar, en and fr', () {
      for (final lang in ['ar', 'en', 'fr']) {
        final keys = localizationKeysByLanguage[lang]!;
        for (final k in PrayerLogService.extraKeys) {
          expect(keys, contains('extra_$k'), reason: '$lang/extra_$k');
        }
        for (final g in PrayerLogService.extraGroups) {
          expect(keys, contains('extraGroupDesc_$g'), reason: lang);
        }
        expect(keys, contains('extraGroup_rawatib'));
      }
    });
  });
}
