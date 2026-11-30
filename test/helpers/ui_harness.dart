// Shared scaffolding for widget tests of real screens/sheets: locale,
// screen size, text scale, cached prayer data — without Firebase or
// platform plugins.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;

import 'package:adhan_app/core/localization/app_locale_controller.dart';
import 'package:adhan_app/core/localization/app_locale_provider.dart';
import 'package:adhan_app/core/theme/app_theme.dart';
import 'package:adhan_app/data/services/prayer_times_api_service.dart';
import 'package:adhan_app/domain/providers/hijri_date_provider.dart';
import 'package:adhan_app/domain/providers/prayer_times_api_provider.dart';
import 'package:adhan_app/presentation/widgets/glass_container.dart';

/// Batna, Algeria — the app's home town.
const double testLat = 35.5559;
const double testLng = 6.1741;

/// Prefs that make the app look fully set up, with today's prayer times.
Future<Map<String, Object>> buildCachedPrefs({String lang = 'en'}) async {
  tz_data.initializeTimeZones();
  final now = DateTime.now();
  final response = await PrayerTimesApiService().fetchPrayerTimesByCoordinates(
    latitude: testLat,
    longitude: testLng,
    method: CalculationMethodId.algeria,
    madhab: MadhabId.shafi,
    date: now,
  );
  return {
    'app_language': lang,
    'cached_setup_done': true,
    'cached_lat': testLat,
    'cached_lng': testLng,
    'cached_city_en': 'Batna',
    'cached_city_ar': 'باتنة',
    'cached_country_en': 'Algeria',
    'cached_country_ar': 'الجزائر',
    'cached_prayer_times_json': jsonEncode(response.toJson()),
    'cached_prayer_times_date': DateFormat('yyyy-MM-dd').format(now),
    'cached_method_id': CalculationMethodId.algeria.id,
    'prayer_journal_enabled': true,
    'show_sunrise': true,
  };
}

/// One-time setup (call from setUpAll — real async zone, so the shared
/// providers' long-lived timers are not tracked by the fake test clock).
Future<void> setUpUiHarness() async {
  AppTheme.useSystemFontsForTesting = true;
  SharedPreferences.setMockInitialValues(await buildCachedPrefs());
  for (final l in ['ar', 'en', 'fr']) {
    await initializeDateFormatting(l);
  }
  await PrayerTimesApiProvider.instance.reloadFromCache();
  await HijriDateProvider.instance.initialize();
}

/// Records layout overflows instead of failing immediately, so a test can
/// assert on the vertical ones (font metrics in tests are much wider than
/// on device, so horizontal overflows of text rows are only reported).
class OverflowRecorder {
  final List<String> vertical = [];
  final List<String> horizontal = [];
  final List<FlutterErrorDetails> other = [];
  void Function(FlutterErrorDetails)? _previous;

  void start() {
    _previous = FlutterError.onError;
    FlutterError.onError = (details) {
      final text = details.exceptionAsString();
      if (text.contains('overflowed by')) {
        if (text.contains('on the bottom') || text.contains('on the top')) {
          vertical.add(
            const bool.fromEnvironment('VERBOSE_OVERFLOW')
                ? details.toString()
                : text,
          );
        } else {
          horizontal.add(
            const bool.fromEnvironment('VERBOSE_OVERFLOW')
                ? details.toString()
                : text,
          );
        }
      } else if (text.contains('google_fonts') ||
          text.contains('GoogleFonts') ||
          text.contains('allowRuntimeFetching')) {
        // Fonts aren't bundled in tests; the fallback font is used.
      } else {
        other.add(details);
      }
    };
  }

  void stop() => FlutterError.onError = _previous;
}

/// Pumps [child] like the app does: locale provider + locale direction,
/// localizations, the given logical [size] and [textScale].
Future<void> pumpUi(
  WidgetTester tester,
  Widget child, {
  String lang = 'en',
  Size size = const Size(360, 640),
  double textScale = 1.0,
  EdgeInsets viewPadding = const EdgeInsets.only(top: 24, bottom: 24),
  bool shell = true,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  tester.view.padding = FakeViewPadding(
    top: viewPadding.top,
    bottom: viewPadding.bottom,
    left: viewPadding.left,
    right: viewPadding.right,
  );
  tester.view.viewPadding = FakeViewPadding(
    top: viewPadding.top,
    bottom: viewPadding.bottom,
    left: viewPadding.left,
    right: viewPadding.right,
  );
  addTearDown(tester.view.reset);

  final controller = AppLocaleController();
  await tester.runAsync(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_language', lang);
    await controller.initialize();
  });

  await tester.pumpWidget(
    ChangeNotifierProvider<PrayerTimesApiProvider>.value(
      value: PrayerTimesApiProvider.instance,
      child: AppLocaleProvider(
        controller: controller,
        child: MaterialApp(
          locale: Locale(lang),
          supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          builder: (context, appChild) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
            ),
            child: Directionality(
              textDirection: controller.textDirection,
              child: appChild!,
            ),
          ),
          home: shell
              ? Scaffold(
                  backgroundColor: const Color(0xFF0A1633),
                  body: GlassStyle(
                    isBlurLayer: false,
                    isContentLayer: true,
                    child: child,
                  ),
                )
              : child,
        ),
      ),
    ),
  );
}

/// Settles async work (prefs/cache futures) and a few frames.
Future<void> settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
}
