import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_theme_provider.dart';
import '../../core/tour/tour_key_registry.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/localization/prayer_clock.dart';
import '../../domain/providers/hijri_date_provider.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import '../../data/services/prayer_times_api_service.dart';
import '../widgets/glass_container.dart';
import '../widgets/crescent_loader.dart';
import '../widgets/location_picker_sheet.dart';
import '../widgets/pressable_scale.dart';
import '../widgets/hijri_calendar_sheet.dart';
import '../widgets/second_clock.dart';
import '../widgets/tap_target.dart';
import '../widgets/tasbih_sheet.dart';
import '../../data/services/prayer_schedule.dart';
import 'package:provider/provider.dart';

/// Home screen with LIVE clock, Hijri date, and Prayer Status
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SecondClockMixin<HomeScreen> {
  final HijriDateProvider _hijriProvider = HijriDateProvider.instance;
  late final PrayerTimesApiProvider _prayerProvider;

  // Grace window: 30 minutes after a prayer
  static const int _graceWindowMinutes = 30;
  // Warning: last 20 minutes before prayer
  static const int _warningMinutes = 20;

  @override
  void initState() {
    super.initState();
    // Only the clock widgets listen to [clock]; the screen itself rebuilds
    // only when prayer data or the Hijri date change.
    _prayerProvider = context.read<PrayerTimesApiProvider>();
    // AppTheme colours are static getters: repaint on theme switches
    AppThemeProvider.instance.addListener(_onThemeChanged);
    _initProviders();
  }

  Future<void> _initProviders() async {
    // Add listeners FIRST to catch all notifyListeners calls
    _hijriProvider.addListener(_onUpdate);
    _prayerProvider.addListener(_onUpdate);

    // Shared instance: loads once, then rolls over at midnight / on resume
    _hijriProvider.initialize();

    // PrayerTimesApiProvider is already initialized centrally in main.dart.
    // If prayer data is still null after first init, the cache might not
    // have been ready: wait a bit and try again (first start timing issue).
    if (_prayerProvider.response == null && mounted) {
      await Future.delayed(const Duration(seconds: 2));
      if (_prayerProvider.response == null && mounted) {
        await _prayerProvider.reloadFromCache();
        if (mounted) setState(() {});
      }
    }
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _hijriProvider.removeListener(_onUpdate);
    _prayerProvider.removeListener(_onUpdate);
    AppThemeProvider.instance.removeListener(_onThemeChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Column(
            children: [
              const SizedBox(height: 16),
              // Title + tasbih counter
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                // Full width and 48dp tall: the button sits at the screen
                // edge in every language, and its touch area isn't clipped
                // by a Stack only as tall as the title
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 52),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          t(context, 'home'),
                          maxLines: 1,
                          style: TextStyle(
                            color: AppTheme.currentTextPrimary,
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      end: 0,
                      child: _buildTasbihButton(context),
                    ),
                  ],
                ),
                ),
              ),
              const SizedBox(height: 12),
              // Main glass panel - Expanded to fill available space
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _buildMainPanel(context),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  /// Round tasbih icon (40dp visual, 48dp touch target), same style as the
  /// journal button on Prayer Times.
  Widget _buildTasbihButton(BuildContext context) {
    final label = t(context, 'tasbih');
    final glow = AppTheme.currentActiveGlow;
    return TapTarget(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: PressableScale(
            onTap: () => TasbihSheet.show(context),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: glow.withValues(alpha: 0.10),
                shape: BoxShape.circle,
                border: Border.all(color: glow.withValues(alpha: 0.35)),
              ),
              child: Icon(Icons.touch_app_outlined, size: 20, color: glow),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMainPanel(BuildContext context) {
    return GlassContainer(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      borderRadius: 32,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Row 1: digital time and Hijri date. Each takes its natural
          // width; when both don't fit (large fonts, small phones, long
          // month names) the chip wraps onto its own line instead of being
          // cut to "21 Juma…". The clock still scales down (FittedBox) and
          // the chip still ellipsizes as a last resort.
          //
          // Full width and inset by the card's content padding: a bare Wrap
          // shrink-wraps and was centred by the Column, so the time and the
          // chip floated inside the edges the card's text starts on.
          final header = Padding(
            // Edge to edge with the prayer card (an extra inset made the date
            // chip wrap under the time in English and French)
            padding: EdgeInsets.zero,
            child: SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 10,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: ValueListenableBuilder<DateTime>(
                      valueListenable: clock,
                      builder: (context, now, _) => _buildDigitalTime(now),
                    ),
                  ),
                  _buildHijriChip(context),
                ],
              ),
            ),
          );

          // Row 2: analog clock centerpiece with the prayer progress ring.
          // FittedBox scales the fixed 268dp design DOWN (never up).
          final clockFace = Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: RepaintBoundary(
                  child: ValueListenableBuilder<DateTime>(
                    valueListenable: clock,
                    builder: (context, now, _) => _buildClockCenterpiece(now),
                  ),
                ),
              ),
            ),
          );

          // Row 3: prayer status
          final dashboard = _buildPrayerDashboardSection(context);

          // Short viewports (landscape, split screen): scroll with a
          // compact clock rather than squeezing the dashboard. Very short
          // ones (a phone in landscape: ~230dp) drop the analog clock so the
          // next prayer and countdown stay visible without scrolling — the
          // digital time is still in the header.
          if (constraints.maxHeight < 380) {
            // An error / permission card is taller than the next-prayer card
            // and is the only thing to act on: no analog clock then, so it
            // fits without scrolling on a small phone at large text.
            final showsError = _prayerProvider.response == null &&
                _prayerProvider.state != PrayerDataState.loading;
            return SingleChildScrollView(
              child: Column(
                children: [
                  header,
                  const SizedBox(height: 12),
                  dashboard,
                  // Below the prayer card, and only when there is room: on
                  // short panels the clock is decoration, the card is not.
                  if (constraints.maxHeight >= 300 && !showsError)
                    SizedBox(height: 120, child: clockFace),
                ],
              ),
            );
          }
          // Time on top, the analog clock in the middle, the next prayer
          // card at the bottom (within thumb reach).
          return Column(
            children: [header, Expanded(child: clockFace), dashboard],
          );
        },
      ),
    );
  }

  /// "17:05" or "5:05 PM" depending on the device's 24-hour setting.
  Widget _buildDigitalTime(DateTime now) {
    if (MediaQuery.alwaysUse24HourFormatOf(context)) {
      return Text(
        formatPrayerClock(context, time: now),
        style: AppTheme.displayDigits(fontSize: 32, letterSpacing: 1),
      );
    }
    final (clockText, period) = splitTwelveHour(context, now.hour, now.minute);
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          clockText,
          style: AppTheme.displayDigits(fontSize: 32, letterSpacing: 1),
        ),
        const SizedBox(width: 4),
        Text(
          period,
          style: TextStyle(
            color: AppTheme.currentTextMuted,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  /// Hijri date chip — tap to open the full Hijri calendar. Styled as a
  /// button (gradient fill, glow, chevron) so it reads as clickable.
  Widget _buildHijriChip(BuildContext context) {
    final hijri = _hijriProvider.hijriDate;
    final dateStr = hijri == null
        ? '—'
        : formatHijriDate(context, hijri.day, hijri.month, hijri.year);

    return Semantics(
      button: true,
      label: '${t(context, 'hijriCalendar')}, $dateStr',
      excludeSemantics: true,
      child: PressableScale(
        key: TourKeyRegistry.instance.hijriChipKey,
        onTap: () => HijriCalendarSheet.show(context),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: AppTheme.currentAccentGradient.colors
                    .map((c) =>
                        c.withValues(alpha: AppTheme.isLightMode ? 0.14 : 0.24))
                    .toList(),
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: AppTheme.currentActiveGlow.withValues(alpha: 0.5),
                width: 1.2,
              ),
              boxShadow: AppTheme.glowShadow(intensity: 0.35),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.calendar_month,
                  size: 14,
                  color: AppTheme.currentActiveGlow,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    dateStr,
                    // On its own line at 200% text the date can still be
                    // a little too long ("…1448 AH"): wrap, don't cut
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.currentActiveGlow,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  Icons.expand_more,
                  size: 14,
                  color: AppTheme.currentActiveGlow.withValues(alpha: 0.8),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPrayerDashboardSection(BuildContext context) {
    final state = _prayerProvider.state;
    final response = _prayerProvider.response;

    // Handle non-success states with clear, actionable UI
    if (state == PrayerDataState.locationDisabled) {
      return _buildErrorState(
        context,
        icon: Icons.location_off,
        message: t(context, 'locationServicesDisabled'),
        buttonLabel: t(context, 'enableGps'),
        onPressed: () => _prayerProvider.openLocationSettings(),
        secondaryLabel: t(context, 'chooseCityManually'),
        onSecondary: () => _pickCityManually(context),
      );
    }

    if (state == PrayerDataState.permissionDenied) {
      return _buildErrorState(
        context,
        icon: Icons.location_disabled,
        message: t(context, 'locationPermissionRequired'),
        buttonLabel: t(context, 'openSettings'),
        onPressed: () => _prayerProvider.openAppSettings(),
        secondaryLabel: t(context, 'chooseCityManually'),
        onSecondary: () => _pickCityManually(context),
      );
    }

    if (state == PrayerDataState.error) {
      // Say what failed (e.g. 'setupFailed' when no GPS fix came in time)
      // instead of a bare "Something went wrong".
      final errorKey = _prayerProvider.errorMessage;
      return _buildErrorState(
        context,
        icon: Icons.error_outline,
        message: t(
          context,
          isLocalizationKey(errorKey) ? errorKey! : 'somethingWentWrong',
        ),
        buttonLabel: t(context, 'retry'),
        onPressed: () => _prayerProvider.requestPermission(),
        secondaryLabel: t(context, 'chooseCityManually'),
        onSecondary: () => _pickCityManually(context),
      );
    }

    if (response == null) {
      return const SizedBox(
        height: 100,
        child: Center(child: CrescentLoader()),
      );
    }

    return Container(
      key: TourKeyRegistry.instance.prayerDashboardKey,
      padding: const EdgeInsets.symmetric(horizontal: _cardInset, vertical: 14),
      decoration: BoxDecoration(
        color: AppTheme.currentTextPrimary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppTheme.currentTextSecondary.withValues(alpha: 0.1),
        ),
      ),
      // Only this card's contents tick every second
      child: ValueListenableBuilder<DateTime>(
        valueListenable: clock,
        builder: (context, now, _) {
          final prayerStatus =
              _calculatePrayerStatus(context, response.timings, now);
          return _buildPrayerStatusRow(prayerStatus);
        },
      ),
    );
  }

  /// Start/end inset shared by the header row and the prayer card's content.
  static const double _cardInset = 16;

  Widget _buildPrayerStatusRow(_PrayerStatus prayerStatus) {
    final since = prayerStatus.sinceText;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          t(context, 'nextPrayerLabel'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: AppTheme.currentTextMuted,
            fontSize: 13,
            fontWeight: FontWeight.w500,
            height: 1.2,
          ),
        ),
        const SizedBox(height: 2),
        // Name and countdown on ONE baseline (they used to be centred
        // against each other, so the digits sat lower than the name)
        // The prayer name is never cut: it keeps its natural width (up to
        // 60% of the row, then it may ellipsize at extreme text sizes) and
        // the countdown scales down into whatever is left. (Two flex
        // children plus a Spacer gave the name a fifth of the row: "الف…")
        LayoutBuilder(
          builder: (context, constraints) => Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: constraints.maxWidth * 0.6,
                ),
                child: Text(
                  prayerStatus.prayerName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.currentTextPrimary,
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                    height: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              // One run in one font, so the sign sits on the digits'
              // baseline; LTR so "-01:23" isn't reordered in Arabic.
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Text(
                      '${prayerStatus.countdownSign}${prayerStatus.countdownTime}',
                      textDirection: TextDirection.ltr,
                      maxLines: 1,
                      style: AppTheme.displayDigits(
                        fontSize: 34,
                        color: prayerStatus.color,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Text(
          prayerStatus.prayerTime,
          maxLines: 1,
          style: TextStyle(
            color: AppTheme.currentTextSecondary,
            fontSize: 16,
            fontWeight: FontWeight.w500,
            height: 1.3,
          ),
        ),
        if (since != null) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                Icons.check_circle_rounded,
                size: 15,
                color: AppTheme.currentSuccess,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  since,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.currentSuccess,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// Calculate prayer status - SAME LOGIC as live notification
  _PrayerStatus _calculatePrayerStatus(
    BuildContext context,
    AlAdhanTimings timings,
    DateTime now,
  ) {
    // Instant-based schedule (handles Isha after midnight, DST days and
    // a device timezone different from the location's)
    final schedule =
        _prayerProvider.schedule ?? PrayerSchedule.fromTimings(timings);
    if (schedule == null) {
      return _PrayerStatus(
        prayerName: getPrayerName(context, 0),
        prayerTime: '--:--',
        countdownSign: '',
        countdownTime: '--:--',
        color: AppTheme.currentActiveGlow,
      );
    }
    final last = schedule.previous(now);
    final next = schedule.next(now);
    final bool isGraceWindow =
        now.difference(last.time).inMinutes < _graceWindowMinutes;

    // Always the NEXT prayer and the time left, like the Prayer times list
    // (showing "Maghrib +06:44" here while that list counted down to Isha
    // made the two screens disagree). The prayer that has just begun is a
    // short note under it for the grace window.
    String? sinceText;
    if (isGraceWindow) {
      final minutes = now.difference(last.time).inMinutes;
      sinceText = minutes < 1
          ? tf(context, 'prayerBeganNow', {
              'prayer': getPrayerName(context, last.index),
            })
          : westernDigits(tf(context, 'prayerBeganMinutesAgo', {
              'prayer': getPrayerName(context, last.index),
              'minutes': minutes,
            }));
    }

    final remaining = next.time.difference(now);
    final parts = formatCountdownParts(remaining, sign: '-');
    return _PrayerStatus(
      prayerName: getPrayerName(context, next.index),
      prayerTime: formatPrayerClock(
        context,
        time: _prayerProvider.locationWallClock(next.time),
      ),
      countdownSign: parts.sign,
      countdownTime: parts.time,
      // Red within the last 20 minutes, otherwise the accent color
      color: remaining.inMinutes < _warningMinutes
          ? AppTheme.currentDanger
          : AppTheme.currentActiveGlow,
      sinceText: sinceText,
    );
  }

  /// Analog clock wrapped in the prayer-interval progress ring.
  Widget _buildClockCenterpiece(DateTime now) {
    const ringSize = 268.0;
    // Fraction of the interval between the previous and next prayer that
    // has already elapsed (0..1), or null when prayer data isn't loaded.
    final progress = _prayerProvider.schedule?.progress(now);

    return SizedBox(
      width: ringSize,
      height: ringSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (progress != null)
            CustomPaint(
              size: const Size(ringSize, ringSize),
              painter: _PrayerProgressRingPainter(
                progress: progress,
                colors: AppTheme.currentAccentGradient.colors,
                trackColor:
                    AppTheme.currentTextSecondary.withValues(alpha: 0.12),
              ),
            ),
          _buildPremiumAnalogClock(now),
        ],
      ),
    );
  }

  Widget _buildPremiumAnalogClock(DateTime now) {
    final hourAngle =
        ((now.hour % 12) + now.minute / 60 + now.second / 3600) *
        (2 * math.pi / 12);
    final minuteAngle = (now.minute + now.second / 60) * (2 * math.pi / 60);
    final secondAngle = now.second * (2 * math.pi / 60);

    final clockSize = 240.0;

    return Container(
      width: clockSize,
      height: clockSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppTheme.currentTextPrimary.withValues(alpha: 0.02),
        border: Border.all(
          color: AppTheme.currentTextSecondary.withValues(alpha: 0.2),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            spreadRadius: 2,
          ),
        ],
      ),
      child: CustomPaint(
        painter: _PremiumClockFacePainter(
          textColor: AppTheme.currentTextPrimary,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Internal subtle ring
            Container(
              width: clockSize - 30,
              height: clockSize - 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppTheme.currentTextSecondary.withValues(alpha: 0.05),
                  width: 1,
                ),
              ),
            ),
            // Hour hand
            Transform.rotate(
              angle: hourAngle,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: clockSize / 2),
                  child: Container(
                    width: 6,
                    height: 65,
                    decoration: BoxDecoration(
                      color: AppTheme.currentTextPrimary,
                      borderRadius: BorderRadius.circular(3),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.currentTextPrimary.withValues(alpha: 0.4),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Minute hand
            Transform.rotate(
              angle: minuteAngle,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: clockSize / 2),
                  child: Container(
                    width: 4,
                    height: 90,
                    decoration: BoxDecoration(
                      color: AppTheme.currentTextPrimary.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.currentTextPrimary.withValues(alpha: 0.3),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Second hand
            Transform.rotate(
              angle: secondAngle,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(
                    bottom: clockSize / 2 - 15,
                  ), // overhang
                  child: Container(
                    width: 2,
                    height: 105,
                    decoration: BoxDecoration(
                      color: AppTheme.currentActiveGlow,
                      borderRadius: BorderRadius.circular(1),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.currentActiveGlow.withValues(alpha: 0.6),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Center mounting pin
            Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: AppTheme.currentTextPrimary,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 4,
                  ),
                ],
              ),
            ),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: AppTheme.currentActiveGlow,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// GPS-less onboarding: pick a city instead of granting location.
  Future<void> _pickCityManually(BuildContext context) async {
    await pickCityAndSetLocation(context);
    if (mounted) setState(() {});
  }

  /// Build a clear, actionable error state for the prayer dashboard
  Widget _buildErrorState(
    BuildContext context, {
    required IconData icon,
    required String message,
    required String buttonLabel,
    required VoidCallback onPressed,
    String? secondaryLabel,
    VoidCallback? onSecondary,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      decoration: BoxDecoration(
        color: AppTheme.currentTextPrimary.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: AppTheme.currentTextSecondary.withValues(alpha: 0.1),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: AppTheme.currentTextSecondary, size: 36),
          const SizedBox(height: 10),
          Text(
            message,
            style: TextStyle(
              color: AppTheme.currentTextSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: onPressed,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.currentActiveGlow,
              foregroundColor: AppTheme.currentOnAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            ),
            child: Text(buttonLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: 4),
            TextButton.icon(
              onPressed: onSecondary,
              icon: Icon(
                Icons.search,
                size: 18,
                color: AppTheme.currentActiveGlow,
              ),
              label: Text(
                secondaryLabel,
                style: TextStyle(
                  color: AppTheme.currentActiveGlow,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Ring around the clock showing how far the day has progressed between
/// the previous prayer and the next one. Gradient stroke with a glowing
/// head dot at the leading edge.
class _PrayerProgressRingPainter extends CustomPainter {
  final double progress;
  final List<Color> colors;
  final Color trackColor;

  _PrayerProgressRingPainter({
    required this.progress,
    required this.colors,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 5.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - stroke) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Track
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = trackColor;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    // Progress arc: starts at 12 o'clock, sweeps clockwise
    const startAngle = -math.pi / 2;
    final sweep = 2 * math.pi * progress;
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: [colors.first, colors.last, colors.first],
        transform: const GradientRotation(startAngle),
      ).createShader(rect);
    canvas.drawArc(rect, startAngle, sweep, false, arcPaint);

    // Glowing head dot at the leading edge
    final headAngle = startAngle + sweep;
    final head = Offset(
      center.dx + radius * math.cos(headAngle),
      center.dy + radius * math.sin(headAngle),
    );
    final glowPaint = Paint()
      ..color = colors.last.withValues(alpha: 0.7)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 7);
    canvas.drawCircle(head, 7, glowPaint);
    canvas.drawCircle(head, 4.5, Paint()..color = colors.first);
  }

  @override
  bool shouldRepaint(covariant _PrayerProgressRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.colors != colors ||
        oldDelegate.trackColor != trackColor;
  }
}

class _PremiumClockFacePainter extends CustomPainter {
  final Color textColor;
  _PremiumClockFacePainter({required this.textColor});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;

    // Draw tick marks
    final tickPaint =
        Paint()
          ..color = textColor.withValues(alpha: 0.4)
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round;

    final boldTickPaint =
        Paint()
          ..color = textColor.withValues(alpha: 0.8)
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round;

    for (int i = 0; i < 60; i++) {
      final isHour = i % 5 == 0;
      final angle = (i * 6) * math.pi / 180;

      final tickLength = isHour ? 12.0 : 6.0;
      final p1 = Offset(
        center.dx + (radius - 5) * math.cos(angle - math.pi / 2),
        center.dy + (radius - 5) * math.sin(angle - math.pi / 2),
      );
      final p2 = Offset(
        center.dx + (radius - 5 - tickLength) * math.cos(angle - math.pi / 2),
        center.dy + (radius - 5 - tickLength) * math.sin(angle - math.pi / 2),
      );

      canvas.drawLine(p1, p2, isHour ? boldTickPaint : tickPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PremiumClockFacePainter oldDelegate) {
    return oldDelegate.textColor != textColor;
  }
}


/// Helper class for prayer status display
class _PrayerStatus {
  final String prayerName;
  final String prayerTime;
  final String countdownSign;
  final String countdownTime;
  final Color color;

  /// "Maghrib began 6 min ago" during the grace window, else null.
  final String? sinceText;

  _PrayerStatus({
    required this.prayerName,
    required this.prayerTime,
    required this.countdownSign,
    required this.countdownTime,
    required this.color,
    this.sinceText,
  });
}
