// The prayer journal's month calendar, day page and voluntary-prayer
// chooser: navigation, toggling, reminders and what screen readers hear.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adhan_app/data/services/prayer_log_service.dart';
import 'package:adhan_app/presentation/widgets/journal_calendar.dart';
import 'package:adhan_app/presentation/widgets/prayer_log_sheet.dart';

import 'helpers/ui_harness.dart';

const _big = Size(400, 900);

/// Ids of the notifications cancelled through the plugin.
final List<int> cancelled = [];

DateTime _today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

int _reminderId(DateTime day, int index) {
  final dayNumber =
      DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch ~/
          Duration.millisecondsPerDay;
  return 4100 + (dayNumber % 3) * 5 + index;
}

Widget _opener(void Function(BuildContext) open) => Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => open(context),
          child: const Text('open'),
        ),
      ),
    );

Future<Map<String, bool>> _day(WidgetTester tester, DateTime d) async =>
    (await tester.runAsync(() => PrayerLogService.instance.loadDay(d)))!;

Future<void> _openMonth(WidgetTester tester, {String lang = 'en'}) async {
  await pumpUi(tester, _opener(PrayerLogSheet.show), lang: lang, size: _big);
  await tester.tap(find.text('open'));
  await settle(tester);
  await tester.tap(find.text(lang == 'ar' ? 'الشهر' : 'Month'));
  await settle(tester);
  expect(find.byType(JournalMonthView), findsOneWidget);
}

Finder _cell(DateTime d, {String lang = 'en'}) => find.bySemanticsLabel(
      RegExp('(^|, )${RegExp.escape(DateFormat('EEEE d MMMM yyyy', lang).format(d))}'),
    );

void main() {
  setUpAll(() async {
    await setUpUiHarness();
    // Record reminder cancellations instead of reaching the platform
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dexterous.com/flutter/local_notifications'),
      (call) async {
        if (call.method == 'cancel') {
          cancelled.add((call.arguments as Map)['id'] as int);
        }
        return null;
      },
    );
  });

  setUp(() async {
    cancelled.clear();
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys().toList()) {
      if (k.startsWith('prayer_log_') ||
          k == PrayerLogService.trackedExtrasPref) {
        await prefs.remove(k);
      }
    }
  });

  testWidgets('month navigation stops at the current month', (tester) async {
    await _openMonth(tester);
    final now = _today();
    final thisMonth = DateFormat.yMMMM('en').format(now);
    expect(find.text(thisMonth), findsOneWidget);

    // No months in the future
    expect(
      tester.getSemantics(find.bySemanticsLabel('Next month')),
      containsSemantics(isButton: true, isEnabled: false),
    );
    await tester.tap(find.bySemanticsLabel('Next month'));
    await settle(tester);
    expect(find.text(thisMonth), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Previous month'));
    await settle(tester);
    final prev = DateTime(now.year, now.month - 1, 1);
    expect(find.text(DateFormat.yMMMM('en').format(prev)), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Next month')),
      containsSemantics(isButton: true, isEnabled: true),
    );
    await tester.tap(find.bySemanticsLabel('Next month'));
    await settle(tester);
    expect(find.text(thisMonth), findsOneWidget);

    // Animations come to rest
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a past day opens its page; checks are saved and shown',
      (tester) async {
    await _openMonth(tester);
    await tester.tap(find.bySemanticsLabel('Previous month'));
    await settle(tester);
    final now = _today();
    final day = DateTime(now.year, now.month - 1, 15);

    expect(
      tester.getSemantics(_cell(day)),
      containsSemantics(
        isButton: true,
        isEnabled: true,
        label: '${DateFormat('EEEE d MMMM yyyy', 'en').format(day)}, '
            '0 of 5 prayers',
      ),
    );

    await tester.tap(_cell(day));
    await settle(tester);
    expect(find.byType(JournalDaySheet), findsOneWidget);
    // Default tracking: the five prayers + Qiyam + Witr
    expect(find.byType(JournalCheckChip), findsNWidgets(7));

    await tester.tap(find.byKey(const ValueKey('journalChip_fajr')));
    await tester.tap(find.byKey(const ValueKey('journalChip_qiyam')));
    await settle(tester);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('journalChip_qiyam'))),
      containsSemantics(isChecked: true, label: 'Qiyam al-layl'),
    );
    expect(await _day(tester, day), {'fajr': true, 'qiyam': true});
    // An old day has no pending "Did you pray?" reminder to cancel
    expect(cancelled, isEmpty);

    // Unchecking Qiyam removes it rather than storing "missed"
    await tester.tap(find.byKey(const ValueKey('journalChip_qiyam')));
    await settle(tester);
    expect(await _day(tester, day), {'fajr': true});
    await tester.tap(find.byKey(const ValueKey('journalChip_qiyam')));
    await settle(tester);

    Navigator.of(tester.element(find.byType(JournalDaySheet))).pop();
    await settle(tester);
    expect(find.byType(JournalDaySheet), findsNothing);

    // The cell now tells what was prayed
    expect(
      tester.getSemantics(_cell(day)),
      containsSemantics(
        label: '${DateFormat('EEEE d MMMM yyyy', 'en').format(day)}, '
            '1 of 5 prayers, Qiyam al-layl',
      ),
    );
    // ...and the month totals too
    expect(find.text('Prayers: 1'), findsOneWidget);
    expect(find.text('Qiyam al-layl: 1'), findsOneWidget);
    expect(find.textContaining('Witr:'), findsNothing); // never "Witr: 0"
  });

  testWidgets('future days are inert; today is announced', (tester) async {
    await _openMonth(tester);
    final now = _today();
    expect(
      tester.getSemantics(_cell(now)),
      containsSemantics(isButton: true, isEnabled: true),
    );
    expect(
      tester.getSemantics(_cell(now)).label,
      startsWith('Today, '),
    );
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    if (tomorrow.month != now.month) return; // last day of the month
    expect(
      tester.getSemantics(_cell(tomorrow)),
      containsSemantics(isButton: true, isEnabled: false),
    );
    await tester.tap(_cell(tomorrow));
    await settle(tester);
    expect(find.byType(JournalDaySheet), findsNothing);
  });

  testWidgets('Arabic: back arrow on the right, Western digits',
      (tester) async {
    await _openMonth(tester, lang: 'ar');
    final back = tester.getCenter(find.byKey(const ValueKey('journalPrevMonth')));
    final fwd = tester.getCenter(find.byKey(const ValueKey('journalNextMonth')));
    expect(back.dx, greaterThan(fwd.dx));
    // The day numbers in the grid are Western digits
    expect(find.text('15'), findsWidgets);
    expect(find.textContaining(RegExp('[٠-٩]')), findsNothing);
  });

  testWidgets('choosing what to track shows it in the day page',
      (tester) async {
    await pumpUi(tester, _opener(PrayerLogSheet.show), size: _big);
    await tester.tap(find.text('open'));
    await settle(tester);
    // Default: today's voluntary prayers entry with Qiyam and Witr
    expect(find.byKey(const ValueKey('journalTodayExtras')), findsOneWidget);
    expect(find.text('Qiyam al-layl · Witr'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Choose voluntary prayers'));
    await settle(tester);
    expect(find.byType(JournalExtrasSheet), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('journalTrack_rawatib')));
    await tester.tap(find.byKey(const ValueKey('journalTrack_qiyam')));
    await tester.tap(find.byKey(const ValueKey('journalTrack_witr')));
    await settle(tester);
    expect(
      await tester.runAsync(PrayerLogService.instance.loadTrackedExtras),
      {'rawatib'},
    );
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.text('Sunnah (Rawatib)'), findsOneWidget);

    // Nothing tracked → nothing new in the week view
    await tester.runAsync(
        () => PrayerLogService.instance.setExtraTracked('rawatib', false));
    await tester.tap(find.bySemanticsLabel('Choose voluntary prayers'));
    await settle(tester);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byKey(const ValueKey('journalTodayExtras')), findsNothing);
  });

  testWidgets('sunnah prayers follow the day page when tracked',
      (tester) async {
    await tester.runAsync(() async {
      await PrayerLogService.instance.setExtraTracked('rawatib', true);
    });
    final day = DateTime(_today().year, _today().month, _today().day - 3);
    await pumpUi(tester, _opener((c) => JournalDaySheet.show(c, day)),
        size: _big);
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.text('Sunnah (Rawatib)'), findsOneWidget);
    expect(find.text('Dhuhr sunnah (before)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('journalChip_sunnah_maghrib')));
    await settle(tester);
    expect(await _day(tester, day), {'sunnah_maghrib': true});
  });

  group('setJournalPrayer', () {
    testWidgets('cancels the reminder of today and yesterday only',
        (tester) async {
      final today = _today();
      final yesterday = DateTime(today.year, today.month, today.day - 1);
      final older = DateTime(today.year, today.month, today.day - 2);
      await tester.runAsync(() async {
        await setJournalPrayer(today, 'asr', true);
        await setJournalPrayer(yesterday, 'isha', true);
        await setJournalPrayer(older, 'fajr', true);
        await setJournalPrayer(today, 'dhuhr', false);
      });
      expect(cancelled, [_reminderId(today, 2), _reminderId(yesterday, 4)]);
      expect(await _day(tester, today), {'asr': true, 'dhuhr': false});
      expect(await _day(tester, older), {'fajr': true});
    });
  });
}
