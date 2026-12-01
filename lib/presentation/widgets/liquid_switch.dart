import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import 'liquid_glass.dart';
import 'tap_target.dart';

/// iOS-26-style switch: a capsule track (accent when on, muted when off)
/// with a wide white pill knob. Pressing swells the knob into a clear glass
/// lens (spring); it settles back on release, and stretches a little while
/// it travels. The knob can be dragged; it only flips once dragged
/// decisively past the middle (hysteresis) or flung.
///
/// Controlled: shows [value] and reports taps/drags through [onChanged]
/// (null disables it). Follows the text direction (on = trailing side).
/// With reduce motion the knob simply jumps.
class LiquidSwitch extends StatefulWidget {
  const LiquidSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// Label for screen readers when the switch stands alone (inside a
  /// labelled tile, the tile's text is merged in instead).
  final String? semanticLabel;

  static const double trackWidth = 58;
  static const double trackHeight = 32;

  @override
  State<LiquidSwitch> createState() => _LiquidSwitchState();
}

class _LiquidSwitchState extends State<LiquidSwitch>
    with TickerProviderStateMixin {
  /// Knob position: 0 off, 1 on (a spring may overshoot slightly).
  late final AnimationController _pos;

  /// Press swell: 0 resting, 1 pressed (springs).
  late final AnimationController _press;

  bool _dragging = false;
  bool _dragStartValue = false;

  bool get _enabled => widget.onChanged != null;

  @override
  void initState() {
    super.initState();
    _pos = AnimationController.unbounded(
      vsync: this,
      value: widget.value ? 1.0 : 0.0,
    );
    _press = AnimationController.unbounded(vsync: this, value: 0);
  }

  @override
  void didUpdateWidget(LiquidSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value && !_dragging) {
      _settle(widget.value);
    }
    if (!_enabled && _press.value != 0) _press.value = 0;
  }

  @override
  void dispose() {
    _pos.dispose();
    _press.dispose();
    super.dispose();
  }

  bool get _reduceMotion => MediaQuery.disableAnimationsOf(context);

  /// Travel of the knob in pixels at rest.
  double get _travel =>
      LiquidSwitch.trackWidth - 2 * _KnobGeometry.inset - _KnobGeometry.width;

  void _settle(bool on, {double? velocity}) {
    final target = on ? 1.0 : 0.0;
    if (_reduceMotion) {
      _pos.value = target;
      return;
    }
    _pos.animateWith(
      SpringSimulation(
        AppMotion.liquidSettle,
        _pos.value,
        target,
        velocity ?? _pos.velocity,
      ),
    );
  }

  void _setPressed(bool pressed) {
    if (_reduceMotion || !_enabled) {
      _press.value = 0;
      return;
    }
    _press.animateWith(
      SpringSimulation(
        AppMotion.liquidPress,
        _press.value,
        pressed ? 1.0 : 0.0,
        _press.velocity,
      ),
    );
  }

  void _toggle() {
    if (!_enabled) return;
    widget.onChanged!(!widget.value);
  }

  double get _dir =>
      Directionality.of(context) == TextDirection.rtl ? -1.0 : 1.0;

  void _onDragStart(DragStartDetails d) {
    if (!_enabled) return;
    _dragging = true;
    _dragStartValue = widget.value;
    _pos.stop();
    _setPressed(true);
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (!_dragging) return;
    final before = _pos.value;
    final next = (before + _dir * d.delta.dx / _travel).clamp(0.0, 1.0);
    _pos.value = next;
    // A tick when the knob crosses the commit point
    final threshold = _dragStartValue ? 0.4 : 0.6;
    if ((before - threshold).sign != (next - threshold).sign) {
      HapticFeedback.selectionClick();
    }
  }

  void _onDragEnd(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    _setPressed(false);
    final v = _dir * d.velocity.pixelsPerSecond.dx / _travel;
    final p = _pos.value;
    bool next;
    if (v.abs() > 6) {
      next = v > 0;
    } else {
      // Hysteresis: it must be dragged clearly past the middle to flip
      next = _dragStartValue ? p > 0.4 : p >= 0.6;
    }
    _settle(next, velocity: v.clamp(-12.0, 12.0));
    if (next != widget.value) widget.onChanged?.call(next);
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    _setPressed(false);
    _settle(widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final enabled = _enabled;

    Widget paint = CustomPaint(
      size: const Size(LiquidSwitch.trackWidth, LiquidSwitch.trackHeight),
      painter: _LiquidSwitchPainter(
        position: _pos,
        press: _press,
        rtl: rtl,
        reduceMotion: _reduceMotion,
        onColors: AppTheme.currentAccentGradient.colors,
        offColor: AppTheme.currentSwitchOffTrack,
      ),
    );
    if (!enabled) paint = Opacity(opacity: 0.45, child: paint);

    // TapTarget grows the touch + semantics area to 48dp; the Semantics
    // it carries must sit inside it
    return TapTarget(
      child: Semantics(
        toggled: widget.value,
        enabled: enabled,
        label: widget.semanticLabel,
        onTap: enabled ? _toggle : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTapDown: enabled ? (_) => _setPressed(true) : null,
          onTapUp: enabled ? (_) => _setPressed(false) : null,
          // A drag takes over from the tap: keep the knob swollen
          onTapCancel:
              enabled
                  ? () {
                    if (!_dragging) _setPressed(false);
                  }
                  : null,
          onTap: enabled ? _toggle : null,
          onHorizontalDragStart: enabled ? _onDragStart : null,
          onHorizontalDragUpdate: enabled ? _onDragUpdate : null,
          onHorizontalDragEnd: enabled ? _onDragEnd : null,
          onHorizontalDragCancel: enabled ? _onDragCancel : null,
          child: RepaintBoundary(child: paint),
        ),
      ),
    );
  }
}

/// Resting knob size (a wide pill) and its inset from the track edge.
abstract final class _KnobGeometry {
  static const double inset = 3;
  static const double width = 34;
  static const double height = LiquidSwitch.trackHeight - 2 * inset;
}

class _LiquidSwitchPainter extends CustomPainter {
  _LiquidSwitchPainter({
    required this.position,
    required this.press,
    required this.rtl,
    required this.reduceMotion,
    required this.onColors,
    required this.offColor,
  }) : super(repaint: Listenable.merge([position, press]));

  final AnimationController position;
  final AnimationController press;
  final bool rtl;
  final bool reduceMotion;
  final List<Color> onColors;
  final Color offColor;

  @override
  void paint(Canvas canvas, Size size) {
    final raw = position.value;
    final p = raw.clamp(0.0, 1.0);
    final s = reduceMotion ? 0.0 : press.value.clamp(-0.2, 1.3);

    // Track: muted → accent gradient
    final track = Offset.zero & size;
    final a = Color.lerp(offColor, onColors.first, p)!;
    final b = Color.lerp(offColor, onColors.last, p)!;
    canvas.drawRRect(
      liquidShape(track),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [a, b],
        ).createShader(track),
    );

    // Knob: swells when pressed, stretches with speed, squashes a little
    // against the end it overshot into
    final speed = reduceMotion ? 0.0 : position.velocity.abs();
    final stretch = 1 + math.min(speed * 0.025, 0.22);
    final overshoot = reduceMotion ? 0.0 : (raw - p).abs();
    var w = (_KnobGeometry.width + 10 * s) * stretch;
    var h = _KnobGeometry.height * (1 + 0.14 * s) / math.sqrt(stretch);
    w *= 1 - math.min(overshoot * 1.5, 0.12);
    h *= 1 + math.min(overshoot * 0.8, 0.06);
    h = math.min(h, size.height + 2);

    final inset = _KnobGeometry.inset;
    final travel = size.width - 2 * inset - w;
    final t = rtl ? 1 - p : p;
    final cx = inset + w / 2 + travel * t;
    final knob = Rect.fromCenter(
      center: Offset(cx, size.height / 2),
      width: w,
      height: h,
    );
    paintLiquidGlass(
      canvas,
      liquidShape(knob),
      LiquidGlassStyle.knob(glass: s.clamp(0.0, 1.0)),
    );
  }

  @override
  bool shouldRepaint(_LiquidSwitchPainter old) =>
      old.position != position ||
      old.press != press ||
      old.rtl != rtl ||
      old.reduceMotion != reduceMotion ||
      old.offColor != offColor ||
      !_sameColors(old.onColors, onColors);

  static bool _sameColors(List<Color> a, List<Color> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
