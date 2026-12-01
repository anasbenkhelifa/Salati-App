// Layout regression tests: the main screens and sheets must never overflow
// vertically on small/large phones, in ar/en/fr, up to the largest text
// scale the app allows (main.dart clamps the system scale to 2.0).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:adhan_app/presentation/screens/home_screen.dart';
import 'package:adhan_app/presentation/screens/prayer_times_screen.dart';
import 'package:adhan_app/presentation/screens/qibla_screen.dart';
import 'package:adhan_app/presentation/screens/controls_screen.dart';
import 'package:adhan_app/presentation/widgets/hijri_calendar_sheet.dart';
import 'package:adhan_app/presentation/widgets/prayer_log_sheet.dart';
import 'package:adhan_app/presentation/widgets/journal_calendar.dart';
import 'package:adhan_app/data/services/prayer_log_service.dart';
import 'package:adhan_app/core/localization/strings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:adhan_app/presentation/widgets/location_picker_sheet.dart';
import 'package:adhan_app/domain/providers/qibla_provider.dart';
import 'package:adhan_app/presentation/screens/settings_screen.dart';
import 'package:adhan_app/presentation/widgets/rate_app_sheet.dart';
import 'package:adhan_app/widgets/update_dialog.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:adhan_app/core/tour/app_tour_service.dart';
import 'package:adhan_app/data/services/reliability_service.dart';
import 'package:adhan_app/presentation/screens/reliability_screen.dart';
import 'package:adhan_app/presentation/widgets/qada_sheet.dart';
import 'package:adhan_app/presentation/widgets/tasbih_sheet.dart';
import 'package:adhan_app/presentation/widgets/calculation_options_sheets.dart';
import 'package:adhan_app/presentation/widgets/reliability_banner.dart';
import 'package:adhan_app/presentation/widgets/floating_nav_bar.dart';

import 'helpers/ui_harness.dart';

const sizes = [Size(320, 640), Size(360, 640), Size(412, 915)];
const langs = ['ar', 'en', 'fr'];
const scales = [1.0, 1.3];

/// Every size × language at 1.0/1.3, plus accessibility text sizes (1.6 and
/// 2.0 — the app's clamp) on a typical 360×640 phone.
final combos = <(Size, String, double)>[
  for (final size in sizes)
    for (final lang in langs)
      for (final scale in scales) (size, lang, scale),
  for (final lang in langs)
    for (final scale in const [1.6, 2.0]) (const Size(360, 640), lang, scale),
];

void main() {
  setUpAll(() async {
    PackageInfo.setMockInitialValues(
      appName: 'Salati',
      packageName: 'com.example.adhan_app',
      version: '3.1.0',
      buildNumber: '31',
      buildSignature: '',
    );
    await setUpUiHarness();
  });

  Widget opener(void Function(BuildContext) open) => Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      );

  /// Runs [body] for every size × language × text scale combination and
  /// fails on any vertical overflow or unexpected framework error.
  void matrix(
    String name,
    Future<void> Function(WidgetTester, String lang, Size size, double scale)
        body, {
    bool strictHorizontal = false,
  }) {
    for (final (size, lang, scale) in combos) {
      {
        {
          testWidgets(
            '$name — ${size.width.toInt()}x${size.height.toInt()} $lang '
            'x$scale',
            (tester) async {
              final recorder = OverflowRecorder()..start();
              try {
                await body(tester, lang, size, scale);
              } finally {
                recorder.stop();
              }
              if (const bool.fromEnvironment('VERBOSE_OVERFLOW')) {
                for (final h in recorder.horizontal) {
                  debugPrint('H-OVERFLOW: $h');
                }
              }
              expect(recorder.vertical, isEmpty,
                  reason: recorder.vertical.join('\n'));
              if (strictHorizontal) {
                expect(recorder.horizontal, isEmpty,
                    reason: recorder.horizontal.join('\n'));
              }
              expect(
                recorder.other.map((d) => d.exceptionAsString()).toList(),
                isEmpty,
              );
            },
          );
        }
      }
    }
  }

  matrix('Home', (tester, lang, size, scale) async {
    await pumpUi(tester, const HomeScreen(),
        lang: lang, size: size, textScale: scale);
    await settle(tester);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  matrix('Prayer Times', (tester, lang, size, scale) async {
    await pumpUi(tester, const PrayerTimesScreen(),
        lang: lang, size: size, textScale: scale);
    await settle(tester);
    // The list scrolls; walk to its end to lay out every card
    final list = find.byType(Scrollable).first;
    await tester.drag(list, const Offset(0, -2000));
    await settle(tester);
  });

  matrix('Qibla', (tester, lang, size, scale) async {
    await pumpUi(tester, const QiblaScreen(),
        lang: lang, size: size, textScale: scale);
    await settle(tester);
    expect(QiblaProvider.instance!.qiblaBearing, isNotNull);
  });

  matrix('Controls + theme picker', (tester, lang, size, scale) async {
    await pumpUi(tester, const ControlsScreen(),
        lang: lang, size: size, textScale: scale, shell: false);
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byIcon(Icons.palette_outlined),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byIcon(Icons.palette_outlined));
    await settle(tester);
  });

  matrix('Hijri calendar', (tester, lang, size, scale) async {
    await pumpUi(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => HijriCalendarSheet.show(context),
            child: const Text('open'),
          ),
        ),
      ),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byType(HijriCalendarSheet), findsOneWidget);
  });

  matrix('Prayer journal', (tester, lang, size, scale) async {
    await pumpUi(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => PrayerLogSheet.show(context),
            child: const Text('open'),
          ),
        ),
      ),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byType(PrayerLogSheet), findsOneWidget);
  });

  // Journal month calendar: grid, legend and month totals
  matrix('Prayer journal — month calendar', (tester, lang, size, scale) async {
    await pumpUi(tester, opener(PrayerLogSheet.show),
        lang: lang, size: size, textScale: scale);
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.text(tLang(lang, 'journalMonth')));
    await settle(tester);
    expect(find.byType(JournalMonthView), findsOneWidget);
    final scroll = find.descendant(
      of: find.byType(PrayerLogSheet),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scroll.last, const Offset(0, -2000));
    await settle(tester);
  });

  // A day page with every voluntary prayer tracked (the most chips)
  matrix('Journal day page', (tester, lang, size, scale) async {
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
          PrayerLogService.trackedExtrasPref, PrayerLogService.extraGroups);
    });
    addTearDown(() => tester.runAsync(() async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(PrayerLogService.trackedExtrasPref);
        }));
    final n = DateTime.now();
    await pumpUi(
      tester,
      opener((c) =>
          JournalDaySheet.show(c, DateTime(n.year, n.month, n.day - 1))),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byType(JournalCheckChip), findsNWidgets(13));
    final scroll = find.descendant(
      of: find.byType(JournalDaySheet),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scroll.last, const Offset(0, -2000));
    await settle(tester);
  });

  matrix('Journal voluntary prayers chooser', (tester, lang, size, scale) async {
    await pumpUi(tester, opener(JournalExtrasSheet.show),
        lang: lang, size: size, textScale: scale);
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.byType(JournalExtrasSheet), findsOneWidget);
    final scroll = find.descendant(
      of: find.byType(JournalExtrasSheet),
      matching: find.byType(Scrollable),
    );
    await tester.drag(scroll.last, const Offset(0, -2000));
    await settle(tester);
  });

  matrix('Location picker with keyboard', (tester, lang, size, scale) async {
    await pumpUi(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => LocationPickerSheet.show(context),
            child: const Text('open'),
          ),
        ),
      ),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    // Open the keyboard (~40% of the screen)
    tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4);
    await settle(tester);

    // Confirm stays on screen, above the keyboard
    final confirm = find.byIcon(Icons.check_rounded);
    expect(confirm, findsOneWidget);
    final bottom = tester.getBottomLeft(confirm).dy;
    expect(bottom, lessThanOrEqualTo(size.height * 0.6 + 0.5));
  });

  matrix('Settings + About sheet', (tester, lang, size, scale) async {
    await pumpUi(tester, const SettingsScreen(),
        lang: lang, size: size, textScale: scale);
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byIcon(Icons.info_outline),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -200));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.info_outline));
    await settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
    // The sheet scrolls down to its "Got it" button
    final gotIt = find.text(lang == 'ar'
        ? 'حسناً'
        : lang == 'fr'
            ? 'Compris'
            : 'Got it');
    await tester.scrollUntilVisible(
      gotIt,
      200,
      scrollable: find.descendant(
        of: find.byType(BottomSheet),
        matching: find.byType(Scrollable),
      ),
    );
    expect(gotIt, findsOneWidget);
  });

  matrix('Rate sheet', (tester, lang, size, scale) async {
    await pumpUi(tester, opener(RateAppSheet.show),
        lang: lang, size: size, textScale: scale);
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.star_outline_rounded).last);
    await settle(tester);
  });

  matrix('Update dialog', (tester, lang, size, scale) async {
    await pumpUi(
      tester,
      opener((c) => showUpdateDialog(c, changelog: 'Line\n' * 30)),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await tester.tap(find.text('open'));
    await settle(tester);
  });

  // Tour cards: the footer (progress dots + Finish) used to overflow at
  // 320dp; checked strictly, even with the wide test font.
  matrix('Tour tooltip + welcome card', (tester, lang, size, scale) async {
    await pumpUi(
      tester,
      Align(
        alignment: Alignment.bottomCenter,
        child: AppTourService.debugTourCard(lang),
      ),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await settle(tester);
    await pumpUi(
      tester,
      AppTourService.debugTourCard(lang, welcome: true),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await settle(tester);
  }, strictHorizontal: true);

  // The liquid nav bar: lens, bloom and items, swiping between pages and
  // dragged along the bar, checked strictly.
  matrix('Floating nav bar', (tester, lang, size, scale) async {
    final controller = PageController(initialPage: 1);
    addTearDown(controller.dispose);
    await pumpUi(
      tester,
      Stack(
        children: [
          Positioned.fill(
            child: PageView(
              controller: controller,
              children: List.generate(4, (_) => const SizedBox.expand()),
            ),
          ),
          FloatingNavBar(
            currentIndex: 1,
            pageController: controller,
            onTap: (_) {},
          ),
        ],
      ),
      lang: lang,
      size: size,
      textScale: scale,
    );
    await settle(tester);
    controller.animateToPage(3,
        duration: const Duration(milliseconds: 400), curve: Curves.easeOut);
    await settle(tester);
    final bar = find.byType(FloatingNavBar);
    await tester.dragFrom(
      tester.getCenter(bar) - const Offset(80, 0),
      const Offset(140, 0),
    );
    await settle(tester);
  }, strictHorizontal: true);

  matrix('Rate sheet with keyboard', (tester, lang, size, scale) async {
    await pumpUi(tester, opener(RateAppSheet.show),
        lang: lang, size: size, textScale: scale);
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.star_outline_rounded).last);
    await settle(tester);
    tester.view.viewInsets = FakeViewPadding(bottom: size.height * 0.4);
    await settle(tester);
    // The submit button can be scrolled into view above the keyboard
    final submit = find.text(lang == 'ar'
        ? 'إرسال التقييم'
        : lang == 'fr'
            ? "Envoyer l'évaluation"
            : 'Submit Rating');
    await tester.scrollUntilVisible(
      submit,
      100,
      scrollable: find
          .descendant(
            of: find.byType(RateAppSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(
      tester.getBottomLeft(submit).dy,
      lessThanOrEqualTo(size.height * 0.6 + 0.5),
    );
  });

  matrix('Live notification sheet closes itself, not Controls',
      (tester, lang, size, scale) async {
    await pumpUi(tester, const ControlsScreen(),
        lang: lang, size: size, textScale: scale, shell: false);
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byIcon(Icons.notifications_active_outlined),
      200,
      scrollable: find.byType(Scrollable).first,
      // The row is in the fourth section now: far down at 2.0x text
      maxScrolls: 200,
    );
    await tester.ensureVisible(find.byIcon(Icons.notifications_active_outlined));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.notifications_active_outlined));
    await settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
    await tester.tap(find.byIcon(Icons.auto_awesome));
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byType(ControlsScreen), findsOneWidget);
  });

  /// Every issue the check can report, on an aggressive-OEM phone.
  ReliabilityReport worstCaseReport() {
    final now = DateTime.now();
    return ReliabilityReport(
      manufacturer: 'xiaomi',
      exactAlarms: false,
      ignoringBatteryOptimizations: false,
      blockedChannels: const ['adhan'],
      standbyBucket: 45,
      backgroundRestricted: true,
      lastFiredAt: now.subtract(const Duration(days: 2)),
      lastPrayerAt: now.subtract(const Duration(hours: 1)),
      nextPrayerAt: now.add(const Duration(days: 1)),
      cacheDaysLeft: 3,
      oemSettingsAvailable: true,
    );
  }

  void useReport(ReliabilityReport? report) {
    final status = ReliabilityStatus.instance..resetForTesting();
    ReliabilityStatus.checker = () async => report;
    addTearDown(status.resetForTesting);
  }

  matrix('Reliability screen with every issue', (tester, lang, size, scale) async {
    useReport(worstCaseReport());
    await pumpUi(tester, const ReliabilityScreen(),
        lang: lang, size: size, textScale: scale, shell: false);
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('reliability_issue_cache')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await settle(tester);
  });

  matrix('Reliability screen all good / unavailable',
      (tester, lang, size, scale) async {
    useReport(const ReliabilityReport(manufacturer: 'google'));
    await pumpUi(tester, const ReliabilityScreen(),
        lang: lang, size: size, textScale: scale, shell: false);
    await settle(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -2000));
    await settle(tester);
    useReport(null);
    await pumpUi(tester, const ReliabilityScreen(),
        lang: lang, size: size, textScale: scale, shell: false);
    await settle(tester);
  });

  matrix('Prayer Times with reliability banner',
      (tester, lang, size, scale) async {
    useReport(worstCaseReport());
    await pumpUi(tester, const PrayerTimesScreen(),
        lang: lang, size: size, textScale: scale);
    await settle(tester);
    expect(find.byType(ReliabilityBanner), findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });

  matrix('Calculation option sheets', (tester, lang, size, scale) async {
    for (final open in <void Function(BuildContext)>[
      HighLatitudeRuleSheet.show,
      PrayerAdjustmentsSheet.show,
      HijriDateSettingsSheet.show,
    ]) {
      await pumpUi(tester, opener(open),
          lang: lang, size: size, textScale: scale);
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      // Scroll the sheet's list to its end
      await tester.drag(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, -2000),
      );
      await settle(tester);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await settle(tester);
    }
  });

  matrix('Qada and tasbih sheets', (tester, lang, size, scale) async {
    for (final open in <void Function(BuildContext)>[
      QadaSheet.show,
      TasbihSheet.show,
    ]) {
      await pumpUi(tester, opener(open),
          lang: lang, size: size, textScale: scale);
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.byType(BottomSheet), findsOneWidget);
      await tester.drag(
        find
            .descendant(
              of: find.byType(BottomSheet),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, -2000),
      );
      await settle(tester);
      Navigator.of(tester.element(find.byType(BottomSheet))).pop();
      await settle(tester);
    }
  });
}
