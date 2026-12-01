import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_motion.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../data/services/prayer_log_service.dart';
import '../../data/services/notification_service.dart';
import 'app_sheet.dart';
import 'crescent_loader.dart';
import 'qada_sheet.dart';
import '../../data/services/devotion_counters.dart';

/// Gentle weekly prayer journal: seven day-columns of soft dots, a quiet
/// count, month/year totals, and — only when earned — a streak line.
/// Dots are tappable, so a forgotten prayer can be checked later.
/// No reds, no "missed" labels, no pressure.
class PrayerLogSheet extends StatefulWidget {
  const PrayerLogSheet({super.key});

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show(
      context,
      builder: (_) => const PrayerLogSheet(),
    );
  }

  @override
  State<PrayerLogSheet> createState() => _PrayerLogSheetState();
}

class _PrayerLogSheetState extends State<PrayerLogSheet> {
  List<Map<String, bool>>? _week; // oldest → today
  int _streak = 0;
  int _monthCount = 0;
  int _yearCount = 0;
  Set<String> _futureToday = {};
  int _qadaTotal = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Settle "missed" states before showing the week
    await PrayerLogService.instance.reconcile();
    final now = DateTime.now();
    final week = await PrayerLogService.instance.loadLastDays(7);
    final streak = await PrayerLogService.instance.currentStreak();
    final monthCount = await PrayerLogService.instance
        .countPrayedSince(DateTime(now.year, now.month, 1));
    final yearCount = await PrayerLogService.instance
        .countPrayedSince(DateTime(now.year, 1, 1));
    final futureToday = await PrayerLogService.instance.futurePrayersToday();
    final qada = await QadaCounts.load();
    if (mounted) {
      setState(() {
        _qadaTotal = qada.total;
        _week = week;
        _streak = streak;
        _monthCount = monthCount;
        _yearCount = yearCount;
        _futureToday = futureToday;
      });
    }
  }

  Future<void> _toggleDot(int dayIndex, String prayerKey) async {
    final week = _week;
    if (week == null) return;
    // A prayer that hasn't arrived yet can't be marked
    if (dayIndex == 6 && _futureToday.contains(prayerKey)) return;
    final n = DateTime.now();
    final date = DateTime(n.year, n.month, n.day - (6 - dayIndex)); // DST-safe
    final newValue = !(week[dayIndex][prayerKey] ?? false);
    HapticFeedback.selectionClick();
    setState(() => week[dayIndex][prayerKey] = newValue);
    await PrayerLogService.instance.setPrayed(date, prayerKey, newValue);
    // Checked here: its "Did you pray?" nudge is no longer needed. Only
    // today's and yesterday's can still be pending (older days would hit
    // another day's id slot).
    if (newValue && dayIndex >= 5) {
      final index = PrayerLogService.prayerKeys.indexOf(prayerKey);
      if (index >= 0) {
        NotificationService().cancelPrayedReminder(index, day: date);
      }
    }
    // Streak / totals may have changed
    final streak = await PrayerLogService.instance.currentStreak();
    final now = DateTime.now();
    final monthCount = await PrayerLogService.instance
        .countPrayedSince(DateTime(now.year, now.month, 1));
    final yearCount = await PrayerLogService.instance
        .countPrayedSince(DateTime(now.year, 1, 1));
    if (mounted) {
      setState(() {
        _streak = streak;
        _monthCount = monthCount;
        _yearCount = yearCount;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final locale = AppLocaleProvider.of(context);
    final lang = locale.locale.languageCode;
    final isArabic = lang == 'ar';
    final glow = AppTheme.currentActiveGlow;
    final week = _week;

    final int prayedCount = week == null
        ? 0
        : week
            .expand((d) => PrayerLogService.prayerKeys.map((k) => d[k] == true))
            .where((v) => v)
            .length;

    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: AppSheet(
        maxHeightFactor: 0.82,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.spa,
              title: t(context, 'prayerJournal'),
              subtitle: t(context, 'thisWeek'),
            ),
            if (week == null)
              const Padding(
                padding: EdgeInsets.all(40),
                child: RepaintBoundary(child: CrescentLoader()),
              )
            else
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Seven equal day-columns of tappable dots (top = Fajr).
                      // Expanded columns + scaled-down labels: long Arabic
                      // weekday names can't push the row off-screen.
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Legend: which dot row is which prayer
                            _prayerLegend(context),
                            for (int i = 0; i < week.length; i++)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 2),
                                  child: _dayColumn(context, week[i], i, lang),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Quiet summary
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: AppTheme.currentAccentGradient.colors
                                .map((c) => c.withValues(alpha: 0.10))
                                .toList(),
                          ),
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: glow.withValues(alpha: 0.3)),
                        ),
                        child: Column(
                          children: [
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                Text(
                                  westernDigits('$prayedCount'),
                                  style: AppTheme.displayDigits(
                                      fontSize: 30, color: glow),
                                ),
                                Text(
                                  westernDigits(' / 35'),
                                  style: TextStyle(
                                    color: AppTheme.currentTextSecondary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  t(context, 'thisWeek'),
                                  style: TextStyle(
                                    color: AppTheme.currentTextSecondary,
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                            ),
                            const SizedBox(height: 8),
                            // Month / year totals
                            Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 10,
                              runSpacing: 6,
                              children: [
                                _periodPill(
                                    t(context, 'thisMonth'), _monthCount),
                                _periodPill(t(context, 'thisYear'), _yearCount),
                              ],
                            ),
                          ],
                        ),
                      ),

                      // Streak appears only once it exists — never a
                      // broken-streak message
                      if (_streak >= 2) ...[
                        const SizedBox(height: 12),
                        Text(
                          westernDigits(
                              '🌱 $_streak ${t(context, 'dayStreak')}'),
                          style: TextStyle(
                            color: glow,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],

                      const SizedBox(height: 16),
                      _qadaEntry(context),
                      const SizedBox(height: 16),
                      // إن الصلاة كانت على المؤمنين كتاباً موقوتاً
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 22),
                        child: Text(
                          'إِنَّ الصَّلَاةَ كَانَتْ عَلَى الْمُؤْمِنِينَ كِتَابًا مَوْقُوتًا',
                          textAlign: TextAlign.center,
                          textDirection: TextDirection.rtl,
                          style: AppTheme.quranText(
                            color: AppTheme.currentQuranGreen,
                            fontSize: 18,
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

  /// Opens the make-up (qada) prayers counter.
  Widget _qadaEntry(BuildContext context) {
    final glow = AppTheme.currentActiveGlow;
    final subtitle = _qadaTotal == 0
        ? t(context, 'qadaEmpty')
        : westernDigits(tf(context, 'qadaLeft', {'n': _qadaTotal}));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () async {
            await QadaSheet.show(context);
            final qada = await QadaCounts.load();
            if (mounted) setState(() => _qadaTotal = qada.total);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: glow.withValues(alpha: 0.3)),
            ),
            child: Row(
              children: [
                Icon(Icons.history_edu_rounded, color: glow, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        t(context, 'qadaTitle'),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppTheme.currentTextPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        subtitle,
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
                Icon(
                  Directionality.of(context) == TextDirection.rtl
                      ? Icons.chevron_left_rounded
                      : Icons.chevron_right_rounded,
                  color: AppTheme.currentTextMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Prayer names aligned with the five dot rows of each day column.
  Widget _prayerLegend(BuildContext context) {
    return ExcludeSemantics(
      // Every dot already announces its prayer
      child: SizedBox(
        width: 52,
        child: Padding(
          // Same vertical offsets as a day column: padding + label + gap
          padding: const EdgeInsets.only(top: 8 + 16 + 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final key in PrayerLogService.prayerKeys)
                SizedBox(
                  height: 34,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        t(context, key),
                        maxLines: 1,
                        style: TextStyle(
                          color: AppTheme.currentTextMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _periodPill(String label, int count) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: AppTheme.currentActiveGlow.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        westernDigits('$label: $count'),
        style: TextStyle(
          color: AppTheme.currentTextSecondary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _dayColumn(
    BuildContext context,
    Map<String, bool> day,
    int index,
    String lang,
  ) {
    final glow = AppTheme.currentActiveGlow;
    final isToday = index == 6;
    final n = DateTime.now();
    final date = DateTime(n.year, n.month, n.day - (6 - index)); // DST-safe
    final label = westernDigits(DateFormat.E(lang).format(date));
    final fullDay = DateFormat.EEEE(lang).format(date);

    return AnimatedContainer(
      duration: AppMotion.fast,
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
      decoration: BoxDecoration(
        color: isToday ? glow.withValues(alpha: 0.10) : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        border: isToday
            ? Border.all(color: glow.withValues(alpha: 0.35))
            : null,
      ),
      child: Column(
        children: [
          SizedBox(
            height: 16,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: isToday ? glow : AppTheme.currentTextSecondary,
                  fontSize: 11,
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          for (final key in PrayerLogService.prayerKeys)
            Semantics(
              container: true,
              checked: day[key] == true,
              enabled: !(isToday && _futureToday.contains(key)),
              label: tf(context, 'journalDotLabel', {
                'day': fullDay,
                'prayer': t(context, key),
              }),
              excludeSemantics: true,
              onTap: () => _toggleDot(index, key),
              child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _toggleDot(index, key),
              // The whole cell (column width x 34dp) is the hit box around
              // the small dot — as large as a 7x5 grid allows without the
              // targets overlapping
              child: SizedBox(
                width: double.infinity,
                height: 34,
                child: Center(
                  child: AnimatedContainer(
                    duration: AppMotion.fast,
                    width: day[key] == true ? 10 : 8,
                    height: day[key] == true ? 10 : 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: day[key] == true
                          ? AppTheme.currentAccentGradient
                          : null,
                      // missed (false) = quiet filled grey; unmarked = faint;
                      // not-yet-arrived today = barely there
                      color: day[key] == true
                          ? null
                          : AppTheme.currentTextSecondary.withValues(
                              alpha: (index == 6 && _futureToday.contains(key))
                                  ? 0.06
                                  : (day[key] == false ? 0.28 : 0.12)),
                    ),
                  ),
                ),
              ),
            ),
            ),
        ],
      ),
    );
  }
}
