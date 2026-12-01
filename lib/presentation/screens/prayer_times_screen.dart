import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_theme_provider.dart';
import '../../core/localization/strings.dart';
import '../../core/tour/tour_key_registry.dart';
import '../../core/localization/western_digits.dart';
import '../../core/localization/prayer_clock.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import '../../domain/providers/hijri_date_provider.dart';
import '../../data/services/hijri_date_service.dart'; // for HijriDate class
import '../../data/services/prayer_times_api_service.dart';
import '../../data/services/alert_mode_service.dart';
import '../../data/services/islamic_event_service.dart';
import '../../data/services/bilingual_location_service.dart';
import '../widgets/prayer_alert_mode_button.dart';
import '../widgets/pressable_scale.dart';
import '../widgets/location_picker_sheet.dart';
import '../widgets/adhan_selection_sheet.dart';
import '../widgets/fasting_tracker_sheet.dart';
import '../widgets/floating_nav_bar.dart';
import '../widgets/prayer_log_sheet.dart';
import '../widgets/reliability_banner.dart';
import '../widgets/second_clock.dart';
import '../widgets/tap_target.dart';
import '../widgets/ui_settings.dart';
import '../../data/services/prayer_log_service.dart';
import '../../data/services/notification_service.dart';
import '../widgets/glass_container.dart';
import '../widgets/crescent_loader.dart';
import '../widgets/app_sheet.dart' show StaggerIn;
import '../../core/theme/app_motion.dart';
import '../../services/update_service.dart';
import 'package:provider/provider.dart';
import '../../data/services/prayer_schedule.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Prayer times screen with AlAdhan API + GPS integration
class PrayerTimesScreen extends StatefulWidget {
  const PrayerTimesScreen({super.key});

  @override
  State<PrayerTimesScreen> createState() => _PrayerTimesScreenState();
}

class _PrayerTimesScreenState extends State<PrayerTimesScreen>
    with SecondClockMixin<PrayerTimesScreen> {
  late final PrayerTimesApiProvider _provider;
  final HijriDateProvider _hijriProvider = HijriDateProvider.instance;
  final AlertModeService _alertModeService = AlertModeService();
  SharedPreferences? _prefs;
  bool _showSunrise = true;
  bool _showNightTimes = true;

  // Prayer journal: today's marks + the day they belong to
  Map<String, bool> _prayerLog = {};
  String _logDateKey = '';
  bool _journalEnabled = true;

  // Per-prayer alert modes
  Map<String, AlertMode> _alertModes = {};
  static const _prayerKeys = ['fajr', 'dhuhr', 'asr', 'maghrib', 'isha'];

  bool _isLocationRefreshing = false;

  /// Minute-level state derived from the clock (which card is "next", which
  /// prayers have passed). The screen only rebuilds when this changes; the
  /// per-second countdowns rebuild on their own via [clock].
  String _coarseKey = '';

  @override
  void initState() {
    super.initState();
    _provider = context.read<PrayerTimesApiProvider>();
    _provider.addListener(_onProviderChanged);
    _hijriProvider.addListener(_onProviderChanged);
    // AppTheme colours are static getters: repaint on theme switches
    AppThemeProvider.instance.addListener(_onThemeChanged);
    UiSettings.changed.addListener(_readDisplayPrefs);
    _initializePrayerTimes();
    SharedPreferences.getInstance().then((p) {
      _prefs = p;
      _readDisplayPrefs();
    });
  }

  void _onProviderChanged() {
    if (mounted) setState(() {});
  }

  /// Display preferences written by the Controls screen.
  void _readDisplayPrefs() {
    final p = _prefs;
    if (p == null || !mounted) return;
    setState(() {
      _showSunrise = p.getBool('show_sunrise') ?? true;
      _showNightTimes = p.getBool('show_night_times') ?? true;
      _journalEnabled = p.getBool('prayer_journal_enabled') ?? true;
    });
  }

  /// Local toggle AND remote kill-switch (feature_journal, default on).
  bool get _journalVisible =>
      _journalEnabled && UpdateService.isFeatureEnabled('journal');

  Future<void> _initializePrayerTimes() async {
    // _provider is initialized globally in main.dart
    await _hijriProvider.initialize();
    await _loadAlertModes();
    await _loadPrayerLog();
    if (mounted) setState(() {});
  }

  static String _dateKey(DateTime d) => '${d.year}-${d.month}-${d.day}';

  Future<void> _loadPrayerLog() async {
    // Settle "missed" states first (next adhan already passed)
    await PrayerLogService.instance.reconcile();
    final now = DateTime.now();
    final log = await PrayerLogService.instance.loadDay(now);
    if (!mounted) return;
    setState(() {
      _logDateKey = _dateKey(now);
      _prayerLog = log;
    });
  }

  @override
  void onClockTick(DateTime now) {
    // New day → fresh journal page (and Hijri date check)
    if (_logDateKey.isNotEmpty && _logDateKey != _dateKey(now)) {
      _logDateKey = _dateKey(now);
      _loadPrayerLog();
      _hijriProvider.checkForNewDay();
    }
    // Next prayer changed or a prayer just started → rebuild the list once
    final schedule = _provider.schedule;
    final key = schedule == null
        ? ''
        : '${schedule.next(now).index}|'
            '${List.generate(5, (i) => schedule.hasPassed(i, now) ? 1 : 0).join()}';
    if (key != _coarseKey) {
      final first = _coarseKey.isEmpty;
      _coarseKey = key;
      if (!first) setState(() {});
    }
  }

  Future<void> _togglePrayed(String prayerKey) async {
    final newValue = !(_prayerLog[prayerKey] ?? false);
    HapticFeedback.lightImpact();
    setState(() => _prayerLog[prayerKey] = newValue);
    await PrayerLogService.instance.setPrayed(
      DateTime.now(),
      prayerKey,
      newValue,
    );
    if (newValue) {
      // Marked prayed → its "did you pray?" nudge is no longer needed
      NotificationService().cancelPrayedReminder(
        _prayerKeys.indexOf(prayerKey),
      );
    }
  }

  /// Whether this prayer's time has already passed today.
  bool _isPrayerPassed(int index) {
    final schedule = _provider.schedule;
    if (schedule == null) return false;
    return schedule.hasPassed(index, DateTime.now());
  }

  Future<void> _loadAlertModes() async {
    _alertModes = await _alertModeService.loadAlertModes();
  }

  void _toggleAlertMode(int index) {
    final key = _prayerKeys[index];
    final currentMode = _alertModes[key] ?? AlertMode.sound;
    final newMode = currentMode.next;
    _alertModes[key] = newMode;
    _alertModeService.saveAlertMode(key, newMode);
    setState(() {});
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    // Never leave a toast floating over other pages
    for (final toast in _toasts.toList()) {
      toast.close();
    }
    _toasts.clear();
    _provider.removeListener(_onProviderChanged);
    _hijriProvider.removeListener(_onProviderChanged);
    AppThemeProvider.instance.removeListener(_onThemeChanged);
    UiSettings.changed.removeListener(_readDisplayPrefs);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 20),
                // Title + prayer journal entry
                Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      // Keep the centered title clear of the journal button
                      padding: const EdgeInsets.symmetric(horizontal: 52),
                      // Shrinks (never ellipsizes) to stay clear of the
                      // journal button — "Horaires de prière" at 320dp
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            t(context, 'prayerTimes'),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            style: TextStyle(
                              color: AppTheme.currentTextPrimary,
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (_journalVisible)
                      PositionedDirectional(
                        end: 0,
                        child: _buildJournalButton(context),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                // Content based on state
                Expanded(child: _buildContent(context)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Round journal icon (40dp visual, 48dp touch target).
  Widget _buildJournalButton(BuildContext context) {
    final label = t(context, 'prayerJournal');
    return TapTarget(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: PressableScale(
            key: TourKeyRegistry.instance.journalIconKey,
            onTap: () async {
              await PrayerLogSheet.show(context);
              // Dots changed in the journal → refresh the card checks
              await _loadPrayerLog();
            },
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppTheme.currentActiveGlow.withValues(alpha: 0.10),
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppTheme.currentActiveGlow.withValues(alpha: 0.35),
                ),
              ),
              child: Icon(
                Icons.spa_outlined,
                size: 20,
                color: AppTheme.currentActiveGlow,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    switch (_provider.state) {
      case PrayerDataState.loading:
        return _buildLoadingState();
      case PrayerDataState.permissionDenied:
        return _buildPermissionDeniedState(context);
      case PrayerDataState.locationDisabled:
        return _buildLocationDisabledState(context);
      case PrayerDataState.error:
        return _buildErrorState(context);
      case PrayerDataState.success:
      case PrayerDataState.offline:
        return _buildSuccessState(context);
    }
  }

  Widget _buildLoadingState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const RepaintBoundary(child: CrescentLoader()),
          const SizedBox(height: 16),
          Text(
            t(context, 'gettingLocation'),
            style: TextStyle(
              color: AppTheme.currentTextSecondary,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  ButtonStyle get _primaryButtonStyle => ElevatedButton.styleFrom(
        backgroundColor: AppTheme.currentActiveGlow,
        foregroundColor: AppTheme.currentOnAccent,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      );

  /// Outlined secondary action that stays visible on every theme (the old
  /// white-on-ivory version vanished in Light mode).
  ButtonStyle get _secondaryButtonStyle => OutlinedButton.styleFrom(
        foregroundColor: AppTheme.currentTextPrimary,
        side: BorderSide(
          color: AppTheme.currentTextSecondary.withValues(alpha: 0.45),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      );

  /// Icon + title + explanation + action buttons. The buttons wrap onto a
  /// second line when they don't fit side by side, and the whole block
  /// scrolls on short screens.
  Widget _buildStateMessage({
    required IconData icon,
    required String title,
    required String message,
    required List<Widget> actions,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 64, color: AppTheme.iconSecondary),
                  const SizedBox(height: 16),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppTheme.currentTextPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color:
                          AppTheme.currentTextSecondary.withValues(alpha: 0.7),
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: actions,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPermissionDeniedState(BuildContext context) {
    return _buildStateMessage(
      icon: Icons.location_off,
      title: t(context, 'locationPermissionRequired'),
      message: t(context, 'locationPermissionDesc'),
      actions: [
        ElevatedButton(
          onPressed: () async {
            await _provider.requestPermission();
            if (mounted) setState(() {});
          },
          style: _primaryButtonStyle,
          child: Text(t(context, 'grantPermission')),
        ),
        OutlinedButton(
          onPressed: () => _provider.openAppSettings(),
          style: _secondaryButtonStyle,
          child: Text(t(context, 'openSettings')),
        ),
        TextButton(
          onPressed: () async {
            await pickCityAndSetLocation(context);
            if (mounted) setState(() {});
          },
          child: Text(
            t(context, 'chooseCityManually'),
            style: TextStyle(color: AppTheme.currentActiveGlow),
          ),
        ),
      ],
    );
  }

  Widget _buildLocationDisabledState(BuildContext context) {
    return _buildStateMessage(
      icon: Icons.gps_off,
      title: t(context, 'locationServicesDisabled'),
      message: t(context, 'enableGpsDesc'),
      actions: [
        ElevatedButton(
          onPressed: () => _provider.openLocationSettings(),
          style: _primaryButtonStyle,
          child: Text(t(context, 'enableGps')),
        ),
        OutlinedButton(
          onPressed: () async {
            await _provider.refreshLocation();
            if (mounted) setState(() {});
          },
          style: _secondaryButtonStyle,
          child: Text(t(context, 'retry')),
        ),
        TextButton(
          onPressed: () async {
            await pickCityAndSetLocation(context);
            if (mounted) setState(() {});
          },
          child: Text(
            t(context, 'chooseCityManually'),
            style: TextStyle(color: AppTheme.currentActiveGlow),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorState(BuildContext context) {
    return _buildStateMessage(
      icon: Icons.cloud_off,
      title: t(context, 'unableToLoadPrayerTimes'),
      // errorMessage is a localization key (legacy English messages are
      // keys too; anything unknown falls back to the raw text)
      message: t(context, _provider.errorMessage ?? 'calculationFailed'),
      actions: [
        ElevatedButton(
          onPressed: () async {
            await _provider.refreshLocation();
            if (mounted) setState(() {});
          },
          style: _primaryButtonStyle,
          child: Text(t(context, 'retry')),
        ),
        TextButton(
          onPressed: () async {
            await pickCityAndSetLocation(context);
            if (mounted) setState(() {});
          },
          child: Text(
            t(context, 'chooseCityManually'),
            style: TextStyle(color: AppTheme.currentActiveGlow),
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessState(BuildContext context) {
    final hijriDate = _hijriProvider.hijriDate;
    final now = DateTime.now();
    final schedule = _provider.schedule;
    final nextIndex = schedule?.next(now).index ?? 0;

    return ListView(
      // Room below the last card so it can scroll clear of the nav bar edge
      padding: const EdgeInsets.only(bottom: 8),
      children: [
        // Critical adhan-reliability problem (notifications off, app
        // restricted, missed adhan): opens the reliability check
        const ReliabilityBanner(),

        // Islamic event banner (Ramadan, Eid, etc.)
        if (hijriDate != null) _buildIslamicEventBanner(context, hijriDate),

        // Location header
        _buildLocationHeader(context),
        const SizedBox(height: 24),

        // Prayer cards: cascade in with a stagger on first build.
        // A slim sunrise (Shuruq) row sits between Fajr and Dhuhr.
        ...List.generate(5, (index) {
          final isNext = index == nextIndex;
          final card = Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildPrayerCard(
              context: context,
              index: index,
              isNext: isNext,
              hijriDate: hijriDate,
            ),
          );
          return StaggerIn(
            index: index + 1,
            child: (index == 1 && _showSunrise)
                ? Column(children: [_buildSunriseRow(context), card])
                : card,
          );
        }),

        // Night prayer: middle of the night and its last third
        if (_showNightTimes) _buildNightRow(context, now),
      ],
    );
  }

  /// Localized Ramadan status line ("5 days left in Ramadan", ...).
  String _ramadanStatus(BuildContext context, HijriDate date) {
    // Ramadan has 29 or 30 days (moon sighting), so from the 29th on it is
    // "the last days" rather than a count that may be wrong.
    if (date.day >= 29) return t(context, 'ramadanLastDays');
    final daysRemaining = 30 - date.day;
    if (daysRemaining == 1) return t(context, 'ramadanOneDayLeft');
    if (daysRemaining == 2) return t(context, 'ramadanTwoDaysLeft');
    if (daysRemaining <= 10) {
      return westernDigits(
        tf(context, 'ramadanDaysLeft', {'n': daysRemaining}),
      );
    }
    return t(context, 'ramadanKareem');
  }

  /// Build Islamic event banner (Ramadan mode, Eid, special days)
  Widget _buildIslamicEventBanner(BuildContext context, HijriDate hijriDate) {
    final isRamadan = IslamicEventService.isRamadan(hijriDate);
    final isEid = IslamicEventService.isEid(hijriDate);
    // Events are matched on the midnight-based date: with the Maghrib day
    // change on, the shown date is already "tomorrow" after Maghrib, which
    // would move "Laylat al-Qadr is tonight" to the wrong night
    final currentEvent = IslamicEventService.getCurrentEvent(
        _hijriProvider.calendarDayHijriDate ?? hijriDate);

    // No banner if no special day
    if (!isRamadan && !isEid && currentEvent == null) {
      return const SizedBox.shrink();
    }

    final hijriText = formatHijriDate(
      context,
      hijriDate.day,
      hijriDate.month,
      hijriDate.year,
    );

    // Determine banner content
    String title;
    String subtitle;
    String emoji;
    Color bannerColor;

    if (isEid) {
      final fitr = IslamicEventService.isEidAlFitr(hijriDate);
      title = t(context, fitr ? 'eidFitrGreeting' : 'eidAdhaGreeting');
      subtitle = t(context, 'eidGreeting');
      emoji = fitr ? '🎉' : '🐑';
      bannerColor = AppTheme.currentEidColor;
    } else if (isRamadan) {
      title = t(context, 'ramadanGreeting');
      // Laylat al-Qadr (eve of the 27th) falls inside Ramadan: announce it
      // instead of the routine countdown
      subtitle = currentEvent == IslamicEvent.laylatAlQadr
          ? t(context, 'event_laylatAlQadr')
          : _ramadanStatus(context, hijriDate);
      emoji = '🌙';
      bannerColor = AppTheme.currentRamadanColor;
    } else {
      final event = currentEvent!;
      title = t(context, 'event_${event.name}');
      subtitle = hijriText;
      emoji = event.emoji;
      bannerColor = AppTheme.currentEventColor;
    }

    // Avoid "Ramadan Kareem / Ramadan Kareem": when the status line just
    // repeats the greeting, show the Hijri date instead
    final cleanTitle = title.replaceAll(emoji, '').trim();
    if (subtitle == title ||
        subtitle.replaceAll('🌙', '').trim() == cleanTitle) {
      subtitle = hijriText;
    }

    return PressableScale(
      pressedScale: 0.985,
      // Ramadan: banner opens the fasting tracker
      onTap: isRamadan ? () => FastingTrackerSheet.show(context) : null,
      child: Semantics(
        button: isRamadan,
        label: isRamadan ? t(context, 'fastingTracker') : null,
        child: Container(
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                bannerColor.withValues(alpha: 0.3),
                bannerColor.withValues(alpha: 0.1),
              ],
              begin: AlignmentDirectional.topStart,
              end: AlignmentDirectional.bottomEnd,
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: bannerColor.withValues(alpha: 0.4),
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Text(emoji, style: const TextStyle(fontSize: 32)),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      cleanTitle,
                      style: TextStyle(
                        color: AppTheme.currentTextPrimary,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        subtitle,
                        style: TextStyle(
                          color: AppTheme.currentTextSecondary,
                          fontSize: 14,
                        ),
                      ),
                    ],
                    // Live Suhoor/Iftar countdown (ticks with the clock)
                    if (isRamadan)
                      ValueListenableBuilder<DateTime>(
                        valueListenable: clock,
                        builder: (context, now, _) {
                          final text = _ramadanCountdownText(context, now);
                          if (text == null) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.timer_outlined,
                                  size: 15,
                                  color: AppTheme.currentActiveGlow,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTheme.displayDigits(
                                      fontSize: 14,
                                      color: AppTheme.currentActiveGlow,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Small round icon action in the location header (40dp visual, 48dp
  /// touch target, tooltip + screen-reader label).
  Widget _headerIconButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return TapTarget(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(icon, color: color, size: 22),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLocationHeader(BuildContext context) {
    final isArabic = AppLocaleProvider.of(context).isArabic;
    var locationName = _provider.getLocationName(isArabic);
    // The provider's no-city fallback is English/Arabic only
    if (locationName == 'Current Location' || locationName == 'الموقع الحالي') {
      locationName = t(context, 'currentLocation');
    }

    // Entire location box is clickable to open the location picker; the
    // two trailing icons are separate, labelled buttons.
    return PressableScale(
      pressedScale: 0.985,
      onTap: () => _openLocationPicker(context),
      child: GlassContainer(
        key: TourKeyRegistry.instance.locationHeaderKey,
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: 20,
          vertical: 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.location_on,
                  color: AppTheme.currentActiveGlow,
                  size: 24,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    locationName,
                    style: TextStyle(
                      color: AppTheme.currentTextPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                _headerIconButton(
                  icon: Icons.edit_location_alt,
                  color: AppTheme.currentActiveGlow,
                  label: t(context, 'changeLocation'),
                  onTap: () => _openLocationPicker(context),
                ),
                const SizedBox(width: 8),
                _headerIconButton(
                  icon: Icons.my_location,
                  color: AppTheme.iconSecondary,
                  label: t(context, 'useCurrentLocation'),
                  onTap: () => _handleUpdateLocation(context),
                ),
              ],
            ),
            // Offline mode banner
            if (_provider.isOfflineMode)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.currentCaution.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.cloud_off,
                      color: AppTheme.currentCaution,
                      size: 14,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        t(context, 'offlineMode'),
                        style: TextStyle(
                          color: AppTheme.currentCaution,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Glass status toasts currently on screen (removed if the screen goes).
  final Set<_GpsToastHandle> _toasts = {};

  /// Glass status toast (shared by the GPS and city-picker flows).
  _GpsToastHandle _showGpsToast(OverlayState overlay) {
    final handle = _GpsToastHandle(overlay);
    _toasts.add(handle);
    return handle;
  }

  /// Shows the result for a moment, then removes the toast.
  Future<void> _finishToast(_GpsToastHandle toast, bool success) async {
    toast.status.value =
        success ? _GpsToastStatus.success : _GpsToastStatus.error;
    await Future.delayed(const Duration(milliseconds: 2400));
    _closeToast(toast);
  }

  void _closeToast(_GpsToastHandle toast) {
    _toasts.remove(toast);
    toast.close();
  }

  Future<void> _handleUpdateLocation(BuildContext context) async {
    if (_isLocationRefreshing) return;
    _isLocationRefreshing = true;
    final isArabic = AppLocaleProvider.of(context).isArabic;
    final toast = _showGpsToast(Overlay.of(context));
    var success = false;
    try {
      success = await _provider.refreshLocation();
      toast.city.value = _provider.getCityOnly(isArabic);
    } catch (e) {
      debugPrint('[PrayerTimesScreen] Location refresh failed: $e');
    } finally {
      // Always reset, whatever happened above
      _isLocationRefreshing = false;
      if (mounted) setState(() {});
    }
    if (mounted) {
      await _finishToast(toast, success);
    } else {
      _closeToast(toast);
    }
  }

  Future<void> _openLocationPicker(BuildContext context) async {
    final isArabic = AppLocaleProvider.of(context).isArabic;
    final overlay = Overlay.of(context);
    final result = await LocationPickerSheet.show(context);

    if (result == null || !mounted) return;

    // Same glass toast as the GPS flow
    final toast = _showGpsToast(overlay);
    var success = false;
    try {
      // The Nominatim search result is in the current UI language only.
      // Resolve the picked coordinates in BOTH languages so the header
      // keeps following the app language afterwards.
      final bilingual = await BilingualLocationService().getLocationNames(
        result.lat,
        result.lng,
      );

      success = await _provider.setManualLocation(
        lat: result.lat,
        lng: result.lng,
        cityAr: (bilingual != null && bilingual.cityAr.isNotEmpty)
            ? bilingual.cityAr
            : result.cityName,
        cityEn: (bilingual != null && bilingual.cityEn.isNotEmpty)
            ? bilingual.cityEn
            : result.cityName,
        countryAr: (bilingual != null && bilingual.countryAr.isNotEmpty)
            ? bilingual.countryAr
            : result.countryName,
        countryEn: (bilingual != null && bilingual.countryEn.isNotEmpty)
            ? bilingual.countryEn
            : result.countryName,
        isoCountryCode: result.isoCountryCode.isNotEmpty
            ? result.isoCountryCode
            : (bilingual?.isoCountryCode ?? ''),
      );
      toast.city.value = _provider.getCityOnly(isArabic);
    } catch (e) {
      debugPrint('[PrayerTimesScreen] Manual location failed: $e');
    }
    if (mounted) {
      setState(() {});
      await _finishToast(toast, success);
    } else {
      _closeToast(toast);
    }
  }

  /// Slim, non-interactive sunrise (Shuruq) row between Fajr and Dhuhr —
  /// marks the end of Fajr time. Deliberately quieter than prayer cards.
  Widget _buildSunriseRow(BuildContext context) {
    final response = _provider.response;
    if (response == null) return const SizedBox.shrink();
    final timeStr = formatPrayerClock(context, hhmm: response.timings.sunrise);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: AppTheme.currentTextSecondary.withValues(alpha: 0.15),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.wb_twilight,
              color: AppTheme.currentSunrise,
              size: 20,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                t(context, 'sunrise'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppTheme.currentTextSecondary,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              timeStr,
              style: TextStyle(
                color: AppTheme.currentTextSecondary,
                fontSize: 16,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Middle of the night and start of its last third (Maghrib → Fajr), in
  /// the location's wall clock like the prayers. Last night's until Fajr.
  Widget _buildNightRow(BuildContext context, DateTime now) {
    final night = _provider.nightAt(now);
    if (night == null) return const SizedBox.shrink();
    String clock(DateTime utc) => formatPrayerClock(
          context,
          time: _provider.locationWallClock(utc),
        );
    // Side by side when they fit; at large text the time drops under the
    // label instead of squeezing it to a few letters
    Widget line(String label, String time) => SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: AppTheme.currentTextSecondary,
                  fontSize: 14,
                ),
              ),
              Text(
                time,
                style: TextStyle(
                  color: AppTheme.currentTextSecondary,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        );

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        container: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: AppTheme.currentTextSecondary.withValues(alpha: 0.15),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.nights_stay_outlined,
                  color: AppTheme.currentAccent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t(context, 'nightTimesTitle'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.currentTextPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    line(t(context, 'nightMiddle'), clock(night.middle)),
                    const SizedBox(height: 4),
                    line(t(context, 'nightLastThird'), clock(night.lastThird)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Soft journal check: quiet outline → tap → gradient bloom + haptic.
  /// Unmarked stays neutral — never red, never nagging. 28dp visual with a
  /// 48dp touch target and a checkbox role for screen readers.
  Widget _buildPrayedCheck(BuildContext context, int index) {
    final prayerKey = _prayerKeys[index];
    final prayed = _prayerLog[prayerKey] ?? false;
    final onGradient = AppTheme.currentOnAccentGradient;

    return TapTarget(
      child: Semantics(
        checked: prayed,
        label: tf(context, 'markPrayed', {
          'prayer': getPrayerName(context, index),
        }),
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _togglePrayed(prayerKey),
          child: AnimatedContainer(
            duration: AppMotion.fast,
            curve: AppMotion.pop,
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              gradient: prayed ? AppTheme.currentAccentGradient : null,
              shape: BoxShape.circle,
              border: prayed
                  ? null
                  : Border.all(
                      color:
                          AppTheme.currentTextSecondary.withValues(alpha: 0.35),
                      width: 1.5,
                    ),
              boxShadow: prayed ? AppTheme.glowShadow(intensity: 0.4) : null,
            ),
            child: AnimatedScale(
              duration: AppMotion.fast,
              curve: AppMotion.pop,
              scale: prayed ? 1 : 0,
              child: Icon(Icons.check, size: 16, color: onGradient),
            ),
          ),
        ),
      ),
    );
  }

  /// A small label chip next to the prayer name (Suhoor/Iftar, Jumu'ah).
  Widget _nameChip(String label, Color color, Color textColor) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: textColor,
          fontSize: 11,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  /// "- 01:23:45" countdown, always laid out LTR so the sign stays in front.
  Widget _buildCountdown(DateTime now) {
    final schedule = _provider.schedule;
    if (schedule == null) return const SizedBox.shrink();
    final remaining = schedule.next(now).time.difference(now);
    if (remaining.inSeconds <= 0) return const SizedBox.shrink();
    final parts = formatCountdownParts(remaining, sign: '-');
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            parts.sign,
            style: TextStyle(
              color: AppTheme.currentActiveGlow.withValues(alpha: 0.7),
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            parts.time,
            style: AppTheme.displayDigits(
              fontSize: 18,
              color: AppTheme.currentActiveGlow,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPrayerCard({
    required BuildContext context,
    required int index,
    bool isNext = false,
    HijriDate? hijriDate,
  }) {
    final response = _provider.response;
    if (response == null) return const SizedBox();

    final timings = response.timings;
    // The highlighted card shows the occurrence the countdown targets: after
    // Isha that is TOMORROW's Fajr (and at high latitudes, after midnight,
    // yesterday's Isha), not today's listed time.
    final next = isNext ? _provider.schedule?.next(DateTime.now()) : null;
    final timeStr = next != null && next.index == index
        ? formatPrayerClock(
            context,
            time: _provider.locationWallClock(next.time),
          )
        : formatPrayerClock(
            context,
            hhmm: _getTimeByIndex(timings, index),
          );
    final name = getPrayerName(context, index);

    // Suhoor/Iftar label during Ramadan
    String? ramadanLabel;
    if (hijriDate != null && IslamicEventService.isRamadan(hijriDate)) {
      if (index == PrayerSchedule.fajr) ramadanLabel = t(context, 'suhoor');
      if (index == PrayerSchedule.maghrib) ramadanLabel = t(context, 'iftar');
    }
    final isJumuah =
        index == 1 && DateTime.now().weekday == DateTime.friday;
    final mode = _alertModes[_prayerKeys[index]] ?? AlertMode.sound;

    return PressableScale(
      key: index == 0 ? TourKeyRegistry.instance.prayerCardKey : null,
      onTap: () => _showAdhanSelection(context, index, name),
      child: Semantics(
        button: true,
        label: '$name, $timeStr',
        hint: t(context, 'selectAdhan'),
        child: Builder(
          builder: (context) {
            final glassStyle = GlassStyle.of(context);
            final bool isBlurLayer = glassStyle?.isBlurLayer ?? true;
            final bool isContentLayer = glassStyle?.isContentLayer ?? true;

            Widget blurWidget = Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                  child: const SizedBox(),
                ),
              ),
            );

            // The next prayer is a "live" card: accent-gradient fill,
            // glowing border and an interval progress bar under the row.
            Widget contentWidget = Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              decoration: BoxDecoration(
                gradient: isNext
                    ? LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: AppTheme.currentAccentGradient.colors
                            .map(
                              (c) => c.withValues(
                                alpha: AppTheme.isLightMode ? 0.10 : 0.16,
                              ),
                            )
                            .toList(),
                      )
                    : null,
                color: isNext
                    ? null
                    : (AppTheme.isLightMode
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.08)),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isNext
                      ? AppTheme.currentActiveGlow.withValues(alpha: 0.55)
                      : AppTheme.isLightMode
                          ? AppTheme.lightDivider
                          : AppTheme.inactiveBorder,
                  width: isNext ? 1.5 : 1,
                ),
                boxShadow: isNext
                    ? AppTheme.glowShadow(intensity: 0.7)
                    : AppTheme.isLightMode
                        ? [
                            BoxShadow(
                              color: const Color(0xFF8A7A55)
                                  .withValues(alpha: 0.10),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ]
                        : null,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      // Alert mode toggle button
                      PrayerAlertModeButton(
                        key: index == 0
                            ? TourKeyRegistry.instance.prayerAlertModeKey
                            : null,
                        mode: mode,
                        semanticLabel: tf(context, 'alertModeLabel', {
                          'prayer': name,
                          'mode': t(context, _alertModeKey(mode)),
                        }),
                        onTap: () => _toggleAlertMode(index),
                      ),
                      const SizedBox(width: 12),
                      // Prayer name + Ramadan / Jumu'ah chips; everything
                      // shrinks (ellipsis) before it could overflow
                      Expanded(
                        flex: 3,
                        child: Row(
                          children: [
                            Flexible(
                              flex: 3,
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppTheme.currentTextPrimary,
                                  fontSize: 20,
                                  fontWeight: isNext
                                      ? FontWeight.bold
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            if (ramadanLabel != null) ...[
                              const SizedBox(width: 6),
                              Flexible(
                                flex: 2,
                                child: _nameChip(
                                  ramadanLabel,
                                  AppTheme.currentRamadanColor,
                                  AppTheme.currentRamadanColor,
                                ),
                              ),
                            ],
                            // Jumu'ah chip on Dhuhr every Friday
                            if (isJumuah) ...[
                              const SizedBox(width: 6),
                              Flexible(
                                flex: 2,
                                child: _nameChip(
                                  t(context, 'jumuah'),
                                  AppTheme.currentActiveGlow,
                                  AppTheme.currentActiveGlow,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      // Journal check — appears once the prayer time passes
                      if (_journalVisible && _isPrayerPassed(index)) ...[
                        const SizedBox(width: 8),
                        _buildPrayedCheck(context, index),
                        const SizedBox(width: 8),
                      ] else
                        const SizedBox(width: 8),
                      // Time, plus the live countdown on the next prayer
                      if (isNext)
                        Flexible(
                          flex: 2,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerEnd,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  timeStr,
                                  style: TextStyle(
                                    color: AppTheme.currentTextSecondary
                                        .withValues(alpha: 0.7),
                                    fontSize: 14,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                ValueListenableBuilder<DateTime>(
                                  valueListenable: clock,
                                  builder: (context, now, _) =>
                                      _buildCountdown(now),
                                ),
                              ],
                            ),
                          ),
                        )
                      else
                        Flexible(
                          flex: 2,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerEnd,
                            child: Text(
                              timeStr,
                              style: TextStyle(
                                color: AppTheme.currentTextPrimary,
                                fontSize: 20,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (isNext) ...[
                    const SizedBox(height: 14),
                    ValueListenableBuilder<DateTime>(
                      valueListenable: clock,
                      builder: (context, now, _) =>
                          _buildIntervalProgressBar(now),
                    ),
                  ],
                ],
              ),
            );

            if (isBlurLayer && !isContentLayer) {
              return Stack(
                fit: StackFit.loose,
                children: [
                  blurWidget,
                  Opacity(opacity: 0.0, child: contentWidget),
                ],
              );
            } else if (!isBlurLayer && isContentLayer) {
              return contentWidget;
            }

            return Stack(
              fit: StackFit.loose,
              children: [blurWidget, contentWidget],
            );
          },
        ),
      ),
    );
  }

  static String _alertModeKey(AlertMode mode) {
    switch (mode) {
      case AlertMode.sound:
        return 'alertSound';
      case AlertMode.vibrate:
        return 'alertVibrate';
      case AlertMode.silent:
        return 'alertSilent';
    }
  }

  /// Live Suhoor/Iftar countdown line during Ramadan, null without data.
  /// Before Fajr → Suhoor ends in X; before Maghrib → Iftar in X;
  /// after Maghrib → countdown to tomorrow's Suhoor end.
  String? _ramadanCountdownText(BuildContext context, DateTime now) {
    final schedule = _provider.schedule;
    if (schedule == null) return null;
    final fajr = schedule.times[PrayerSchedule.fajr];
    final maghrib = schedule.times[PrayerSchedule.maghrib];

    final String label;
    final Duration remaining;
    if (now.isBefore(fajr)) {
      label = t(context, 'suhoorEndsIn');
      remaining = fajr.difference(now);
    } else if (now.isBefore(maghrib)) {
      label = t(context, 'iftarIn');
      remaining = maghrib.difference(now);
    } else {
      label = t(context, 'suhoorEndsIn');
      remaining = schedule.nextFajr.difference(now);
    }

    final parts = formatCountdownParts(remaining, sign: '');
    return '$label ${parts.time}';
  }

  /// Thin gradient bar inside the live card filling toward the next prayer.
  Widget _buildIntervalProgressBar(DateTime now) {
    final progress = _provider.schedule?.progress(now);
    if (progress == null) return const SizedBox.shrink();

    return Container(
      height: 5,
      decoration: BoxDecoration(
        color: AppTheme.currentTextSecondary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(3),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Align(
            alignment: AlignmentDirectional.centerStart,
            child: AnimatedContainer(
              duration: AppMotion.fast,
              width: constraints.maxWidth * progress,
              decoration: BoxDecoration(
                gradient: AppTheme.currentAccentGradient,
                borderRadius: BorderRadius.circular(3),
                boxShadow: AppTheme.glowShadow(intensity: 0.5),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showAdhanSelection(BuildContext context, int index, String prayerName) {
    final prayerKey = _prayerKeys[index];
    AdhanSelectionSheet.show(
      context,
      prayerKey: prayerKey,
      prayerName: prayerName,
      onChanged: () {
        if (mounted) setState(() {});
      },
    );
  }

  String _getTimeByIndex(AlAdhanTimings timings, int index) {
    switch (index) {
      case 0:
        return timings.fajr;
      case 1:
        return timings.dhuhr;
      case 2:
        return timings.asr;
      case 3:
        return timings.maghrib;
      case 4:
        return timings.isha;
      default:
        return timings.fajr;
    }
  }
}

// ─── GPS toast helpers ────────────────────────────────────────────────────────

enum _GpsToastStatus { loading, success, error }

/// One glass toast in the overlay plus its state; [close] is idempotent.
class _GpsToastHandle {
  final ValueNotifier<_GpsToastStatus> status =
      ValueNotifier(_GpsToastStatus.loading);
  final ValueNotifier<String> city = ValueNotifier('');
  late final OverlayEntry _entry;
  bool _closed = false;

  _GpsToastHandle(OverlayState overlay) {
    _entry = OverlayEntry(
      builder: (_) => _GpsToast(status: status, city: city),
    );
    overlay.insert(_entry);
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _entry.remove();
    // Dispose after the entry's widgets have unsubscribed
    WidgetsBinding.instance.addPostFrameCallback((_) {
      status.dispose();
      city.dispose();
    });
  }
}

class _GpsToast extends StatefulWidget {
  final ValueNotifier<_GpsToastStatus> status;
  final ValueNotifier<String> city;

  const _GpsToast({required this.status, required this.city});

  @override
  State<_GpsToast> createState() => _GpsToastState();
}

class _GpsToastState extends State<_GpsToast> with TickerProviderStateMixin {
  late final AnimationController _slideCtrl;
  late final AnimationController _pulseCtrl;
  late final Animation<Offset> _slideAnim;
  late final Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();

    _slideCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
      value: 1,
    );

    _slideAnim = Tween<Offset>(
      begin: const Offset(0, 2),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _slideCtrl, curve: Curves.easeOutCubic));

    _pulseAnim = Tween<double>(
      begin: 0.5,
      end: 1.0,
    ).animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    widget.status.addListener(_rebuild);
    widget.city.addListener(_rebuild);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Reduce motion: appear in place, no pulsing icon
    if (MediaQuery.disableAnimationsOf(context)) {
      _slideCtrl.value = 1;
      _pulseCtrl.value = 1;
    } else {
      if (_slideCtrl.value == 0) _slideCtrl.forward();
      if (!_pulseCtrl.isAnimating) _pulseCtrl.repeat(reverse: true);
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.status.removeListener(_rebuild);
    widget.city.removeListener(_rebuild);
    _slideCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  Color get _accentColor {
    switch (widget.status.value) {
      case _GpsToastStatus.loading:
        return AppTheme.currentActiveGlow;
      case _GpsToastStatus.success:
        return AppTheme.currentSuccess;
      case _GpsToastStatus.error:
        return AppTheme.currentCaution;
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status.value;
    final city = widget.city.value;
    final inset = MediaQuery.viewPaddingOf(context);

    // Above the floating nav bar (which floats above the system bar)
    return Positioned(
      bottom: inset.bottom +
          FloatingNavBar.navBarBottomMargin +
          FloatingNavBar.navBarHeight +
          12,
      left: 20 + inset.left,
      right: 20 + inset.right,
      child: SlideTransition(
        position: _slideAnim,
        child: Material(
          type: MaterialType.transparency,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: AppTheme.currentElevatedSurface.withValues(alpha: 0.96),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: _accentColor.withValues(alpha: 0.35),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: _accentColor.withValues(alpha: 0.18),
                  blurRadius: 24,
                  spreadRadius: 2,
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: Directionality(
              textDirection: AppLocaleProvider.of(context).textDirection,
              child: Semantics(
                liveRegion: true,
                container: true,
                child: Row(
                  children: [
                    _buildIconSlot(status),
                    const SizedBox(width: 14),
                    Expanded(child: _buildTextSlot(context, status, city)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIconSlot(_GpsToastStatus status) {
    if (status == _GpsToastStatus.loading) {
      return AnimatedBuilder(
        animation: _pulseAnim,
        builder:
            (_, __) => Opacity(
              opacity: _pulseAnim.value,
              child: _iconContainer(
                icon: Icons.gps_fixed,
                color: AppTheme.currentActiveGlow,
              ),
            ),
      );
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutBack,
      transitionBuilder:
          (child, anim) => ScaleTransition(scale: anim, child: child),
      child: _iconContainer(
        key: ValueKey(status),
        icon:
            status == _GpsToastStatus.success
                ? Icons.check_circle_outline_rounded
                : Icons.warning_amber_rounded,
        color: _accentColor,
      ),
    );
  }

  Widget _iconContainer({
    Key? key,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      key: key,
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.12),
      ),
      child: Icon(icon, color: color, size: 22),
    );
  }

  Widget _buildTextSlot(
    BuildContext context,
    _GpsToastStatus status,
    String city,
  ) {
    late String title;
    late String subtitle;

    switch (status) {
      case _GpsToastStatus.loading:
        title = t(context, 'findingLocation');
        subtitle = t(context, 'pleaseWait');
        break;
      case _GpsToastStatus.success:
        title = city.isNotEmpty ? city : t(context, 'locationFound');
        subtitle = t(context, 'prayerTimesUpdated');
        break;
      case _GpsToastStatus.error:
        title = t(context, 'locationUnavailable');
        subtitle = t(context, 'usingSavedData');
        break;
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 240),
      child: Column(
        key: ValueKey(status),
        // `start` already follows the text direction (right edge in RTL)
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              color: AppTheme.currentTextPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            subtitle,
            style: TextStyle(
              color: AppTheme.currentTextMuted,
              fontSize: 12,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}
