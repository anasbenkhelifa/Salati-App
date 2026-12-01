// The Qibla screen-edge glow: fades with alignment, never takes touches,
// honours reduce motion, and stays off without a live compass.

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:adhan_app/domain/providers/qibla_provider.dart';
import 'package:adhan_app/presentation/screens/qibla_screen.dart';

import 'helpers/ui_harness.dart';

Widget _host({
  required bool visible,
  bool reduceMotion = false,
  VoidCallback? onTap,
  Animation<double>? breath,
}) {
  return MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(360, 640),
        disableAnimations: reduceMotion,
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: TextButton(onPressed: onTap, child: const Text('under')),
          ),
          Positioned.fill(
            child: QiblaEdgeGlow(visible: visible, breath: breath),
          ),
        ],
      ),
    ),
  );
}

double _opacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.descendant(
        of: find.byType(QiblaEdgeGlow),
        matching: find.byType(AnimatedOpacity),
      ),
    )
    .opacity;

/// Whether the glow's opacity follows [breath].
bool _breathes(WidgetTester tester, Animation<double> breath) => tester
    .widgetList<FadeTransition>(
      find.descendant(
        of: find.byType(QiblaEdgeGlow),
        matching: find.byType(FadeTransition),
      ),
    )
    .any((f) => identical(f.opacity, breath));

void main() {
  setUpAll(setUpUiHarness);

  testWidgets('fades in on alignment and out when leaving it',
      (tester) async {
    await tester.pumpWidget(_host(visible: false));
    expect(_opacity(tester), 0);

    await tester.pumpWidget(_host(visible: true));
    expect(_opacity(tester), 1);
    final fade = tester.renderObject<RenderAnimatedOpacity>(
      find.descendant(
        of: find.byType(QiblaEdgeGlow),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(fade.opacity.value, inExclusiveRange(0, 1),
        reason: 'fades in, not a snap');
    await tester.pumpAndSettle();
    expect(fade.opacity.value, 1);

    await tester.pumpWidget(_host(visible: false));
    await tester.pumpAndSettle();
    expect(fade.opacity.value, 0);
  });

  testWidgets('never intercepts touches', (tester) async {
    var taps = 0;
    await tester.pumpWidget(_host(visible: true, onTap: () => taps++));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(4, 4)); // right on the glowing edge
    await tester.tapAt(const Offset(180, 320));
    expect(taps, 2);
  });

  testWidgets('reduce motion: shows and hides without fading or breathing',
      (tester) async {
    final breath = AnimationController(vsync: const TestVSync());
    addTearDown(breath.dispose);
    await tester.pumpWidget(
      _host(visible: false, reduceMotion: true, breath: breath),
    );
    await tester.pumpWidget(
      _host(visible: true, reduceMotion: true, breath: breath),
    );
    final fade = tester.renderObject<RenderAnimatedOpacity>(
      find.descendant(
        of: find.byType(QiblaEdgeGlow),
        matching: find.byType(AnimatedOpacity),
      ),
    );
    await tester.pump();
    expect(fade.opacity.value, 1);
    expect(_breathes(tester, breath), isFalse);
  });

  testWidgets('breathes while aligned when motion is allowed',
      (tester) async {
    final breath = AnimationController(vsync: const TestVSync());
    addTearDown(breath.dispose);
    await tester.pumpWidget(_host(visible: true, breath: breath));
    expect(_breathes(tester, breath), isTrue);
  });

  testWidgets('stays off without a locked compass',
      (tester) async {
    await pumpUi(tester, const Stack(children: [
      QiblaScreen(),
      Positioned.fill(child: QiblaAlignmentGlow()),
    ]));
    await settle(tester);
    expect(QiblaProvider.instance!.showsAlignment, isFalse);
    expect(_opacity(tester), 0);
  });
}
