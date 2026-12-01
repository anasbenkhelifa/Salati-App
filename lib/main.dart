import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry, LicenseEntryWithLineBreaks;
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'core/theme/app_theme.dart';
import 'core/theme/app_theme_provider.dart';
import 'core/localization/app_locale_controller.dart';
import 'core/localization/app_locale_provider.dart';
import 'core/localization/strings.dart';
import 'presentation/navigation/app_shell.dart';
import 'package:provider/provider.dart';
import 'notification_manager.dart';
import 'data/services/adhan_selection_service.dart';
import 'domain/providers/prayer_times_api_provider.dart';
import 'data/services/prayer_times_cache_service.dart';
import 'data/services/prayer_cache_builder.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'dart:ui' show DartPluginRegistrant, PlatformDispatcher;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'firebase_options.dart';
import 'data/services/analytics_service.dart';
import 'data/services/push_notification_service.dart';
import 'services/update_service.dart';
import 'services/update_notifier.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'data/services/notification_service.dart';
import 'presentation/widgets/ui_settings.dart';

/// Headless entry point started by the native background job
/// (BackgroundRefreshJob.kt) when the app hasn't been opened for a long time
/// and the pre-calculated prayer times are running out. Recomputes them from
/// the saved settings — no UI, no Firebase — then reports back so the native
/// side can re-arm alarms and shut the engine down.
@pragma('vm:entry-point')
Future<void> backgroundRefreshMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  const channel = MethodChannel('com.example.adhan_app/background');
  var ok = false;
  try {
    ok = await refreshPrayerCacheFromSavedSettings();
  } finally {
    await channel.invokeMethod('done', ok);
  }
}

/// Headless entry point for the daily update check (UpdateCheckJob.kt).
///
/// The in-app check runs only when the app is opened, and many people never
/// open it (the adhan works on its own). This reads Remote Config and posts
/// the "update available" notification once per version, in the user's
/// language. Tapping it opens the app straight into the download.
@pragma('vm:entry-point')
Future<void> backgroundUpdateCheckMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  const channel = MethodChannel('com.example.adhan_app/update_check');
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).timeout(const Duration(seconds: 15));
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(const InitializationSettings(
      android: AndroidInitializationSettings('ic_stat_adhan'),
    ));
    final prefs = await SharedPreferences.getInstance();
    final lang = prefs.getString('app_language') ?? 'ar';
    final info = await UpdateNotifier(plugin)
        .checkAndNotify(languageCode: lang)
        .timeout(const Duration(seconds: 40));
    // print, not debugPrint: debugPrint is throttled and the engine is
    // destroyed right after "done", which would drop the line
    // ignore: avoid_print
    print('[backgroundUpdateCheck] latest='
        '${UpdateService.latestVersion()} available=${info.available}');
  } catch (e) {
    // ignore: avoid_print
    print('[backgroundUpdateCheck] failed: $e');
  } finally {
    await channel.invokeMethod('done');
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tz_data.initializeTimeZones();

  // Fonts are bundled in assets/google_fonts — never hit the network (a
  // failed fetch used to retry every frame offline and log fatal errors).
  GoogleFonts.config.allowRuntimeFetching = false;
  LicenseRegistry.addLicense(() async* {
    for (final f in const ['tajawal', 'spacegrotesk', 'amiri']) {
      final text = await rootBundle.loadString('assets/google_fonts/OFL-$f.txt');
      yield LicenseEntryWithLineBreaks(const ['google_fonts'], text);
    }
  });

  // Firebase is optional for the app to work (prayer times, alarms and the
  // UI are fully offline): a failure here must never stop the app starting.
  var firebaseReady = false;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    ).timeout(const Duration(seconds: 8));
    firebaseReady = true;
  } catch (e) {
    debugPrint('[main] Firebase unavailable: $e');
  }

  if (firebaseReady) {
    // Respect the user's "Share anonymous usage data" choice
    await AnalyticsService.instance.applyUsageDataPreference();

    // Crashlytics. These handlers only see errors that were CAUGHT by the
    // framework/zone (the app keeps running), so they are non-fatal —
    // recording them as fatal inflated the crash rate. Real crashes are
    // captured by Crashlytics natively.
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      FirebaseCrashlytics.instance.recordFlutterError(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      FirebaseCrashlytics.instance.recordError(error, stack, fatal: false);
      return true;
    };

    // Log app open and set user properties for analytics segmentation
    AnalyticsService.instance.logAppOpened();
    AnalyticsService.instance.setUserProperties();

    // Register the device for push notifications (FCM) — non-blocking.
    PushNotificationService.instance.initialize();

    // Remote feature flags (feature_journal…) apply to every install, not
    // only sideloaded ones that run the update check. Non-blocking; screens
    // re-read the flags when it lands.
    UpdateService.ensureFetched().then((_) {
      UiSettings.notifyChanged();
      // A remotely disabled journal also drops its pending nudges
      if (!UpdateService.isFeatureEnabled('journal')) {
        NotificationService().syncPrayedReminders();
      }
    });
  }

  // Initialize date formatting and theme in parallel
  await Future.wait([
    initializeDateFormatting('ar'),
    initializeDateFormatting('en'),
    initializeDateFormatting('fr'),
    AppThemeProvider.instance.initialize(),
    AdhanSelectionService.instance.initialize(),
  ]);

  // Migrate any older cache schema before the provider reads it
  await PrayerTimesCacheService().migrateIfNeeded();

  // Initialize PrayerTimes centrally
  await PrayerTimesApiProvider.instance.initialize();

  // Resolve the saved (or device) language BEFORE the first frame, so
  // English/French users never see an Arabic RTL frame flip to LTR.
  final localeController = AppLocaleController();
  await localeController.initialize();

  runApp(
    ChangeNotifierProvider.value(
      value: PrayerTimesApiProvider.instance,
      child: AdhanApp(localeController: localeController),
    ),
  );
}

class AdhanApp extends StatefulWidget {
  /// Locale controller, ideally already initialized (see [main]).
  final AppLocaleController? localeController;

  const AdhanApp({super.key, this.localeController});

  @override
  State<AdhanApp> createState() => _AdhanAppState();
}

class _AdhanAppState extends State<AdhanApp> {
  late final AppLocaleController _localeController =
      widget.localeController ?? AppLocaleController();

  @override
  void initState() {
    super.initState();
    // No-op when main() already initialized it; otherwise loads the saved
    // preference (and tells native code the language)
    _localeController.initialize();
    // Listen to theme changes
    AppThemeProvider.instance.addListener(_onThemeChange);
  }

  @override
  void dispose() {
    AppThemeProvider.instance.removeListener(_onThemeChange);
    _localeController.dispose();
    super.dispose();
  }

  void _onThemeChange() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return AppLocaleProvider(
      controller: _localeController,
      child: AnimatedBuilder(
        animation: _localeController,
        builder: (context, child) {
          return MaterialApp(
            // Task-switcher label in the app language (صلاتي / Salati)
            onGenerateTitle: (context) => t(context, 'appName'),
            debugShowCheckedModeBanner: false,

            // Locale from controller
            locale: _localeController.locale,
            supportedLocales: const [Locale('ar'), Locale('en'), Locale('fr')],

            // Localization delegates for proper MaterialLocalizations
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],

            // Safe builder: wrap with Directionality + clamp the system font
            // scale. Layout tests cover every screen/sheet up to 2.0×
            // (test/screen_layout_test.dart), Android's largest font size.
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(
                  textScaler: media.textScaler.clamp(
                    minScaleFactor: 0.85,
                    maxScaleFactor: 2.0,
                  ),
                ),
                child: Directionality(
                  textDirection: _localeController.textDirection,
                  child: child ?? const SizedBox.shrink(),
                ),
              );
            },

            // Theme - uses current mode
            theme: AppTheme.currentTheme,

            // Home with notification manager
            home: const NotificationManager(child: AppShell()),
          );
        },
      ),
    );
  }
}
