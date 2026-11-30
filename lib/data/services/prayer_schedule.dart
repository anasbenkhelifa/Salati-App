import 'prayer_times_api_service.dart';

/// Absolute-instant view of one day's prayers, shared by every consumer
/// (home dashboard, prayer list, live notification, journal, reminders) so
/// "next prayer", countdowns and "has this prayer passed?" are computed the
/// same way everywhere.
///
/// Built from the epoch instants stored in [AlAdhanTimings] when available,
/// which keeps it correct when:
///  * Isha falls after midnight (high latitudes in summer),
///  * the day contains a DST change,
///  * the device timezone differs from the prayer location's timezone.
///
/// Older caches without instants fall back to parsing the HH:mm strings onto
/// [baseDate], rolling a time forward a day whenever it would precede the
/// previous prayer (so an after-midnight Isha still lands after Maghrib).
class PrayerSchedule {
  /// Fajr, Dhuhr, Asr, Maghrib, Isha — strictly increasing instants
  /// (device-local [DateTime]s).
  final List<DateTime> times;

  /// Sunrise instant, when known.
  final DateTime? sunrise;

  /// The following day's Fajr (exact when instants are available, otherwise
  /// today's Fajr + 24h).
  final DateTime nextFajr;

  /// The previous day's five prayers, when known. At high latitudes the
  /// previous day's Isha can fall AFTER midnight, i.e. still be upcoming
  /// early in the morning — it must win over today's Fajr.
  final List<DateTime>? previousDay;

  const PrayerSchedule._(this.times, this.sunrise, this.nextFajr,
      [this.previousDay]);

  static const int fajr = 0, dhuhr = 1, asr = 2, maghrib = 3, isha = 4;

  /// Returns null when the timings can't be interpreted (corrupt cache).
  static PrayerSchedule? fromTimings(
    AlAdhanTimings t, {
    DateTime? baseDate,
    AlAdhanTimings? previousDay,
  }) {
    final s = _fromTimings(t, baseDate: baseDate);
    if (s == null || previousDay == null || !previousDay.hasInstants) return s;
    DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
    final prev = [
      at(previousDay.fajrMs!),
      at(previousDay.dhuhrMs!),
      at(previousDay.asrMs!),
      at(previousDay.maghribMs!),
      at(previousDay.ishaMs!),
    ];
    // Only meaningful if it really precedes this day's prayers
    if (!prev.last.isBefore(s.times.first)) return s;
    return PrayerSchedule._(s.times, s.sunrise, s.nextFajr, prev);
  }

  static PrayerSchedule? _fromTimings(AlAdhanTimings t, {DateTime? baseDate}) {
    if (t.hasInstants) {
      DateTime at(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
      final times = [
        at(t.fajrMs!),
        at(t.dhuhrMs!),
        at(t.asrMs!),
        at(t.maghribMs!),
        at(t.ishaMs!),
      ];
      final fajr = times.first;
      return PrayerSchedule._(
        times,
        t.sunriseMs != null ? at(t.sunriseMs!) : null,
        t.nextFajrMs != null
            ? at(t.nextFajrMs!)
            : fajr.add(const Duration(days: 1)),
      );
    }

    // Legacy path: HH:mm strings only.
    final base = baseDate ?? DateTime.now();
    final day = DateTime(base.year, base.month, base.day);
    final parsed = <DateTime>[];
    DateTime? previous;
    for (final s in [t.fajr, t.dhuhr, t.asr, t.maghrib, t.isha]) {
      final hm = parseHourMinute(s);
      if (hm == null) return null;
      var dt = DateTime(day.year, day.month, day.day, hm.$1, hm.$2);
      if (previous != null && !dt.isAfter(previous)) {
        dt = DateTime(dt.year, dt.month, dt.day + 1, hm.$1, hm.$2);
      }
      parsed.add(dt);
      previous = dt;
    }
    final sr = parseHourMinute(t.sunrise);
    final fajr = parsed.first;
    return PrayerSchedule._(
      parsed,
      sr == null ? null : DateTime(day.year, day.month, day.day, sr.$1, sr.$2),
      DateTime(fajr.year, fajr.month, fajr.day + 1, fajr.hour, fajr.minute),
    );
  }

  /// Parse "HH:mm" (optionally followed by " (TZ)" or seconds). Null if invalid.
  static (int, int)? parseHourMinute(String s) {
    final parts = s.trim().split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0].trim());
    final m = int.tryParse(parts[1].trim().split(' ').first);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return (h, m);
  }

  /// This schedule moved forward by whole days so that [now] falls before
  /// [nextFajr]. Used when the cached day is stale (e.g. the midnight refresh
  /// hasn't run yet) — times drift ~1–2 min/day, which is acceptable for a
  /// stop-gap until the fresh calculation lands.
  PrayerSchedule _alignedTo(DateTime now) {
    if (now.isBefore(nextFajr)) return this;
    var days = now.difference(nextFajr).inDays + 1;
    if (days < 1) days = 1;
    DateTime shift(DateTime d) =>
        DateTime(d.year, d.month, d.day + days, d.hour, d.minute, d.second);
    return PrayerSchedule._(
      times.map(shift).toList(),
      sunrise == null ? null : shift(sunrise!),
      shift(nextFajr),
      previousDay?.map(shift).toList(),
    );
  }

  /// Next upcoming prayer at [now]: its index (0..4) and instant. After Isha
  /// this is the following day's Fajr (index 0).
  ({int index, DateTime time}) next(DateTime now) {
    final s = _alignedTo(now);
    final prev = s.previousDay;
    if (prev != null) {
      for (var i = 0; i < prev.length; i++) {
        if (prev[i].isAfter(now)) return (index: i, time: prev[i]);
      }
    }
    for (var i = 0; i < s.times.length; i++) {
      if (s.times[i].isAfter(now)) return (index: i, time: s.times[i]);
    }
    return (index: fajr, time: s.nextFajr);
  }

  /// Most recent prayer at or before [now]: its index and instant. Before
  /// today's Fajr this is the previous day's Isha (approximated as today's
  /// Isha − 24h).
  ({int index, DateTime time}) previous(DateTime now) {
    final s = _alignedTo(now);
    for (var i = s.times.length - 1; i >= 0; i--) {
      if (!s.times[i].isAfter(now)) return (index: i, time: s.times[i]);
    }
    final prev = s.previousDay;
    if (prev != null) {
      for (var i = prev.length - 1; i >= 0; i--) {
        if (!prev[i].isAfter(now)) return (index: i, time: prev[i]);
      }
    }
    final last = s.times[isha];
    return (
      index: isha,
      time: DateTime(last.year, last.month, last.day - 1, last.hour,
          last.minute, last.second),
    );
  }

  /// Fraction (0..1) of the interval previous→next prayer that has elapsed.
  double progress(DateTime now) {
    final prev = previous(now).time;
    final nxt = next(now).time;
    final total = nxt.difference(prev).inSeconds;
    if (total <= 0) return 0;
    return (now.difference(prev).inSeconds / total).clamp(0.0, 1.0);
  }

  /// Whether prayer [index] of the schedule's own day has started.
  bool hasPassed(int index, DateTime now) => !now.isBefore(times[index]);
}
