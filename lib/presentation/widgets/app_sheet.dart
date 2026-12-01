import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_motion.dart';
import 'living_background.dart';
import 'pressable_scale.dart';

/// Shared design system for the app's modal bottom sheets:
/// frosted glass look, glowing accent drag handle, gradient icon badge
/// header, staggered item entrances and gradient action buttons.
///
/// Deliberately NO BackdropFilter here: the living background animates
/// every frame, so a backdrop blur would re-compute continuously for as
/// long as the sheet is open (this caused visible lag). Instead the sheet
/// paints a frozen, screen-aligned copy of the background's already-soft
/// baked pattern under a theme tint ([SheetFrost]) — one clipped image draw,
/// repainted only while the sheet moves. Without that image (first frame,
/// Special theme, tests) it falls back to a near-opaque gradient.
class AppSheet extends StatelessWidget {
  final Widget child;

  /// Fraction of screen height the sheet may occupy.
  final double maxHeightFactor;

  const AppSheet({
    super.key,
    required this.child,
    this.maxHeightFactor = 0.75,
  });

  /// Standard way to present an [AppSheet].
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: builder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightMode;
    final bgColors = AppTheme.currentBackgroundGradient.colors;
    final media = MediaQuery.of(context);
    // The on-screen keyboard: the sheet sits ON TOP of it (padding) and is
    // sized against the space that's left, so search results and the
    // footer buttons stay reachable while typing.
    final keyboard = media.viewInsets.bottom;
    final available = media.size.height - keyboard - media.padding.top;
    final maxHeight = math.max(
      0.0,
      math.min(media.size.height * maxHeightFactor, available - 8),
    );
    // Bottom system inset (gesture bar / nav buttons) when no keyboard.
    // `padding` already drops to 0 while the keyboard is up.
    final bottomSafe = media.padding.bottom;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetHandle(),
        Flexible(
          child: MediaQuery.removePadding(
            context: context,
            removeBottom: true,
            child: child,
          ),
        ),
        SizedBox(height: bottomSafe),
      ],
    );

    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: ValueListenableBuilder<LivingBackdrop?>(
            valueListenable: LivingBackground.backdrop,
            child: content,
            builder: (context, backdrop, content) {
              if (SheetFrost.usable(backdrop)) {
                return FrostedSheetSurface(
                  backdrop: backdrop!,
                  // Re-align while the sheet slides in/out or is dragged
                  repaint: ModalRoute.of(context)?.animation,
                  // Own layer: a repaint of the content (each tasbih tap,
                  // a loader) must not re-run the frost, which would show
                  // the drifting pattern at a new phase (a visible jump)
                  child: RepaintBoundary(child: content!),
                );
              }
              // Fallback (first frame, Special theme, tests): solid sheet
              return Container(
                decoration: BoxDecoration(
                  color: isLight ? Colors.white.withValues(alpha: 0.98) : null,
                  gradient: isLight
                      ? null
                      : LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            bgColors.first.withValues(alpha: 0.96),
                            bgColors.last.withValues(alpha: 0.99),
                          ],
                        ),
                  border: Border(
                    top: BorderSide(
                      color: isLight
                          ? AppTheme.lightDivider
                          : AppTheme.currentActiveGlow.withValues(alpha: 0.35),
                      width: 1,
                    ),
                  ),
                ),
                child: content,
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Frosted-glass parameters for sheets: what the sheet paints over the
/// frozen background copy so every text colour keeps 4.5:1 contrast.
class SheetFrost {
  SheetFrost._();

  /// Opacity of the [AppTheme.currentSheetBackground] tint laid over the
  /// screen-aligned background gradient.
  static double get tintAlpha => AppTheme.isLightMode ? 0.8 : 0.62;

  /// Strength of the rosette pattern drawn over the tint (the page shows
  /// it at 1.0; behind frosted glass it reads dimmer). Light's dark lines
  /// cost more contrast, so they stay fainter.
  static double get patternOpacity => AppTheme.isLightMode ? 0.4 : 0.6;

  /// Whether [backdrop] can be shown: it must be alive, and the Special
  /// theme (static photo pattern underneath) keeps the solid sheet.
  static bool usable(LivingBackdrop? backdrop) =>
      backdrop != null &&
      !backdrop.isDisposed &&
      backdrop.isOnScreen &&
      AppTheme.currentBackgroundImage == null;

  /// Every colour the frosted surface can show in the current theme: each
  /// background-gradient stop under the tint, bare and under a pattern line
  /// at full strength. Text must stay readable on all of them.
  @visibleForTesting
  static List<Color> backdropExtremes({Color? eventTint}) {
    final tint = AppTheme.currentSheetBackground.withValues(alpha: tintAlpha);
    final line = LivingBackground.patternLineColor(eventTint);
    final lineOnTop = line.withValues(alpha: line.a * patternOpacity);
    return [
      for (final stop in AppTheme.currentBackgroundGradient.colors) ...[
        Color.alphaBlend(tint, stop),
        Color.alphaBlend(lineOnTop, Color.alphaBlend(tint, stop)),
      ],
    ];
  }
}

/// Paints a sheet's frosted backdrop, then its child: the page's background
/// gradient and baked rosette pattern lined up with the screen (so the
/// sheet reads as glass over the app), a theme tint for legibility, a faint
/// sheen and a thin light rim along the top edge.
///
/// It reads its on-screen position at paint time and repaints whenever
/// [repaint] ticks (the route animation drives opening, closing and drag),
/// so the pattern stays put while the sheet moves. At rest it costs nothing.
class FrostedSheetSurface extends SingleChildRenderObjectWidget {
  final LivingBackdrop backdrop;
  final Listenable? repaint;

  const FrostedSheetSurface({
    super.key,
    required this.backdrop,
    this.repaint,
    required Widget super.child,
  });

  @override
  RenderFrostedSheetSurface createRenderObject(BuildContext context) =>
      RenderFrostedSheetSurface(backdrop: backdrop, repaint: repaint);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderFrostedSheetSurface renderObject,
  ) {
    renderObject
      ..backdrop = backdrop
      ..repaint = repaint
      // Theme colours are read at paint time; a rebuild may mean a new
      // theme or a moved sheet (keyboard inset).
      ..markNeedsPaint();
  }
}

class RenderFrostedSheetSurface extends RenderProxyBox {
  RenderFrostedSheetSurface({
    required LivingBackdrop backdrop,
    Listenable? repaint,
  })  : _backdrop = backdrop,
        _repaint = repaint;

  LivingBackdrop _backdrop;
  LivingBackdrop get backdrop => _backdrop;
  set backdrop(LivingBackdrop value) {
    if (identical(value, _backdrop)) return;
    _backdrop = value;
    markNeedsPaint();
  }

  Listenable? _repaint;
  set repaint(Listenable? value) {
    if (identical(value, _repaint)) return;
    if (attached) _repaint?.removeListener(markNeedsPaint);
    _repaint = value;
    if (attached) _repaint?.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _repaint?.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _repaint?.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!size.isEmpty) _paintFrost(context.canvas, offset);
    super.paint(context, offset);
  }

  void _paintFrost(Canvas canvas, Offset offset) {
    final rect = offset & size;
    final isLight = AppTheme.isLightMode;
    // Canvas position of the screen's (0,0). The sheet slides, so this is
    // read on every paint, never cached.
    final screenOrigin = offset - localToGlobal(Offset.zero);

    canvas.save();
    canvas.clipRect(rect);
    // 1. The page's background gradient, laid out over the whole screen
    final bgRect = (screenOrigin + backdrop.origin) & backdrop.size;
    canvas.drawRect(
      rect,
      Paint()..shader = AppTheme.currentBackgroundGradient.createShader(bgRect),
    );
    // 2. Frosting tint
    canvas.drawRect(
      rect,
      Paint()
        ..color = AppTheme.currentSheetBackground.withValues(
          alpha: SheetFrost.tintAlpha,
        ),
    );
    // 3. The baked (already softened) rosettes, aligned with the page
    backdrop.paintPattern(
      canvas,
      screenOrigin,
      opacity: SheetFrost.patternOpacity,
    );
    // 4. Glass sheen fading down from the top edge
    final sheen = Rect.fromLTWH(
      rect.left,
      rect.top,
      rect.width,
      math.min(size.height, 96.0),
    );
    canvas.drawRect(
      sheen,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: isLight ? 0.35 : 0.045),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(sheen),
    );
    // 5. Thin light rim along the top edge, fading toward the corners
    final rim = isLight
        ? AppTheme.lightDivider
        : Color.lerp(Colors.white, AppTheme.currentActiveGlow, 0.35)!
            .withValues(alpha: 0.45);
    final rimRect = Rect.fromLTWH(rect.left, rect.top, rect.width, 1);
    canvas.drawRect(
      rimRect,
      Paint()
        ..shader = LinearGradient(
          colors: [
            rim.withValues(alpha: rim.a * 0.25),
            rim,
            rim,
            rim.withValues(alpha: rim.a * 0.25),
          ],
          stops: const [0, 0.3, 0.7, 1],
        ).createShader(rimRect),
    );
    if (isLight) {
      // Ivory glass: a white highlight just under the hairline
      canvas.drawRect(
        rimRect.shift(const Offset(0, 1)),
        Paint()..color = Colors.white.withValues(alpha: 0.9),
      );
    }
    canvas.restore();
  }
}

/// Glowing accent-gradient drag handle.
class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 12, bottom: 4),
      width: 44,
      height: 5,
      decoration: BoxDecoration(
        gradient: AppTheme.currentAccentGradient,
        borderRadius: BorderRadius.circular(3),
        boxShadow: AppTheme.glowShadow(intensity: 0.6),
      ),
    );
  }
}

/// Sheet header: gradient icon badge + title + optional subtitle,
/// with an optional trailing widget (e.g. close button).
class SheetHeader extends StatelessWidget {
  final IconData icon;
  final Widget? iconWidget;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// Slim variant (no icon badge, single-line title) for tight spaces,
  /// e.g. while the keyboard is open.
  final bool compact;

  const SheetHeader({
    super.key,
    required this.icon,
    this.iconWidget,
    required this.title,
    this.subtitle,
    this.trailing,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: compact
          ? const EdgeInsetsDirectional.fromSTEB(20, 4, 12, 4)
          : const EdgeInsets.fromLTRB(20, 14, 20, 14),
      child: Row(
        children: [
          if (!compact) ...[
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: AlignmentDirectional.topStart,
                end: AlignmentDirectional.bottomEnd,
                colors: AppTheme.currentAccentGradient.colors
                    .map((c) => c.withValues(alpha: 0.22))
                    .toList(),
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: AppTheme.currentActiveGlow.withValues(alpha: 0.45),
              ),
              boxShadow: AppTheme.glowShadow(intensity: 0.4),
            ),
            child: iconWidget ??
                Icon(icon, color: AppTheme.currentActiveGlow, size: 24),
          ),
          const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: compact ? 1 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppTheme.currentTextPrimary,
                    fontSize: compact ? 16 : 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (subtitle != null && !compact)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.currentTextSecondary,
                      fontSize: 13,
                    ),
                  ),
              ],
            ),
          ),
          // Trailing keeps its natural width (a Flexible here took half the
          // row: the close button floated mid-header and titles wrapped
          // early); capped so a wide trailing can't squeeze the title out.
          if (trailing != null) ...[
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * 0.45,
              ),
              child: trailing!,
            ),
          ],
        ],
      ),
    );
  }
}

/// Staggered entrance for sheet content: each item fades in and slides up,
/// [index] * [AppMotion.staggerStep] after the sheet opens. Stateless —
/// the delay is encoded as an Interval over a single tween.
class StaggerIn extends StatelessWidget {
  final int index;
  final Widget child;

  const StaggerIn({super.key, required this.index, required this.child});

  @override
  Widget build(BuildContext context) {
    // Reduce motion: content simply appears
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;

    final delayMs = AppMotion.staggerStep.inMilliseconds * index;
    final totalMs = AppMotion.normal.inMilliseconds + delayMs;
    final start = delayMs / totalMs;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: totalMs),
      curve: Interval(start, 1.0, curve: AppMotion.enter),
      builder: (context, value, child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, 18 * (1 - value)),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}

/// Selectable option tile for sheets. Selected state lights up with the
/// accent gradient and a soft glow.
class SheetTile extends StatelessWidget {
  final IconData icon;
  final Widget? leadingWidget;
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  const SheetTile({
    super.key,
    required this.icon,
    this.leadingWidget,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = AppTheme.isLightMode;
    final glow = AppTheme.currentActiveGlow;

    return PressableScale(
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.enter,
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: AppTheme.currentAccentGradient.colors
                      .map((c) => c.withValues(alpha: isLight ? 0.10 : 0.16))
                      .toList(),
                )
              : null,
          color: selected ? null : AppTheme.inactiveBackground,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected
                ? glow.withValues(alpha: 0.65)
                : (isLight
                    ? AppTheme.lightDivider
                    : Colors.white.withValues(alpha: 0.08)),
            width: selected ? 1.5 : 1,
          ),
          boxShadow: selected ? AppTheme.glowShadow(intensity: 0.45) : null,
        ),
        child: Row(
          children: [
            // Leading icon badge
            AnimatedContainer(
              duration: AppMotion.fast,
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                gradient: selected ? AppTheme.currentAccentGradient : null,
                color: selected
                    ? null
                    : (isLight
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.08)),
                borderRadius: BorderRadius.circular(12),
                boxShadow:
                    selected ? AppTheme.glowShadow(intensity: 0.5) : null,
              ),
              child: leadingWidget ??
                  Icon(
                    icon,
                    color: selected
                        ? _onGradientColor()
                        : AppTheme.currentTextSecondary,
                    size: 21,
                  ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: selected ? glow : AppTheme.currentTextPrimary,
                      fontSize: 16,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Text(
                      subtitle!,
                      style: TextStyle(
                        color: AppTheme.currentTextSecondary
                            .withValues(alpha: 0.75),
                        fontSize: 12,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: 8),
              trailing!,
            ],
            // Animated check badge
            AnimatedScale(
              duration: AppMotion.fast,
              curve: AppMotion.pop,
              scale: selected ? 1.0 : 0.0,
              child: Container(
                margin: const EdgeInsetsDirectional.only(start: 8),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  gradient: AppTheme.currentAccentGradient,
                  shape: BoxShape.circle,
                  boxShadow: AppTheme.glowShadow(intensity: 0.5),
                ),
                child: Icon(Icons.check, color: _onGradientColor(), size: 15),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Readable foreground on top of the accent gradient (gold needs dark).
  static Color _onGradientColor() => AppTheme.currentOnAccentGradient;
}

/// Accent-gradient pill button with glow. The sheet's primary action.
class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  const GradientButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = SheetTile._onGradientColor();

    return AnimatedOpacity(
      duration: AppMotion.fast,
      opacity: enabled ? 1.0 : 0.4,
      child: Container(
        decoration: BoxDecoration(
          gradient: AppTheme.currentAccentGradient,
          borderRadius: BorderRadius.circular(16),
          boxShadow: enabled ? AppTheme.glowShadow(intensity: 0.8) : null,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              // Horizontal padding: where the parent doesn't stretch the
              // button (Hijri date sheet) it shrank to its label and the
              // rounded corners clipped Arabic "تم".
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 20),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, color: fg, size: 20),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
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
}

/// Subtle outlined secondary button (cancel etc.).
class SheetSecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onPressed;

  const SheetSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.isLightMode
            ? AppTheme.inactiveBackground
            : Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppTheme.isLightMode
              ? AppTheme.lightDivider
              : Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  color: AppTheme.currentTextSecondary,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
