import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_motion.dart';
import '../../core/tour/app_tour_service.dart';
import '../../core/localization/strings.dart';
import 'liquid_glass.dart';

/// Floating liquid-glass bottom navigation bar.
///
/// The selection is a clear glass LENS (rim light + sheen, a hint of the
/// accent) that follows the [pageController]'s live scroll position while
/// the user swipes between pages, and the page animation after a tap. It
/// stretches wider and flatter with its speed, like jelly, and settles with
/// a small spring. A soft bloom under the bar follows it. Dragging a finger
/// along the bar slides the lens and opens the tab under it on release.
///
/// Reduce motion: the lens just moves (no stretch, spring or swell).
class FloatingNavBar extends StatefulWidget {
  final int currentIndex;
  final Function(int) onTap;

  /// The pages' controller; the lens tracks its position. Without one (or
  /// before it is attached) the lens animates on [currentIndex] changes.
  final PageController? pageController;

  const FloatingNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.pageController,
  });

  // Nav bar height for external padding calculations
  static const double navBarHeight = 72;
  static const double navBarBottomMargin = 24;

  /// Widest the bar gets (pages' 600dp column minus 2 × 24dp margins).
  static const double maxWidth = 552;

  @override
  State<FloatingNavBar> createState() => FloatingNavBarState();
}

/// Live state of the lens, repainted without rebuilding the bar.
class _Lens extends ChangeNotifier {
  _Lens(this.position);

  /// Center, in item-index space (0 = Qibla … 3 = Settings).
  double position;

  /// 1 at rest; > 1 wider/flatter while travelling, < 1 in the rebound.
  double stretch = 1;

  /// Press swell while a finger drags it (0..~1).
  double swell = 0;

  void set(double position, double stretch, double swell) {
    if (position == this.position &&
        stretch == this.stretch &&
        swell == this.swell) {
      return;
    }
    this.position = position;
    this.stretch = stretch;
    this.swell = swell;
    notifyListeners();
  }
}

class FloatingNavBarState extends State<FloatingNavBar>
    with TickerProviderStateMixin {
  static const int _itemCount = 4;
  static const double _lensHeight = 54;

  // Icon definitions
  static const List<IconData> _icons = [
    Icons.explore_outlined,
    Icons.home_outlined,
    Icons.access_time,
    Icons.settings_outlined,
  ];

  /// Localization keys for each destination (tooltips + screen readers).
  static const List<String> _labelKeys = [
    'qibla',
    'home',
    'prayerTimes',
    'settings',
  ];

  static const List<IconData> _activeIcons = [
    Icons.explore,
    Icons.home,
    Icons.access_time_filled,
    Icons.settings,
  ];

  // Stretch spring (underdamped: a small jelly rebound when it stops)
  static const double _stiffness = 320;
  static final double _damping = 2 * 0.42 * math.sqrt(_stiffness);

  /// Index animation used when there is no page position to follow.
  late final AnimationController _fallback;
  late double _fromIndex;
  late double _toIndex;

  /// Hand-off from the finger back to the page position after a drag.
  late final AnimationController _handoff;
  double _handoffFrom = 0;

  /// Swell while dragging.
  late final AnimationController _swell;

  /// Drives the lens physics; runs only while something moves.
  late final Ticker _ticker;
  late final _Lens _lens;

  double? _dragPos;
  Duration? _lastElapsed;
  late double _lastSource;
  double _velocity = 0;
  double _stretch = 1;
  double _stretchVelocity = 0;
  bool _reduceMotion = false;

  /// Lens center in item-index space (for tests).
  @visibleForTesting
  double get lensPosition => _lens.position;

  /// Lens stretch (for tests).
  @visibleForTesting
  double get lensStretch => _lens.stretch;

  @override
  void initState() {
    super.initState();
    AppTourService.running.addListener(_onTourChanged);
    _fromIndex = _toIndex = widget.currentIndex.toDouble();
    _fallback =
        AnimationController(vsync: this, duration: AppMotion.normal)
          ..value = 1.0
          ..addListener(_onSourceChanged);
    _handoff =
        AnimationController(vsync: this, duration: AppMotion.normal)
          ..value = 1.0
          ..addListener(_onSourceChanged);
    _swell = AnimationController.unbounded(vsync: this)
      ..addListener(_onSourceChanged);
    _ticker = createTicker(_onTick);
    _lastSource = _source;
    _lens = _Lens(_lastSource);
    widget.pageController?.addListener(_onSourceChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didUpdateWidget(FloatingNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pageController != widget.pageController) {
      oldWidget.pageController?.removeListener(_onSourceChanged);
      widget.pageController?.addListener(_onSourceChanged);
      _wake();
    }
    if (widget.currentIndex != oldWidget.currentIndex) {
      // Retarget from wherever the lens currently is, so rapid taps stay
      // fluid instead of jumping
      _fromIndex = _fallbackIndex;
      _toIndex = widget.currentIndex.toDouble();
      if (_reduceMotion) {
        _fallback.value = 1;
      } else {
        _fallback.forward(from: 0);
      }
      _wake();
    }
  }

  /// The tour can start while a finger is on the bar: release the lens.
  void _onTourChanged() {
    if (AppTourService.running.value) _onDragEnd(navigate: false);
  }

  @override
  void deactivate() {
    _onDragEnd(navigate: false);
    super.deactivate();
  }

  @override
  void dispose() {
    AppTourService.running.removeListener(_onTourChanged);
    widget.pageController?.removeListener(_onSourceChanged);
    _ticker.dispose();
    _fallback.dispose();
    _handoff.dispose();
    _swell.dispose();
    _lens.dispose();
    super.dispose();
  }

  double get _fallbackIndex {
    final t = AppMotion.glide.transform(_fallback.value);
    return lerpDouble(_fromIndex, _toIndex, t)!;
  }

  /// The pages' live position, when the controller is attached and laid out.
  double? get _pagePosition {
    final c = widget.pageController;
    if (c == null || !c.hasClients || c.positions.length != 1) return null;
    final p = c.position;
    if (!p.hasContentDimensions || !p.hasViewportDimension) return null;
    if (p.viewportDimension <= 0) return null;
    return c.page?.clamp(0.0, _itemCount - 1.0);
  }

  /// Where the lens should be right now.
  double get _source {
    final page = _pagePosition ?? _fallbackIndex;
    final drag = _dragPos;
    if (drag != null) return drag;
    if (_handoff.isAnimating) {
      final t = AppMotion.enter.transform(_handoff.value);
      return lerpDouble(_handoffFrom, page, t)!;
    }
    return page;
  }

  void _wake() {
    if (!mounted) return;
    if (!_ticker.isActive) {
      _lastElapsed = null;
      _ticker.start();
    }
  }

  /// The page (or finger, or an animation) moved: place the lens right
  /// away — the ticker may already have run this frame — and let the
  /// ticker update the stretch physics.
  void _onSourceChanged() {
    if (!mounted) return;
    _lens.set(_source, _lens.stretch, _reduceMotion ? 0.0 : _swell.value);
    _wake();
  }

  void _onTick(Duration elapsed) {
    final dt =
        _lastElapsed == null
            ? 1 / 60
            : ((elapsed - _lastElapsed!).inMicroseconds / 1e6).clamp(
              1 / 240,
              1 / 20,
            );
    _lastElapsed = elapsed;

    final s = _source;
    final moved = s - _lastSource;
    _lastSource = s;

    if (_reduceMotion) {
      _velocity = 0;
      _stretch = 1;
      _stretchVelocity = 0;
    } else {
      // Smoothed speed (items/second) → target stretch, followed by a
      // damped spring so it wobbles a little as it settles
      // A jump of most of a tab in one frame (jumpToPage from a launcher
      // shortcut) is a teleport, not speed: no wobble for it
      final speed = moved.abs() > 0.75 ? 0.0 : moved / dt;
      _velocity += (speed - _velocity) * 0.4;
      final target = 1 + math.min(_velocity.abs() * 0.16, 0.6);
      var remaining = dt;
      while (remaining > 1e-6) {
        final h = math.min(remaining, 1 / 240);
        final accel =
            -_stiffness * (_stretch - target) - _damping * _stretchVelocity;
        _stretchVelocity += accel * h;
        _stretch += _stretchVelocity * h;
        remaining -= h;
      }
    }

    final swell = _reduceMotion ? 0.0 : _swell.value;
    final busy =
        moved.abs() > 1e-5 ||
        _dragPos != null ||
        _handoff.isAnimating ||
        _fallback.isAnimating ||
        _swell.isAnimating;
    if (!busy &&
        (_stretch - 1).abs() < 0.002 &&
        _stretchVelocity.abs() < 0.02 &&
        _velocity.abs() < 0.01) {
      _velocity = 0;
      _stretch = 1;
      _stretchVelocity = 0;
      _lens.set(s, 1, swell);
      _ticker.stop();
      return;
    }
    _lens.set(s, _stretch, swell);
  }

  // ---- Drag along the bar ----

  double _indexAt(double dx, double itemWidth) =>
      (dx / itemWidth - 0.5).clamp(0.0, _itemCount - 1.0);

  void _onDragStart(DragStartDetails d, double itemWidth) {
    // The tour drives the pages itself
    if (AppTourService.running.value) return;
    _dragPos = _indexAt(d.localPosition.dx, itemWidth);
    _setSwell(1);
    _onSourceChanged();
  }

  void _onDragUpdate(DragUpdateDetails d, double itemWidth) {
    final before = _dragPos;
    if (before == null) return;
    final next = _indexAt(d.localPosition.dx, itemWidth);
    if (before.round() != next.round()) HapticFeedback.selectionClick();
    _dragPos = next;
    _onSourceChanged();
  }

  void _onDragEnd({bool navigate = true}) {
    final pos = _dragPos;
    if (pos == null) return;
    _dragPos = null;
    _setSwell(0);
    // The tour started mid-drag: let go without changing page
    final index = navigate && !AppTourService.running.value
        ? pos.round()
        : widget.currentIndex;
    if (_reduceMotion) {
      _handoff.value = 1;
    } else {
      _handoffFrom = pos;
      _handoff.forward(from: 0);
    }
    if (index != widget.currentIndex) widget.onTap(index);
    _wake();
  }

  void _setSwell(double target) {
    if (_reduceMotion) {
      _swell.value = 0;
      return;
    }
    _swell.animateWith(
      SpringSimulation(
        AppMotion.liquidPress,
        _swell.value,
        target,
        _swell.velocity,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Float above the system navigation bar (gesture pill / 3-button bar)
    // and clear display cutouts in landscape.
    final inset = MediaQuery.viewPaddingOf(context);
    final glow = AppTheme.currentActiveGlow;
    final lensStyle = LiquidGlassStyle.lens(accent: glow);

    return Positioned(
      left: 24 + inset.left,
      right: 24 + inset.right,
      bottom: FloatingNavBar.navBarBottomMargin + inset.bottom,
      // Same max width as the pages' content column (600dp minus the bar's
      // side margins), centered — not stretched across tablets/foldables
      child: Align(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: FloatingNavBar.maxWidth),
          // Force LTR so icons are always: Qibla, Home, PrayerTimes, Settings
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final itemWidth = constraints.maxWidth / _itemCount;
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // Bloom pooling under the bar, following the lens
                    Positioned.fill(
                      child: IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _BloomPainter(
                              lens: _lens,
                              itemWidth: itemWidth,
                              color: glow,
                              strength: AppTheme.isLightMode ? 0.16 : 0.30,
                            ),
                          ),
                        ),
                      ),
                    ),
                    // The bar: painted liquid glass. No BackdropFilter —
                    // pages never slide under it, and the background below
                    // animates every frame.
                    const Positioned.fill(child: _BarBody()),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(32),
                      child: SizedBox(
                        height: FloatingNavBar.navBarHeight,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                child: CustomPaint(
                                  painter: _LensPainter(
                                    lens: _lens,
                                    itemWidth: itemWidth,
                                    height: _lensHeight,
                                    style: lensStyle,
                                  ),
                                ),
                              ),
                            ),
                            // Always attached (a recognizer removed
                            // mid-drag would never report the end and
                            // leave the lens stuck); the tour is checked
                            // inside the callbacks instead.
                            GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onHorizontalDragStart:
                                  (d) => _onDragStart(d, itemWidth),
                              onHorizontalDragUpdate:
                                  (d) => _onDragUpdate(d, itemWidth),
                              onHorizontalDragEnd: (_) => _onDragEnd(),
                              onHorizontalDragCancel: _onDragEnd,
                              child: Row(
                                children: List.generate(
                                  _itemCount,
                                  (index) => _buildNavItem(context, index),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// Individual nav item: the icon brightens as the lens nears it; the
  /// selected one fills in and scales up.
  Widget _buildNavItem(BuildContext context, int index) {
    final isActive = widget.currentIndex == index;
    final glowColor = AppTheme.currentActiveGlow;
    final inactiveColor = AppTheme.currentTextMuted;
    final isLightMode = AppTheme.isLightMode;
    final label = t(context, _labelKeys[index]);

    return Expanded(
      child: Semantics(
        button: true,
        selected: isActive,
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          // No long-press tooltip: holding the bar then sliding is the
          // gesture that grabs the lens (the label is in Semantics)
          triggerMode: TooltipTriggerMode.manual,
          child: InkWell(
            onTap: () => widget.onTap(index),
            borderRadius: BorderRadius.circular(16),
            child: Center(
              child: AnimatedScale(
                duration: AppMotion.fast,
                curve: AppMotion.pop,
                scale: isActive ? 1.15 : 1.0,
                child: ListenableBuilder(
                  listenable: _lens,
                  builder: (context, _) {
                    final near = (1 - (_lens.position - index).abs()).clamp(
                      0.0,
                      1.0,
                    );
                    final color = Color.lerp(inactiveColor, glowColor, near)!;
                    return AnimatedSwitcher(
                      duration: AppMotion.fast,
                      switchInCurve: AppMotion.enter,
                      switchOutCurve: AppMotion.exit,
                      child: Icon(
                        isActive ? _activeIcons[index] : _icons[index],
                        key: ValueKey(isActive),
                        color: color,
                        size: 26,
                        shadows:
                            near > 0.05
                                ? [
                                  Shadow(
                                    color: glowColor.withValues(
                                      alpha: (isLightMode ? 0.45 : 0.85) * near,
                                    ),
                                    blurRadius: 14,
                                  ),
                                ]
                                : null,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The bar's glass body (static; repaints only on theme changes).
class _BarBody extends StatelessWidget {
  const _BarBody();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: CustomPaint(
        painter: LiquidGlassPainter(
          style: LiquidGlassStyle.bar(),
          borderRadius: 32,
        ),
      ),
    );
  }
}

/// The clear glass lens, morphing with speed and swelling under a finger.
class _LensPainter extends CustomPainter {
  _LensPainter({
    required this.lens,
    required this.itemWidth,
    required this.height,
    required this.style,
  }) : super(repaint: lens);

  final _Lens lens;
  final double itemWidth;
  final double height;
  final LiquidGlassStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final baseWidth = (itemWidth - 12).clamp(52.0, 84.0);
    final stretch = lens.stretch;
    final swell = 1 + 0.1 * lens.swell;
    var w = baseWidth * stretch * swell;
    final h = math.min(
      height * swell / math.pow(stretch.clamp(0.5, 2.0), 0.4),
      size.height - 6,
    );
    final cx = (lens.position + 0.5) * itemWidth;
    // Squash against the bar's ends instead of sliding out of it
    const margin = 6.0;
    var left = cx - w / 2;
    var right = cx + w / 2;
    if (left < margin) left = margin;
    if (right > size.width - margin) right = size.width - margin;
    w = math.max(right - left, h);
    final rect = Rect.fromLTWH(left, (size.height - h) / 2, w, h);
    paintLiquidGlass(canvas, liquidShape(rect), style);
  }

  @override
  bool shouldRepaint(_LensPainter old) =>
      old.lens != lens ||
      old.itemWidth != itemWidth ||
      old.height != height ||
      old.style != style;
}

/// Soft accent light pooling under the bar beneath the lens.
class _BloomPainter extends CustomPainter {
  _BloomPainter({
    required this.lens,
    required this.itemWidth,
    required this.color,
    required this.strength,
  }) : super(repaint: lens);

  final _Lens lens;
  final double itemWidth;
  final Color color;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = (lens.position + 0.5) * itemWidth;
    final radius = itemWidth * 0.95 * (0.85 + 0.15 * lens.stretch);
    final center = Offset(cx, size.height + 2);
    canvas.save();
    // An ellipse: wide and low, like light spilling onto a surface
    canvas.translate(center.dx, center.dy);
    canvas.scale(1, 0.55);
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            color.withValues(alpha: strength),
            color.withValues(alpha: strength * 0.35),
            color.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.45, 1.0],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: radius)),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BloomPainter old) =>
      old.lens != lens ||
      old.itemWidth != itemWidth ||
      old.color != color ||
      old.strength != strength;
}
