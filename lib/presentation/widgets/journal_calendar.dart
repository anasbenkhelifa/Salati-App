import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hijri/hijri_calendar.dart';
import 'package:intl/intl.dart' hide TextDirection;
import '../../core/theme/app_theme.dart';
import '../../core/theme/app_motion.dart';
import '../../core/localization/strings.dart';
import '../../core/localization/western_digits.dart';
import '../../core/localization/app_locale_provider.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/prayer_log_service.dart';
import '../../domain/providers/hijri_date_provider.dart';
import 'app_option_tile.dart';
import 'app_sheet.dart';
import 'calendar_parts.dart';
import 'glass_container.dart';
import 'tap_target.dart';

/// The prayer journal's month calendar, the day page it opens, and the
/// "which voluntary prayers do I track" chooser.
///
/// Same philosophy as the weekly view: soft marks, no reds, no "missed"
/// wording — an unprayed prayer is simply an empty arc.

/// Marks an obligatory prayer of [day] prayed (or not), exactly like a dot
/// in the weekly view: the journal entry, then — once checked — its
/// "Did you pray?" reminder is cancelled. Only today's and yesterday's
/// reminders can still be pending (an older day would hit another day's
/// notification id slot), so older days never cancel anything.
Future<void> setJournalPrayer(DateTime day, String prayerKey, bool prayed) async {
  await PrayerLogService.instance.setPrayed(day, prayerKey, prayed);
  if (!prayed) return;
  final now = DateTime.now();
  final date = DateTime(day.year, day.month, day.day);
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  if (date != today && date != yesterday) return;
  final index = PrayerLogService.prayerKeys.indexOf(prayerKey);
  if (index < 0) return;
  try {
    await NotificationService().cancelPrayedReminder(index, day: date);
  } catch (e) {
    debugPrint('[Journal] Could not cancel reminder: $e');
  }
}

/// Hijri date of a Gregorian calendar day, with the user's manual offset
/// (the same date the rest of the app shows for that day).
String journalHijriLabel(BuildContext context, DateTime day) {
  final offset = HijriDateProvider.instance.offset;
  final h = HijriCalendar.fromDate(
      DateTime(day.year, day.month, day.day + offset));
  return formatHijriDate(context, h.hDay, h.hMonth, h.hYear);
}

String _extraName(BuildContext context, String key) => t(context, 'extra_$key');

String _groupName(BuildContext context, String group) => group == 'rawatib'
    ? t(context, 'extraGroup_rawatib')
    : t(context, 'extra_$group');

Duration _motion(BuildContext context, Duration d) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;

// ─────────────────────────────────────────────────────────────────────────
// Month view
// ─────────────────────────────────────────────────────────────────────────

/// Month grid of the journal: each day shows a five-arc ring (one arc per
/// obligatory prayer, filled once prayed) and, below it, a small crescent
/// for Qiyam al-layl and a dot for any other tracked voluntary prayer.
/// Past days and today open [JournalDaySheet]; future days are inert.
class JournalMonthView extends StatefulWidget {
  /// Tracked voluntary-prayer groups ([PrayerLogService.extraGroups]).
  final Set<String> trackedExtras;

  /// Called after a day page closed (the week, streak and totals of the
  /// journal may have changed).
  final VoidCallback? onDayChanged;

  /// How many months back the calendar goes.
  static const int monthsBack = 24;

  const JournalMonthView({
    super.key,
    required this.trackedExtras,
    this.onDayChanged,
  });

  @override
  State<JournalMonthView> createState() => _JournalMonthViewState();
}

class _JournalMonthViewState extends State<JournalMonthView> {
  late int _year;
  late int _month;
  List<Map<String, bool>>? _days;
  int _loadToken = 0;

  DateTime get _today {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  int _monthIndex(int y, int m) => y * 12 + (m - 1);

  bool get _canGoBack =>
      _monthIndex(_year, _month) >
      _monthIndex(_today.year, _today.month) - JournalMonthView.monthsBack;

  bool get _canGoForward =>
      _monthIndex(_year, _month) < _monthIndex(_today.year, _today.month);

  @override
  void initState() {
    super.initState();
    _year = _today.year;
    _month = _today.month;
    _load();
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final days = await PrayerLogService.instance.loadMonth(_year, _month);
    if (!mounted || token != _loadToken) return;
    setState(() => _days = days);
  }

  void _shiftMonth(int delta) {
    HapticFeedback.selectionClick();
    // Calendar months, never a fixed number of days
    final target = DateTime(_year, _month + delta, 1);
    setState(() {
      _year = target.year;
      _month = target.month;
      _days = null;
    });
    _load();
  }

  Future<void> _openDay(DateTime day) async {
    HapticFeedback.selectionClick();
    await JournalDaySheet.show(context, day);
    await _load();
    widget.onDayChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final lang = AppLocaleProvider.of(context).locale.languageCode;
    final days = _days;
    final stats = days == null ? null : PrayerLogService.summarize(days);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _navigator(lang),
        const SizedBox(height: 8),
        const CalendarWeekdayHeader(),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: AnimatedSwitcher(
            duration: _motion(context, AppMotion.fast),
            switchInCurve: AppMotion.enter,
            switchOutCurve: AppMotion.exit,
            child: _grid(lang, key: ValueKey('$_year-$_month')),
          ),
        ),
        const SizedBox(height: 10),
        _legend(context),
        const SizedBox(height: 10),
        if (stats != null) _statsPills(context, stats),
      ],
    );
  }

  Widget _navigator(String lang) {
    final first = DateTime(_year, _month, 1);
    final last = DateTime(_year, _month + 1, 0);
    final title = westernDigits(DateFormat.yMMMM(lang).format(first));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            // chevron_left/right mirror themselves in RTL (back = outward)
            CalendarNavButton(
              key: const ValueKey('journalPrevMonth'),
              icon: Icons.chevron_left,
              label: t(context, 'previousMonth'),
              onTap: _canGoBack ? () => _shiftMonth(-1) : null,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: AppTheme.currentTextPrimary,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        _hijriSpan(first, last),
                        style: TextStyle(
                          color: AppTheme.currentTextSecondary,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            CalendarNavButton(
              key: const ValueKey('journalNextMonth'),
              icon: Icons.chevron_right,
              label: t(context, 'nextMonth'),
              onTap: _canGoForward ? () => _shiftMonth(1) : null,
            ),
          ],
        ),
      ),
    );
  }

  /// Hijri months the Gregorian month spans, e.g. "Jumada II – Rajab 1448 AH".
  String _hijriSpan(DateTime first, DateTime last) {
    final offset = HijriDateProvider.instance.offset;
    HijriCalendar at(DateTime d) =>
        HijriCalendar.fromDate(DateTime(d.year, d.month, d.day + offset));
    final a = at(first);
    final b = at(last);
    final era = t(context, 'hijriEraSuffix');
    final String text;
    if (a.hYear == b.hYear && a.hMonth == b.hMonth) {
      text = '${hijriMonthName(context, a.hMonth)} ${a.hYear} $era';
    } else if (a.hYear == b.hYear) {
      text = '${hijriMonthName(context, a.hMonth)} – '
          '${hijriMonthName(context, b.hMonth)} ${b.hYear} $era';
    } else {
      text = '${hijriMonthName(context, a.hMonth)} ${a.hYear} – '
          '${hijriMonthName(context, b.hMonth)} ${b.hYear} $era';
    }
    return westernDigits(text);
  }

  Widget _grid(String lang, {required Key key}) {
    final daysInMonth = DateTime(_year, _month + 1, 0).day;
    final leading = calendarColumnOf(DateTime(_year, _month, 1));
    final cells = <Widget>[
      for (int i = 0; i < leading; i++) const SizedBox(),
      for (int d = 1; d <= daysInMonth; d++) _dayCell(d, lang),
    ];
    while (cells.length % 7 != 0) {
      cells.add(const SizedBox());
    }
    return Column(
      key: key,
      children: [
        for (int row = 0; row < cells.length ~/ 7; row++)
          Row(
            children: [
              for (int col = 0; col < 7; col++)
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 0.92,
                    child: cells[row * 7 + col],
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _dayCell(int d, String lang) {
    final date = DateTime(_year, _month, d);
    final today = _today;
    final isToday = date == today;
    final isFuture = date.isAfter(today);
    final log = (_days != null && d <= _days!.length) ? _days![d - 1] : null;
    final day = log ?? const <String, bool>{};
    final glow = AppTheme.currentActiveGlow;
    final tracked = widget.trackedExtras;

    final prayed = [
      for (final k in PrayerLogService.prayerKeys) day[k] == true,
    ];
    final count = prayed.where((v) => v).length;
    final qiyam = tracked.contains('qiyam') && day['qiyam'] == true;
    final otherKeys = PrayerLogService.keysForGroups(tracked)
        .where((k) => k != 'qiyam');
    final otherDone = otherKeys.any((k) => day[k] == true);

    // Full label: date, prayers, voluntary prayers done
    final parts = <String>[
      if (isToday) t(context, 'today'),
      DateFormat('EEEE d MMMM yyyy', lang).format(date),
      if (!isFuture) tf(context, 'journalDayPrayers', {'n': count}),
      if (!isFuture) ..._doneExtrasLabels(context, day, tracked),
    ];
    final label = westernDigits(parts.join(Directionality.of(context) ==
            TextDirection.rtl
        ? '، '
        : ', '));

    final numberColor = isFuture
        ? AppTheme.currentTextMuted
        : (isToday ? glow : AppTheme.currentTextPrimary);

    return Semantics(
      button: true,
      enabled: !isFuture,
      label: label,
      excludeSemantics: true,
      onTap: isFuture ? null : () => _openDay(date),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isFuture ? null : () => _openDay(date),
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: isToday ? glow.withValues(alpha: 0.10) : null,
            borderRadius: BorderRadius.circular(12),
            border: isToday
                ? Border.all(color: glow.withValues(alpha: 0.4))
                : null,
          ),
          // Scales down rather than overflowing at large text sizes
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 32,
                    height: 32,
                    child: CustomPaint(
                      painter: isFuture
                          ? null
                          : JournalRingPainter(
                              prayed: prayed,
                              done: glow,
                              track: AppTheme.currentTextSecondary
                                  .withValues(alpha: 0.16),
                              rtl: Directionality.of(context) ==
                                  TextDirection.rtl,
                            ),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              westernDigits('$d'),
                              style: TextStyle(
                                color: numberColor,
                                fontSize: 12.5,
                                fontWeight: isToday || count == 5
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  SizedBox(
                    height: 8,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (qiyam)
                          Icon(Icons.nightlight_round, size: 8, color: glow),
                        if (qiyam && otherDone) const SizedBox(width: 3),
                        if (otherDone)
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: glow.withValues(alpha: 0.75),
                            ),
                          ),
                      ],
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

  /// "Qiyam al-layl", "Witr", "Sunnah prayers: 3 of 5"… for the tracked
  /// voluntary prayers done on [day].
  static List<String> _doneExtrasLabels(
      BuildContext context, Map<String, bool> day, Set<String> tracked) {
    final out = <String>[];
    for (final g in PrayerLogService.extraGroups) {
      if (!tracked.contains(g)) continue;
      if (g == 'rawatib') {
        final n =
            PrayerLogService.rawatibKeys.where((k) => day[k] == true).length;
        if (n > 0) out.add(tf(context, 'journalDayRawatib', {'n': n}));
      } else if (day[g] == true) {
        out.add(_extraName(context, g));
      }
    }
    return out;
  }

  Widget _legend(BuildContext context) {
    final glow = AppTheme.currentActiveGlow;
    final tracked = widget.trackedExtras;
    final hasOther = tracked.any((g) => g != 'qiyam');
    final style = TextStyle(color: AppTheme.currentTextSecondary, fontSize: 12);

    Widget item(Widget mark, String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            mark,
            const SizedBox(width: 6),
            Flexible(child: Text(text, style: style)),
          ],
        );

    return ExcludeSemantics(
      // Each day cell already says all of this
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 14,
          runSpacing: 6,
          children: [
            item(
              SizedBox(
                width: 12,
                height: 12,
                child: CustomPaint(
                  painter: JournalRingPainter(
                    prayed: const [true, true, true, false, false],
                    done: glow,
                    track: AppTheme.currentTextSecondary.withValues(alpha: 0.16),
                    strokeWidth: 1.8,
                    rtl: Directionality.of(context) == TextDirection.rtl,
                  ),
                ),
              ),
              t(context, 'journalLegendPrayers'),
            ),
            if (tracked.contains('qiyam'))
              item(Icon(Icons.nightlight_round, size: 11, color: glow),
                  t(context, 'extra_qiyam')),
            if (hasOther)
              item(
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: glow.withValues(alpha: 0.75),
                  ),
                ),
                tracked.contains('qiyam')
                    ? t(context, 'journalLegendOther')
                    : t(context, 'journalNawafil'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _statsPills(BuildContext context, JournalMonthStats stats) {
    // Voluntary prayers appear once there is something to show: never a
    // "Qiyam: 0" line
    final extras = <(String, int)>[
      for (final g in PrayerLogService.extraGroups)
        if (widget.trackedExtras.contains(g))
          (
            _groupName(context, g),
            g == 'rawatib' ? stats.rawatib : (stats.extras[g] ?? 0),
          ),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 6,
        children: [
          journalPill(t(context, 'journalStatPrayers'), stats.prayers),
          for (final (label, n) in extras)
            if (n > 0) journalPill(label, n),
        ],
      ),
    );
  }
}

/// Quiet "Label: n" pill used for journal totals.
Widget journalPill(String label, int count) {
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

/// Five arcs around a day number, one per obligatory prayer (Fajr at the
/// top, then clockwise — counter-clockwise in RTL). Prayed arcs use the
/// accent; the others stay a faint track. A complete day also gets a soft
/// fill.
class JournalRingPainter extends CustomPainter {
  final List<bool> prayed;
  final Color done;
  final Color track;
  final double strokeWidth;
  final bool rtl;

  JournalRingPainter({
    required this.prayed,
    required this.done,
    required this.track,
    this.strokeWidth = 2.6,
    this.rtl = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.min(size.width, size.height) / 2 - strokeWidth / 2;
    final center = size.center(Offset.zero);
    final rect = Rect.fromCircle(center: center, radius: r);
    final n = prayed.length;
    if (n == 0) return;
    if (prayed.every((p) => p)) {
      canvas.drawCircle(
        center,
        r,
        Paint()..color = done.withValues(alpha: 0.14),
      );
    }
    const gap = 0.32; // radians between arcs
    final seg = 2 * math.pi / n;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < n; i++) {
      final dir = rtl ? -1.0 : 1.0;
      final start = -math.pi / 2 + dir * (i * seg + gap / 2);
      paint.color = prayed[i] ? done : track;
      canvas.drawArc(rect, start, dir * (seg - gap), false, paint);
    }
  }

  @override
  bool shouldRepaint(JournalRingPainter old) =>
      old.done != done ||
      old.track != track ||
      old.rtl != rtl ||
      old.strokeWidth != strokeWidth ||
      !_listEquals(old.prayed, prayed);

  static bool _listEquals(List<bool> a, List<bool> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Day page
// ─────────────────────────────────────────────────────────────────────────

/// One day of the journal: the five prayers and the tracked voluntary
/// prayers as check chips. Prayers whose time hasn't come yet (today) and
/// their sunnah can't be checked ahead of time.
class JournalDaySheet extends StatefulWidget {
  final DateTime day;

  const JournalDaySheet({super.key, required this.day});

  static Future<void> show(BuildContext context, DateTime day) {
    return AppSheet.show(
      context,
      builder: (_) => JournalDaySheet(
        day: DateTime(day.year, day.month, day.day),
      ),
    );
  }

  @override
  State<JournalDaySheet> createState() => _JournalDaySheetState();
}

class _JournalDaySheetState extends State<JournalDaySheet> {
  Map<String, bool>? _log;
  Set<String> _tracked = {};
  Set<String> _future = {};

  bool get _isToday {
    final n = DateTime.now();
    return widget.day == DateTime(n.year, n.month, n.day);
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final log = await PrayerLogService.instance.loadDay(widget.day);
    final tracked = await PrayerLogService.instance.loadTrackedExtras();
    final future = _isToday
        ? await PrayerLogService.instance.futurePrayersToday()
        : <String>{};
    if (!mounted) return;
    setState(() {
      _log = log;
      _tracked = tracked;
      _future = future;
    });
  }

  bool _isFutureKey(String key) {
    final prayer = PrayerLogService.rawatibPrayer[key] ?? key;
    return _future.contains(prayer);
  }

  Future<void> _toggle(String key) async {
    final log = _log;
    if (log == null || _isFutureKey(key)) return;
    final value = !(log[key] ?? false);
    HapticFeedback.selectionClick();
    setState(() {
      if (value || PrayerLogService.prayerKeys.contains(key)) {
        log[key] = value;
      } else {
        log.remove(key);
      }
    });
    if (PrayerLogService.prayerKeys.contains(key)) {
      await setJournalPrayer(widget.day, key, value);
    } else {
      await PrayerLogService.instance.setExtraDone(widget.day, key, value);
    }
  }

  Future<void> _chooseExtras() async {
    await JournalExtrasSheet.show(context);
    final tracked = await PrayerLogService.instance.loadTrackedExtras();
    if (mounted) setState(() => _tracked = tracked);
  }

  @override
  Widget build(BuildContext context) {
    final lang = AppLocaleProvider.of(context).locale.languageCode;
    final isArabic = lang == 'ar';
    final log = _log;
    final keys = PrayerLogService.keysForGroups(_tracked);
    final rawatib = keys.where(PrayerLogService.rawatibKeys.contains).toList();
    final nawafil =
        keys.where((k) => !PrayerLogService.rawatibKeys.contains(k)).toList();

    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: AppSheet(
        maxHeightFactor: 0.85,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.event_available_rounded,
              title: westernDigits(
                  DateFormat('EEEE d MMMM yyyy', lang).format(widget.day)),
              subtitle: journalHijriLabel(context, widget.day),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: log == null
                    ? const SizedBox(height: 120)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _section(
                            context,
                            t(context, 'journalFard'),
                            [
                              for (final k in PrayerLogService.prayerKeys)
                                _chip(k, t(context, k), log),
                            ],
                          ),
                          if (rawatib.isNotEmpty)
                            _section(
                              context,
                              t(context, 'extraGroup_rawatib'),
                              [
                                for (final k in rawatib)
                                  _chip(k, _extraName(context, k), log),
                              ],
                            ),
                          if (nawafil.isNotEmpty)
                            _section(
                              context,
                              t(context, 'journalNawafil'),
                              [
                                for (final k in nawafil)
                                  _chip(k, _extraName(context, k), log,
                                      icon: k == 'qiyam'
                                          ? Icons.nightlight_round
                                          : null),
                              ],
                            ),
                          const SizedBox(height: 8),
                          _chooseLink(context),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> chips) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: TextStyle(
                color: AppTheme.currentTextSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ],
      ),
    );
  }

  Widget _chip(String key, String label, Map<String, bool> log,
      {IconData? icon}) {
    return JournalCheckChip(
      key: ValueKey('journalChip_$key'),
      label: label,
      checked: log[key] == true,
      enabled: !_isFutureKey(key),
      icon: icon,
      onTap: () => _toggle(key),
    );
  }

  Widget _chooseLink(BuildContext context) {
    final label = t(context, 'journalExtrasChoose');
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: _chooseExtras,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _chooseExtras,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.tune_rounded,
                    size: 18, color: AppTheme.currentActiveGlow),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    style: TextStyle(
                      color: AppTheme.currentActiveGlow,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A 48dp check chip: soft accent tint and a check when done, a plain
/// outline otherwise, dimmed when it can't be checked yet.
class JournalCheckChip extends StatelessWidget {
  final String label;
  final bool checked;
  final bool enabled;
  final IconData? icon;
  final VoidCallback onTap;

  const JournalCheckChip({
    super.key,
    required this.label,
    required this.checked,
    required this.onTap,
    this.enabled = true,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final glow = AppTheme.currentActiveGlow;
    return Semantics(
      checked: checked,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      onTap: enabled ? onTap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onTap : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.45,
          child: AnimatedContainer(
            duration: _motion(context, AppMotion.fast),
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsetsDirectional.fromSTEB(12, 8, 16, 8),
            decoration: BoxDecoration(
              gradient: checked
                  ? LinearGradient(
                      colors: AppTheme.currentAccentGradient.colors
                          .map((c) => c.withValues(alpha: 0.18))
                          .toList(),
                    )
                  : null,
              color: checked ? null : AppTheme.inactiveBackground,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: checked
                    ? glow.withValues(alpha: 0.6)
                    : AppTheme.inactiveBorder,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  checked
                      ? Icons.check_circle_rounded
                      : (icon ?? Icons.radio_button_unchecked_rounded),
                  size: 20,
                  color: checked ? glow : AppTheme.currentTextMuted,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppTheme.currentTextPrimary,
                      fontSize: 14,
                      fontWeight: checked ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
// What to track
// ─────────────────────────────────────────────────────────────────────────

/// Chooser for the voluntary prayers the journal tracks: one switch per
/// group. Turning one off hides it; what was logged is kept.
class JournalExtrasSheet extends StatefulWidget {
  const JournalExtrasSheet({super.key});

  static Future<void> show(BuildContext context) {
    HapticFeedback.lightImpact();
    return AppSheet.show(
      context,
      builder: (_) => const JournalExtrasSheet(),
    );
  }

  @override
  State<JournalExtrasSheet> createState() => _JournalExtrasSheetState();
}

class _JournalExtrasSheetState extends State<JournalExtrasSheet> {
  Set<String>? _tracked;

  static const Map<String, IconData> _icons = {
    'rawatib': Icons.brightness_5_outlined,
    'duha': Icons.wb_sunny_outlined,
    'qiyam': Icons.nightlight_round,
    'witr': Icons.nights_stay_outlined,
  };

  @override
  void initState() {
    super.initState();
    PrayerLogService.instance.loadTrackedExtras().then((t) {
      if (mounted) setState(() => _tracked = t);
    });
  }

  Future<void> _set(String group, bool on) async {
    HapticFeedback.selectionClick();
    setState(() => on ? _tracked!.add(group) : _tracked!.remove(group));
    await PrayerLogService.instance.setExtraTracked(group, on);
  }

  @override
  Widget build(BuildContext context) {
    final isArabic = AppLocaleProvider.of(context).locale.languageCode == 'ar';
    final tracked = _tracked;
    return Directionality(
      textDirection: isArabic ? TextDirection.rtl : TextDirection.ltr,
      child: AppSheet(
        maxHeightFactor: 0.85,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetHeader(
              icon: Icons.tune_rounded,
              title: t(context, 'journalExtrasTitle'),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                      child: Text(
                        t(context, 'journalExtrasDesc'),
                        style: TextStyle(
                          color: AppTheme.currentTextSecondary,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                    if (tracked != null)
                      // No backdrop blur inside the sheet (see AppSheet)
                      GlassStyle(
                        isBlurLayer: false,
                        isContentLayer: true,
                        child: Column(
                          children: [
                            for (final g in PrayerLogService.extraGroups)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: AppOptionTile.toggle(
                                  key: ValueKey('journalTrack_$g'),
                                  icon: _icons[g]!,
                                  title: _groupName(context, g),
                                  subtitle: t(context, 'extraGroupDesc_$g'),
                                  value: tracked.contains(g),
                                  onChanged: (v) => _set(g, v),
                                ),
                              ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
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

/// Square header button opening [JournalExtrasSheet] (40dp visual,
/// 48dp touch target).
class JournalExtrasButton extends StatelessWidget {
  final VoidCallback onTap;

  const JournalExtrasButton({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = t(context, 'journalExtrasChoose');
    final glow = AppTheme.currentActiveGlow;
    return TapTarget(
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: glow.withValues(alpha: 0.10),
                shape: BoxShape.circle,
                border: Border.all(color: glow.withValues(alpha: 0.35)),
              ),
              child: Icon(Icons.tune_rounded, color: glow, size: 20),
            ),
          ),
        ),
      ),
    );
  }
}
