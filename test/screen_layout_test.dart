// Layout regression tests: the main screens and sheets must never overflow
// vertically on small/large phones, in ar/en/fr, at the largest text scale
// the app allows (1.3).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:adhan_app/presentation/screens/home_screen.dart';
import 'package:adhan_app/presentation/screens/prayer_times_screen.dart';
import 'package:adhan_app/presentation/screens/qibla_screen.dart';
import 'package:adhan_app/presentation/screens/controls_screen.dart';
import 'package:adhan_app/presentation/widgets/hijri_calendar_sheet.dart';
import 'package:adhan_app/presentation/widgets/prayer_log_sheet.dart';
import 'package:adhan_app/presentation/widgets/location_picker_sheet.dart';
import 'package:adhan_app/domain/providers/qibla_provider.dart';
import 'package:adhan_app/presentation/screens/settings_screen.dart';
import 'package:adhan_app/presentation/widgets/rate_app_sheet.dart';
import 'package:adhan_app/widgets/update_dialog.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'helpers/ui_harness.dart';

const sizes = [Size(320, 640), Size(360, 640), Size(412, 915)];
const langs = ['ar', 'en', 'fr'];
const scales = [1.0, 1.3];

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
        body,
  ) {
    for (final size in sizes) {
      for (final lang in langs) {
        for (final scale in scales) {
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
}
