// Calculation options in Controls: high-latitude rule, per-prayer minute
// adjustments and the Hijri date sheet open, change values and reach the
// providers (adjustments/Hijri offset only once the sheet closes).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:adhan_app/domain/providers/hijri_date_provider.dart';
import 'package:adhan_app/domain/providers/prayer_times_api_provider.dart';
import 'package:adhan_app/presentation/screens/controls_screen.dart';
import 'package:adhan_app/presentation/widgets/calculation_options_sheets.dart';

import 'helpers/ui_harness.dart';

void main() {
  setUpAll(setUpUiHarness);

  Future<void> openControlsTile(WidgetTester tester, String title) async {
    await pumpUi(tester, const ControlsScreen(), shell: false);
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text(title),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text(title));
    await settle(tester);
    await tester.tap(find.text(title));
    await settle(tester);
    expect(find.byType(BottomSheet), findsOneWidget);
  }

  test('signedNumber uses a real minus sign and Western digits', () {
    expect(signedNumber(0), '0');
    expect(signedNumber(2), '+2');
    expect(signedNumber(-3), '−3');
  });

  testWidgets('high-latitude sheet applies the chosen rule', (tester) async {
    expect(
      PrayerTimesApiProvider.instance.highLatitudeRule,
      HighLatitudeRuleSetting.auto,
    );
    await openControlsTile(tester, 'High-latitude rule');
    // The explanation and every option are listed
    expect(find.textContaining('northern Europe'), findsOneWidget);
    for (final rule in HighLatitudeRuleSetting.values) {
      expect(find.byKey(ValueKey('highLat_${rule.name}')), findsOneWidget);
    }
    await tester.ensureVisible(
      find.byKey(const ValueKey('highLat_seventhOfTheNight')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('highLat_seventhOfTheNight')));
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing);
    expect(
      PrayerTimesApiProvider.instance.highLatitudeRule,
      HighLatitudeRuleSetting.seventhOfTheNight,
    );
    // The tile now shows the choice
    expect(find.text('One-seventh of the night'), findsOneWidget);
  });

  testWidgets('adjustments apply once, when the sheet closes', (tester) async {
    expect(PrayerTimesApiProvider.instance.adjustments.isEmpty, isTrue);
    await openControlsTile(tester, 'Adjust prayer times');
    Finder stepper(String key, IconData icon) => find.descendant(
      of: find.byKey(ValueKey('adjust_$key')),
      matching: find.byIcon(icon),
    );

    await tester.tap(stepper('fajr', Icons.add_rounded));
    await tester.tap(stepper('fajr', Icons.add_rounded));
    await tester.pump();
    await tester.ensureVisible(stepper('isha', Icons.remove_rounded));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.tap(stepper('isha', Icons.remove_rounded));
    }
    await tester.pump();
    expect(find.text('+2 min'), findsOneWidget);
    expect(find.text('−3 min'), findsOneWidget);
    // Not applied while the sheet is open
    expect(PrayerTimesApiProvider.instance.adjustments.isEmpty, isTrue);

    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(find.byType(BottomSheet), findsNothing);
    final adj = PrayerTimesApiProvider.instance.adjustments;
    expect(adj['fajr'], 2);
    expect(adj['isha'], -3);
    expect(adj['dhuhr'], 0);
    // Summary on the tile
    expect(find.text('Fajr +2, Isha −3'), findsOneWidget);

    // Reset all → back to Off
    await tester.tap(find.text('Fajr +2, Isha −3'));
    await settle(tester);
    await tester.tap(find.text('Reset all'));
    await tester.pump();
    expect(find.text('+2 min'), findsNothing);
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(PrayerTimesApiProvider.instance.adjustments.isEmpty, isTrue);
  });

  testWidgets('steppers stop at the allowed range and are 48dp', (
    tester,
  ) async {
    await pumpUi(
      tester,
      Builder(
        builder:
            (context) => Center(
              child: TextButton(
                onPressed: () => PrayerAdjustmentsSheet.show(context),
                child: const Text('open'),
              ),
            ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    final plus = find.descendant(
      of: find.byKey(const ValueKey('adjust_fajr')),
      matching: find.byType(IconButton),
    );
    expect(tester.getSize(plus.first).height, greaterThanOrEqualTo(48));
    for (var i = 0; i < PrayerTimeAdjustments.maxAbs + 5; i++) {
      await tester.tap(plus.last);
    }
    await tester.pump();
    expect(find.text('+${PrayerTimeAdjustments.maxAbs} min'), findsOneWidget);
    expect(tester.widget<IconButton>(plus.last).onPressed, isNull);
    // Closing by swiping/back also applies; restore for later tests
    await tester.tap(find.text('Reset all'));
    await tester.pump();
    Navigator.of(tester.element(find.byType(PrayerAdjustmentsSheet))).pop();
    await settle(tester);
    expect(PrayerTimesApiProvider.instance.adjustments.isEmpty, isTrue);
  });

  testWidgets('Hijri sheet: day offset on close, Maghrib switch at once', (
    tester,
  ) async {
    final hijri = HijriDateProvider.instance;
    expect(hijri.offset, 0);
    expect(hijri.maghribRollover, isFalse);
    await openControlsTile(tester, 'Hijri date');

    expect(find.byKey(const ValueKey('hijriOffsetValue')), findsOneWidget);
    final before = find.textContaining('Shown date:');
    expect(before, findsOneWidget);
    final beforeText = tester.widget<Text>(before).data;

    await tester.tap(find.byTooltip('Move the date forward a day'));
    await tester.pump();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('hijriOffsetValue'))).data,
      '+1',
    );
    // The preview moves, the saved offset doesn't (yet)
    expect(
      tester.widget<Text>(find.textContaining('Shown date:')).data,
      isNot(beforeText),
    );
    expect(hijri.offset, 0);

    // Maghrib day change applies immediately
    await tester.ensureVisible(
      find.byKey(const ValueKey('hijriMaghribSwitch')),
    );
    await tester.tap(find.byKey(const ValueKey('hijriMaghribSwitch')));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await settle(tester);
    expect(hijri.maghribRollover, isTrue);
    final prefs = await tester.runAsync(SharedPreferences.getInstance);
    expect(prefs!.getBool(HijriDateProvider.maghribRolloverKey), isTrue);

    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(hijri.offset, 1);
    expect(find.textContaining('Adjustment +1'), findsOneWidget);
    // Cancels the day-change timer armed by the reloads above
    hijri.resetForTesting();
  });
}
