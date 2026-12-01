import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/theme/app_theme.dart';

/// "Liquid glass" — the look of the app's lenses, knobs and segmented
/// tracks, painted cheaply: nothing samples or blurs what is behind it
/// (no BackdropFilter; the living background animates every frame).
///
/// A surface is made of
///  * a translucent [body] tint,
///  * a specular RIM LIGHT: a thin gradient stroke lit along a 45° normal —
///    bright on the top-left edge, fading around, with a faint [glint] where
///    the light leaves on the bottom-right,
///  * a soft inner [sheen] under the top edge,
///  * a hairline [edge] so the shape still reads on light backgrounds,
///  * an optional soft drop [shadow].
///
/// [inset] turns it into a recessed well (segmented tracks): the light
/// then catches the far (bottom-right) wall instead.
@immutable
class LiquidGlassStyle {
  const LiquidGlassStyle({
    required this.body,
    required this.light,
    required this.edge,
    this.rim = 0.8,
    this.glint = 0.25,
    this.sheen = 0.14,
    this.rimWidth = 1.2,
    this.shadow,
    this.shadowBlur = 6,
    this.shadowOffset = 2,
    this.inset = false,
  });

  /// Fill of the glass body.
  final Color body;

  /// Colour of the rim light and the sheen.
  final Color light;

  /// Hairline outline (transparent for none).
  final Color edge;

  /// Opacity of the rim light at its brightest (top-left).
  final double rim;

  /// Opacity of the weaker opposite reflection (bottom-right).
  final double glint;

  /// Opacity of the inner top sheen (0 for none).
  final double sheen;

  final double rimWidth;

  /// Drop shadow colour (null for none).
  final Color? shadow;
  final double shadowBlur;
  final double shadowOffset;

  /// Recessed (concave) surface: lit on the far wall, no sheen.
  final bool inset;

  /// Clear lens, e.g. the nav bar's selection: mostly transparent with a
  /// hint of [accent] and a strong rim.
  factory LiquidGlassStyle.lens({Color? accent, double accentAmount = 0.10}) {
    final light = AppTheme.isLightMode;
    var body = AppTheme.currentLiquidBody;
    if (accent != null) {
      body = Color.alphaBlend(
        accent.withValues(alpha: accentAmount * (light ? 0.9 : 1.2)),
        body,
      );
    }
    return LiquidGlassStyle(
      body: body,
      light: AppTheme.currentLiquidLight,
      edge: AppTheme.currentLiquidEdge,
      rim: light ? 1.0 : 0.85,
      glint: light ? 0.6 : 0.3,
      sheen: light ? 0.55 : 0.16,
      shadow: AppTheme.currentLiquidShadow.withValues(
        alpha: AppTheme.currentLiquidShadow.a * (light ? 0.7 : 0.6),
      ),
      shadowBlur: 8,
      shadowOffset: 3,
    );
  }

  /// Large floating surface (the nav bar): the same body opacity as the
  /// app's glass cards, a quieter rim.
  factory LiquidGlassStyle.bar() {
    final light = AppTheme.isLightMode;
    final double base =
        light
            ? 0.9
            : AppTheme.isIslamicSpecialMode
            ? 0.15
            : (AppTheme.isIslamicMode || AppTheme.isIslamicGreenMode)
            ? 0.08
            : 0.06;
    return LiquidGlassStyle(
      body:
          light
              ? AppTheme.currentLiquidKnob.withValues(alpha: base)
              : AppTheme.currentLiquidLight.withValues(alpha: base),
      light: AppTheme.currentLiquidLight,
      edge: AppTheme.currentLiquidEdge.withValues(
        alpha: AppTheme.currentLiquidEdge.a * (light ? 0.8 : 0.6),
      ),
      rim: light ? 1.0 : 0.5,
      glint: light ? 0.5 : 0.16,
      sheen: light ? 0.0 : 0.06,
      shadow: AppTheme.currentLiquidShadow.withValues(
        alpha: AppTheme.currentLiquidShadow.a * 0.55,
      ),
      shadowBlur: 14,
      shadowOffset: 6,
    );
  }

  /// Recessed track behind segmented options.
  factory LiquidGlassStyle.track() {
    final light = AppTheme.isLightMode;
    return LiquidGlassStyle(
      body: AppTheme.currentLiquidTrack,
      light: AppTheme.currentLiquidLight,
      edge: AppTheme.currentLiquidEdge.withValues(
        alpha: AppTheme.currentLiquidEdge.a * (light ? 0.6 : 0.5),
      ),
      rim: light ? 0.9 : 0.22,
      glint: light ? 0.0 : 0.06,
      sheen: 0,
      rimWidth: 1.0,
      inset: true,
    );
  }

  /// Knob / selected pill. [glass] 0 is the solid resting knob; 1 is the
  /// clear lens it turns into while pressed (iOS-26 style). On the dark
  /// themes a segmented pill uses [frosted] instead of an opaque white.
  factory LiquidGlassStyle.knob({double glass = 0, bool frosted = false}) {
    final light = AppTheme.isLightMode;
    final solid =
        frosted && !light
            ? AppTheme.currentLiquidLight.withValues(alpha: 0.16)
            : AppTheme.currentLiquidKnob;
    final clear = AppTheme.currentLiquidKnob.withValues(alpha: 0.45);
    final g = glass.clamp(0.0, 1.0);
    return LiquidGlassStyle(
      body: Color.lerp(solid, clear, g)!,
      light: AppTheme.currentLiquidLight,
      edge:
          frosted && !light
              ? AppTheme.currentLiquidEdge
              : AppTheme.currentLiquidEdge.withValues(
                alpha: AppTheme.currentLiquidEdge.a * (light ? 1.0 : 0.4),
              ),
      // An opaque white knob only needs its rim once it turns to glass
      rim: frosted && !light ? 0.75 : 0.35 + 0.6 * g,
      glint: frosted && !light ? 0.22 : 0.1 + 0.25 * g,
      sheen: frosted && !light ? 0.14 : 0.0,
      shadow: AppTheme.currentLiquidShadow,
      shadowBlur: 4 + 3 * g,
      shadowOffset: 1.5 + g,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is LiquidGlassStyle &&
      other.body == body &&
      other.light == light &&
      other.edge == edge &&
      other.rim == rim &&
      other.glint == glint &&
      other.sheen == sheen &&
      other.rimWidth == rimWidth &&
      other.shadow == shadow &&
      other.shadowBlur == shadowBlur &&
      other.shadowOffset == shadowOffset &&
      other.inset == inset;

  @override
  int get hashCode => Object.hash(
    body,
    light,
    edge,
    rim,
    glint,
    sheen,
    rimWidth,
    shadow,
    shadowBlur,
    shadowOffset,
    inset,
  );
}

/// Paints a liquid-glass [rrect] — for painters that move or morph the
/// glass every frame (lenses, knobs). Allocation-light, no saveLayer.
void paintLiquidGlass(Canvas canvas, RRect rrect, LiquidGlassStyle style) {
  final rect = rrect.outerRect;
  if (rect.isEmpty || !rect.isFinite) return;

  // 1. Soft drop shadow
  final shadow = style.shadow;
  if (shadow != null && shadow.a > 0) {
    canvas.drawRRect(
      rrect.shift(Offset(0, style.shadowOffset)),
      Paint()
        ..color = shadow
        ..maskFilter = MaskFilter.blur(
          BlurStyle.normal,
          Shadow.convertRadiusToSigma(style.shadowBlur),
        ),
    );
  }

  // 2. Body
  canvas.drawRRect(rrect, Paint()..color = style.body);

  final light = style.light;
  Color lit(double a) => light.withValues(alpha: (light.a * a).clamp(0, 1));

  // 3. Inner top sheen (a softer, inset copy of the shape)
  if (style.sheen > 0 && !style.inset) {
    final inner = rrect.deflate(math.min(2.0, rect.shortestSide * 0.08));
    final top = inner.outerRect.top;
    canvas.drawRRect(
      inner,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, top),
          Offset(0, top + inner.outerRect.height * 0.55),
          [lit(style.sheen), lit(0)],
        ),
    );
  }

  // 4. Hairline edge
  if (style.edge.a > 0) {
    canvas.drawRRect(
      rrect.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = style.edge,
    );
  }

  // 5. Specular rim: lit along a 45° normal. The gradient axis is a true
  // diagonal in pixels (not the rect's corner-to-corner), so a wide pill
  // and a round knob catch the light at the same angle.
  final r = rrect.deflate(style.rimWidth / 2);
  final rr = r.outerRect;
  final c = rr.center;
  const d = Offset(math.sqrt1_2, math.sqrt1_2);
  final e = (rr.width + rr.height) / 2 * math.sqrt1_2;
  final from = style.inset ? c + d * e : c - d * e;
  final to = style.inset ? c - d * e : c + d * e;
  final rimPaint =
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = style.rimWidth
        ..shader = ui.Gradient.linear(
          from,
          to,
          [lit(style.rim), lit(style.rim * 0.35), lit(0), lit(style.glint)],
          const [0.0, 0.32, 0.62, 1.0],
        );
  canvas.drawRRect(r, rimPaint);

  // The whole top edge (bottom edge for a well) catches some light too
  final band = math.min(rr.height * 0.5, 18.0);
  final edgeY = style.inset ? rr.bottom : rr.top;
  final bandEnd = style.inset ? edgeY - band : edgeY + band;
  canvas.drawRRect(
    r,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = style.rimWidth
      ..shader = ui.Gradient.linear(Offset(0, edgeY), Offset(0, bandEnd), [
        lit(style.rim * 0.45),
        lit(0),
      ]),
  );
}

/// Stadium (fully rounded) or rounded-rect shape of [rect].
RRect liquidShape(Rect rect, [double? radius]) => RRect.fromRectAndRadius(
  rect,
  Radius.circular(radius ?? rect.shortestSide / 2),
);

/// Paints a static liquid-glass surface filling its size.
class LiquidGlassPainter extends CustomPainter {
  const LiquidGlassPainter({required this.style, this.borderRadius});

  final LiquidGlassStyle style;

  /// Corner radius; null for a stadium (capsule).
  final double? borderRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || !size.isFinite) return;
    paintLiquidGlass(
      canvas,
      liquidShape(Offset.zero & size, borderRadius),
      style,
    );
  }

  @override
  bool shouldRepaint(LiquidGlassPainter oldDelegate) =>
      oldDelegate.style != style || oldDelegate.borderRadius != borderRadius;
}

/// A [child] on a liquid-glass surface (lens style unless [style] given).
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.style,
    this.borderRadius,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final LiquidGlassStyle? style;

  /// Corner radius; null for a capsule.
  final double? borderRadius;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: LiquidGlassPainter(
        style: style ?? LiquidGlassStyle.lens(),
        borderRadius: borderRadius,
      ),
      child: Padding(padding: padding, child: child),
    );
  }
}
