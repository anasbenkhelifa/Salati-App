import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../core/tour/tour_key_registry.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_theme_provider.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../domain/providers/qibla_provider.dart';
import '../widgets/glass_container.dart';
import '../widgets/crescent_loader.dart';
import '../widgets/salati_logo.dart';

/// Qibla compass screen with smooth animated rotation and on-target glow
class QiblaScreen extends StatefulWidget {
  const QiblaScreen({super.key});

  @override
  State<QiblaScreen> createState() => _QiblaScreenState();
}

class _QiblaScreenState extends State<QiblaScreen>
    with SingleTickerProviderStateMixin {
  /// Shared provider: AppShell activates it only while this page is shown,
  /// and it pauses the sensor itself when the app goes to the background.
  final QiblaProvider _provider = QiblaProvider.instance!;

  // Alignment moment: ripple animation while locked on the Qibla
  late final AnimationController _pulseController;
  bool _wasAligned = false;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _provider.addListener(_onProviderUpdate);
    // AppTheme colours are static getters: repaint on theme switches
    AppThemeProvider.instance.addListener(_onThemeChanged);
    _initializeQibla();
  }

  Future<void> _initializeQibla() async {
    await _provider.initialize();

    // If no location was cached on first try, the Prayer Times provider might
    // still be loading. Retry after a short delay.
    if (_provider.state == QiblaDataState.noLocationCached ||
        _provider.state == QiblaDataState.loading) {
      await Future.delayed(const Duration(milliseconds: 1500));
      if (mounted &&
          (_provider.state == QiblaDataState.noLocationCached ||
              _provider.state == QiblaDataState.loading)) {
        await _provider.initialize();
      }
    }
  }

  void _onProviderUpdate() {
    if (!mounted) return;
    // Alignment moment: start/stop the ripple (the provider owns the single
    // haptic pulse, honouring the user's Compass haptics setting)
    // Off the Qibla page the ripple must not keep ticking
    final aligned = _provider.isAligned && _provider.isQiblaActive;
    if (aligned && !_wasAligned && !_reduceMotion) {
      _pulseController.repeat();
    } else if (!aligned && _wasAligned) {
      _pulseController.stop();
      _pulseController.reset();
    }
    _wasAligned = aligned;
    setState(() {});
  }

  /// System "remove animations": no ripple rings.
  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_reduceMotion && _pulseController.isAnimating) {
      _pulseController
        ..stop()
        ..reset();
    }
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _provider.removeListener(_onProviderUpdate);
    AppThemeProvider.instance.removeListener(_onThemeChanged);
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The alignment edge glow is drawn by AppShell (QiblaAlignmentGlow)
    // over the whole screen: this page is inset above the nav bar and
    // capped at 600dp, so its own edges aren't the screen's.
    return _buildPage(context);
  }

  Widget _buildPage(BuildContext context) {
    return SafeArea(
      child: Column(
        children: [
          const SizedBox(height: 16),
          Text(
            t(context, 'qibla'),
            style: TextStyle(
              color: AppTheme.currentTextPrimary,
              fontSize: 28,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            t(context, 'qiblaDirectionSubtitle'),
            style: TextStyle(
              color: AppTheme.currentTextSecondary.withValues(alpha: 0.7),
              fontSize: 14,
            ),
          ),
          Expanded(child: _buildContent(context)),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    switch (_provider.state) {
      case QiblaDataState.loading:
        return _buildLoadingState();
      case QiblaDataState.noLocationCached:
        return _buildMessageState(
          icon: Icons.location_off,
          title: t(context, 'locationNotSet'),
          message: t(context, 'locationNotSetDesc'),
        );
      case QiblaDataState.noQiblaCached:
        return _buildMessageState(
          icon: Icons.explore_off_rounded,
          title: t(context, 'qiblaUnavailable'),
          message: t(context, 'qiblaUnavailableDesc'),
        );
      case QiblaDataState.error:
        return _buildMessageState(
          icon: Icons.error_outline,
          title: t(context, 'error'),
          message: t(context, _provider.errorMessage ?? 'somethingWentWrong'),
        );
      case QiblaDataState.noCompass:
        return _buildNoCompassState(context);
      case QiblaDataState.success:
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
            t(context, 'loading'),
            style: TextStyle(
              color: AppTheme.currentTextSecondary,
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }

  /// Centered icon + title + explanation, scrollable on very short screens.
  Widget _buildMessageState({
    required IconData icon,
    required String title,
    required String message,
  }) {
    return _CenteredScroll(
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
                color: AppTheme.currentTextSecondary.withValues(alpha: 0.7),
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Qibla bearing as "101°" (true north, Western digits).
  String get _bearingDegrees =>
      westernDigits('${(_provider.qiblaBearing ?? 0).round() % 360}');

  /// No usable magnetometer: show the numeric bearing and how to use it.
  Widget _buildNoCompassState(BuildContext context) {
    return _CenteredScroll(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.explore_off_rounded,
                size: 56,
                color: AppTheme.currentTextSecondary.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 16),
              Container(
                // The tour's Qibla step spotlights this card when there is no
                // dial (only one of the two exists at a time). Without a
                // target the step was dropped mid-tour on phones whose
                // compass gives up a few seconds after the page opens.
                key: TourKeyRegistry.instance.compassDialKey,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppTheme.currentActiveGlow.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppTheme.currentActiveGlow.withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.warning_amber_rounded,
                          color: AppTheme.currentCaution,
                          size: 24,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            t(context, 'noCompassSensor'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppTheme.currentCaution,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    // The bearing itself, large: the one number the user
                    // needs to find the Qibla with a hand compass.
                    Semantics(
                      label: tf(context, 'qiblaBearingFromNorth', {
                        'deg': _bearingDegrees,
                      }),
                      excludeSemantics: true,
                      child: Column(
                        children: [
                          Text(
                            '$_bearingDegrees°',
                            style: AppTheme.displayDigits(
                              fontSize: 44,
                              color: AppTheme.currentActiveGlow,
                            ),
                          ),
                          Text(
                            tf(context, 'qiblaBearingFromNorth', {
                              'deg': _bearingDegrees,
                            }),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppTheme.currentTextPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      t(context, 'noCompassGuidance'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppTheme.currentTextSecondary,
                        fontSize: 14,
                        height: 1.5,
                      ),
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

  Widget _buildSuccessState(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Size the dial from the space actually available (landscape and
        // short screens included), leaving room for the two hint lines.
        const textBlock = 76.0;
        final fit = math.min(
          constraints.maxWidth - 48,
          constraints.maxHeight - textBlock,
        );
        final dialSize = fit.clamp(120.0, 280.0);

        return _CenteredScroll(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildAnimatedCompass(context, dialSize),
                const SizedBox(height: 20),
                Text(
                  tf(context, 'qiblaBearingFromNorth', {
                    'deg': _bearingDegrees,
                  }),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppTheme.currentTextSecondary.withValues(alpha: 0.8),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(
                    t(context, 'calibrateHint'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color:
                          AppTheme.currentTextMuted,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildAnimatedCompass(BuildContext context, double dialSize) {
    final qiblaBearing = _provider.qiblaBearing ?? 0;
    final isAligned = _provider.isAligned;
    final headingDeg = _provider.headingDegrees;

    return Semantics(
      liveRegion: isAligned,
      label: isAligned
          ? t(context, 'qiblaAligned')
          : tf(context, 'qiblaDialSemantics', {
              'heading': westernDigits('$headingDeg'),
              'qibla': _bearingDegrees,
            }),
      excludeSemantics: true,
      child: SizedBox(
        key: TourKeyRegistry.instance.compassDialKey,
        width: dialSize,
        height: dialSize,
        // The dial is drawn at a fixed 280dp and scaled down to fit.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: _buildCompassStack(qiblaBearing, isAligned, headingDeg),
        ),
      ),
    );
  }

  Widget _buildCompassStack(
    double qiblaBearing,
    bool isAligned,
    int headingDeg,
  ) {
    return SizedBox(
      width: 280,
      height: 280,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // On-target glow (only when aligned)
          if (isAligned)
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 300,
              height: 300,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppTheme.currentActiveGlow.withValues(alpha: 0.4),
                    blurRadius: 40,
                    spreadRadius: 15,
                  ),
                  BoxShadow(
                    color: AppTheme.currentActiveGlow.withValues(alpha: 0.2),
                    blurRadius: 60,
                    spreadRadius: 25,
                  ),
                ],
              ),
            ),
          // Expanding ripple rings while locked onto the Qibla
          if (isAligned)
            AnimatedBuilder(
              animation: _pulseController,
              builder: (context, _) {
                Widget ring(double phase) {
                  final v = (_pulseController.value + phase) % 1.0;
                  return Transform.scale(
                    scale: 1.0 + 0.28 * v,
                    child: Container(
                      width: 280,
                      height: 280,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppTheme.currentActiveGlow
                              .withValues(alpha: 0.55 * (1 - v)),
                          width: 2.5,
                        ),
                      ),
                    ),
                  );
                }

                return Stack(
                  alignment: Alignment.center,
                  children: [ring(0.0), ring(0.5)],
                );
              },
            ),
          // Animated rotating compass dial
          AnimatedRotation(
            // Unwrapped heading: crossing north turns 2°, not a full spin
            turns: _provider.dialTurns,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            // The dial's content only changes with theme/alignment: cache
            // it in its own layer so rotating doesn't repaint it
            child: RepaintBoundary(
              child: _buildCompassDial(qiblaBearing, isAligned),
            ),
          ),
          // Fixed red pointer at top
          Positioned(
            top: 0,
            child: Transform.translate(
              offset: const Offset(0, -5),
              child: CustomPaint(
                size: const Size(24, 18),
                painter: _TrianglePainter(isAligned: isAligned),
              ),
            ),
          ),
          // Center: LIVE delta angle (true centering - degrees centered, ° positioned)
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color:
                  isAligned
                      ? AppTheme.currentActiveGlow.withValues(alpha: 0.15)
                      : Colors.transparent,
            ),
            child: Builder(
              builder: (context) {
                // Define degree style once for measurement and rendering
                final degreeStyle = TextStyle(
                  color:
                      isAligned
                          ? AppTheme.currentActiveGlow
                          : AppTheme.currentTextPrimary,
                  fontSize: 42,
                  fontWeight: FontWeight.bold,
                );
                final degreeText = westernDigits('$headingDeg');

                // Measure the actual width of the degrees text
                final textPainter = TextPainter(
                  text: TextSpan(text: degreeText, style: degreeStyle),
                  textDirection: TextDirection.ltr,
                )..layout();

                // Gap between number and degree symbol
                const gap = 4.0;
                final symbolOffset = (textPainter.width / 2) + gap;

                return Stack(
                  alignment: Alignment.center,
                  children: [
                    // Centered degrees number (anchor)
                    Text(degreeText, style: degreeStyle),
                    // Degree symbol positioned right after the number
                    Transform.translate(
                      offset: Offset(symbolOffset, -8),
                      child: Text(
                        '°',
                        style: TextStyle(
                          color: (isAligned
                                  ? AppTheme.currentActiveGlow
                                  : AppTheme.currentTextPrimary)
                              .withValues(alpha: 0.7),
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompassDial(double qiblaBearing, bool isAligned) {
    return GlassContainer(
      width: 280,
      height: 280,
      shape: BoxShape.circle,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Tick marks: one painter instead of 72 rotated containers
          CustomPaint(
            size: const Size(280, 280),
            painter: _DialTicksPainter(
              cardinal: AppTheme.currentTextPrimary,
              major: AppTheme.currentTextPrimary.withValues(alpha: 0.8),
              minor: AppTheme.currentTextSecondary.withValues(alpha: 0.4),
            ),
          ),
          // North indicator
          Positioned(
            top: 38,
            child: Text(
              t(context, 'compassNorth'),
              style: TextStyle(
                color: AppTheme.currentCompassNorth,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          // Salati mark at Qibla position
          Transform.rotate(
            angle: qiblaBearing * math.pi / 180,
            child: Align(
              alignment: Alignment.topCenter,
              child: Container(
                margin: const EdgeInsets.only(top: 55),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.currentActiveGlow.withValues(alpha: 0.5),
                      blurRadius: 10,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const SalatiLogo(size: 28),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Gentle inner glow along the screen edges in the accent colour, shown
/// while the phone points at the Qibla.
///
/// Cheap by construction: a static gradient painted once into its own
/// layer; fading and breathing only change that layer's opacity. It never
/// takes touches, and at opacity 0 it isn't painted at all. Reduce motion:
/// it appears and disappears without fading or breathing.
/// Screen-edge glow while the phone is locked onto the Qibla, for AppShell's
/// full-screen layer. Listens to [QiblaProvider.showsAlignment] and breathes
/// gently while visible (only then does its animation run).
class QiblaAlignmentGlow extends StatefulWidget {
  const QiblaAlignmentGlow({super.key});

  @override
  State<QiblaAlignmentGlow> createState() => _QiblaAlignmentGlowState();
}

class _QiblaAlignmentGlowState extends State<QiblaAlignmentGlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );
  late final Animation<double> _breath = _pulse.drive(const _BreathTween());
  QiblaProvider? _provider;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _provider = QiblaProvider.instance;
    _provider?.addListener(_onProvider);
    _visible = _provider?.showsAlignment ?? false;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPulse();
  }

  void _onProvider() {
    final v = _provider?.showsAlignment ?? false;
    if (v == _visible) return;
    setState(() => _visible = v);
    _syncPulse();
  }

  void _syncPulse() {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_visible && !reduceMotion) {
      if (!_pulse.isAnimating) _pulse.repeat();
    } else {
      _pulse
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _provider?.removeListener(_onProvider);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      QiblaEdgeGlow(visible: _visible, breath: _breath);
}

class QiblaEdgeGlow extends StatelessWidget {
  final bool visible;

  /// Optional 0..1 opacity multiplier while visible (the breathing).
  final Animation<double>? breath;

  const QiblaEdgeGlow({super.key, required this.visible, this.breath});

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    Widget glow = RepaintBoundary(
      child: CustomPaint(
        painter: _EdgeGlowPainter(
          color: AppTheme.currentActiveGlow,
          strength: AppTheme.isLightMode ? 0.30 : 0.42,
        ),
        size: Size.infinite,
      ),
    );
    if (breath != null && !reduceMotion) {
      glow = FadeTransition(opacity: breath!, child: glow);
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: reduceMotion
              ? Duration.zero
              : Duration(milliseconds: visible ? 450 : 700),
          curve: Curves.easeOut,
          child: glow,
        ),
      ),
    );
  }
}

/// Opacity 1 → 0.75 → 1 over one ripple cycle.
class _BreathTween extends Animatable<double> {
  const _BreathTween();

  @override
  double transform(double t) => 0.875 + 0.125 * math.cos(2 * math.pi * t);
}

/// Four edge bands fading inward from [color]; the corners, where two
/// bands overlap, read a little brighter like a vignette.
class _EdgeGlowPainter extends CustomPainter {
  final Color color;
  final double strength;

  const _EdgeGlowPainter({required this.color, required this.strength});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final depth = math.min(56.0, size.shortestSide * 0.14);
    final edge = color.withValues(alpha: strength);
    final mid = color.withValues(alpha: strength * 0.35);
    final clear = color.withValues(alpha: 0);
    void band(Rect rect, Alignment from, Alignment to) {
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: from,
            end: to,
            colors: [edge, mid, clear],
            stops: const [0, 0.35, 1],
          ).createShader(rect),
      );
    }

    final w = size.width;
    final h = size.height;
    band(Rect.fromLTWH(0, 0, w, depth), Alignment.topCenter,
        Alignment.bottomCenter);
    band(Rect.fromLTWH(0, h - depth, w, depth), Alignment.bottomCenter,
        Alignment.topCenter);
    band(Rect.fromLTWH(0, 0, depth, h), Alignment.centerLeft,
        Alignment.centerRight);
    band(Rect.fromLTWH(w - depth, 0, depth, h), Alignment.centerRight,
        Alignment.centerLeft);
  }

  @override
  bool shouldRepaint(covariant _EdgeGlowPainter old) =>
      old.color != color || old.strength != strength;
}

/// The dial's 72 tick marks (every 5°; longer every 30°, longest at the
/// cardinal points), painted in one pass.
class _DialTicksPainter extends CustomPainter {
  final Color cardinal;
  final Color major;
  final Color minor;

  _DialTicksPainter({
    required this.cardinal,
    required this.major,
    required this.minor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2;
    final paint = Paint()..strokeCap = StrokeCap.butt;
    for (var i = 0; i < 72; i++) {
      final isCardinal = i % 18 == 0;
      final isMajor = i % 6 == 0;
      final length = isCardinal ? 20.0 : (isMajor ? 16.0 : 8.0);
      paint
        ..color = isCardinal ? cardinal : (isMajor ? major : minor)
        ..strokeWidth = isCardinal ? 3 : (isMajor ? 2 : 1);
      final angle = i * 5 * math.pi / 180 - math.pi / 2;
      final dir = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(
        center + dir * (radius - 12),
        center + dir * (radius - 12 - length),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DialTicksPainter old) =>
      old.cardinal != cardinal || old.major != major || old.minor != minor;
}

class _TrianglePainter extends CustomPainter {
  final bool isAligned;

  _TrianglePainter({this.isAligned = false});

  @override
  void paint(Canvas canvas, Size size) {
    final paint =
        Paint()
          ..color = isAligned
              ? AppTheme.currentActiveGlow
              : AppTheme.currentCompassNorth
          ..style = PaintingStyle.fill;

    final path =
        Path()
          ..moveTo(size.width / 2, size.height)
          ..lineTo(0, 0)
          ..lineTo(size.width, 0)
          ..close();

    canvas.drawPath(path, paint);

    // Add glow when aligned
    if (isAligned) {
      final glowPaint =
          Paint()
            ..color = AppTheme.currentActiveGlow.withValues(alpha: 0.5)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
      canvas.drawPath(path, glowPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _TrianglePainter oldDelegate) {
    return oldDelegate.isAligned != isAligned;
  }
}

/// Centers [child] vertically when it fits and scrolls when it doesn't
/// (landscape, split-screen, large fonts).
class _CenteredScroll extends StatelessWidget {
  final Widget child;

  const _CenteredScroll({required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: Center(child: child),
        ),
      ),
    );
  }
}
