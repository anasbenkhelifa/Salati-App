import 'prayer_times_api_service.dart';

/// The night (Maghrib → next Fajr) divided for night prayer (Qiyam):
/// the middle of the night and the start of its last third, the time the
/// hadith singles out ("…when the last third of the night remains").
///
/// Computed from absolute instants, so it is correct when the night spans
/// midnight, a DST change, or when the device and the location are in
/// different timezones.
class NightTimes {
  /// UTC instants.
  final DateTime middle;
  final DateTime lastThird;

  const NightTimes({required this.middle, required this.lastThird});

  /// Night from [maghrib] to the following [nextFajr]; null when the
  /// instants are missing or inconsistent (old caches).
  static NightTimes? between(DateTime maghrib, DateTime nextFajr) {
    final night = nextFajr.difference(maghrib);
    if (night <= Duration.zero || night > const Duration(hours: 24)) {
      return null;
    }
    return NightTimes(
      middle: _roundToMinute(maghrib.add(night ~/ 2)),
      lastThird: _roundToMinute(maghrib.add(night * 2 ~/ 3)),
    );
  }

  /// From a day's cached timings (Maghrib and the next day's Fajr).
  static NightTimes? fromTimings(AlAdhanTimings t) {
    final m = t.maghribMs, f = t.nextFajrMs;
    if (m == null || f == null) return null;
    return between(
      DateTime.fromMillisecondsSinceEpoch(m, isUtc: true),
      DateTime.fromMillisecondsSinceEpoch(f, isUtc: true),
    );
  }

  static DateTime _roundToMinute(DateTime t) {
    final ms = t.millisecondsSinceEpoch;
    const minute = 60000;
    return DateTime.fromMillisecondsSinceEpoch(
      ((ms + minute ~/ 2) ~/ minute) * minute,
      isUtc: true,
    );
  }
}
