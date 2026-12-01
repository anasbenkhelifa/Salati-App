import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tutorial_coach_mark/tutorial_coach_mark.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_motion.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import '../../presentation/screens/controls_screen.dart';
import '../../presentation/widgets/hijri_calendar_sheet.dart';
import '../../presentation/widgets/prayer_log_sheet.dart';
import '../../presentation/widgets/salati_logo.dart';
import 'tour_key_registry.dart';

/// Guided app tour service.
/// Handles page navigation timing, data readiness, and tour state persistence.
///
/// Presentation: a welcome overlay, glass tooltip cards with step icons and
/// progress dots, a gradient Next button, haptic ticks between steps, and a
/// celebratory completion overlay.
class AppTourService {
  static const _prefKey = 'tour_completed';
  /// Whether the tour is active. A listenable so AppShell can re-enable
  /// page swiping (and back navigation) the moment it finishes or is skipped.
  static final ValueNotifier<bool> running = ValueNotifier<bool>(false);

  /// Total spotlight steps (for the progress dots).
  static const int _totalSteps = 10;

  /// Open a sheet during the tour, let the user look at it, then close it.
  static Future<void> _demoSheet(
    BuildContext context,
    Future<void> Function(BuildContext) open,
  ) async {
    if (!context.mounted || !running.value) return;
    open(context); // not awaited — we close it ourselves
    await Future.delayed(const Duration(milliseconds: 2800));
    if (context.mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
    await Future.delayed(const Duration(milliseconds: 350));
  }

  /// Whether the tour is currently active (used by AppShell for PopScope).
  static bool get isRunning => running.value;

  /// Show the tour only if the user hasn't completed it before.
  static Future<void> showTourIfFirstTime(
    BuildContext context,
    PageController pageController,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_prefKey) == true) return;

    // Wait for prayer data initialization to complete (max 10 seconds)
    // We wait for the state to leave 'loading' — not just for response != null
    final provider = PrayerTimesApiProvider.instance;
    int waited = 0;
    while (provider.state == PrayerDataState.loading && waited < 10000) {
      await Future.delayed(const Duration(milliseconds: 250));
      waited += 250;
    }

    // If setup failed (GPS off, permission denied, error) — DO NOT show tour.
    // The tour depends on fully rendered widgets that only exist when data is loaded.
    if (provider.state != PrayerDataState.success &&
        provider.state != PrayerDataState.offline) {
      debugPrint(
        '[AppTourService] Skipping tour — provider state: ${provider.state}',
      );
      return;
    }

    // Additional 1500ms delay for UI to fully settle
    await Future.delayed(const Duration(milliseconds: 1500));

    if (!context.mounted) return;

    // The user may have interacted during the settle delay: close any sheet
    // or dialog they opened (tour targets would be hidden behind it) and
    // return to the home page so the spotlight finds its widgets.
    Navigator.of(context).popUntil((route) => route.isFirst);
    await _navigateToPage(pageController, 1);

    if (!context.mounted) return;

    await _showTour(context, pageController);
  }

  /// Force-show the tour (for "Replay Tour" button).
  static Future<void> replayTour(
    BuildContext context,
    PageController pageController,
  ) async {
    await resetTour();
    if (!context.mounted) return;
    await _showTour(context, pageController);
  }

  /// Reset the tour flag so it can be shown again.
  static Future<void> resetTour() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, false);
  }

  /// Mark tour as completed.
  static Future<void> _markCompleted() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_prefKey, true);
  }

  /// Navigate to a page and wait for the animation + widget build.
  static Future<void> _navigateToPage(
    PageController controller,
    int page,
  ) async {
    if (controller.page?.round() == page) return;
    await controller.animateToPage(
      page,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
    // 500ms delay for the target widgets to build after page animation
    await Future.delayed(const Duration(milliseconds: 500));
  }

  static Future<void> _showTour(
    BuildContext context,
    PageController pageController,
  ) async {
    running.value = true;
    final keys = TourKeyRegistry.instance;
    final lang = AppLocaleProvider.of(context).locale.languageCode;

    // ── Welcome moment ──
    final startTour = await _showIntro(context, lang);
    if (!startTour || !context.mounted) {
      await _markCompleted();
      running.value = false;
      return;
    }

    // ── Step 1: Qibla Compass ──
    await _navigateToPage(pageController, 0);
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.compassDialKey,
      stepIndex: 0,
      icon: Icons.explore,
      title: tLang(lang, 'tourQiblaTitle'),
      description: tLang(lang, 'tourQiblaBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // ── Step 2: Home Dashboard ──
    await _navigateToPage(pageController, 1);
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.prayerDashboardKey,
      stepIndex: 1,
      icon: Icons.access_time_filled,
      title: tLang(lang, 'tourDashboardTitle'),
      description: tLang(lang, 'tourDashboardBody'),
      contentAlign: ContentAlign.top,
      lang: lang,
    );

    // ── Step 3: Hijri Calendar chip ──
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.hijriChipKey,
      stepIndex: 2,
      icon: Icons.calendar_month,
      title: tLang(lang, 'tourHijriTitle'),
      description: tLang(lang, 'tourHijriBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // Show the calendar itself for a moment
    if (!context.mounted) {
      running.value = false;
      return;
    }
    await _demoSheet(context, (c) => HijriCalendarSheet.show(c));

    // ── Step 4: Location Header ──
    await _navigateToPage(pageController, 2);
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.locationHeaderKey,
      stepIndex: 3,
      icon: Icons.location_on,
      title: tLang(lang, 'tourLocationTitle'),
      description: tLang(lang, 'tourLocationBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // ── Step 4: Alert Mode Toggle ──
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.prayerAlertModeKey,
      stepIndex: 4,
      icon: Icons.notifications_active,
      title: tLang(lang, 'tourAlertTitle'),
      description: tLang(lang, 'tourAlertBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // ── Step 5: Custom Adhan Selection ──
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.prayerCardKey,
      stepIndex: 5,
      icon: Icons.music_note,
      title: tLang(lang, 'tourAdhanTitle'),
      description: tLang(lang, 'tourAdhanBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // ── Step 7: Prayer Journal ──
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.journalIconKey,
      stepIndex: 6,
      icon: Icons.spa,
      title: tLang(lang, 'tourJournalTitle'),
      description: tLang(lang, 'tourJournalBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // Show the journal itself for a moment
    if (!context.mounted) {
      running.value = false;
      return;
    }
    await _demoSheet(context, (c) => PrayerLogSheet.show(c));

    // ── Step 8: Controls Tile ──
    await _navigateToPage(pageController, 3);
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.controlsTileKey,
      stepIndex: 7,
      icon: Icons.tune,
      title: tLang(lang, 'tourControlsTitle'),
      description: tLang(lang, 'tourControlsBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // ── Step 7: Theme Picker (push INTO Controls screen) ──
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    // Push into Controls screen
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const ControlsScreen()));
    // Wait for the route to fully animate and build
    await Future.delayed(const Duration(milliseconds: 800));

    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }
    await _showSingleStep(
      context,
      key: keys.themeTileKey,
      stepIndex: 8,
      icon: Icons.palette,
      title: tLang(lang, 'tourThemeTitle'),
      description: tLang(lang, 'tourThemeBody'),
      // The theme tile sits low on the Controls screen — placing the card
      // below it pushed it half off-screen; above keeps it fully visible
      contentAlign: ContentAlign.top,
      lang: lang,
    );

    // Pop back from Controls to Settings
    if (context.mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      await Future.delayed(const Duration(milliseconds: 400));
    }

    // ── Step 8: Language Tile ──
    if (!context.mounted || !running.value) {
      running.value = false;
      return;
    }

    await _showSingleStep(
      context,
      key: keys.languageTileKey,
      stepIndex: 9,
      icon: Icons.translate,
      title: tLang(lang, 'tourLanguageTitle'),
      description: tLang(lang, 'tourLanguageBody'),
      contentAlign: ContentAlign.bottom,
      lang: lang,
    );

    // Tour complete — navigate back to Home, celebrate, and persist
    await _navigateToPage(pageController, 1);
    await _markCompleted();
    running.value = false;

    if (context.mounted) {
      await _showOutro(context, lang);
    }
  }

  // ───────────────────────── Welcome / completion overlays ──────────────────

  /// Full-screen welcome moment. Returns true to start the tour.
  static Future<bool> _showIntro(BuildContext context, String lang) async {
    HapticFeedback.lightImpact();
    final result = await showGeneralDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierLabel: 'tour-intro',
      barrierColor: Colors.black.withValues(alpha: 0.72),
      transitionDuration: AppMotion.normal,
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(parent: animation, curve: AppMotion.enter);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 0.92, end: 1.0).animate(curved), child: child),
        );
      },
      pageBuilder: (dialogContext, _, __) {
        return _OverlayCard(
          lang: lang,
          icon: Icons.mosque,
          iconWidget: const Center(child: SalatiLogo(size: 46)),
          title: tLang(lang, 'tourWelcomeTitle'),
          message: tLang(lang, 'tourWelcomeBody'),
          primaryLabel: tLang(lang, 'tourStart'),
          secondaryLabel: tLang(lang, 'skipTour'),
          onPrimary: () => Navigator.of(dialogContext).pop(true),
          onSecondary: () => Navigator.of(dialogContext).pop(false),
        );
      },
    );
    return result ?? false;
  }

  /// Celebration overlay once the tour finishes. Auto-dismisses.
  static Future<void> _showOutro(BuildContext context, String lang) async {
    HapticFeedback.mediumImpact();
    Timer? autoClose;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'tour-outro',
      barrierColor: Colors.black.withValues(alpha: 0.6),
      transitionDuration: AppMotion.normal,
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(parent: animation, curve: AppMotion.pop);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 0.85, end: 1.0).animate(curved), child: child),
        );
      },
      pageBuilder: (dialogContext, _, __) {
        autoClose = Timer(const Duration(milliseconds: 2600), () {
          if (Navigator.of(dialogContext).canPop()) {
            Navigator.of(dialogContext).pop();
          }
        });
        return _OverlayCard(
          lang: lang,
          icon: Icons.check_circle,
          title: tLang(lang, 'tourDoneTitle'),
          message: tLang(lang, 'tourDoneBody'),
        );
      },
    );
    autoClose?.cancel();
  }

  /// The last step's tooltip card, or (with [welcome]) the welcome card —
  /// for layout tests.
  /// One coach-mark step on [key], for tests.
  @visibleForTesting
  static Future<void> debugShowStep(BuildContext context, GlobalKey key) =>
      _showSingleStep(
        context,
        key: key,
        stepIndex: 0,
        icon: Icons.explore,
        title: tLang('en', 'tourQiblaTitle'),
        description: tLang('en', 'tourQiblaBody'),
        lang: 'en',
      );

  @visibleForTesting
  static Widget debugTourCard(String lang, {bool welcome = false}) {
    if (welcome) {
      return _OverlayCard(
        lang: lang,
        icon: Icons.mosque,
        title: tLang(lang, 'tourWelcomeTitle'),
        message: tLang(lang, 'tourWelcomeBody'),
        primaryLabel: tLang(lang, 'tourStart'),
        secondaryLabel: tLang(lang, 'skipTour'),
        onPrimary: () {},
        onSecondary: () {},
      );
    }
    return _buildTooltipCard(
      stepIndex: _totalSteps - 1,
      icon: Icons.translate,
      title: tLang(lang, 'tourLanguageTitle'),
      description: tLang(lang, 'tourLanguageBody'),
      lang: lang,
      onNext: () {},
    );
  }

  /// Show a single coach mark step and wait for the user to advance.
  static const double _focusPadding = 8;

  /// Where a step's card fits. tutorial_coach_mark puts a bottom card at
  /// the target's centre + 0.6 × its height + the focus padding (a top card
  /// mirrors that) and never checks the screen edge: on a small phone with
  /// large text the Qibla card ran under the navigation bar, Next hidden.
  /// Keep the preferred side when the card fits there, else the other side,
  /// else pin it just above the system bar (over the target's lower part).
  static ({ContentAlign align, CustomTargetContentPosition? custom})
  _cardPlacement(BuildContext context, GlobalKey key, ContentAlign preferred) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return (align: preferred, custom: null);
    final media = MediaQuery.of(context);
    final targetTop = box.localToGlobal(Offset.zero).dy;
    final centre = targetTop + box.size.height / 2;
    final halo = box.size.height * 0.6 + _focusPadding;
    final below = media.size.height - media.padding.bottom - (centre + halo);
    final above = (centre - halo) - media.padding.top;
    // Card height at 1.0x (≈200dp) plus TargetContent's padding; the card
    // clamps its text scale to 1.4.
    final needed = 240 * media.textScaler.scale(1).clamp(1.0, 1.4);

    final preferTop = preferred == ContentAlign.top;
    if ((preferTop ? above : below) >= needed) {
      return (align: preferred, custom: null);
    }
    if ((preferTop ? below : above) >= needed) {
      return (
        align: preferTop ? ContentAlign.bottom : ContentAlign.top,
        custom: null,
      );
    }
    return (
      align: ContentAlign.custom,
      custom: CustomTargetContentPosition(bottom: media.padding.bottom + 8),
    );
  }

  static Future<void> _showSingleStep(
    BuildContext context, {
    required GlobalKey key,
    required int stepIndex,
    required IconData icon,
    required String title,
    required String description,
    required String lang,
    ContentAlign contentAlign = ContentAlign.bottom,
  }) async {
    // Guard: if the key's widget isn't mounted, skip this step
    if (key.currentContext == null) return;

    HapticFeedback.selectionClick();
    final completer = Completer<void>();
    final placement = _cardPlacement(context, key, contentAlign);

    // tutorial_coach_mark calls skip() ITSELF when a step's target widget
    // disappears — e.g. the Qibla dial turning into the "no compass" card a
    // few seconds after the tour starts on phones without a magnetometer.
    // Treating that as the user's Skip marked the tour done and ended it
    // after step 1 (then the battery/update prompts appeared). Only a tap on
    // our own Skip button ends the tour; any other skip moves on.
    var userSkipped = false;
    late final TutorialCoachMark tutorial;
    final skipStyle = TextStyle(
      color: Colors.white.withValues(alpha: 0.85),
      fontSize: 15,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.none,
    );

    tutorial = TutorialCoachMark(
      targets: [
        TargetFocus(
          identify: key.toString(),
          keyTarget: key,
          alignSkip: AlignmentDirectional.topEnd,
          enableOverlayTab: true,
          enableTargetTab: true,
          shape: ShapeLightFocus.RRect,
          radius: 20,
          paddingFocus: _focusPadding,
          contents: [
            TargetContent(
              align: placement.align,
              customPosition: placement.custom,
              builder: (context, controller) {
                return _buildTooltipCard(
                  stepIndex: stepIndex,
                  icon: icon,
                  title: title,
                  description: description,
                  lang: lang,
                  onNext: () => controller.next(),
                );
              },
            ),
          ],
        ),
      ],
      colorShadow: Colors.black,
      opacityShadow: 0.78,
      focusAnimationDuration: const Duration(milliseconds: 500),
      pulseAnimationDuration: const Duration(milliseconds: 1100),
      hideSkip: false,
      textSkip: tLang(lang, 'skipTour'),
      textStyleSkip: skipStyle,
      // Same look as the library's Skip; the inner detector wins the tap,
      // so we know the user pressed it.
      skipWidget: Semantics(
        button: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            userSkipped = true;
            tutorial.skip();
          },
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Text(tLang(lang, 'skipTour'), style: skipStyle),
          ),
        ),
      ),
      alignSkip: AlignmentDirectional.topEnd,
      onSkip: () {
        if (!userSkipped) {
          debugPrint('[AppTourService] Step ${stepIndex + 1}: target gone, moving on');
          if (!completer.isCompleted) completer.complete();
          return true; // close this step's overlay; the tour continues
        }
        _markCompleted();
        running.value = false;
        if (!completer.isCompleted) completer.complete();
        return true;
      },
      onFinish: () {
        if (!completer.isCompleted) completer.complete();
      },
      onClickTarget: (target) {
        if (!completer.isCompleted) completer.complete();
      },
      onClickOverlay: (target) {
        if (!completer.isCompleted) completer.complete();
      },
    );

    tutorial.show(context: context);
    await completer.future;
    // Small delay between steps for smooth feel
    await Future.delayed(const Duration(milliseconds: 300));
  }

  /// Glass tooltip card: step icon badge, progress dots, gradient Next
  /// button — entering with a slide+fade.
  static Widget _buildTooltipCard({
    required int stepIndex,
    required IconData icon,
    required String title,
    required String description,
    required String lang,
    required VoidCallback onNext,
  }) {
    final glow = AppTheme.currentActiveGlow;
    final gradient = AppTheme.currentAccentGradient;
    final onGradient = AppTheme.currentOnAccentGradient;
    final nextLabel = stepIndex == _totalSteps - 1
        ? tLang(lang, 'tourFinish')
        : tLang(lang, 'tourNext');

    // Tour cards float over a spotlight with fixed room: cap the text
    // scale so they stay on screen at Android's largest font sizes
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Directionality(
      textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: AppMotion.normal,
        curve: AppMotion.enter,
        builder: (context, v, child) {
          return Opacity(
            opacity: v,
            child: Transform.translate(offset: Offset(0, 20 * (1 - v)), child: child),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: glow.withValues(alpha: 0.4)),
                  boxShadow: AppTheme.glowShadow(intensity: 0.5),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header: gradient icon badge + step label + title
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            gradient: gradient,
                            borderRadius: BorderRadius.circular(13),
                            boxShadow: AppTheme.glowShadow(intensity: 0.6),
                          ),
                          child: Icon(icon, color: onGradient, size: 23),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                westernDigits(
                                  tLang(lang, 'tourStep')
                                      .replaceAll('{step}', '${stepIndex + 1}')
                                      .replaceAll('{total}', '$_totalSteps'),
                                ),
                                style: TextStyle(
                                  color: glow,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.1,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                title,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.bold,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      description,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.88),
                        fontSize: 15,
                        height: 1.45,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Footer: progress dots + Next button
                    // (dots shrink and the label wraps before anything can
                    // overflow on 320dp screens or with large fonts)
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(_totalSteps, (i) {
                          final active = i == stepIndex;
                          return AnimatedContainer(
                            duration: AppMotion.fast,
                            margin: const EdgeInsetsDirectional.only(end: 5),
                            width: active ? 18 : 6,
                            height: 6,
                            decoration: BoxDecoration(
                              gradient: active ? gradient : null,
                              color: active
                                  ? null
                                  : Colors.white.withValues(alpha: 0.3),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          );
                        }),
                            ),
                          ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 170),
                          child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            onNext();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              gradient: gradient,
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: AppTheme.glowShadow(intensity: 0.6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                  nextLabel,
                                  style: TextStyle(
                                    color: onGradient,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    decoration: TextDecoration.none,
                                  ),
                                ),
                                ),
                                const SizedBox(width: 5),
                                // Auto-mirrors in RTL (matchTextDirection)
                                Icon(
                                  Icons.arrow_forward_rounded,
                                  color: onGradient,
                                  size: 16,
                                ),
                              ],
                            ),
                          ),
                        ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    )
    );
  }
}

/// Shared glass overlay card used by the tour's intro and outro moments.
class _OverlayCard extends StatelessWidget {
  final String lang;
  final IconData icon;
  final Widget? iconWidget;
  final String title;
  final String message;
  final String? primaryLabel;
  final String? secondaryLabel;
  final VoidCallback? onPrimary;
  final VoidCallback? onSecondary;

  const _OverlayCard({
    required this.lang,
    required this.icon,
    this.iconWidget,
    required this.title,
    required this.message,
    this.primaryLabel,
    this.secondaryLabel,
    this.onPrimary,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final glow = AppTheme.currentActiveGlow;
    final gradient = AppTheme.currentAccentGradient;
    final onGradient = AppTheme.currentOnAccentGradient;

    // Tour cards float over a spotlight with fixed room: cap the text
    // scale so they stay on screen at Android's largest font sizes.
    // showGeneralDialog adds no Material: without one the text fell back to
    // MaterialApp's fallback style (monospace "Welcome to Salati").
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.4,
      child: Material(
      type: MaterialType.transparency,
      child: Directionality(
      textDirection: lang == 'ar' ? TextDirection.rtl : TextDirection.ltr,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 24),
          child: Padding(
          padding: EdgeInsets.zero,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: glow.withValues(alpha: 0.4)),
                  boxShadow: AppTheme.glowShadow(intensity: 0.7),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Glowing icon in a gradient ring
                    Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: gradient.colors
                              .map((c) => c.withValues(alpha: 0.25))
                              .toList(),
                        ),
                        border: Border.all(
                          color: glow.withValues(alpha: 0.6),
                          width: 1.5,
                        ),
                        boxShadow: AppTheme.glowShadow(intensity: 0.9),
                      ),
                      child: iconWidget ??
                          Icon(icon, color: glow, size: 40),
                    ),
                    const SizedBox(height: 20),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 23,
                        fontWeight: FontWeight.bold,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: 15,
                        height: 1.5,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.normal,
                      ),
                    ),
                    if (primaryLabel != null) ...[
                      const SizedBox(height: 24),
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          onPrimary?.call();
                        },
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            gradient: gradient,
                            borderRadius: BorderRadius.circular(16),
                            boxShadow: AppTheme.glowShadow(intensity: 0.8),
                          ),
                          child: Center(
                            child: Text(
                              primaryLabel!,
                              style: TextStyle(
                                color: onGradient,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (secondaryLabel != null) ...[
                      const SizedBox(height: 6),
                      TextButton(
                        onPressed: onSecondary,
                        child: Text(
                          secondaryLabel!,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    ),
    ),
    );
  }
}
