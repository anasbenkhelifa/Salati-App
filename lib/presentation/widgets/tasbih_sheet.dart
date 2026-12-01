import 'dart:math' as math;
import 'dart:async';
import 'package:vibration/vibration.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/theme/app_motion.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/devotion_counters.dart';
import 'app_sheet.dart';
import 'liquid_segmented.dart';

/// Tasbih counter: SubhanAllah, Alhamdulillah, Allahu Akbar (33 each,
/// moving on by itself) or a free count. A light tick on each tap, a strong
/// one when a target is met. Remembers where you were.
class TasbihSheet extends StatefulWidget {
  const TasbihSheet({super.key});

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show(context, builder: (_) => const TasbihSheet());
  }

  /// Arabic text of each phrase (shown in every language).
  static const arabic = {
    TasbihPhrase.subhanallah: 'سُبْحَانَ اللَّهِ',
    TasbihPhrase.alhamdulillah: 'الْحَمْدُ لِلَّهِ',
    TasbihPhrase.allahuakbar: 'اللَّهُ أَكْبَرُ',
  };

  @override
  State<TasbihSheet> createState() => _TasbihSheetState();
}

class _TasbihSheetState extends State<TasbihSheet>
    with SingleTickerProviderStateMixin {
  TasbihState _state = const TasbihState();

  /// One short pulse per tap: press dip, ripple ring, flash, digit pop.
  /// One-shot, so nothing animates at rest.
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  void _startPulse() {
    if (MediaQuery.disableAnimationsOf(context)) return;
    _pulse.forward(from: 0);
  }

  /// Target reached: a clear double buzz (the phone's own vibrator, which is
  /// much stronger than a UI haptic tick), with the haptic as fallback.
  Future<void> _buzzReached() async {
    HapticFeedback.heavyImpact();
    try {
      if (await Vibration.hasVibrator()) {
        await Vibration.vibrate(pattern: [0, 70, 90, 130]);
      }
    } catch (_) {
      // No vibrator / plugin unavailable: the haptic above is enough
    }
  }
  SharedPreferences? _prefs;
  Timer? _saveDebounce;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (!mounted) return;
      setState(() {
        _prefs = p;
        _state = TasbihState.fromJson(p.getString(TasbihState.prefsKey));
      });
    });
  }

  /// Moves to the next phrase by itself shortly after the target is met.
  Timer? _advanceTimer;

  /// How long "33 / 33" stays on screen before the next phrase starts.
  static const advanceDelay = Duration(milliseconds: 900);

  @override
  void dispose() {
    _pulse.dispose();
    _advanceTimer?.cancel();
    _saveDebounce?.cancel();
    // Closed during the "33 / 33" moment: keep the move to the next phrase
    if (_state.reachedTarget) _state = _state.advanced();
    _save(); // flush the last taps
    super.dispose();
  }

  void _save() =>
      _prefs?.setString(TasbihState.prefsKey, _state.toJson());

  void _set(TasbihState s) {
    _advanceTimer?.cancel();
    setState(() => _state = s);
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 600), _save);
  }

  void _tap() {
    final r = _state.tap();
    _startPulse();
    if (r.reached) {
      _buzzReached();
    } else if (r.advanced) {
      HapticFeedback.heavyImpact();
    } else {
      // A firm tick on every count (selectionClick was barely felt)
      HapticFeedback.mediumImpact();
    }
    _set(r.state);
    // Target met: show it for a moment, then start the next phrase by
    // itself (a tap meanwhile moves on at once, see TasbihState.tap).
    if (r.reached) {
      _advanceTimer = Timer(advanceDelay, () {
        if (!mounted || !_state.reachedTarget) return;
        HapticFeedback.mediumImpact();
        _set(_state.advanced());
      });
    }
  }

  String _phraseName(BuildContext context, TasbihPhrase p) =>
      t(context, 'tasbih_${p.name}');

  @override
  Widget build(BuildContext context) {
    final isArabic = AppLocaleProvider.of(context).isArabic;
    final s = _state;
    final glow = AppTheme.currentActiveGlow;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: AppSheet(
        maxHeightFactor: 0.9,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.touch_app_rounded,
              title: t(context, 'tasbih'),
              subtitle: westernDigits(tf(context, 'tasbihTotal', {'n': s.total})),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Column(
                  children: [
                    // Phrase picker: a liquid segmented control (2x2 on
                    // phones, one column at large text sizes)
                    LiquidSegmented<TasbihPhrase>(
                      key: const ValueKey('tasbihPhrasePicker'),
                      segments: [
                        for (final p in TasbihPhrase.values)
                          LiquidSegment(
                            value: p,
                            label: _phraseName(context, p),
                          ),
                      ],
                      selected: s.phrase,
                      // Only called for a different phrase: re-tapping the
                      // selected one never wipes the count
                      onChanged: (p) {
                        HapticFeedback.selectionClick();
                        _set(_state.withPhrase(p));
                      },
                    ),
                    const SizedBox(height: 20),
                    // The big tap area
                    Semantics(
                      button: true,
                      label: westernDigits(tf(context, 'tasbihTapLabel', {
                        'phrase': _phraseName(context, s.phrase),
                        'n': s.count,
                      })),
                      excludeSemantics: true,
                      onTap: _tap,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _tap,
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: AspectRatio(
                              aspectRatio: 1,
                              child: AnimatedBuilder(
                                animation: _pulse,
                                builder: (context, child) {
                                  // 0 → 1 → 0 over the pulse
                                  final t = _pulse.isAnimating
                                      ? math.sin(math.pi * _pulse.value)
                                      : 0.0;
                                  final ring = _pulse.isAnimating
                                      ? Curves.easeOut.transform(_pulse.value)
                                      : 1.0;
                                  return Stack(
                                    fit: StackFit.expand,
                                    clipBehavior: Clip.none,
                                    children: [
                                      // Ripple ring leaving the circle
                                      if (_pulse.isAnimating)
                                        Transform.scale(
                                          scale: 1.0 + 0.16 * ring,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              border: Border.all(
                                                color: glow.withValues(
                                                  alpha: 0.55 * (1 - ring),
                                                ),
                                                width: 3,
                                              ),
                                            ),
                                          ),
                                        ),
                                      // The button itself dips under the finger
                                      Transform.scale(
                                        scale: 1.0 - 0.045 * t,
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: s.reachedTarget
                                                ? AppTheme.currentAccentGradient
                                                : null,
                                            color: s.reachedTarget
                                                ? null
                                                : glow.withValues(
                                                    alpha: 0.08 + 0.16 * t,
                                                  ),
                                            border: Border.all(
                                              color: glow.withValues(
                                                alpha: 0.45 + 0.4 * t,
                                              ),
                                              width: 2,
                                            ),
                                            boxShadow: t > 0
                                                ? [
                                                    BoxShadow(
                                                      color: glow.withValues(
                                                        alpha: 0.35 * t,
                                                      ),
                                                      blurRadius: 28,
                                                    ),
                                                  ]
                                                : null,
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.all(24),
                                            child: Transform.scale(
                                              scale: 1.0 + 0.08 * t,
                                              child: child,
                                            ),
                                          ),
                                        ),
                                      ),
                                      // Progress towards the target
                                      if (s.hasTarget)
                                        Padding(
                                          padding: const EdgeInsets.all(7),
                                          child: TweenAnimationBuilder<double>(
                                            tween: Tween(
                                              end: (s.count / s.target)
                                                  .clamp(0.0, 1.0),
                                            ),
                                            duration: reduceMotion
                                                ? Duration.zero
                                                : AppMotion.fast,
                                            builder: (context, v, _) =>
                                                CircularProgressIndicator(
                                              value: v,
                                              strokeWidth: 4,
                                              strokeCap: StrokeCap.round,
                                              color: s.reachedTarget
                                                  ? AppTheme.currentOnAccent
                                                      .withValues(alpha: 0.6)
                                                  : glow,
                                              backgroundColor:
                                                  Colors.transparent,
                                            ),
                                          ),
                                        ),
                                    ],
                                  );
                                },
                                child: _counterFace(context, s),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    // Target: a small caption over a segmented control,
                    // then reset on its own line
                    Text(
                      t(context, 'tasbihTarget'),
                      style: TextStyle(
                        color: AppTheme.currentTextSecondary,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    // The free counter has no target: show "no limit" and
                    // dim the control instead of a selected 33 that does
                    // nothing.
                    IgnorePointer(
                      ignoring: s.phrase == TasbihPhrase.free,
                      child: Opacity(
                        opacity: s.phrase == TasbihPhrase.free ? 0.45 : 1,
                        child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 340),
                      child: LiquidSegmented<int>(
                        key: const ValueKey('tasbihTargetPicker'),
                        semanticLabel: t(context, 'tasbihTarget'),
                        segments: [
                          for (final target in TasbihState.targets)
                            LiquidSegment(
                              value: target,
                              label: target == 0
                                  ? t(context, 'tasbihNoLimit')
                                  : westernDigits('$target'),
                            ),
                        ],
                        selected:
                            s.phrase == TasbihPhrase.free ? 0 : s.target,
                        // Only called for a different target: re-tapping
                        // the selected one never wipes the count
                        onChanged: (target) {
                          HapticFeedback.selectionClick();
                          _set(_state.withTarget(target));
                        },
                      ),
                    ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: s.count == 0 && s.total == 0
                          ? null
                          : () {
                              HapticFeedback.mediumImpact();
                              _set(s.reset());
                            },
                      icon: const Icon(Icons.restart_alt_rounded),
                      label: Text(
                        t(context, 'tasbihReset'),
                        textAlign: TextAlign.center,
                      ),
                      style: TextButton.styleFrom(foregroundColor: glow),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _counterFace(BuildContext context, TasbihState s) {
    final onFill = s.reachedTarget
        ? AppTheme.currentOnAccent
        : AppTheme.currentTextPrimary;
    final arabic = TasbihSheet.arabic[s.phrase];
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (arabic != null)
            Text(
              arabic,
              textDirection: TextDirection.rtl,
              style: AppTheme.quranText(color: onFill, fontSize: 26),
            ),
          if (arabic == null || !AppLocaleProvider.of(context).isArabic)
            Text(
              t(context, 'tasbih_${s.phrase.name}'),
              style: TextStyle(
                color: onFill.withValues(alpha: 0.8),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          const SizedBox(height: 8),
          Text(
            westernDigits('${s.count}'),
            style: AppTheme.displayDigits(fontSize: 64, color: onFill),
          ),
          Text(
            s.hasTarget
                ? westernDigits('/ ${s.target}')
                : t(context, 'tasbihTapHint'),
            style: TextStyle(
              color: onFill.withValues(alpha: 0.7),
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}
