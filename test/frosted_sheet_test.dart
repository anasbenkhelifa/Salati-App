// Frosted sheets: legibility over the frozen background copy, alignment of
// that copy with the screen, and the solid fallback.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:adhan_app/core/theme/app_theme.dart';
import 'package:adhan_app/core/theme/app_theme_provider.dart';
import 'package:adhan_app/presentation/widgets/app_sheet.dart';
import 'package:adhan_app/presentation/widgets/living_background.dart';

import 'helpers/ui_harness.dart';

double _contrast(Color fg, Color bg) {
  // Translucent text colours are seen blended over the surface
  final a = Color.alphaBlend(fg, bg).computeLuminance();
  final b = bg.computeLuminance();
  final hi = a > b ? a : b;
  final lo = a > b ? b : a;
  return (hi + 0.05) / (lo + 0.05);
}

Widget _opener() => Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => AppSheet.show(
            context,
            builder: (_) => const AppSheet(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('sheet body'),
              ),
            ),
          ),
          child: const Text('open'),
        ),
      ),
    );

void main() {
  setUpAll(setUpUiHarness);

  test('text keeps 4.5:1 on every colour of the frosted sheet', () async {
    final theme = AppThemeProvider.instance;
    final original = theme.mode;
    try {
      for (final mode in const [
        AppThemeMode.light,
        AppThemeMode.night,
        AppThemeMode.islamic,
        AppThemeMode.islamicGreen,
      ]) {
        await theme.setTheme(mode);
        // No event, Ramadan and Eid pattern tints (see AppShell)
        for (final event in const [
          null,
          Color(0xFFFFB347),
          Color(0xFFFFD27D),
        ]) {
          for (final bg in SheetFrost.backdropExtremes(eventTint: event)) {
            for (final fg in [
              AppTheme.currentTextPrimary,
              AppTheme.currentTextSecondary,
              AppTheme.currentTextMuted,
              AppTheme.currentSuccess,
              AppTheme.currentDanger,
              AppTheme.currentCaution,
            ]) {
              expect(_contrast(fg, bg), greaterThanOrEqualTo(4.5),
                  reason: '$fg on $bg ($mode, event $event)');
            }
          }
        }
      }
    } finally {
      await theme.setTheme(original);
    }
  });

  group('AppSheet backdrop', () {
    late ui.Image image;

    setUp(() async {
      await AppThemeProvider.instance.setTheme(AppThemeMode.night);
    });

    tearDown(() async {
      LivingBackground.debugPublishBackdrop(null, Size.zero);
      await AppThemeProvider.instance.setTheme(AppThemeMode.islamic);
    });

    testWidgets('paints the pattern lined up with the screen',
        (tester) async {
      image = (await tester.runAsync(
        () => createTestImage(width: 1160, height: 1440),
      ))!;
      LivingBackground.debugPublishBackdrop(image, const Size(360, 640));
      await pumpUi(tester, _opener());
      await tester.tap(find.text('open'));
      await settle(tester);

      final surface = find.byType(FrostedSheetSurface);
      expect(surface, findsOneWidget);
      final render = tester.renderObject<RenderFrostedSheetSurface>(surface);
      final topLeft = tester.getTopLeft(surface);
      // Sheet sits at the bottom of the screen, below its top edge
      expect(topLeft.dy, greaterThan(0));
      // Image pixel (0,0) is lattice (-400,-400) at phase 0 → painting at
      // the render object's origin must undo the sheet's screen offset.
      Offset? drawnAt;
      expect(
        render,
        paints
          ..rect() // screen-aligned gradient
          ..rect() // tint
          ..something((method, args) {
            if (method != #drawImage) return false;
            drawnAt = args.whereType<Offset>().first;
            return true;
          }),
      );
      expect(drawnAt!.dx, moreOrLessEquals(-400 - topLeft.dx));
      expect(drawnAt!.dy, moreOrLessEquals(-400 - topLeft.dy));
      expect(find.text('sheet body'), findsOneWidget);
    });

    testWidgets('falls back to the solid sheet without a backdrop',
        (tester) async {
      LivingBackground.debugPublishBackdrop(null, Size.zero);
      await pumpUi(tester, _opener());
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.byType(FrostedSheetSurface), findsNothing);
      expect(find.text('sheet body'), findsOneWidget);
    });

    testWidgets('Special theme keeps the solid sheet', (tester) async {
      image = (await tester.runAsync(
        () => createTestImage(width: 1160, height: 1440),
      ))!;
      LivingBackground.debugPublishBackdrop(image, const Size(360, 640));
      await AppThemeProvider.instance.setTheme(AppThemeMode.islamicSpecial);
      await pumpUi(tester, _opener());
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.byType(FrostedSheetSurface), findsNothing);
    });

    testWidgets('a sheet over a pushed page (background hidden) stays solid',
        (tester) async {
      image = (await tester.runAsync(
        () => createTestImage(width: 1160, height: 1440),
      ))!;
      LivingBackground.debugPublishBackdrop(image, const Size(360, 640),
          onScreen: false);
      await pumpUi(tester, _opener());
      await tester.tap(find.text('open'));
      await settle(tester);
      expect(find.byType(FrostedSheetSurface), findsNothing);
    });
  });
}
