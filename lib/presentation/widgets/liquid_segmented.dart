import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter/physics.dart';

import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import 'liquid_glass.dart';

/// One option of a [LiquidSegmented].
@immutable
class LiquidSegment<T> {
  const LiquidSegment({
    required this.value,
    required this.label,
    this.semanticLabel,
  });

  final T value;

  /// Display text (already localized, digits already Western).
  final String label;

  /// Screen-reader label when it should differ from [label].
  final String? semanticLabel;
}

/// A recessed glass track holding 2–5 options; the selected one sits on a
/// light liquid pill that springs to a newly picked option, stretching as
/// it travels.
///
/// Options share the width equally. When their labels don't fit on one
/// row (narrow phone, large text), they fall back to two columns (even
/// counts) or a single column, and the pill glides between rows; a label
/// that still doesn't fit is scaled down rather than overflowing.
///
/// Picking the already-selected option does nothing: [onChanged] is only
/// called with a *different* value. Follows the text direction; each option
/// is a 48dp button with its selected state for screen readers. With reduce
/// motion the pill moves without spring or stretch.
class LiquidSegmented<T> extends StatefulWidget {
  const LiquidSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
    this.semanticLabel,
  }) : assert(segments.length >= 2);

  final List<LiquidSegment<T>> segments;
  final T selected;

  /// Called with the newly picked value (never the current one); null
  /// disables the control.
  final ValueChanged<T>? onChanged;

  /// Optional label for the whole group.
  final String? semanticLabel;

  static const double minCellHeight = 48;
  static const double pillInset = 4;
  static const double labelPadding = 10;
  static const double fontSize = 14;

  @override
  State<LiquidSegmented<T>> createState() => _LiquidSegmentedState<T>();
}

class _LiquidSegmentedState<T> extends State<LiquidSegmented<T>>
    with SingleTickerProviderStateMixin {
  /// Travel progress of the pill from [_from] to the selected cell
  /// (0 → 1; the spring overshoots a little).
  late final AnimationController _t;

  /// Where the pill started, in (column, row) cell units, visual order.
  Offset _from = Offset.zero;

  /// Columns of the last layout (to place the pill when retargeting).
  int _columns = 1;

  int get _selectedIndex =>
      widget.segments.indexWhere((s) => s.value == widget.selected);

  @override
  void initState() {
    super.initState();
    _t = AnimationController.unbounded(vsync: this, value: 1);
  }

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(LiquidSegmented<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldIndex = oldWidget.segments.indexWhere(
      (s) => s.value == oldWidget.selected,
    );
    final newIndex = _selectedIndex;
    if (oldIndex == newIndex) return;
    if (oldIndex < 0 || newIndex < 0) {
      _t.value = 1;
      return;
    }
    // Retarget from wherever the pill is now, so quick picks stay fluid
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final oldTo = _cell(oldIndex, _columns, rtl);
    _from = Offset.lerp(_from, oldTo, _t.value.clamp(0.0, 1.0))!;
    if (MediaQuery.disableAnimationsOf(context)) {
      _t.value = 1;
      return;
    }
    _t.value = 0;
    _t.animateWith(SpringSimulation(AppMotion.liquidSettle, 0, 1, 0));
  }

  /// Visual (column, row) of option [i].
  static Offset _cell(int i, int columns, bool rtl) {
    final col = i % columns;
    final row = i ~/ columns;
    return Offset((rtl ? columns - 1 - col : col).toDouble(), row.toDouble());
  }

  void _pick(int i) {
    final v = widget.segments[i].value;
    // Re-picking the current option must not reset anything upstream
    if (v == widget.selected) return;
    widget.onChanged?.call(v);
  }

  TextStyle _labelStyle(bool selected) => TextStyle(
    fontSize: LiquidSegmented.fontSize,
    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    color:
        selected ? AppTheme.currentTextPrimary : AppTheme.currentTextSecondary,
  );

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final base = DefaultTextStyle.of(context).style;
    final n = widget.segments.length;
    final selectedIndex = _selectedIndex;
    final enabled = widget.onChanged != null;

    // Widest label (in the bolder selected weight) decides the columns
    var labelWidth = 0.0;
    var labelHeight = 0.0;
    for (final s in widget.segments) {
      final tp = TextPainter(
        text: TextSpan(text: s.label, style: base.merge(_labelStyle(true))),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      labelWidth = math.max(labelWidth, tp.width);
      labelHeight = math.max(labelHeight, tp.height);
      tp.dispose();
    }
    const pad = LiquidSegmented.labelPadding + LiquidSegmented.pillInset;
    final cellHeight = math.max(
      LiquidSegmented.minCellHeight,
      labelHeight + 2 * pad,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final width =
            constraints.hasBoundedWidth
                ? constraints.maxWidth
                : (labelWidth + 2 * pad) * n;
        final candidates = <int>[n, if (n > 2 && n.isEven) n ~/ 2, 1];
        var columns = candidates.last;
        for (final c in candidates) {
          if (labelWidth + 2 * pad <= width / c) {
            columns = c;
            break;
          }
        }
        _columns = columns;
        final rows = (n / columns).ceil();
        final cell = Size(width / columns, cellHeight);

        return Semantics(
          container: true,
          explicitChildNodes: true,
          label: widget.semanticLabel,
          child: SizedBox(
            width: width,
            height: cell.height * rows,
            child: Stack(
              children: [
                Positioned.fill(
                  child: CustomPaint(
                    painter: LiquidGlassPainter(
                      style: LiquidGlassStyle.track(),
                      borderRadius: rows == 1 ? null : 22,
                    ),
                  ),
                ),
                if (selectedIndex >= 0)
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: _PillPainter(
                          progress: _t,
                          from: _from,
                          to: _cell(selectedIndex, columns, rtl),
                          cell: cell,
                          reduceMotion: reduceMotion,
                          rounded: rows > 1,
                          style: LiquidGlassStyle.knob(frosted: true),
                        ),
                      ),
                    ),
                  ),
                for (var i = 0; i < n; i++)
                  _buildOption(
                    i,
                    _cell(i, columns, rtl),
                    cell,
                    i == selectedIndex,
                    enabled,
                    reduceMotion,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOption(
    int i,
    Offset at,
    Size cell,
    bool selected,
    bool enabled,
    bool reduceMotion,
  ) {
    final s = widget.segments[i];
    return Positioned(
      left: at.dx * cell.width,
      top: at.dy * cell.height,
      width: cell.width,
      height: cell.height,
      child: Semantics(
        button: true,
        selected: selected,
        inMutuallyExclusiveGroup: true,
        enabled: enabled,
        label: s.semanticLabel ?? s.label,
        excludeSemantics: true,
        onTap: enabled ? () => _pick(i) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          excludeFromSemantics: true,
          onTap: enabled ? () => _pick(i) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal:
                  LiquidSegmented.labelPadding + LiquidSegmented.pillInset,
            ),
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: AnimatedDefaultTextStyle(
                  duration: reduceMotion ? Duration.zero : AppMotion.fast,
                  curve: AppMotion.enter,
                  style: DefaultTextStyle.of(context).style.merge(
                    _labelStyle(selected),
                  ),
                  child: Text(
                    s.label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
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

/// The selected pill, gliding (and stretching) from one cell to another.
class _PillPainter extends CustomPainter {
  _PillPainter({
    required this.progress,
    required this.from,
    required this.to,
    required this.cell,
    required this.reduceMotion,
    required this.rounded,
    required this.style,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final Offset from;
  final Offset to;
  final Size cell;
  final bool reduceMotion;
  final bool rounded;
  final LiquidGlassStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final t = reduceMotion ? 1.0 : progress.value;
    final at = from + (to - from) * t;
    var rect = Rect.fromLTWH(
      at.dx * cell.width,
      at.dy * cell.height,
      cell.width,
      cell.height,
    ).deflate(LiquidSegmented.pillInset);

    if (!reduceMotion) {
      // Jelly: longer and flatter along the travel, most at mid-flight
      final travel = Offset(
        (to.dx - from.dx) * cell.width,
        (to.dy - from.dy) * cell.height,
      );
      final reach = math.min(travel.distance / cell.width, 2.5);
      final amount = math.sin(math.pi * t.clamp(0.0, 1.0)) * reach * 0.16;
      if (amount > 0) {
        final horizontal = travel.dx.abs() >= travel.dy.abs();
        final w = rect.width * (horizontal ? 1 + amount : 1 - amount * 0.2);
        final h =
            rect.height * (horizontal ? 1 - amount * 0.3 : 1 + amount * 0.5);
        rect = Rect.fromCenter(center: rect.center, width: w, height: h);
      }
    }
    paintLiquidGlass(canvas, liquidShape(rect, rounded ? 18 : null), style);
  }

  @override
  bool shouldRepaint(_PillPainter old) =>
      old.progress != progress ||
      old.from != from ||
      old.to != to ||
      old.cell != cell ||
      old.reduceMotion != reduceMotion ||
      old.rounded != rounded ||
      old.style != style;
}
