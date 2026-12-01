import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'prayer_schedule.dart';
import 'prayer_times_api_service.dart';

/// Local prayer journal: which prayers were marked as prayed, per day.
/// Stored as 'prayer_log_yyyy-MM-dd' → {"fajr":true,...}. Fully offline,
/// deliberately quiet — no notifications, no penalties.
///
/// The same per-day record can also hold voluntary prayers ([extraKeys]:
/// the confirmed sunnah prayers, Duha, Qiyam al-layl, Witr). They are
/// optional keys — present (true) only once done — so records written
/// before they existed load unchanged, and every count, streak and
/// "missed" rule below looks at the five obligatory [prayerKeys] only.
class PrayerLogService {
  PrayerLogService._();
  static final PrayerLogService instance = PrayerLogService._();

  static const List<String> prayerKeys = [
    'fajr', 'dhuhr', 'asr', 'maghrib', 'isha',
  ];

  /// The confirmed sunnah prayers (rawatib), in the day's order. Tracked
  /// one by one, switched on and off together as the 'rawatib' group.
  static const List<String> rawatibKeys = [
    'sunnah_fajr',
    'sunnah_dhuhr_before',
    'sunnah_dhuhr_after',
    'sunnah_maghrib',
    'sunnah_isha',
  ];

  /// The obligatory prayer each sunnah belongs to (for "not yet" today).
  static const Map<String, String> rawatibPrayer = {
    'sunnah_fajr': 'fajr',
    'sunnah_dhuhr_before': 'dhuhr',
    'sunnah_dhuhr_after': 'dhuhr',
    'sunnah_maghrib': 'maghrib',
    'sunnah_isha': 'isha',
  };

  /// Every voluntary key a day record may hold, in display order.
  static const List<String> extraKeys = [
    ...rawatibKeys, 'duha', 'qiyam', 'witr',
  ];

  /// What the user can choose to track (the rawatib come as one group).
  static const List<String> extraGroups = ['rawatib', 'duha', 'qiyam', 'witr'];

  /// Tracked until the user chooses otherwise: the night prayers. Qiyam is
  /// what people most want to keep an eye on and Witr goes with it; the
  /// five rawatib (five more checks a day) and Duha are opt-in, so the
  /// journal stays as light as before for anyone who doesn't want them.
  static const Set<String> defaultTrackedExtras = {'qiyam', 'witr'};

  static const String trackedExtrasPref = 'journal_tracked_extras';

  /// Day-record keys of the tracked [groups], in display order.
  static List<String> keysForGroups(Set<String> groups) => [
        if (groups.contains('rawatib')) ...rawatibKeys,
        for (final g in const ['duha', 'qiyam', 'witr'])
          if (groups.contains(g)) g,
      ];

  /// The voluntary-prayer groups the user tracks.
  Future<Set<String>> loadTrackedExtras() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(trackedExtrasPref);
    if (saved == null) return {...defaultTrackedExtras};
    return saved.where(extraGroups.contains).toSet();
  }

  Future<void> setExtraTracked(String group, bool tracked) async {
    assert(extraGroups.contains(group));
    final groups = await loadTrackedExtras();
    tracked ? groups.add(group) : groups.remove(group);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      trackedExtrasPref,
      [for (final g in extraGroups) if (groups.contains(g)) g],
    );
  }

  String _keyFor(DateTime day) =>
      'prayer_log_${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  Future<Map<String, bool>> loadDay(DateTime day) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_keyFor(day));
    if (raw == null) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return {for (final e in map.entries) e.key: e.value == true};
    } catch (e) {
      debugPrint('[PrayerLogService] Corrupt day entry: $e');
      return {};
    }
  }

  Future<void> setPrayed(DateTime day, String prayerKey, bool prayed) async {
    final prefs = await SharedPreferences.getInstance();
    final current = await loadDay(day);
    current[prayerKey] = prayed;
    await prefs.setString(_keyFor(day), jsonEncode(current));
  }

  /// Marks a voluntary prayer ([extraKeys]) done or not. Undone removes the
  /// key: a voluntary prayer is never "missed", it simply wasn't logged.
  Future<void> setExtraDone(DateTime day, String extraKey, bool done) async {
    assert(extraKeys.contains(extraKey));
    final prefs = await SharedPreferences.getInstance();
    final current = await loadDay(day);
    if (done) {
      current[extraKey] = true;
    } else {
      current.remove(extraKey);
    }
    if (current.isEmpty) {
      await prefs.remove(_keyFor(day));
    } else {
      await prefs.setString(_keyFor(day), jsonEncode(current));
    }
  }

  /// Every day of [month] in [year], day 1 first.
  Future<List<Map<String, bool>>> loadMonth(int year, int month) async {
    final days = DateTime(year, month + 1, 0).day;
    return [
      for (int d = 1; d <= days; d++) await loadDay(DateTime(year, month, d)),
    ];
  }

  /// Obligatory prayers marked prayed in one day record (extras ignored).
  static int prayedCount(Map<String, bool> day) =>
      prayerKeys.where((k) => day[k] == true).length;

  /// Totals for a list of day records (e.g. [loadMonth]).
  static JournalMonthStats summarize(List<Map<String, bool>> days) {
    var prayers = 0;
    var completeDays = 0;
    final extras = {for (final k in extraKeys) k: 0};
    for (final day in days) {
      prayers += prayedCount(day);
      if (isDayComplete(day)) completeDays++;
      for (final k in extraKeys) {
        if (day[k] == true) extras[k] = extras[k]! + 1;
      }
    }
    return JournalMonthStats(
      prayers: prayers,
      completeDays: completeDays,
      extras: extras,
    );
  }

  /// Last [days] days, oldest first (last element = today).
  Future<List<Map<String, bool>>> loadLastDays(int days) async {
    final now = DateTime.now();
    final result = <Map<String, bool>>[];
    for (int i = days - 1; i >= 0; i--) {
      result.add(await loadDay(DateTime(now.year, now.month, now.day - i)));
    }
    return result;
  }

  static bool isDayComplete(Map<String, bool> day) =>
      prayerKeys.every((k) => day[k] == true);

  /// Mark unanswered prayers as missed (explicit false) once their window
  /// closed: for past days every unmarked prayer, for today every prayer
  /// whose NEXT prayer has already arrived. Days before the journal first
  /// existed stay untouched. The user can still flip any value later.
  Future<void> reconcile() async {
    final prefs = await SharedPreferences.getInstance();
    if (!(prefs.getBool('prayer_journal_enabled') ?? true)) return;

    final now = DateTime.now();
    String dateKey(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    // First-use marker: never back-fill "missed" onto days before the
    // journal existed
    var since = prefs.getString('prayer_journal_since');
    if (since == null) {
      since = dateKey(now);
      await prefs.setString('prayer_journal_since', since);
    }

    // Past 7 days: unmarked → missed
    for (int i = 1; i <= 7; i++) {
      final day = DateTime(now.year, now.month, now.day - i);
      if (dateKey(day).compareTo(since) < 0) break;
      final log = await loadDay(day);
      var changed = false;
      for (final key in prayerKeys) {
        if (!log.containsKey(key)) {
          log[key] = false;
          changed = true;
        }
      }
      if (changed) {
        await prefs.setString(_keyFor(day), jsonEncode(log));
      }
    }

    // Today: a prayer becomes missed once the NEXT prayer's time arrives
    final raw = prefs.getString('cached_prayer_times_by_date');
    if (raw == null) return;
    Map<String, dynamic> byDate;
    try {
      byDate = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final schedule = _scheduleFor(byDate[dateKey(now)], now);
    if (schedule == null) return;

    final log = await loadDay(now);
    var changed = false;
    for (int i = 0; i < prayerKeys.length - 1; i++) {
      if (log.containsKey(prayerKeys[i])) continue;
      final nextTime = schedule.times[i + 1];
      if (now.isAfter(nextTime)) {
        log[prayerKeys[i]] = false;
        changed = true;
      }
    }
    if (changed) {
      await prefs.setString(_keyFor(now), jsonEncode(log));
    }
  }

  /// Prayer keys whose adhan has NOT yet sounded today — these can't be
  /// marked as prayed ahead of time.
  Future<Set<String>> futurePrayersToday() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now();
    final dateKey =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final raw = prefs.getString('cached_prayer_times_by_date');
    if (raw == null) return {};
    Map<String, dynamic> byDate;
    try {
      byDate = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
    final schedule = _scheduleFor(byDate[dateKey], now);
    if (schedule == null) return {};

    final future = <String>{};
    for (int i = 0; i < prayerKeys.length; i++) {
      if (now.isBefore(schedule.times[i])) future.add(prayerKeys[i]);
    }
    return future;
  }

  /// Instant-based schedule for one cached day (handles Isha after midnight
  /// and DST via the stored epoch instants).
  static PrayerSchedule? _scheduleFor(Object? entry, DateTime day) {
    if (entry is! Map) return null;
    try {
      return PrayerSchedule.fromTimings(
        AlAdhanTimings.fromJson(Map<String, dynamic>.from(entry)),
        baseDate: day,
      );
    } catch (_) {
      return null;
    }
  }

  /// Number of prayers marked prayed between [from] and today inclusive.
  Future<int> countPrayedSince(DateTime from) async {
    final now = DateTime.now();
    var day = DateTime(from.year, from.month, from.day);
    final end = DateTime(now.year, now.month, now.day);
    int total = 0;
    while (!day.isAfter(end)) {
      // Obligatory prayers only: voluntary ones have their own totals
      total += prayedCount(await loadDay(day));
      day = DateTime(day.year, day.month, day.day + 1);
    }
    return total;
  }

  /// Consecutive fully-prayed days ending today (today itself doesn't have
  /// to be complete yet — an in-progress day never breaks the streak).
  Future<int> currentStreak() async {
    final now = DateTime.now();
    int streak = 0;
    // Today counts only when complete
    if (isDayComplete(await loadDay(now))) streak++;
    for (int i = 1; i <= 365; i++) {
      final day = await loadDay(DateTime(now.year, now.month, now.day - i));
      if (isDayComplete(day)) {
        streak++;
      } else {
        break;
      }
    }
    return streak;
  }
}

/// Quiet totals for a stretch of journal days.
@immutable
class JournalMonthStats {
  const JournalMonthStats({
    required this.prayers,
    required this.completeDays,
    required this.extras,
  });

  /// Obligatory prayers marked prayed.
  final int prayers;

  /// Days with all five obligatory prayers prayed.
  final int completeDays;

  /// Days each voluntary key ([PrayerLogService.extraKeys]) was done.
  final Map<String, int> extras;

  /// Sunnah (rawatib) prayers done, all five kinds together.
  int get rawatib =>
      PrayerLogService.rawatibKeys.fold(0, (sum, k) => sum + (extras[k] ?? 0));
}
