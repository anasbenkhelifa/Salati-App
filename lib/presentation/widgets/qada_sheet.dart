import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/theme/app_theme.dart';
import '../../data/services/devotion_counters.dart';
import 'app_sheet.dart';
import 'tap_target.dart';

/// Make-up (qada) prayers: how many of each prayer are still owed. Add
/// missed ones (or a whole missed day), tap − after making one up.
class QadaSheet extends StatefulWidget {
  const QadaSheet({super.key});

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show(context, builder: (_) => const QadaSheet());
  }

  @override
  State<QadaSheet> createState() => _QadaSheetState();
}

class _QadaSheetState extends State<QadaSheet> {
  QadaCounts? _counts;

  @override
  void initState() {
    super.initState();
    QadaCounts.load().then((c) {
      if (mounted) setState(() => _counts = c);
    });
  }

  Future<void> _update(QadaCounts next) async {
    setState(() => _counts = next);
    await next.save();
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = AppLocaleProvider.of(context).isArabic;
    final counts = _counts;
    final total = counts?.total ?? 0;

    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: AppSheet(
        maxHeightFactor: 0.85,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.history_edu_rounded,
              title: t(context, 'qadaTitle'),
              subtitle: total == 0
                  ? t(context, 'qadaEmpty')
                  : westernDigits(tf(context, 'qadaLeft', {'n': total})),
            ),
            if (counts != null)
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        t(context, 'qadaHint'),
                        style: TextStyle(
                          color: AppTheme.currentTextSecondary,
                          fontSize: 13,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final p in QadaCounts.prayers) _row(context, p, counts),
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            _update(counts.addDays(1));
                          },
                          icon: Icon(Icons.add_rounded,
                              color: AppTheme.currentActiveGlow),
                          label: Text(
                            t(context, 'qadaAddDay'),
                            style: TextStyle(
                              color: AppTheme.currentActiveGlow,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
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

  Widget _row(BuildContext context, String prayer, QadaCounts counts) {
    final n = counts[prayer];
    final name = t(context, prayer);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsetsDirectional.fromSTEB(16, 4, 4, 4),
      decoration: BoxDecoration(
        color: AppTheme.currentElevatedSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.inactiveBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppTheme.currentTextPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          _stepButton(
            icon: Icons.remove_rounded,
            label: tf(context, 'qadaMadeUp', {'prayer': name}),
            onTap: n == 0
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    _update(counts.adjust(prayer, -1));
                  },
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 48),
            child: Semantics(
              liveRegion: true,
              label: westernDigits(
                  tf(context, 'qadaCountLabel', {'prayer': name, 'n': n})),
              excludeSemantics: true,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  westernDigits('$n'),
                  textAlign: TextAlign.center,
                  style: AppTheme.displayDigits(
                    fontSize: 22,
                    color: n == 0
                        ? AppTheme.currentTextMuted
                        : AppTheme.currentActiveGlow,
                  ),
                ),
              ),
            ),
          ),
          _stepButton(
            icon: Icons.add_rounded,
            label: tf(context, 'qadaAddOne', {'prayer': name}),
            onTap: () {
              HapticFeedback.selectionClick();
              _update(counts.adjust(prayer, 1));
            },
          ),
        ],
      ),
    );
  }

  Widget _stepButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return TapTarget(
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppTheme.currentActiveGlow
                  .withValues(alpha: enabled ? 0.12 : 0.04),
            ),
            child: Icon(
              icon,
              size: 20,
              color: enabled
                  ? AppTheme.currentActiveGlow
                  : AppTheme.currentTextMuted,
            ),
          ),
        ),
      ),
    );
  }
}
