import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hijri/hijri_calendar.dart';

import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/prayer_times_api_service.dart';
import '../../domain/providers/hijri_date_provider.dart';
import '../../domain/providers/prayer_times_api_provider.dart';
import 'app_option_tile.dart';
import 'app_sheet.dart';
import 'glass_container.dart';

/// "+2" / "−3" / "0" with Western digits (U+2212 minus).
String signedNumber(int n) {
  if (n == 0) return '0';
  return westernDigits(n > 0 ? '+$n' : '−${n.abs()}');
}

// ───────────────────────── High-latitude rule ─────────────────────────

/// Localization keys (title, description) for a [HighLatitudeRuleSetting].
(String, String) highLatitudeRuleKeys(HighLatitudeRuleSetting rule) {
  switch (rule) {
    case HighLatitudeRuleSetting.auto:
      return ('highLatAuto', 'highLatAutoDesc');
    case HighLatitudeRuleSetting.middleOfTheNight:
      return ('highLatMiddle', 'highLatMiddleDesc');
    case HighLatitudeRuleSetting.seventhOfTheNight:
      return ('highLatSeventh', 'highLatSeventhDesc');
    case HighLatitudeRuleSetting.twilightAngle:
      return ('highLatAngle', 'highLatAngleDesc');
  }
}

/// Picks how Fajr/Isha are bounded where twilight lasts all night.
class HighLatitudeRuleSheet extends StatelessWidget {
  const HighLatitudeRuleSheet({super.key});

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show<void>(
      context,
      builder: (_) => const HighLatitudeRuleSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final provider = PrayerTimesApiProvider.instance;
    final current = provider.highLatitudeRule;

    void choose(HighLatitudeRuleSetting rule) {
      HapticFeedback.lightImpact();
      Navigator.pop(context);
      // Recalculates the cached days in the background
      provider.setHighLatitudeRule(rule);
    }

    return AppSheet(
      maxHeightFactor: 0.85,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SheetHeader(
            icon: Icons.public_rounded,
            title: t(context, 'highLatRule'),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _IntroText(t(context, 'highLatIntro')),
                  for (final rule in HighLatitudeRuleSetting.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: OptionCard(
                        key: ValueKey('highLat_${rule.name}'),
                        title: t(context, highLatitudeRuleKeys(rule).$1),
                        subtitle: t(context, highLatitudeRuleKeys(rule).$2),
                        selected: rule == current,
                        onTap: () => choose(rule),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ───────────────────────── Minute adjustments ─────────────────────────

/// Tile subtitle: "Off", or "Fajr +2, Isha −3".
String adjustmentsSummary(BuildContext context, PrayerTimeAdjustments adj) {
  if (adj.isEmpty) return t(context, 'adjOff');
  return [
    for (final key in PrayerTimeAdjustments.keys)
      if (adj[key] != 0) '${t(context, key)} ${signedNumber(adj[key])}',
  ].join(t(context, 'listSeparator'));
}

/// Per-prayer ± minute steppers. Changes are applied once, when the sheet
/// is popped ("Done", back, swipe or barrier tap), so the multi-day
/// recalculation doesn't run on every tap.
class PrayerAdjustmentsSheet extends StatefulWidget {
  const PrayerAdjustmentsSheet({super.key});

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show<void>(
      context,
      builder: (_) => const PrayerAdjustmentsSheet(),
    );
  }

  @override
  State<PrayerAdjustmentsSheet> createState() => _PrayerAdjustmentsSheetState();
}

class _PrayerAdjustmentsSheetState extends State<PrayerAdjustmentsSheet> {
  late final PrayerTimeAdjustments _initial =
      PrayerTimesApiProvider.instance.adjustments;
  late PrayerTimeAdjustments _value = _initial;
  bool _applied = false;

  @override
  void dispose() {
    // Removed without a pop (shouldn't happen): still keep the changes
    if (!_applied) Future(_apply);
    super.dispose();
  }

  /// Runs as the sheet is popped (Done, back, swipe or barrier tap).
  void _apply() {
    if (_applied) return;
    _applied = true;
    if (mapEquals(_value.toJson(), _initial.toJson())) return;
    PrayerTimesApiProvider.instance.setAdjustments(_value);
  }

  void _step(String key, int delta) {
    HapticFeedback.selectionClick();
    setState(() => _value = _value.copyWith(key, _value[key] + delta));
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      onPopInvokedWithResult: (_, _) => _apply(),
      child: AppSheet(
        maxHeightFactor: 0.9,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.more_time_rounded,
              title: t(context, 'adjustTimes'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _IntroText(t(context, 'adjustIntro')),
                    for (final key in PrayerTimeAdjustments.keys)
                      _AdjustmentRow(
                        key: ValueKey('adjust_$key'),
                        prayer: t(context, key),
                        value: _value[key],
                        onDecrease:
                            _value[key] > -PrayerTimeAdjustments.maxAbs
                                ? () => _step(key, -1)
                                : null,
                        onIncrease:
                            _value[key] < PrayerTimeAdjustments.maxAbs
                                ? () => _step(key, 1)
                                : null,
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: Row(
                children: [
                  Expanded(
                    child: SheetSecondaryButton(
                      label: t(context, 'adjResetAll'),
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        setState(() => _value = const PrayerTimeAdjustments());
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: GradientButton(
                      label: t(context, 'done'),
                      icon: Icons.check_rounded,
                      onPressed: () => Navigator.pop(context),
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
}

class _AdjustmentRow extends StatelessWidget {
  final String prayer;
  final int value;
  final VoidCallback? onDecrease;
  final VoidCallback? onIncrease;

  const _AdjustmentRow({
    super.key,
    required this.prayer,
    required this.value,
    required this.onDecrease,
    required this.onIncrease,
  });

  @override
  Widget build(BuildContext context) {
    final changed = value != 0;
    final text = tf(context, 'adjMinutes', {'n': signedNumber(value)});
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
      decoration: BoxDecoration(
        color: AppTheme.inactiveBackground,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color:
              changed
                  ? AppTheme.currentActiveGlow.withValues(alpha: 0.5)
                  : AppTheme.inactiveBorder,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              prayer,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppTheme.currentTextPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          _StepButton(
            icon: Icons.remove_rounded,
            tooltip: tf(context, 'adjEarlier', {'prayer': prayer}),
            onPressed: onDecrease,
          ),
          SizedBox(
            width: 72,
            child: Semantics(
              label: '$prayer $text',
              liveRegion: true,
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  text,
                  maxLines: 1,
                  textAlign: TextAlign.center,
                  style: AppTheme.displayDigits(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color:
                        changed
                            ? AppTheme.currentActiveGlow
                            : AppTheme.currentTextSecondary,
                  ),
                ),
              ),
            ),
          ),
          _StepButton(
            icon: Icons.add_rounded,
            tooltip: tf(context, 'adjLater', {'prayer': prayer}),
            onPressed: onIncrease,
          ),
        ],
      ),
    );
  }
}

/// 48×48 round stepper button with a tooltip (= its screen-reader label).
class _StepButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  const _StepButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
      style: IconButton.styleFrom(
        backgroundColor: AppTheme.currentActiveGlow.withValues(alpha: 0.12),
        disabledBackgroundColor: Colors.transparent,
      ),
      icon: Icon(
        icon,
        color:
            onPressed == null
                ? AppTheme.currentTextMuted
                : AppTheme.currentActiveGlow,
      ),
    );
  }
}

// ───────────────────────── Hijri date ─────────────────────────

/// Tile subtitle: today's Hijri date, plus the manual adjustment if any.
String hijriSettingsSummary(BuildContext context) {
  final provider = HijriDateProvider.instance;
  final date = provider.hijriDate;
  final parts = [
    if (date != null) formatHijriDate(context, date.day, date.month, date.year),
    if (provider.offset != 0)
      tf(context, 'hijriOffsetSummary', {'n': signedNumber(provider.offset)}),
  ];
  if (parts.isEmpty) return t(context, 'hijriOffsetDesc');
  return parts.join(' · ');
}

/// Hijri day adjustment (−2…+2, applied when the sheet closes) and the
/// "new day starts at Maghrib" switch (applied at once).
class HijriDateSettingsSheet extends StatefulWidget {
  const HijriDateSettingsSheet({super.key});

  static const int maxOffset = 2;

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show<void>(
      context,
      builder: (_) => const HijriDateSettingsSheet(),
    );
  }

  @override
  State<HijriDateSettingsSheet> createState() => _HijriDateSettingsSheetState();
}

class _HijriDateSettingsSheetState extends State<HijriDateSettingsSheet> {
  final HijriDateProvider _provider = HijriDateProvider.instance;
  late final int _initial = _provider.offset;
  late int _pending = _initial;
  bool _applied = false;

  @override
  void initState() {
    super.initState();
    _provider.addListener(_onChanged);
  }

  @override
  void dispose() {
    _provider.removeListener(_onChanged);
    if (!_applied) Future(_apply);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  /// Runs as the sheet is popped (Done, back, swipe or barrier tap).
  void _apply() {
    if (_applied) return;
    _applied = true;
    if (_pending == _initial) return;
    // Re-caches the Hijri days ahead and refreshes Hijri-dependent times
    _provider.setOffset(_pending);
  }

  void _step(int delta) {
    HapticFeedback.selectionClick();
    setState(
      () =>
          _pending = (_pending + delta).clamp(
            -HijriDateSettingsSheet.maxOffset,
            HijriDateSettingsSheet.maxOffset,
          ),
    );
  }

  /// The date that will be shown with [_pending], derived from the date
  /// shown now (which already includes the saved offset).
  String? _preview(BuildContext context) {
    final shown = _provider.hijriDate;
    if (shown == null) return null;
    try {
      final g = HijriCalendar().hijriToGregorian(
        shown.year,
        shown.month,
        shown.day,
      );
      final delta = _pending - _provider.offset;
      final h = HijriCalendar.fromDate(
        DateTime(g.year, g.month, g.day + delta, 12),
      );
      return formatHijriDate(context, h.hDay, h.hMonth, h.hYear);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview(context);
    final value = signedNumber(_pending);
    return PopScope(
      onPopInvokedWithResult: (_, _) => _apply(),
      child: AppSheet(
        maxHeightFactor: 0.9,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.calendar_month_outlined,
              title: t(context, 'hijriSettings'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.inactiveBackground,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppTheme.inactiveBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            t(context, 'hijriOffset'),
                            style: TextStyle(
                              color: AppTheme.currentTextPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t(context, 'hijriOffsetDesc'),
                            style: TextStyle(
                              color: AppTheme.currentTextSecondary,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _StepButton(
                                icon: Icons.remove_rounded,
                                tooltip: t(context, 'hijriDayBack'),
                                onPressed:
                                    _pending > -HijriDateSettingsSheet.maxOffset
                                        ? () => _step(-1)
                                        : null,
                              ),
                              SizedBox(
                                width: 72,
                                child: Semantics(
                                  label: '${t(context, 'hijriOffset')} $value',
                                  liveRegion: true,
                                  excludeSemantics: true,
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                      value,
                                      key: const ValueKey('hijriOffsetValue'),
                                      maxLines: 1,
                                      style: AppTheme.displayDigits(
                                        fontSize: 24,
                                        fontWeight: FontWeight.w700,
                                        color:
                                            _pending != 0
                                                ? AppTheme.currentActiveGlow
                                                : AppTheme.currentTextSecondary,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              _StepButton(
                                icon: Icons.add_rounded,
                                tooltip: t(context, 'hijriDayForward'),
                                onPressed:
                                    _pending < HijriDateSettingsSheet.maxOffset
                                        ? () => _step(1)
                                        : null,
                              ),
                            ],
                          ),
                          if (preview != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              tf(context, 'hijriPreview', {'date': preview}),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppTheme.currentTextPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    // No backdrop blur inside the sheet (see AppSheet)
                    GlassStyle(
                      isBlurLayer: false,
                      isContentLayer: true,
                      child: AppOptionTile.toggle(
                        key: const ValueKey('hijriMaghribSwitch'),
                        icon: Icons.wb_twilight_rounded,
                        title: t(context, 'hijriMaghrib'),
                        subtitle: t(context, 'hijriMaghribDesc'),
                        value: _provider.maghribRollover,
                        onChanged: (v) {
                          HapticFeedback.selectionClick();
                          _provider.setMaghribRollover(v);
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
              child: GradientButton(
                label: t(context, 'done'),
                icon: Icons.check_rounded,
                onPressed: () => Navigator.pop(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ───────────────────────── Shared pieces ─────────────────────────

class _IntroText extends StatelessWidget {
  final String text;
  const _IntroText(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(
        text,
        style: TextStyle(color: AppTheme.currentTextSecondary, fontSize: 14),
      ),
    );
  }
}

/// Selectable option with a multi-line explanation (SheetTile truncates
/// its subtitle to one line).
class OptionCard extends StatelessWidget {
  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  const OptionCard({
    super.key,
    required this.title,
    this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final glow = AppTheme.currentActiveGlow;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
            duration: reduceMotion ? Duration.zero : AppMotion.fast,
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
            decoration: BoxDecoration(
              color:
                  selected
                      ? glow.withValues(alpha: 0.1)
                      : AppTheme.inactiveBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color:
                    selected
                        ? glow.withValues(alpha: 0.6)
                        : AppTheme.inactiveBorder,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: selected ? glow : AppTheme.currentTextPrimary,
                          fontSize: 16,
                          fontWeight:
                              selected ? FontWeight.bold : FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          style: TextStyle(
                            color: AppTheme.currentTextSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (selected) ...[
                  const SizedBox(width: 8),
                  Icon(Icons.check_circle, color: glow, size: 24),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
