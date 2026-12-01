// Controls → "Gentle start (fade in)": off by default, saved as the
// 'adhan_fade_in' bool the native player reads (flutter.adhan_fade_in).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:adhan_app/presentation/screens/controls_screen.dart';

import 'helpers/ui_harness.dart';

void main() {
  setUpAll(setUpUiHarness);

  testWidgets('the gentle-start toggle saves adhan_fade_in', (tester) async {
    Future<bool?> saved() async {
      final prefs = await tester.runAsync(SharedPreferences.getInstance);
      return prefs!.getBool('adhan_fade_in');
    }

    expect(await saved(), isNull, reason: 'off unless the user opts in');
    await pumpUi(tester, const ControlsScreen(), shell: false);
    await settle(tester);
    const title = 'Gentle start (fade in)';
    await tester.scrollUntilVisible(
      find.text(title),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text(title));
    await settle(tester);

    // The whole tile toggles
    await tester.tap(find.text(title));
    await settle(tester);
    expect(await saved(), isTrue);

    await tester.tap(find.text(title));
    await settle(tester);
    expect(await saved(), isFalse);
  });
}
