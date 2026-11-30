// Behavioural tests for the UI fixes: clock formatting, touch targets,
// contrast, reduced motion, nav-bar insets, ticking only while visible,
// Hijri day rollover and RTL icons.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:adhan_app/core/localization/prayer_clock.dart';
import 'package:adhan_app/core/theme/app_theme.dart';
import 'package:adhan_app/core/tour/app_tour_service.dart';
import 'package:adhan_app/core/theme/app_theme_provider.dart';
import 'package:adhan_app/data/services/adhan_selection_service.dart';
import 'package:adhan_app/presentation/widgets/adhan_selection_sheet.dart';
import 'package:adhan_app/presentation/widgets/pressable_scale.dart';
import 'package:adhan_app/presentation/widgets/rate_app_sheet.dart';
import 'package:adhan_app/presentation/navigation/app_shell.dart';
import 'package:adhan_app/domain/providers/hijri_date_provider.dart';
import 'package:adhan_app/presentation/screens/controls_screen.dart';
import 'package:adhan_app/presentation/widgets/app_sheet.dart';
import 'package:adhan_app/presentation/widgets/floating_nav_bar.dart';
import 'package:adhan_app/presentation/widgets/second_clock.dart';
import 'package:adhan_app/presentation/widgets/tap_target.dart';

import 'helpers/ui_harness.dart';

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// Exposes the clock mixin for testing.
class _Ticking extends StatefulWidget {
  const _Ticking({required this.onTick});
  final void Function() onTick;

  @override
  State<_Ticking> createState() => _TickingState();
}

class _TickingState extends State<_Ticking> with SecondClockMixin<_Ticking> {
  @override
  void onClockTick(DateTime now) => widget.onTick();

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  setUpAll(setUpUiHarness);

  group('formatPrayerClock', () {
    Future<String> format(
      WidgetTester tester, {
      required bool use24h,
      String lang = 'en',
      DateTime? time,
      String? hhmm,
    }) async {
      late String out;
      await pumpUi(
        tester,
        MediaQuery(
          data: MediaQueryData(alwaysUse24HourFormat: use24h),
          child: Builder(
            builder: (context) {
              out = formatPrayerClock(context, time: time, hhmm: hhmm);
              return const SizedBox();
            },
          ),
        ),
        lang: lang,
      );
      return out;
    }

    testWidgets('24-hour devices get zero-padded 24h times', (tester) async {
      expect(
        await format(tester, use24h: true, time: DateTime(2026, 1, 1, 5, 7)),
        '05:07',
      );
      expect(await format(tester, use24h: true, hhmm: '17:30'), '17:30');
    });

    testWidgets('12-hour devices get AM/PM (ص/م in Arabic)', (tester) async {
      expect(
        await format(tester, use24h: false, time: DateTime(2026, 1, 1, 0, 5)),
        '12:05 AM',
      );
      expect(await format(tester, use24h: false, hhmm: '17:30'), '5:30 PM');
      expect(
        await format(tester, use24h: false, lang: 'ar', hhmm: '17:30'),
        '5:30 م',
      );
      expect(
        await format(tester, use24h: false, lang: 'ar', hhmm: '04:15'),
        '4:15 ص',
      );
    });

    testWidgets('Arabic-Indic input digits come out Western', (tester) async {
      expect(await format(tester, use24h: true, hhmm: '١٧:٣٠'), '17:30');
    });
  });

  testWidgets('TapTarget accepts taps in the 48dp margin around a small control',
      (tester) async {
    var taps = 0;
    await pumpUi(
      tester,
      Center(
        child: TapTarget(
          child: Semantics(
            button: true,
            label: 'tiny',
            child: GestureDetector(
              onTap: () => taps++,
              // Round, like the real check circle: its corners don't hit
              child: Container(
                width: 28,
                height: 28,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.teal,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final center = tester.getCenter(find.byType(TapTarget));
    // 22dp from the center: outside the 28dp visual, inside the 48dp target
    await tester.tapAt(center + const Offset(22, 0));
    await tester.tapAt(center + const Offset(0, -22));
    expect(taps, 2);
    // 30dp away: outside the target
    await tester.tapAt(center + const Offset(30, 0));
    expect(taps, 2);

    final node = tester.getSemantics(find.bySemanticsLabel('tiny'));
    expect(node.rect.width, greaterThanOrEqualTo(48));
    expect(node.rect.height, greaterThanOrEqualTo(48));
  });

  test('foregrounds on every theme accent meet WCAG AA (4.5:1)', () {
    const accents = [
      AppTheme.nightActiveGlow,
      AppTheme.lightActiveGlow,
      AppTheme.islamicActiveGlow,
      AppTheme.islamicGreenActiveGlow,
      AppTheme.islamicSpecialActiveGlow,
    ];
    for (final accent in accents) {
      final fg = AppTheme.onColor(accent);
      expect(_contrast(fg, accent), greaterThanOrEqualTo(4.5),
          reason: 'on $accent');
      // White — the old foreground — failed on the gold/teal/cyan accents
    }
    expect(_contrast(Colors.white, AppTheme.islamicActiveGlow), lessThan(2));
  });

  testWidgets('StaggerIn skips its animation when reduce motion is on',
      (tester) async {
    await pumpUi(
      tester,
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: StaggerIn(index: 3, child: Text('still')),
      ),
    );
    expect(
      find.ancestor(of: find.text('still'), matching: find.byType(Opacity)),
      findsNothing,
    );
  });

  testWidgets('nav bar floats above the system navigation bar, labelled',
      (tester) async {
    const systemBar = 48.0;
    await pumpUi(
      tester,
      Stack(children: [FloatingNavBar(currentIndex: 1, onTap: (_) {})]),
      viewPadding: const EdgeInsets.only(bottom: systemBar),
    );
    final bar = tester.getRect(find.byType(ClipRRect).first);
    expect(
      bar.bottom,
      closeTo(640 - FloatingNavBar.navBarBottomMargin - systemBar, 0.5),
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Home')),
      containsSemantics(isSelected: true, isButton: true),
    );
    expect(find.bySemanticsLabel('Qibla'), findsOneWidget);
  });

  testWidgets('screen clocks pause while TickerMode is off', (tester) async {
    var ticks = 0;
    final enabled = ValueNotifier(true);
    await pumpUi(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: enabled,
        builder: (_, on, __) =>
            TickerMode(enabled: on, child: _Ticking(onTick: () => ticks++)),
      ),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(ticks, greaterThanOrEqualTo(2));

    enabled.value = false;
    await tester.pump();
    final paused = ticks;
    await tester.pump(const Duration(seconds: 5));
    expect(ticks, paused, reason: 'no ticks while hidden');

    enabled.value = true;
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(ticks, greaterThan(paused));
  });

  test('tour running state is observable (re-enables swiping)', () {
    var changes = 0;
    void listener() => changes++;
    AppTourService.running.addListener(listener);
    AppTourService.running.value = true;
    expect(AppTourService.isRunning, isTrue);
    AppTourService.running.value = false;
    expect(AppTourService.isRunning, isFalse);
    AppTourService.running.removeListener(listener);
    expect(changes, 2);
  });

  test('shared Hijri date rolls over to the next day', () async {
    SharedPreferences.setMockInitialValues({});
    final provider = HijriDateProvider.instance..resetForTesting();
    expect(identical(HijriDateProvider(), provider), isTrue);

    HijriDateProvider.now = () => DateTime(2026, 11, 30, 23, 59);
    await provider.initialize();
    final first = provider.hijriDate!;

    HijriDateProvider.now = () => DateTime(2026, 12, 1, 0, 1);
    provider.checkForNewDay();
    await provider.initialize();
    final second = provider.hijriDate!;
    expect(
      second.day == first.day + 1 || (second.day == 1 && second.month != first.month),
      isTrue,
      reason: '${first.day}/${first.month} → ${second.day}/${second.month}',
    );
    provider.resetForTesting();
    await provider.initialize(); // restore "today" for other tests
  });

  testWidgets('Controls back arrow is a single auto-mirroring icon in RTL',
      (tester) async {
    await pumpUi(tester, const ControlsScreen(), lang: 'ar', shell: false);
    await settle(tester);
    expect(find.byIcon(Icons.arrow_back_ios), findsOneWidget);
    expect(find.byIcon(Icons.arrow_forward_ios), findsNothing);
    final icon = tester.widget<Icon>(find.byIcon(Icons.arrow_back_ios));
    expect(icon.icon!.matchTextDirection, isTrue);
    expect(
      Directionality.of(tester.element(find.byIcon(Icons.arrow_back_ios))),
      TextDirection.rtl,
    );
  });

  testWidgets('RenderTapTarget is a semantics boundary', (tester) async {
    await pumpUi(
      tester,
      const Center(child: TapTarget(child: SizedBox(width: 10, height: 10))),
    );
    final render =
        tester.renderObject<RenderTapTarget>(find.byType(TapTarget));
    final config = SemanticsConfiguration();
    render.describeSemanticsConfiguration(config);
    expect(config.isSemanticBoundary, isTrue);
    expect(render.semanticBounds.width, 48);
  });

  test('semantic text colours meet 4.5:1 in Light and dark themes', () async {
    final theme = AppThemeProvider.instance;
    final original = theme.mode;
    try {
      await theme.setTheme(AppThemeMode.light);
      for (final bg in const [Colors.white, AppTheme.lightBackground]) {
        for (final fg in [
          AppTheme.currentSuccess,
          AppTheme.currentDanger,
          AppTheme.currentCaution,
          AppTheme.currentQuranGreen,
          AppTheme.currentTextMuted,
        ]) {
          expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5),
              reason: '$fg on $bg (light)');
        }
      }
      // The old constants failed on white cards
      expect(_contrast(const Color(0xFF4CAF50), Colors.white), lessThan(3));
      expect(_contrast(const Color(0xFFE57373), Colors.white), lessThan(3));

      await theme.setTheme(AppThemeMode.night);
      const navy = Color(0xFF0D1B2A);
      for (final fg in [
        AppTheme.currentSuccess,
        AppTheme.currentDanger,
        AppTheme.currentCaution,
        AppTheme.currentQuranGreen,
      ]) {
        expect(_contrast(fg, navy), greaterThanOrEqualTo(4.5),
            reason: '$fg on navy');
      }
    } finally {
      await theme.setTheme(original);
    }
  });

  testWidgets('PressableScale without callbacks has no press effect',
      (tester) async {
    await pumpUi(
      tester,
      const Center(child: PressableScale(child: Text('static'))),
    );
    expect(find.byType(AnimatedScale), findsNothing);
    expect(find.byType(GestureDetector), findsNothing);
  });

  testWidgets('Apply to all prayers asks for confirmation first',
      (tester) async {
    final service = AdhanSelectionService.instance;
    await tester.runAsync(service.initialize);
    await tester.runAsync(
      () => service.setSelectedAdhan('fajr', 'default'),
    );
    await pumpUi(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => AdhanSelectionSheet.show(
              context,
              prayerKey: 'dhuhr',
              prayerName: 'Dhuhr',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);

    final applyRow = find.bySemanticsLabel('Apply to All Prayers');
    await tester.ensureVisible(applyRow);
    await settle(tester);
    await tester.tap(applyRow);
    await settle(tester);
    expect(find.text('Apply to all prayers?'), findsOneWidget);

    // Cancel: nothing changes
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(service.getSelectedAdhan('fajr').id, 'default');

    // Confirm: all five prayers follow the selected adhan
    await tester.tap(applyRow);
    await settle(tester);
    await tester.tap(find.text('Apply'));
    await settle(tester);
    final dhuhr = service.getSelectedAdhan('dhuhr').id;
    for (final key in AdhanSelectionService.prayerKeys) {
      expect(service.getSelectedAdhan(key).id, dhuhr);
    }
  });

  testWidgets('4–5★ ratings invite to Google Play and stay open',
      (tester) async {
    await pumpUi(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => RateAppSheet.show(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    await tester.tap(find.byIcon(Icons.star_outline_rounded).last); // 5★
    await settle(tester);
    await tester.tap(find.text('Submit Rating'));
    await settle(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('Rate on Google Play'), findsOneWidget);
    expect(find.byType(RateAppSheet), findsOneWidget);
    expect(
      RateAppSheet.playStoreAppUri.toString(),
      'market://details?id=app.salati.prayer',
    );
  });

  testWidgets('system back returns to Home before the app can close',
      (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'Salati',
      packageName: 'app.salati.prayer',
      version: '3.1.0',
      buildNumber: '31',
      buildSignature: '',
    );
    await tester.runAsync(() async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('tour_completed', true);
      await prefs.setBool('battery_prompt_shown', true);
      await prefs.setBool('has_rated_app', true);
    });
    await pumpUi(tester, const AppShell(), shell: false);
    await settle(tester);

    Finder navItem(String label) => find.descendant(
          of: find.byType(FloatingNavBar),
          matching: find.bySemanticsLabel(label),
        );
    void expectHomeSelected(bool selected) => expect(
          tester.getSemantics(navItem('Home')),
          selected
              ? containsSemantics(isSelected: true)
              : isNot(containsSemantics(isSelected: true)),
        );

    expectHomeSelected(true);
    await tester.tap(navItem('Settings'));
    await settle(tester);
    expectHomeSelected(false);

    // Back on Settings → Home (the root route is not popped)
    final handled = await tester.binding.handlePopRoute();
    await settle(tester);
    expect(handled, isTrue);
    expectHomeSelected(true);
    expect(find.byType(AppShell), findsOneWidget);

    // Let the post-launch prompt chain finish before the test ends
    await tester.pump(const Duration(seconds: 5));
    await settle(tester);
  });
}
