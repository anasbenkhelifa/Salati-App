import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_theme_provider.dart';
import '../widgets/pressable_scale.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../core/tour/tour_key_registry.dart';
import '../../core/tour/app_tour_service.dart';
import '../../domain/providers/qibla_provider.dart';
import '../../data/services/adhan_alarm_service.dart';
import '../../data/services/notification_service.dart';
import '../widgets/app_option_tile.dart';
import '../../data/services/prayer_times_api_service.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import '../navigation/app_shell.dart';
import '../../notification_manager.dart';
import '../../data/services/analytics_service.dart';
import '../widgets/glass_container.dart';
import '../widgets/ui_settings.dart';
import '../widgets/app_sheet.dart';
import '../../data/services/prayer_method_resolver.dart';
import '../../domain/providers/hijri_date_provider.dart';
import '../widgets/calculation_options_sheets.dart';
import '../widgets/reliability_banner.dart';
import 'dart:io' show Platform;
import 'package:device_info_plus/device_info_plus.dart';
import 'reliability_screen.dart';
import '../../data/services/reliability_service.dart';

/// Controls screen with full-screen notification, compass haptics, and theme settings
class ControlsScreen extends StatefulWidget {
  const ControlsScreen({super.key});

  @override
  State<ControlsScreen> createState() => _ControlsScreenState();
}

class _ControlsScreenState extends State<ControlsScreen> {
  bool _maxVolumeOverrideEnabled = false;
  bool _adhanFadeIn = false;
  bool _preAdhanEnabled = false;
  bool _journalEnabled = true;
  bool _isDisposed = false;

  // Live Notification Mode
  // 0: Disabled, 1: Static, 2: Dynamic
  int _liveNotifMode = 1;
  bool _liveUpdateEnabled = false;
  bool _supportsLiveUpdates = false;
  bool _widgetMaterialYou = false;
  bool _usageDataEnabled = true;
  bool _showSunrise = true;
  bool _alarmClockMode = true;
  bool _showNightTimes = true;
  bool _supportsMaterialYou = false;

  @override
  void initState() {
    super.initState();
    // Load initial state from provider
    _loadSettings();
    AnalyticsService.isUsageDataEnabled().then((v) {
      if (mounted) setState(() => _usageDataEnabled = v);
    });
    // Listen to provider changes (compass haptics toggle)
    QiblaProvider.instance?.addListener(_onProviderChange);
    QiblaProvider.instance?.loadSettings();
    AppThemeProvider.instance.addListener(_onThemeChange);
    // Calculation options / Hijri / reliability subtitles
    PrayerTimesApiProvider.instance.addListener(_onProviderChange);
    HijriDateProvider.instance.addListener(_onProviderChange);
    ReliabilityStatus.instance.addListener(_onProviderChange);
    ReliabilityStatus.instance.refresh();
  }

  @override
  void dispose() {
    _isDisposed = true;
    QiblaProvider.instance?.removeListener(_onProviderChange);
    AppThemeProvider.instance.removeListener(_onThemeChange);
    PrayerTimesApiProvider.instance.removeListener(_onProviderChange);
    HijriDateProvider.instance.removeListener(_onProviderChange);
    ReliabilityStatus.instance.removeListener(_onProviderChange);
    super.dispose();
  }

  void _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (_isDisposed) return;
    if (mounted) {
      setState(() {
        _maxVolumeOverrideEnabled =
            prefs.getBool('max_volume_override') ?? false;
        _adhanFadeIn = prefs.getBool('adhan_fade_in') ?? false;
        _preAdhanEnabled = prefs.getBool('pre_adhan_enabled') ?? true;
        _journalEnabled = prefs.getBool('prayer_journal_enabled') ?? true;
        _liveNotifMode = prefs.getInt('live_notification_mode') ?? 1;
        _liveUpdateEnabled = prefs.getBool('live_update_enabled') ?? false;
        _widgetMaterialYou = prefs.getBool('widget_material_you') ?? false;
        _showSunrise = prefs.getBool('show_sunrise') ?? true;
        _alarmClockMode = prefs.getBool('adhan_alarm_clock') ?? true;
        _showNightTimes = prefs.getBool('show_night_times') ?? true;
      });
    }
    // Live Updates exist from Android 16 (API 36)
    try {
      if (Platform.isAndroid) {
        final info = await DeviceInfoPlugin().androidInfo;
        if (mounted) {
          setState(() {
            _supportsLiveUpdates = info.version.sdkInt >= 36;
            // Material You (dynamic colour) widgets exist from Android 12
            _supportsMaterialYou = info.version.sdkInt >= 31;
          });
        }
      }
    } catch (_) {}
  }

  void _showWatchTips(BuildContext context) {
    HapticFeedback.lightImpact();
    Widget section(BuildContext c, String title, String body) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                t(c, title),
                style: TextStyle(
                  color: AppTheme.currentTextPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                t(c, body),
                style: TextStyle(
                  color: AppTheme.currentTextSecondary,
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ],
          ),
        );
    AppSheet.show(
      context,
      builder: (sheetContext) => AppSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.watch_outlined,
              title: t(sheetContext, 'watchTipsTitle'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    section(sheetContext, 'watchTipsHow', 'watchTipsHowDesc'),
                    section(sheetContext, 'watchTipsNothing', 'watchTipsNothingDesc'),
                    section(sheetContext, 'watchTipsSamsung', 'watchTipsSamsungDesc'),
                    section(sheetContext, 'watchTipsWearOs', 'watchTipsWearOsDesc'),
                    section(sheetContext, 'watchTipsOther', 'watchTipsOtherDesc'),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _onProviderChange() {
    if (mounted) setState(() {});
  }

  void _onThemeChange() {
    if (mounted) setState(() {});
  }

  void _showThemeSelector() {
    HapticFeedback.lightImpact();
    AppSheet.show<void>(
      context,
      builder: (context) => _ThemeSelectorSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localeController = AppLocaleProvider.of(context);
    final isArabic = localeController.isArabic;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.systemOverlayStyle,
      child: Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      // Static gradient background: glass cards are translucent fills, no
      // per-card BackdropFilter (they'd re-blur on every scroll frame)
      child: GlassStyle(
      isBlurLayer: false,
      isContentLayer: true,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Container(
          decoration: BoxDecoration(
            gradient: AppTheme.currentBackgroundGradient,
            image: AppTheme.currentBackgroundImage,
          ),
          child: SafeArea(
            child: Column(
              children: [
                // Header with back button and title
                _buildHeader(context, isArabic),
                const SizedBox(height: 24),
                // Settings list
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: ListView(
                      children: [
                        _sectionHeader(context, 'ctrlSectionDisplay', first: true),
                        // Theme picker
                        AppOptionTile.navigation(
                          key: TourKeyRegistry.instance.themeTileKey,
                          icon: Icons.palette_outlined,
                          title: t(context, 'chooseTheme'),
                          subtitle: _getThemeSubtitle(context),
                          onTap: _showThemeSelector,
                        ),
                        const SizedBox(height: 12),
                        // Prayer Times list: sunrise row and night times
                        AppOptionTile.toggle(
                          icon: Icons.wb_twilight,
                          title: t(context, 'showSunrise'),
                          subtitle: t(context, 'showSunriseDesc'),
                          value: _showSunrise,
                          onChanged: (val) async {
                            HapticFeedback.selectionClick();
                            setState(() => _showSunrise = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('show_sunrise', val);
                            UiSettings.notifyChanged();
                          },
                        ),
                        const SizedBox(height: 12),
                        AppOptionTile.toggle(
                          icon: Icons.nights_stay_outlined,
                          title: t(context, 'showNightTimes'),
                          subtitle: t(context, 'showNightTimesDesc'),
                          value: _showNightTimes,
                          onChanged: (val) async {
                            HapticFeedback.selectionClick();
                            setState(() => _showNightTimes = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('show_night_times', val);
                            UiSettings.notifyChanged();
                          },
                        ),
                        const SizedBox(height: 12),
                        // Prayer journal toggle (check circles + reminders + stats)
                        AppOptionTile.toggle(
                          icon: Icons.spa_outlined,
                          title: t(context, 'prayerJournal'),
                          subtitle: t(context, 'journalToggleDesc'),
                          value: _journalEnabled,
                          onChanged: (val) async {
                            setState(() => _journalEnabled = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('prayer_journal_enabled', val);
                            UiSettings.notifyChanged();
                            await NotificationService().syncPrayedReminders();
                          },
                        ),
                        const SizedBox(height: 12),
                        // Compass haptics (Qibla alignment pulse + ticks)
                        AppOptionTile.toggle(
                          icon: Icons.vibration,
                          title: t(context, 'compassHaptics'),
                          subtitle: t(context, 'compassHapticsDesc'),
                          value: QiblaProvider.instance?.compassHapticsEnabled ??
                              true,
                          onChanged: (val) {
                            HapticFeedback.selectionClick();
                            QiblaProvider.instance?.setCompassHaptics(val);
                          },
                        ),
                        _sectionHeader(context, 'ctrlSectionCalc'),
                        // Prayer Calculation Method
                        _buildPrayerMethodSelector(context),
                        const SizedBox(height: 12),
                        // Asr school (Hanafi shadow ×2 vs standard ×1)
                        _buildAsrSchoolSelector(context),
                        const SizedBox(height: 12),
                        // High-latitude rule (Fajr/Isha where twilight
                        // lasts all night)
                        AppOptionTile.navigation(
                          icon: Icons.public_rounded,
                          title: t(context, 'highLatRule'),
                          subtitle: t(
                            context,
                            highLatitudeRuleKeys(PrayerTimesApiProvider
                                    .instance.highLatitudeRule)
                                .$1,
                          ),
                          onTap: () async {
                            await HighLatitudeRuleSheet.show(context);
                            if (mounted) setState(() {});
                          },
                        ),
                        const SizedBox(height: 12),
                        // GPS altitude (horizon dip) correction — opt-in
                        AppOptionTile.toggle(
                          icon: Icons.terrain_outlined,
                          title: t(context, 'elevationCorrection'),
                          subtitle: t(context, 'elevationCorrectionDesc'),
                          value: PrayerTimesApiProvider
                              .instance.elevationCorrection,
                          onChanged: (val) async {
                            HapticFeedback.selectionClick();
                            await PrayerTimesApiProvider.instance
                                .setElevationCorrection(val);
                            if (mounted) setState(() {});
                          },
                        ),
                        const SizedBox(height: 12),
                        // Per-prayer minute adjustments (match the mosque)
                        AppOptionTile.navigation(
                          icon: Icons.more_time_rounded,
                          title: t(context, 'adjustTimes'),
                          subtitle: adjustmentsSummary(
                            context,
                            PrayerTimesApiProvider.instance.adjustments,
                          ),
                          onTap: () async {
                            await PrayerAdjustmentsSheet.show(context);
                            if (mounted) setState(() {});
                          },
                        ),
                        const SizedBox(height: 12),
                        // Hijri day offset + Maghrib day change
                        AppOptionTile.navigation(
                          icon: Icons.calendar_month_outlined,
                          title: t(context, 'hijriSettings'),
                          subtitle: hijriSettingsSummary(context),
                          onTap: () async {
                            await HijriDateSettingsSheet.show(context);
                            if (mounted) setState(() {});
                          },
                        ),
                        _sectionHeader(context, 'ctrlSectionAdhan'),
                        // Adhan reliability check (battery, exact alarms,
                        // notifications, phone-maker autostart)
                        AppOptionTile.navigation(
                          icon: Icons.health_and_safety_outlined,
                          title: t(context, 'relTitle'),
                          subtitle: _reliabilitySubtitle(context),
                          onTap: () {
                            HapticFeedback.lightImpact();
                            ReliabilityScreen.open(context);
                          },
                        ),
                        const SizedBox(height: 12),
                        // Pre-adhan reminder toggle
                        AppOptionTile.toggle(
                          icon: Icons.notifications_active,
                          title: t(context, 'preAdhanReminder'),
                          subtitle: t(context, 'preAdhanReminderDesc'),
                          value: _preAdhanEnabled,
                          onChanged: (val) async {
                            setState(() => _preAdhanEnabled = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('pre_adhan_enabled', val);
                            // Reschedule all alarms to add/remove pre-adhan reminders
                            await AdhanAlarmService.rescheduleAllAlarms();
                            AnalyticsService.instance.logPreAdhanToggled(val);
                          },
                        ),
                        const SizedBox(height: 12),
                        // Max volume override toggle
                        AppOptionTile.toggle(
                          icon: Icons.volume_up,
                          title: t(context, 'maxVolumeAdhan'),
                          subtitle: t(context, 'maxVolumeAdhanDesc'),
                          value: _maxVolumeOverrideEnabled,
                          onChanged: (val) async {
                            setState(() => _maxVolumeOverrideEnabled = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('max_volume_override', val);
                            AnalyticsService.instance.logMaxVolumeToggled(val);
                          },
                        ),
                        const SizedBox(height: 12),
                        // Gentle start: the native player fades the adhan in
                        AppOptionTile.toggle(
                          icon: Icons.graphic_eq,
                          title: t(context, 'adhanFadeIn'),
                          subtitle: t(context, 'adhanFadeInDesc'),
                          value: _adhanFadeIn,
                          onChanged: (val) async {
                            setState(() => _adhanFadeIn = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('adhan_fade_in', val);
                          },
                        ),
                        const SizedBox(height: 12),
                        // Alarm-clock alarms: never deferred by Doze
                        AppOptionTile.toggle(
                          icon: Icons.alarm_on_outlined,
                          title: t(context, 'alarmClockMode'),
                          subtitle: t(context, 'alarmClockModeDesc'),
                          value: _alarmClockMode,
                          onChanged: (val) async {
                            HapticFeedback.selectionClick();
                            setState(() => _alarmClockMode = val);
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setBool('adhan_alarm_clock', val);
                            // Re-arm every adhan alarm in the chosen mode
                            await AdhanAlarmService.scheduleAllAlarms();
                          },
                        ),
                        _sectionHeader(context, 'ctrlSectionNotif'),
                        // Live Notification Mode
                        AppOptionTile.navigation(
                          icon: Icons.notifications_active_outlined,
                          title: t(context, 'liveNotificationMode'),
                          subtitle: _getLiveNotifModeString(context),
                          onTap: _showLiveNotifModeSelector,
                        ),
                        const SizedBox(height: 12),
                        // Android 16+ Live Update (status-bar chip / Now Bar)
                        if (_supportsLiveUpdates) ...[
                          AppOptionTile.toggle(
                            icon: Icons.timelapse_outlined,
                            title: t(context, 'liveUpdate'),
                            subtitle: t(
                              context,
                              _liveNotifMode == 0
                                  ? 'liveUpdateNeedsCountdown'
                                  : 'liveUpdateDesc',
                            ),
                            value: _liveUpdateEnabled,
                            onChanged: (val) async {
                              HapticFeedback.selectionClick();
                              setState(() => _liveUpdateEnabled = val);
                              final prefs =
                                  await SharedPreferences.getInstance();
                              await prefs.setBool('live_update_enabled', val);
                              // Re-arms the Live Update wake-up and re-posts
                              // the countdown with/without the promotion
                              await AdhanAlarmService.scheduleAllAlarms();
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                        // Android 12+: widgets in wallpaper (Material You) colours
                        if (_supportsMaterialYou) ...[
                          AppOptionTile.toggle(
                            icon: Icons.palette_outlined,
                            title: t(context, 'widgetMaterialYou'),
                            subtitle: t(context, 'widgetMaterialYouDesc'),
                            value: _widgetMaterialYou,
                            onChanged: (val) async {
                              HapticFeedback.selectionClick();
                              setState(() => _widgetMaterialYou = val);
                              final prefs =
                                  await SharedPreferences.getInstance();
                              await prefs.setBool('widget_material_you', val);
                              // Redraws every widget size
                              await AdhanAlarmService.scheduleAllAlarms();
                            },
                          ),
                          const SizedBox(height: 12),
                        ],
                        // Smartwatch notification tips
                        AppOptionTile.navigation(
                          icon: Icons.watch_outlined,
                          title: t(context, 'watchTipsTitle'),
                          subtitle: t(context, 'watchTipsSubtitle'),
                          onTap: () => _showWatchTips(context),
                        ),
                        _sectionHeader(context, 'ctrlSectionApp'),
                        // Usage statistics + crash reports (on by default, can be turned off)
                        AppOptionTile.toggle(
                          icon: Icons.privacy_tip_outlined,
                          title: t(context, 'usageData'),
                          subtitle: t(context, 'usageDataDesc'),
                          value: _usageDataEnabled,
                          onChanged: (val) async {
                            HapticFeedback.selectionClick();
                            setState(() => _usageDataEnabled = val);
                            await AnalyticsService.instance
                                .setUsageDataEnabled(val);
                          },
                        ),
                        const SizedBox(height: 12),
                        // Replay Tour
                        AppOptionTile.navigation(
                          icon: Icons.school_outlined,
                          title: t(context, 'replayTour'),
                          onTap: () {
                            // Pop back to AppShell first
                            Navigator.of(context).pop();
                            // Wait for frame to settle, then use AppShell's persistent context
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              final ctx = AppShell.activeContext;
                              final pc = AppShell.activePageController;
                              if (ctx != null && ctx.mounted && pc != null) {
                                AppTourService.replayTour(ctx, pc);
                              }
                            });
                          },
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
      ),
    );
  }

  /// Small caption that starts a group of settings.
  Widget _sectionHeader(BuildContext context, String key, {bool first = false}) {
    return Padding(
      padding: EdgeInsetsDirectional.only(
        start: 6,
        end: 6,
        top: first ? 0 : 22,
        bottom: 10,
      ),
      child: Semantics(
        header: true,
        child: Text(
          t(context, key),
          style: TextStyle(
            color: AppTheme.currentActiveGlow,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  /// "All good" / "2 things to check" once checked, else what it does.
  String _reliabilitySubtitle(BuildContext context) {
    final status = ReliabilityStatus.instance;
    if (!status.hasChecked || status.report == null) {
      return t(context, 'relTileSubtitle');
    }
    // Tips (info) are advice, not problems: counting them made the row say
    // "1 thing needs review" forever on Samsung/Xiaomi phones.
    final n = status.issues
        .where((i) => i.severity != ReliabilitySeverity.info)
        .length;
    if (n == 0) return t(context, 'relAllGood');
    if (n == 1) return westernDigits(t(context, 'relOneIssue'));
    return westernDigits(tf(context, 'relIssuesFound', {'n': n}));
  }

  String _getLiveNotifModeString(BuildContext context) {
    switch (_liveNotifMode) {
      case 0:
        return t(context, 'lnDisabled');
      case 2:
        return t(context, 'lnDynamic');
      case 1:
      default:
        return t(context, 'lnStatic');
    }
  }

  void _showLiveNotifModeSelector() {
    HapticFeedback.lightImpact();

    AppSheet.show<void>(
      context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setModalState) => AppSheet(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetHeader(
                icon: Icons.notifications_active_outlined,
                title: t(sheetContext, 'liveNotificationMode'),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (mode, key, icon) in const [
                        (0, 'lnDisabled', Icons.notifications_off_outlined),
                        (1, 'lnStatic', Icons.notifications_active),
                        (2, 'lnDynamic', Icons.auto_awesome),
                      ])
                        SheetTile(
                          icon: icon,
                          title: t(sheetContext, key),
                          selected: _liveNotifMode == mode,
                          onTap: () => _selectLiveNotifMode(
                            sheetContext,
                            setModalState,
                            mode,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Applies the mode, shows the selection briefly, then closes the SHEET
  /// (its own context, and only if it is still the open route — never the
  /// Controls screen underneath).
  void _selectLiveNotifMode(
    BuildContext sheetContext,
    StateSetter setModalState,
    int mode,
  ) {
    HapticFeedback.lightImpact();
    setModalState(() => _liveNotifMode = mode);
    if (mounted) setState(() => _liveNotifMode = mode);

    Future.delayed(const Duration(milliseconds: 150), () {
      if (!sheetContext.mounted) return;
      final route = ModalRoute.of(sheetContext);
      if (route != null && route.isCurrent) Navigator.of(sheetContext).pop();
    });

    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('live_notification_mode', mode);
      AnalyticsService.instance.logLiveNotifModeChanged(mode);
      NotificationManager.instance?.provider.refreshMode();
    }();
  }

  String _getThemeSubtitle(BuildContext context) {
    if (AppTheme.isLightMode) return t(context, 'lightMode');
    if (AppTheme.isNightMode) return t(context, 'nightMode');
    if (AppTheme.isIslamicGreenMode) return t(context, 'islamicGreenMode');
    if (AppTheme.isIslamicSpecialMode) return t(context, 'islamicSpecialMode');
    if (AppTheme.isIslamicMode) return t(context, 'islamicMode');
    return t(context, 'nightMode');
  }

  Widget _buildHeader(BuildContext context, bool isArabic) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          // Back button
          // arrow_back_ios mirrors itself under RTL (matchTextDirection)
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: t(context, 'back'),
            icon: Icon(
              Icons.arrow_back_ios,
              color: AppTheme.currentTextPrimary,
            ),
          ),
          // Title
          Expanded(
            child: Center(
              child: Text(
                t(context, 'controlsTitle'),
                style: TextStyle(
                  color: AppTheme.currentTextPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          // Spacer to balance the back button
          const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _buildPrayerMethodSelector(BuildContext context) {
    final provider = PrayerTimesApiProvider.instance;

    // Determine subtitle
    final methodName = _methodName(context, provider.method);
    final subtitle = provider.isManualMethod
        ? methodName
        : t(context, 'calcMethodAuto').replaceAll('{method}', methodName);

    return AppOptionTile.navigation(
      icon: Icons.calculate_outlined,
      title: t(context, 'calcMethod'),
      subtitle: subtitle,
      onTap: () => _showMethodSelector(context, provider),
    );
  }

  Widget _buildAsrSchoolSelector(BuildContext context) {
    final provider = PrayerTimesApiProvider.instance;
    final school = t(
      context,
      provider.madhab == MadhabId.hanafi ? 'asrHanafi' : 'asrShafi',
    );
    return AppOptionTile.navigation(
      icon: Icons.wb_twilight_outlined,
      title: t(context, 'asrSchool'),
      subtitle: provider.isManualMadhab
          ? school
          : '${t(context, 'asrSchoolAuto')} · $school',
      onTap: () => _showAsrSchoolSelector(context, provider),
    );
  }

  void _showAsrSchoolSelector(
    BuildContext context,
    PrayerTimesApiProvider provider,
  ) {
    HapticFeedback.lightImpact();
    Future<void> choose(BuildContext sheetContext, MadhabId madhab,
        {required bool manual}) async {
      HapticFeedback.lightImpact();
      Navigator.pop(sheetContext);
      await provider.setMadhab(madhab, isManual: manual);
      if (mounted) setState(() {});
    }

    AppSheet.show(
      context,
      builder: (sheetContext) => AppSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.wb_twilight_outlined,
              title: t(sheetContext, 'asrSchool'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  children: [
                    _buildMethodOption(
                      context: sheetContext,
                      title: t(sheetContext, 'asrSchoolAuto'),
                      isSelected: !provider.isManualMadhab,
                      onTap: () => choose(
                        sheetContext,
                        PrayerMethodResolver.resolveMadhab(
                            provider.isoCountryCode),
                        manual: false,
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildMethodOption(
                      context: sheetContext,
                      title: t(sheetContext, 'asrShafi'),
                      isSelected: provider.isManualMadhab &&
                          provider.madhab == MadhabId.shafi,
                      onTap: () =>
                          choose(sheetContext, MadhabId.shafi, manual: true),
                    ),
                    const SizedBox(height: 8),
                    _buildMethodOption(
                      context: sheetContext,
                      title: t(sheetContext, 'asrHanafi'),
                      isSelected: provider.isManualMadhab &&
                          provider.madhab == MadhabId.hanafi,
                      onTap: () =>
                          choose(sheetContext, MadhabId.hanafi, manual: true),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Calculation method name in the app language.
  static String _methodName(BuildContext context, CalculationMethodId method) =>
      t(context, 'method_${method.name}');

  void _showMethodSelector(
    BuildContext context,
    PrayerTimesApiProvider provider,
  ) {
    HapticFeedback.lightImpact();

    AppSheet.show<void>(
      context,
      builder: (sheetContext) => AppSheet(
        maxHeightFactor: 0.8,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.calculate_outlined,
              title: t(sheetContext, 'calcMethod'),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                children: [
                  // Automatic Option
                  _buildMethodOption(
                    context: sheetContext,
                    title: t(
                      sheetContext,
                      'calcMethodAuto',
                    ).replaceAll(' ({method})', ''),
                    subtitle: t(sheetContext, 'calcMethodAutoDesc'),
                    isSelected: !provider.isManualMethod,
                    onTap: () async {
                      HapticFeedback.lightImpact();
                      await provider.autoDetectMethod();
                      AnalyticsService.instance
                          .logCalculationMethodChanged('auto');
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                    },
                  ),
                  const SizedBox(height: 12),
                  Divider(color: AppTheme.currentDivider),
                  const SizedBox(height: 12),
                  // Manual Options
                  ...CalculationMethodId.values.map((method) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 8.0),
                      child: _buildMethodOption(
                        context: sheetContext,
                        title: _methodName(sheetContext, method),
                        isSelected: provider.isManualMethod &&
                            provider.method == method,
                        onTap: () async {
                          HapticFeedback.lightImpact();
                          await provider.setMethod(method, isManual: true);
                          AnalyticsService.instance
                              .logCalculationMethodChanged(method.nameEn);
                          if (sheetContext.mounted) {
                            Navigator.pop(sheetContext);
                          }
                        },
                      ),
                    );
                  }),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMethodOption({
    required BuildContext context,
    required String title,
    String? subtitle,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      button: true,
      selected: isSelected,
      child: GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 16),
        decoration: BoxDecoration(
          color:
              isSelected
                  ? AppTheme.currentActiveGlow.withValues(alpha: 0.1)
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color:
                isSelected
                    ? AppTheme.currentActiveGlow.withValues(alpha: 0.5)
                    : AppTheme.inactiveBorder,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color:
                          isSelected
                              ? AppTheme.currentActiveGlow
                              : AppTheme.currentTextPrimary,
                      fontSize: 16,
                      fontWeight:
                          isSelected ? FontWeight.bold : FontWeight.w500,
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: AppTheme.currentTextSecondary,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (isSelected)
              Icon(
                Icons.check_circle,
                color: AppTheme.currentActiveGlow,
                size: 24,
              ),
          ],
        ),
      ),
      ),
    );
  }
}

/// Theme selector bottom sheet with Apple-style cards. Cards size to their
/// content (no fixed aspect ratio, which overflowed at every width) and the
/// sheet scrolls when it doesn't fit (landscape, large fonts).
class _ThemeSelectorSheet extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final currentMode = AppThemeProvider.instance.mode;

    void select(AppThemeMode mode) {
      HapticFeedback.selectionClick();
      AppThemeProvider.instance.setTheme(mode);
      Navigator.pop(context);
    }

    final cards = [
      // Night Mode
      _ThemeCard(
        title: t(context, 'nightMode'),
        icon: Icons.dark_mode_rounded,
        isSelected: currentMode == AppThemeMode.night,
        previewGradient: AppTheme.nightBackgroundGradient,
        accent: AppTheme.nightActiveGlow,
        onTap: () => select(AppThemeMode.night),
      ),
      // Light Mode
      _ThemeCard(
        title: t(context, 'lightMode'),
        icon: Icons.light_mode_rounded,
        isSelected: currentMode == AppThemeMode.light,
        previewGradient: AppTheme.lightBackgroundGradient,
        accent: AppTheme.lightAccentBlue,
        onTap: () => select(AppThemeMode.light),
      ),
      // Islamic (Blue) — Andalusian lapis & gold
      _ThemeCard(
        title: t(context, 'islamicMode'),
        icon: Icons.mosque_outlined,
        isSelected: currentMode == AppThemeMode.islamic,
        previewGradient: AppTheme.islamicBackgroundGradient,
        accent: AppTheme.islamicActiveGlow,
        onTap: () => select(AppThemeMode.islamic),
      ),
      // Islamic (Green)
      _ThemeCard(
        title: t(context, 'islamicGreenMode'),
        icon: Icons.mosque_outlined,
        isSelected: currentMode == AppThemeMode.islamicGreen,
        previewGradient: AppTheme.islamicGreenBackgroundGradient,
        accent: AppTheme.islamicGreenActiveGlow,
        onTap: () => select(AppThemeMode.islamicGreen),
      ),
    ];

    Widget pair(Widget a, Widget b) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: a),
              const SizedBox(width: 12),
              Expanded(child: b),
            ],
          ),
        );

    return AppSheet(
      maxHeightFactor: 0.9,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetHeader(
            icon: Icons.palette_outlined,
            title: t(context, 'chooseTheme'),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Theme cards, two per row, equal height within a row
                  pair(cards[0], cards[1]),
                  const SizedBox(height: 12),
                  pair(cards[2], cards[3]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Individual theme selection card
class _ThemeCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final bool isSelected;
  final LinearGradient previewGradient;
  final Color accent;
  final VoidCallback onTap;

  const _ThemeCard({
    required this.title,
    required this.icon,
    required this.isSelected,
    required this.previewGradient,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: title,
      excludeSemantics: true,
      child: PressableScale(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          decoration: BoxDecoration(
            gradient: previewGradient,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color:
                  isSelected ? AppTheme.currentActiveGlow : Colors.transparent,
              width: 2,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppTheme.currentActiveGlow.withValues(alpha: 0.3),
                      blurRadius: 12,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Icon tinted in the theme's accent so each card telegraphs
              // its palette (gold for Islamic, cyan for Night, ...)
              Icon(
                icon,
                size: 34,
                color: accent,
                shadows: [
                  Shadow(color: accent.withValues(alpha: 0.6), blurRadius: 12),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: previewGradient == AppTheme.lightBackgroundGradient
                      ? AppTheme.lightTextPrimary
                      : AppTheme.nightTextPrimary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              // Checkmark
              AnimatedOpacity(
                duration: const Duration(milliseconds: 200),
                opacity: isSelected ? 1.0 : 0.0,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppTheme.currentActiveGlow,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    Icons.check,
                    size: 16,
                    color: AppTheme.currentOnAccent,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
