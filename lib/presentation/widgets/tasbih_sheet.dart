import 'dart:async';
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

class _TasbihSheetState extends State<TasbihSheet> {
  TasbihState _state = const TasbihState();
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
    if (r.reached) {
      HapticFeedback.heavyImpact();
    } else if (r.advanced) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.selectionClick();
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
                              child: AnimatedContainer(
                              duration:
                                  reduceMotion ? Duration.zero : AppMotion.fast,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: s.reachedTarget
                                    ? AppTheme.currentAccentGradient
                                    : null,
                                color: s.reachedTarget
                                    ? null
                                    : glow.withValues(alpha: 0.08),
                                border: Border.all(
                                  color: glow.withValues(alpha: 0.45),
                                  width: 2,
                                ),
                              ),
                              padding: const EdgeInsets.all(24),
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
