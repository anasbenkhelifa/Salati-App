// Adhan reliability check UI: the screen's states, the Fix buttons, the
// Prayer Times banner for critical issues and the Controls entry.

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adhan_app/data/services/reliability_service.dart';
import 'package:adhan_app/domain/providers/hijri_date_provider.dart';
import 'package:adhan_app/domain/providers/prayer_times_api_provider.dart';
import 'package:adhan_app/presentation/screens/controls_screen.dart';
import 'package:adhan_app/presentation/screens/prayer_times_screen.dart';
import 'package:adhan_app/presentation/screens/reliability_screen.dart';
import 'package:adhan_app/presentation/widgets/reliability_banner.dart';

import 'helpers/ui_harness.dart';

/// Notifications off (critical), exact alarms off (warning), Xiaomi with
/// battery optimization (warning) and its autostart page (tip).
ReliabilityReport criticalReport(DateTime now) => ReliabilityReport(
  manufacturer: 'xiaomi',
  notificationsEnabled: false,
  exactAlarms: false,
  ignoringBatteryOptimizations: false,
  oemSettingsAvailable: true,
  nextPrayerAt: DateTime(now.year, now.month, now.day, 23, 59),
  cacheDaysLeft: 170,
);

void main() {
  setUpAll(setUpUiHarness);

  late List<String> opened;
  late int checks;

  void useReport(ReliabilityReport? Function() build) {
    final status = ReliabilityStatus.instance..resetForTesting();
    checks = 0;
    opened = [];
    ReliabilityStatus.checker = () async {
      checks++;
      return build();
    };
    ReliabilityStatus.settingsOpener = (target) async {
      opened.add(target);
      return true;
    };
    addTearDown(status.resetForTesting);
  }

  setUp(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(ReliabilityStatus.dismissedKey);
  });

  testWidgets('issues are listed most severe first with working Fix buttons', (
    tester,
  ) async {
    useReport(() => criticalReport(DateTime.now()));
    // Tall enough for every card to be laid out
    await pumpUi(
      tester,
      const ReliabilityScreen(),
      shell: false,
      size: const Size(412, 2400),
    );
    await settle(tester);

    expect(find.text('Adhan reliability'), findsOneWidget);
    // 4 findings, but the phone-maker tip is advice and isn't counted
    expect(find.text('3 things to check'), findsOneWidget);
    expect(find.text('Xiaomi'), findsOneWidget);
    expect(find.text('170'), findsOneWidget);

    final tops = [
      for (final id in ['notifications', 'exact', 'battery', 'oem'])
        tester.getTopLeft(find.byKey(ValueKey('reliability_issue_$id'))).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));

    // Fix opens the matching settings page
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('reliability_issue_notifications')),
        matching: find.text('Fix'),
      ),
    );
    await settle(tester);
    expect(opened, ['notifications']);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(
      find.bySemanticsLabel('Fix: Notifications are turned off'),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('re-checks on refresh and on resume, not on rebuilds', (
    tester,
  ) async {
    useReport(() => const ReliabilityReport(manufacturer: 'google'));
    await pumpUi(tester, const ReliabilityScreen(), shell: false);
    await settle(tester);
    expect(checks, 1);
    expect(find.text('All good'), findsOneWidget);

    // Rebuilds (e.g. frames) don't re-run the check
    await tester.pump(const Duration(seconds: 1));
    expect(checks, 1);

    await tester.tap(find.byTooltip('Check again'));
    await settle(tester);
    expect(checks, 2);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle(tester);
    expect(checks, 3);
    // The resume also re-armed the Hijri day-change timer
    HijriDateProvider.instance.resetForTesting();
  });

  testWidgets('all good shows the next adhan and saved days', (tester) async {
    final now = DateTime.now();
    useReport(
      () => ReliabilityReport(
        manufacturer: 'google',
        nextPrayerAt: DateTime(now.year, now.month, now.day, 23, 58),
        cacheDaysLeft: 179,
      ),
    );
    await pumpUi(tester, const ReliabilityScreen(), shell: false);
    await settle(tester);
    expect(find.text('All good'), findsOneWidget);
    expect(find.text('Next adhan'), findsOneWidget);
    // Shown at the prayer location (the test machine may be in another zone)
    final at = PrayerTimesApiProvider.instance.locationWallClock(
      DateTime(now.year, now.month, now.day, 23, 58),
    );
    final hour12 = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final shown = '$hour12:${at.minute.toString().padLeft(2, '0')}';
    expect(find.textContaining(shown), findsOneWidget);
    expect(find.text('179'), findsOneWidget);
    expect(find.text('Fix'), findsNothing);
  });

  testWidgets('no report: "not available" with a battery fallback', (
    tester,
  ) async {
    useReport(() => null);
    await pumpUi(tester, const ReliabilityScreen(), shell: false);
    await settle(tester);
    expect(find.text('Check not available'), findsOneWidget);
    expect(find.text('Battery Optimization'), findsOneWidget);
  });

  testWidgets('critical issue shows a dismissible banner on Prayer Times', (
    tester,
  ) async {
    useReport(() => criticalReport(DateTime.now()));
    await pumpUi(tester, const PrayerTimesScreen());
    await settle(tester);
    expect(find.text('The adhan may not play'), findsOneWidget);
    expect(find.text('Notifications are turned off'), findsOneWidget);

    // One button node for screen readers, with a working tap action
    final semantics = tester.ensureSemantics();
    await tester.pump();
    final node = tester.getSemantics(
      find.bySemanticsLabel(RegExp('^The adhan may not play')),
    );
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();

    // Opens the reliability screen
    await tester.tap(find.text('The adhan may not play'));
    await settle(tester);
    expect(find.byType(ReliabilityScreen), findsOneWidget);
    await tester.pageBack();
    await settle(tester);

    // Dismissed until the set of critical issues changes
    await tester.tap(find.byTooltip('Dismiss'));
    await settle(tester);
    expect(find.text('The adhan may not play'), findsNothing);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getString(ReliabilityStatus.dismissedKey), 'notifications');
    // Cancel the Hijri day-change timer the screen armed
    HijriDateProvider.instance.resetForTesting();
  });

  testWidgets('warnings alone do not show the banner', (tester) async {
    useReport(
      () => const ReliabilityReport(
        manufacturer: 'samsung',
        exactAlarms: false,
        ignoringBatteryOptimizations: false,
      ),
    );
    await pumpUi(tester, const PrayerTimesScreen());
    await settle(tester);
    expect(checks, 1);
    expect(find.text('The adhan may not play'), findsNothing);
    HijriDateProvider.instance.resetForTesting();
  });

  testWidgets('Controls tile summarises the check and opens the screen', (
    tester,
  ) async {
    useReport(() => criticalReport(DateTime.now()));
    await pumpUi(tester, const ControlsScreen(), shell: false);
    await settle(tester);
    final tile = find.text('Adhan reliability');
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(tile);
    await settle(tester);
    expect(find.text('3 things to check'), findsOneWidget);
    await tester.tap(tile);
    await settle(tester);
    expect(find.byType(ReliabilityScreen), findsOneWidget);
  });
}
