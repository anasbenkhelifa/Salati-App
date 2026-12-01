import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../screens/qibla_screen.dart';
import '../screens/home_screen.dart';
import '../screens/prayer_times_screen.dart';
import '../screens/settings_screen.dart';
import '../widgets/floating_nav_bar.dart';
import '../widgets/glass_container.dart';
import '../widgets/living_background.dart';
import '../widgets/salati_logo.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_theme_provider.dart';
import '../../domain/providers/qibla_provider.dart';
import '../../core/tour/app_tour_service.dart';
import '../../core/theme/app_motion.dart';
import '../../data/services/analytics_service.dart';
import 'package:flutter/services.dart';
import '../../domain/providers/hijri_date_provider.dart';
import '../../data/services/islamic_event_service.dart';
import '../../data/services/adhan_alarm_service.dart';
import '../../core/localization/strings.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import '../../services/update_notifier.dart';
import '../../services/update_service.dart';
import '../../widgets/update_dialog.dart';
import '../../data/services/notification_service.dart';
import '../widgets/rate_app_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';
import '../../data/services/launch_navigation_service.dart';
import '../screens/reliability_screen.dart';
import '../../core/localization/app_locale_provider.dart';

/// Main app shell with floating bottom navigation and swipe navigation
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  /// Expose page controller for tour replay from Settings
  static PageController? activePageController;

  /// Expose a persistent context for tour replay
  static BuildContext? activeContext;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _currentIndex = 1; // Start on Home (index 1)
  late final PageController _pageController;

  // Page order: Qibla (0), Home (1), Prayer Times (2), Settings (3)
  final List<Widget> _pages = const [
    _KeepAlivePage(child: QiblaScreen()),
    _KeepAlivePage(child: HomeScreen()),
    _KeepAlivePage(child: PrayerTimesScreen()),
    _KeepAlivePage(child: SettingsScreen()),
  ];

  bool _tourTriggered = false;

  /// Aurora tint for special occasions (Ramadan/Eid), null otherwise
  Color? _eventTint;

  /// Startup veil: fades/scales out after the first frame for a soft landing
  bool _startupRevealDone = false;

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _currentIndex);
    AppShell.activePageController = _pageController;
    // Shared Hijri date: rolls over at midnight / on resume, and the
    // Ramadan/Eid tint follows it
    HijriDateProvider.instance.addListener(_updateEventTint);
    HijriDateProvider.instance.initialize();
    _updateEventTint();
    // Listen to theme changes
    AppThemeProvider.instance.addListener(_onThemeChange);
    // Listen to prayer data state for tour & rating prompt
    PrayerTimesApiProvider.instance.addListener(_onPrayerDataChanged);
    _warmUpShaders();
    // Log the launch page. `_onPageChanged` only fires on swipe, so without
    // this the default page (Home) never registered a screen_view.
    AnalyticsService.instance.logPageView(_pageNames[_currentIndex]);
    WidgetsBinding.instance.addObserver(this);
    // Try to trigger tour immediately if data is already loaded
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryTriggerTourAndRatingPrompt();
      _handleUpdateNotificationLaunch();
    });
    // Launcher shortcuts: the page asked for at cold start, and later ones
    _launchSub = LaunchNavigationService.instance.requests.listen(_openLaunchPage);
    LaunchNavigationService.instance.initialPage().then((page) {
      if (page != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _openLaunchPage(page));
      }
    });
  }

  StreamSubscription<LaunchPage>? _launchSub;

  /// Open the page a launcher shortcut asked for (never during the tour).
  void _openLaunchPage(LaunchPage page) {
    if (!mounted || AppTourService.isRunning) return;
    switch (page) {
      case LaunchPage.qibla:
        _pageController.jumpToPage(0);
      case LaunchPage.times:
        _pageController.jumpToPage(2);
      case LaunchPage.reliability:
        ReliabilityScreen.open(context);
    }
  }

  /// A tap on the update notification means the user already said yes, so jump
  /// straight to the download instead of waiting for the tour/rating chain
  /// that normally gates the update check.
  Future<void> _handleUpdateNotificationLaunch() async {
    // Covers a cold start, where the tap arrives as the launch intent rather
    // than through the plugin callback.
    await NotificationService().captureLaunchNotification();
    if (!UpdateNotifier.consumeLaunchedFromUpdateTap() || !mounted) return;
    await _checkForUpdate(fromNotificationTap: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The app was already running and the user tapped the notification.
    if (state == AppLifecycleState.resumed) {
      _handleUpdateNotificationLaunch();
    }
  }

  /// Warm the auroras during Ramadan (amber) and Eid (festive gold).
  void _updateEventTint() {
    final hijri = HijriDateProvider.instance.hijriDate;
    Color? tint;
    if (hijri != null) {
      if (IslamicEventService.isEid(hijri)) {
        tint = const Color(0xFFFFD27D);
      } else if (IslamicEventService.isRamadan(hijri)) {
        tint = const Color(0xFFFFB347);
      }
    }
    if (tint != _eventTint && mounted) setState(() => _eventTint = tint);
  }

  Future<void> _warmUpShaders() async {
    // Force Flutter to compile blur shaders during a non-visible frame
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final blurPaint = Paint()
      ..imageFilter = ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3);
    canvas.drawRect(const Rect.fromLTWH(0, 0, 1, 1), blurPaint);
    final picture = recorder.endRecording();
    final image = await picture.toImage(1, 1);
    image.dispose();
    picture.dispose();
  }

  @override
  void dispose() {
    _launchSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _pageController.dispose();
    AppShell.activePageController = null;
    AppShell.activeContext = null;
    AppThemeProvider.instance.removeListener(_onThemeChange);
    PrayerTimesApiProvider.instance.removeListener(_onPrayerDataChanged);
    HijriDateProvider.instance.removeListener(_updateEventTint);
    super.dispose();
  }

  void _onThemeChange() {
    if (mounted) setState(() {});
  }

  /// Called whenever prayer data state changes (e.g., GPS off → GPS on recovery)
  void _onPrayerDataChanged() {
    _tryTriggerTourAndRatingPrompt();
  }

  /// Trigger the tour when data becomes available, and show rating prompt on 2nd/3rd open
  void _tryTriggerTourAndRatingPrompt() {
    if (!mounted || _tourTriggered) return;
    final provider = PrayerTimesApiProvider.instance;
    if (provider.state == PrayerDataState.success ||
        provider.state == PrayerDataState.offline) {
      _tourTriggered = true;
      // Small delay for UI to fully settle, then trigger tour
      Future.delayed(const Duration(milliseconds: 1500), () {
        if (mounted) {
          AppTourService.showTourIfFirstTime(context, _pageController).then((_) async {
            await _runPostTourPrompts();
          });
        }
      });
    }
  }

  /// After the tour, at most ONE of these per launch, strictly one after
  /// another (each is awaited, so dialogs never stack):
  ///  1. one-time battery exemption prompt (reliable adhan),
  ///  2. a FORCED update gate, which takes priority over everything else,
  ///  3. otherwise the rating prompt when it's due,
  ///  4. otherwise an optional update.
  Future<void> _runPostTourPrompts() async {
    await _checkBatteryExemptionPrompt();
    if (!mounted) return;

    // Also posts the update to the notification shade (once per version), so
    // users who rarely open the app still learn about it.
    final notifier = UpdateNotifier(NotificationService().plugin);
    final lang = AppLocaleProvider.read(context).locale.languageCode;
    final update = await notifier.checkAndNotify(languageCode: lang);
    if (!mounted) return;
    if (update.available && update.forced) {
      await _showUpdateOnce(notifier, update);
      return;
    }

    final ratingShown = await _checkRatingPrompt();
    if (ratingShown || !mounted) return;

    if (update.available) await _showUpdateOnce(notifier, update);
  }

  /// The post-tour dialog, unless a tap on the update notification already
  /// opened it this session.
  Future<void> _showUpdateOnce(UpdateNotifier notifier, UpdateInfo update) async {
    if (_updateChecked || !mounted) return;
    _updateChecked = true;
    await showUpdateDialog(
      context,
      forced: update.forced,
      changelog: update.changelog,
    );
    // Dialog dismissed one way or another — the shade entry is now noise.
    await notifier.cancel();
  }

  /// True once the update dialog has been shown this session, so the launch
  /// path and the post-tour path can't both open it.
  bool _updateChecked = false;

  /// Checks for an update, posts a shade notification when there is one, and
  /// opens the dialog while the app is in front.
  ///
  /// [fromNotificationTap] means the user already chose to update, so the
  /// download starts immediately rather than asking again.
  Future<void> _checkForUpdate({bool fromNotificationTap = false}) async {
    // A tap is an explicit request and must always be honoured — the guard
    // only exists to stop the launch and post-tour paths racing each other.
    if (_updateChecked && !fromNotificationTap) return;
    _updateChecked = true;

    final lang = AppLocaleProvider.read(context).locale.languageCode;
    final notifier = UpdateNotifier(NotificationService().plugin);
    final update = await notifier.checkAndNotify(languageCode: lang);
    if (!mounted || !update.available) return;

    await showUpdateDialog(
      context,
      forced: update.forced,
      changelog: update.changelog,
      autoStart: fromNotificationTap,
    );
    // Dialog dismissed one way or another — the shade entry is now noise.
    await notifier.cancel();
  }

  /// One-time prompt asking for battery-optimization exemption so the adhan
  /// fires reliably on aggressive OEMs (Samsung/Xiaomi background killing).
  /// Shown once after the tour; always reachable later from Controls.
  Future<void> _checkBatteryExemptionPrompt() async {
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('battery_prompt_shown') ?? false) return;

    final alreadyExempt =
        await AdhanAlarmService.isIgnoringBatteryOptimizations();
    await prefs.setBool('battery_prompt_shown', true);
    if (alreadyExempt || !mounted) return;

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: AppTheme.currentSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                gradient: AppTheme.currentAccentGradient,
                borderRadius: BorderRadius.circular(12),
                boxShadow: AppTheme.glowShadow(intensity: 0.5),
              ),
              child: Icon(Icons.notifications_active,
                  color: AppTheme.currentOnAccentGradient, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                t(context, 'batteryPromptTitle'),
                style: TextStyle(
                  color: AppTheme.currentTextPrimary,
                  fontWeight: FontWeight.bold,
                  fontSize: 19,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          t(context, 'batteryPromptBody'),
          style: TextStyle(color: AppTheme.currentTextSecondary, height: 1.45),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              t(context, 'later'),
              style: TextStyle(color: AppTheme.currentTextSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              AdhanAlarmService.openBatterySettings();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.currentActiveGlow,
              foregroundColor: AppTheme.currentOnAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              padding:
                  const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            ),
            child: Text(
              t(context, 'allow'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  /// Show a rating prompt on the 3rd app open, and every 7 opens after that.
  /// Returns whether it was shown; completes only once the dialog (and the
  /// rating sheet it may open) is closed.
  Future<bool> _checkRatingPrompt() async {
    if (!mounted) return false;
    final prefs = await SharedPreferences.getInstance();

    // Check if the user has already successfully submitted a rating
    final hasRatedApp = prefs.getBool('has_rated_app') ?? false;
    if (hasRatedApp) return false;

    final openCount = (prefs.getInt('app_open_count') ?? 0) + 1;
    await prefs.setInt('app_open_count', openCount);

    // Show prompt on 3rd open, or every 7 opens after that (e.g. 10, 17, 24)
    if (openCount == 3 || (openCount > 3 && (openCount - 3) % 7 == 0)) {
      if (!mounted) return false;
      // Wait a moment for the app to feel settled
      await Future.delayed(const Duration(seconds: 2));
      if (!mounted) return false;
      await _showRatingPromptDialog();
      return true;
    }
    return false;
  }

  Future<void> _showRatingPromptDialog() async {
    final rate = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        backgroundColor: AppTheme.currentSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        title: Text(
          t(context, 'ratePromptTitle'),
          style: TextStyle(color: AppTheme.currentTextPrimary, fontWeight: FontWeight.bold),
          textAlign: TextAlign.center,
        ),
        content: Text(
          t(context, 'ratePromptBody'),
          style: TextStyle(color: AppTheme.currentTextSecondary),
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              t(context, 'maybeLater'),
              style: TextStyle(color: AppTheme.currentTextSecondary),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.currentActiveGlow,
              foregroundColor: AppTheme.currentOnAccent,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
            ),
            child: Text(
              t(context, 'rateUs'),
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    if (rate == true && mounted) await RateAppSheet.show(context);
  }

  /// Animate to page when bottom nav is tapped
  void _onNavTapped(int index) {
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 400),
      curve: Curves.easeOutCubic,
    );
  }

  /// Update current index when page is swiped
  /// Page names for analytics tracking
  static const _pageNames = ['Qibla', 'Home', 'Prayer Times', 'Settings'];

  void _onPageChanged(int index) {
    // Notify Qibla about page visibility (Qibla is at index 0)
    QiblaProvider.instance?.setActive(index == 0);

    // Log page view to analytics
    if (index >= 0 && index < _pageNames.length) {
      AnalyticsService.instance.logPageView(_pageNames[index]);
    }

    setState(() {
      _currentIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final systemBottom = media.viewPadding.bottom;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final localeDirection = AppLocaleProvider.of(context).textDirection;

    // Pages end above the floating nav bar, which itself floats above the
    // system navigation bar. The bottom system inset is consumed here (and
    // removed from the pages' MediaQuery) so the pages' own SafeArea doesn't
    // count it a second time.
    final bottomPadding = FloatingNavBar.navBarHeight +
        FloatingNavBar.navBarBottomMargin +
        8 +
        systemBottom;

    // Keep a reference to a persistent, mounted context for tour replay
    AppShell.activeContext = context;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.systemOverlayStyle,
      child: ValueListenableBuilder<bool>(
        valueListenable: AppTourService.running,
        builder: (context, tourRunning, _) => PopScope(
          // System back (incl. predictive back): from any other tab go to
          // Home first; only Home lets the app close. Disabled in the tour.
          canPop: !tourRunning && _currentIndex == 1,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop || tourRunning) return;
            if (_currentIndex != 1) _onNavTapped(1);
          },
          child: Scaffold(
            // The keyboard must not resize the shell: that would re-bake the
            // living background and squash every page. Sheets with text
            // fields pad themselves by the keyboard inset instead.
            resizeToAvoidBottomInset: false,
            // AnimatedContainer lerps the gradient, so switching themes
            // crossfades the whole background instead of snapping
            body: AnimatedContainer(
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeInOut,
              decoration: BoxDecoration(
                gradient: AppTheme.currentBackgroundGradient,
              ),
              child: Stack(
                children: [
                  // 0a. Special theme's pattern image. ImageFiltered over a
                  // STATIC child is blurred once and cached by the raster
                  // cache — unlike a screen-wide BackdropFilter, which would
                  // re-blur every frame because the living background
                  // animates beneath it.
                  if (AppTheme.currentBackgroundImage != null)
                    Positioned.fill(
                      child: RepaintBoundary(
                        child: ImageFiltered(
                          imageFilter:
                              ui.ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                          child: Image.asset(
                            'assets/images/islamic_bg_pattern_special.webp',
                            fit: BoxFit.cover,
                            opacity: const AlwaysStoppedAnimation(0.65),
                          ),
                        ),
                      ),
                    ),

                  // 0b. Living background: drifting rosette pattern + aurora
                  // glows. The pattern's softening is baked into its cached
                  // image, so NO global BackdropFilter is needed above it.
                  Positioned.fill(
                    child: LivingBackground(
                      pageController: _pageController,
                      eventTint: _eventTint,
                    ),
                  ),

                  // 2. Sliding content layer — translucent glass only, no
                  // BackdropFilter inside
                  Padding(
                    padding: EdgeInsets.only(bottom: bottomPadding),
                    child: MediaQuery.removePadding(
                      context: context,
                      removeBottom: true,
                      child: Directionality(
                        // The PageView itself stays LTR so the physical
                        // page order (Qibla, Home, Prayer, Settings) matches
                        // the LTR nav bar in every language; each page
                        // re-applies the locale direction in _buildPage.
                        textDirection: TextDirection.ltr,
                        child: GlassStyle(
                          isBlurLayer: false,
                          isContentLayer: true,
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 600),
                              child: PageView.builder(
                                controller: _pageController,
                                // Pre-build adjacent pages so the FIRST swipe
                                // after launch doesn't stutter building a
                                // screen mid-drag
                                allowImplicitScrolling: true,
                                physics: tourRunning
                                    ? const NeverScrollableScrollPhysics()
                                    : const ClampingScrollPhysics(),
                                onPageChanged: _onPageChanged,
                                itemCount: _pages.length,
                                itemBuilder: (context, index) => _buildPage(
                                  index,
                                  localeDirection,
                                  reduceMotion,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Qibla alignment: soft glow around the real screen
                  // edges (the pages are inset and width-capped)
                  const Positioned.fill(child: QiblaAlignmentGlow()),

                  // Floating nav bar - its lens follows the PageView's
                  // live scroll position
                  FloatingNavBar(
                    currentIndex: _currentIndex,
                    onTap: _onNavTapped,
                    pageController: _pageController,
                  ),

                  // Startup reveal: a veil matching the background that
                  // fades and zooms away right after launch (skipped when
                  // the system asks for reduced motion).
                  if (!_startupRevealDone && !reduceMotion)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: const Duration(milliseconds: 900),
                          curve: AppMotion.enter,
                          onEnd: () =>
                              setState(() => _startupRevealDone = true),
                          builder: (context, v, _) {
                            return Opacity(
                              opacity: 1 - v,
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: AppTheme.currentBackgroundGradient,
                                ),
                                child: Center(
                                  child: Transform.scale(
                                    scale: 1 + 0.6 * v,
                                    child: const SalatiLogo(
                                      size: 96,
                                      glow: true,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One page of the PageView: locale text direction, ticking only while
  /// on screen, and a subtle depth effect while swiping. The widget
  /// structure never changes between frames (only values do), so pages
  /// keep their state.
  Widget _buildPage(int index, TextDirection direction, bool reduceMotion) {
    return AnimatedBuilder(
      animation: _pageController,
      builder: (context, child) {
        double delta = index == _currentIndex ? 0.0 : 1.0;
        if (_pageController.hasClients &&
            _pageController.position.haveDimensions) {
          delta = ((_pageController.page ?? _currentIndex.toDouble()) - index)
              .abs()
              .clamp(0.0, 1.0);
        }
        // Off-screen (kept-alive) pages pause their clocks and animations.
        final visible = delta < 0.999;
        final depth = reduceMotion ? 0.0 : delta;
        // Pages scale down slightly as they leave center, for a layered
        // depth feel. Scale only: the fade that used to go with it put two
        // full pages through an offscreen opacity pass on every frame of a
        // swipe (about one frame in six arrived late on a 120 Hz phone).
        return Transform.scale(
          scale: 1.0 - 0.06 * depth,
          child: TickerMode(enabled: visible, child: child!),
        );
      },
      // Own layer: the swipe re-composites the page instead of repainting it
      child: RepaintBoundary(
        child: Directionality(textDirection: direction, child: _pages[index]),
      ),
    );
  }
}

/// Wrapper widget to keep page state alive when swiping
class _KeepAlivePage extends StatefulWidget {
  final Widget child;

  const _KeepAlivePage({required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required for AutomaticKeepAliveClientMixin
    return widget.child;
  }
}
