// Liquid-glass controls: LiquidSwitch, LiquidSegmented and the floating
// nav bar's lens following the pages.

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/core/theme/app_theme.dart';
import 'package:adhan_app/core/theme/app_theme_provider.dart';

import 'package:adhan_app/core/tour/app_tour_service.dart';
import 'package:adhan_app/presentation/widgets/app_option_tile.dart';
import 'package:adhan_app/presentation/widgets/floating_nav_bar.dart';
import 'package:adhan_app/presentation/widgets/liquid_segmented.dart';
import 'package:adhan_app/presentation/widgets/liquid_switch.dart';
import 'package:adhan_app/presentation/widgets/tasbih_sheet.dart';

import 'helpers/ui_harness.dart';

/// A switch whose value lives in the test.
class _SwitchHost extends StatefulWidget {
  const _SwitchHost({this.enabled = true});
  final bool enabled;

  @override
  State<_SwitchHost> createState() => _SwitchHostState();
}

class _SwitchHostState extends State<_SwitchHost> {
  bool value = false;
  int changes = 0;

  @override
  Widget build(BuildContext context) => Center(
    child: LiquidSwitch(
      value: value,
      semanticLabel: 'Adhan',
      onChanged:
          widget.enabled
              ? (v) => setState(() {
                value = v;
                changes++;
              })
              : null,
    ),
  );
}

void main() {
  test('Light: the off switch reaches 3:1 (knob and track vs white)', () async {
    await AppThemeProvider.instance.setTheme(AppThemeMode.light);
    double ratio(Color a, Color b) {
      final la = a.computeLuminance(), lb = b.computeLuminance();
      final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }
    expect(ratio(const Color(0xFFFFFFFF), AppTheme.currentSwitchOffTrack),
        greaterThanOrEqualTo(3.0));
  });

  setUpAll(setUpUiHarness);

  group('LiquidSwitch', () {
    testWidgets('tap toggles; semantics report toggled + enabled', (
      tester,
    ) async {
      await pumpUi(tester, const _SwitchHost());
      final state = tester.state<_SwitchHostState>(find.byType(_SwitchHost));

      expect(
        tester.getSemantics(find.bySemanticsLabel('Adhan')),
        containsSemantics(
          hasToggledState: true,
          isToggled: false,
          hasEnabledState: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byType(LiquidSwitch));
      await tester.pumpAndSettle();
      expect(state.value, isTrue);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Adhan')),
        containsSemantics(hasToggledState: true, isToggled: true),
      );
      await tester.tap(find.byType(LiquidSwitch));
      await tester.pumpAndSettle();
      expect(state.value, isFalse);
      expect(state.changes, 2);
    });

    testWidgets('48dp touch target around a smaller visual', (tester) async {
      await pumpUi(tester, const _SwitchHost());
      final node = tester.getSemantics(find.bySemanticsLabel('Adhan'));
      expect(node.rect.width, greaterThanOrEqualTo(48));
      expect(node.rect.height, greaterThanOrEqualTo(48));
      // A tap just below the 32dp-high track still toggles it
      final center = tester.getCenter(find.byType(CustomPaint).last);
      await tester.tapAt(center + const Offset(0, 21));
      await tester.pumpAndSettle();
      expect(
        tester.state<_SwitchHostState>(find.byType(_SwitchHost)).value,
        isTrue,
      );
    });

    testWidgets('disabled: no change, reported as disabled', (tester) async {
      await pumpUi(tester, const _SwitchHost(enabled: false));
      await tester.tap(find.byType(LiquidSwitch));
      await tester.pumpAndSettle();
      expect(
        tester.state<_SwitchHostState>(find.byType(_SwitchHost)).value,
        isFalse,
      );
      expect(
        tester.getSemantics(find.bySemanticsLabel('Adhan')),
        containsSemantics(hasEnabledState: true, isEnabled: false),
      );
    });

    testWidgets('drag flips only past the middle (hysteresis)', (tester) async {
      await pumpUi(tester, const _SwitchHost());
      final state = tester.state<_SwitchHostState>(find.byType(_SwitchHost));
      // A slow nudge (just past the touch slop) springs back
      await tester.timedDrag(
        find.byType(LiquidSwitch),
        const Offset(kTouchSlop + 6, 0),
        const Duration(milliseconds: 600),
      );
      await tester.pumpAndSettle();
      expect(state.value, isFalse);
      expect(state.changes, 0);
      // Slowly all the way across turns it on
      await tester.timedDrag(
        find.byType(LiquidSwitch),
        const Offset(kTouchSlop + 22, 0),
        const Duration(milliseconds: 600),
      );
      await tester.pumpAndSettle();
      expect(state.value, isTrue);
      expect(state.changes, 1);
      // A quick flick back turns it off
      await tester.drag(find.byType(LiquidSwitch), const Offset(-40, 0));
      await tester.pumpAndSettle();
      expect(state.value, isFalse);
      expect(state.changes, 2);
    });

    testWidgets('RTL: dragging toward the left turns it on', (tester) async {
      await pumpUi(tester, const _SwitchHost(), lang: 'ar');
      final state = tester.state<_SwitchHostState>(find.byType(_SwitchHost));
      await tester.drag(find.byType(LiquidSwitch), const Offset(40, 0));
      await tester.pumpAndSettle();
      expect(state.value, isFalse);
      await tester.drag(find.byType(LiquidSwitch), const Offset(-40, 0));
      await tester.pumpAndSettle();
      expect(state.value, isTrue);
    });

    testWidgets('reduce motion: the knob jumps, nothing keeps animating', (
      tester,
    ) async {
      await pumpUi(
        tester,
        const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: _SwitchHost(),
        ),
      );
      await tester.tap(find.byType(LiquidSwitch));
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('AppOptionTile.toggle: one labelled, toggled node; the tile '
        'and the switch both toggle', (tester) async {
      var value = false;
      await pumpUi(
        tester,
        StatefulBuilder(
          builder:
              (context, setState) => Center(
                child: AppOptionTile.toggle(
                  icon: Icons.alarm,
                  title: 'Pre-adhan reminder',
                  value: value,
                  onChanged: (v) => setState(() => value = v),
                ),
              ),
        ),
      );
      expect(find.byType(Switch), findsNothing);
      expect(find.byType(LiquidSwitch), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Pre-adhan reminder')),
        containsSemantics(hasToggledState: true, isToggled: false),
      );
      await tester.tap(find.text('Pre-adhan reminder'));
      await tester.pumpAndSettle();
      expect(value, isTrue);
      await tester.tap(find.byType(LiquidSwitch));
      await tester.pumpAndSettle();
      expect(value, isFalse);
    });
  });

  group('LiquidSegmented', () {
    Widget host(List<String> picks, {String selected = 'b'}) => StatefulBuilder(
      builder:
          (context, setState) => Center(
            child: SizedBox(
              width: 320,
              child: LiquidSegmented<String>(
                segments: const [
                  LiquidSegment(value: 'a', label: 'Alpha'),
                  LiquidSegment(value: 'b', label: 'Beta'),
                  LiquidSegment(value: 'c', label: 'Gamma'),
                ],
                selected: selected,
                onChanged:
                    (v) => setState(() {
                      picks.add(v);
                      selected = v;
                    }),
              ),
            ),
          ),
    );

    testWidgets(
      'picks a new option; re-tapping the selected one does nothing',
      (tester) async {
        final picks = <String>[];
        await pumpUi(tester, host(picks));
        expect(
          tester.getSemantics(find.bySemanticsLabel('Beta')),
          containsSemantics(
            isButton: true,
            hasSelectedState: true,
            isSelected: true,
            isInMutuallyExclusiveGroup: true,
            hasTapAction: true,
          ),
        );
        expect(
          tester.getSemantics(find.bySemanticsLabel('Gamma')),
          containsSemantics(
            isButton: true,
            hasSelectedState: true,
            isSelected: false,
          ),
        );

        await tester.tap(find.text('Beta'));
        await tester.pumpAndSettle();
        expect(picks, isEmpty);

        await tester.tap(find.text('Gamma'));
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.hasRunningAnimations, isTrue); // the pill is travelling
        await tester.pumpAndSettle();
        expect(picks, ['c']);
        expect(
          tester.getSemantics(find.bySemanticsLabel('Gamma')),
          containsSemantics(isSelected: true),
        );
        await tester.tap(find.text('Gamma'));
        await tester.pumpAndSettle();
        expect(picks, ['c']);
      },
    );

    testWidgets('options are 48dp tall and follow RTL order', (tester) async {
      await pumpUi(tester, host([]), lang: 'ar');
      final a = tester.getRect(find.bySemanticsLabel('Alpha'));
      final b = tester.getRect(find.bySemanticsLabel('Beta'));
      expect(a.height, greaterThanOrEqualTo(48));
      expect(
        a.center.dx,
        greaterThan(b.center.dx),
      ); // first option on the right
    });

    testWidgets('long labels at 2x text fall back to one column, no overflow', (
      tester,
    ) async {
      final recorder = OverflowRecorder()..start();
      try {
        await pumpUi(
          tester,
          host([]),
          lang: 'fr',
          textScale: 2.0,
          size: const Size(320, 640),
        );
      } finally {
        recorder.stop();
      }
      expect(recorder.horizontal, isEmpty);
      expect(recorder.vertical, isEmpty);
      final a = tester.getRect(find.bySemanticsLabel('Alpha'));
      final b = tester.getRect(find.bySemanticsLabel('Beta'));
      expect(b.top, greaterThan(a.top)); // stacked
    });
  });

  group('Tasbih sheet', () {
    testWidgets('re-tapping the selected phrase or target keeps the count', (
      tester,
    ) async {
      await pumpUi(
        tester,
        Builder(
          builder:
              (context) => Center(
                child: TextButton(
                  onPressed: () => TasbihSheet.show(context),
                  child: const Text('open'),
                ),
              ),
        ),
        size: const Size(400, 900),
      );
      await tester.tap(find.text('open'));
      await settle(tester);

      final counter = find.bySemanticsLabel(RegExp(r'count \d+\. Tap'));
      for (var i = 0; i < 3; i++) {
        await tester.tap(counter);
        await tester.pump();
      }
      expect(find.bySemanticsLabel(RegExp(r'count 3\.')), findsOneWidget);

      final target = find.byKey(const ValueKey('tasbihTargetPicker'));
      final phrase = find.byKey(const ValueKey('tasbihPhrasePicker'));
      expect(target, findsOneWidget);
      expect(phrase, findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);

      // Re-tap the selected target (33) and the selected phrase
      await tester.tap(find.descendant(of: target, matching: find.text('33')));
      await settle(tester);
      await tester.tap(
        find.descendant(of: phrase, matching: find.text('SubhanAllah')),
      );
      await settle(tester);
      expect(find.bySemanticsLabel(RegExp(r'count 3\.')), findsOneWidget);
      expect(
        tester.getSemantics(
          find.descendant(of: target, matching: find.bySemanticsLabel('33')),
        ),
        containsSemantics(isSelected: true),
      );

      // A different target starts over
      await tester.tap(find.descendant(of: target, matching: find.text('99')));
      await settle(tester);
      expect(find.bySemanticsLabel(RegExp(r'count 0\.')), findsOneWidget);
      expect(
        tester.getSemantics(
          find.descendant(of: target, matching: find.bySemanticsLabel('99')),
        ),
        containsSemantics(isSelected: true),
      );
    });
    testWidgets('moves on to the next phrase by itself at the target', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({}); // fresh counter: SubhanAllah, 33
      await pumpUi(
        tester,
        Builder(
          builder:
              (context) => Center(
                child: TextButton(
                  onPressed: () => TasbihSheet.show(context),
                  child: const Text('open'),
                ),
              ),
        ),
        size: const Size(400, 900),
      );
      await tester.tap(find.text('open'));
      await settle(tester);

      final counter = find.bySemanticsLabel(RegExp(r'count \d+\. Tap'));
      for (var i = 0; i < 33; i++) {
        await tester.tap(counter);
        await tester.pump();
      }
      // "33 / 33" stays a moment…
      expect(find.bySemanticsLabel(RegExp(r'count 33\.')), findsOneWidget);
      // …then the next phrase starts at 0 with no further tap
      await tester.pump(const Duration(milliseconds: 950));
      await settle(tester);
      expect(find.bySemanticsLabel(RegExp(r'count 0\.')), findsOneWidget);
      expect(find.text('Alhamdulillah'), findsWidgets);
    });
  });

  group('FloatingNavBar lens', () {
    Future<(PageController, List<int>)> pumpBar(
      WidgetTester tester, {
      bool reduceMotion = false,
    }) async {
      final controller = PageController(initialPage: 1);
      addTearDown(controller.dispose);
      final taps = <int>[];
      var index = 1;
      Widget child = StatefulBuilder(
        builder: (context, setState) {
          return Stack(
            children: [
              Positioned.fill(
                child: PageView(
                  controller: controller,
                  onPageChanged: (i) => setState(() => index = i),
                  children: List.generate(4, (i) => Center(child: Text('$i'))),
                ),
              ),
              FloatingNavBar(
                currentIndex: index,
                pageController: controller,
                onTap: (i) {
                  taps.add(i);
                  controller.animateToPage(
                    i,
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOutCubic,
                  );
                },
              ),
            ],
          );
        },
      );
      if (reduceMotion) {
        child = MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: child,
        );
      }
      await pumpUi(tester, child);
      await tester.pumpAndSettle();
      return (controller, taps);
    }

    FloatingNavBarState bar(WidgetTester tester) =>
        tester.state<FloatingNavBarState>(find.byType(FloatingNavBar));

    testWidgets('follows the page position while swiping', (tester) async {
      final (controller, _) = await pumpBar(tester);
      expect(bar(tester).lensPosition, closeTo(1, 1e-6));

      // Mid-swipe: finger down, page dragged 40% toward page 2
      final gesture = await tester.startGesture(const Offset(300, 300));
      await gesture.moveBy(const Offset(-20, 0)); // past the touch slop
      await gesture.moveBy(const Offset(-124, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(controller.page, greaterThan(1.2));
      expect(bar(tester).lensPosition, closeTo(controller.page!, 1e-6));

      await gesture.up();
      await tester.pumpAndSettle();
      expect(bar(tester).lensPosition, closeTo(controller.page!, 1e-6));
      expect(bar(tester).lensStretch, 1.0);
    });

    testWidgets('stretches while travelling, settles back to rest', (
      tester,
    ) async {
      final (controller, _) = await pumpBar(tester);
      controller.animateToPage(
        3,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
      var maxStretch = 1.0;
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(bar(tester).lensPosition, closeTo(controller.page!, 1e-6));
        if (bar(tester).lensStretch > maxStretch) {
          maxStretch = bar(tester).lensStretch;
        }
      }
      expect(maxStretch, greaterThan(1.15));
      await tester.pumpAndSettle();
      expect(bar(tester).lensPosition, 3);
      expect(bar(tester).lensStretch, 1.0);
    });

    testWidgets('reduce motion: follows without stretching', (tester) async {
      final (controller, _) = await pumpBar(tester, reduceMotion: true);
      controller.animateToPage(
        3,
        duration: const Duration(milliseconds: 400),
        curve: Curves.linear,
      );
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(bar(tester).lensStretch, 1.0);
        expect(bar(tester).lensPosition, closeTo(controller.page!, 1e-6));
      }
      await tester.pumpAndSettle();
    });

    testWidgets('dragging along the bar opens the tab under the finger', (
      tester,
    ) async {
      final (controller, taps) = await pumpBar(tester);
      final home = tester.getCenter(find.bySemanticsLabel('Home'));
      final settings = tester.getCenter(find.bySemanticsLabel('Settings'));
      final gesture = await tester.startGesture(home);
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveTo(settings);
      await tester.pump(const Duration(milliseconds: 16));
      expect(bar(tester).lensPosition, closeTo(3, 0.05));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, [3]);
      expect(controller.page, 3);
      expect(bar(tester).lensPosition, 3);
    });

    testWidgets('no bar drag during the tour', (tester) async {
      final (_, taps) = await pumpBar(tester);
      AppTourService.running.value = true;
      addTearDown(() => AppTourService.running.value = false);
      await tester.pump();
      await tester.dragFrom(
        tester.getCenter(find.bySemanticsLabel('Home')),
        const Offset(150, 0),
      );
      await tester.pumpAndSettle();
      expect(taps, isEmpty);
    });

    testWidgets('tour starting mid-drag releases the lens; nothing ticks', (
      tester,
    ) async {
      final (_, taps) = await pumpBar(tester);
      addTearDown(() => AppTourService.running.value = false);
      final gesture = await tester.startGesture(
          tester.getCenter(find.bySemanticsLabel('Home')));
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump(const Duration(milliseconds: 16));
      AppTourService.running.value = true;
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, isEmpty);
      expect(bar(tester).lensPosition, closeTo(1, 1e-6));
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('press, hold, then slide still drags the lens', (
      tester,
    ) async {
      final (_, taps) = await pumpBar(tester);
      final gesture = await tester.startGesture(
          tester.getCenter(find.bySemanticsLabel('Home')));
      await tester.pump(const Duration(milliseconds: 700)); // a long hold
      await gesture.moveBy(const Offset(20, 0));
      await gesture.moveTo(tester.getCenter(find.bySemanticsLabel('Settings')));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(taps, [3]);
    });
  });
}
