import 'package:flutter/widgets.dart';
import '../../data/services/prayer_schedule.dart';
import 'strings.dart';
import 'western_digits.dart';

/// Formats a clock time for display, honouring the device's 12/24-hour
/// preference ([MediaQuery.alwaysUse24HourFormatOf]).
///
/// Pass either a [time] or an `"HH:mm"` string ([hhmm], e.g. a prayer time
/// already expressed in the location's wall clock). 24h → `"05:07"`;
/// 12h → `"5:07 AM"` (Arabic: `"5:07 ص"`). Digits are always Western.
/// Returns `"--:--"` when nothing parseable is given.
String formatPrayerClock(BuildContext context, {DateTime? time, String? hhmm}) {
  int? hour;
  int? minute;
  if (time != null) {
    hour = time.hour;
    minute = time.minute;
  } else if (hhmm != null) {
    final parsed = PrayerSchedule.parseHourMinute(westernDigits(hhmm));
    if (parsed != null) {
      hour = parsed.$1;
      minute = parsed.$2;
    }
  }
  if (hour == null || minute == null) return '--:--';

  final mm = minute.toString().padLeft(2, '0');
  if (MediaQuery.alwaysUse24HourFormatOf(context)) {
    return westernDigits('${hour.toString().padLeft(2, '0')}:$mm');
  }
  final (clock, period) = splitTwelveHour(context, hour, minute);
  return westernDigits('$clock $period');
}

/// 12-hour clock pieces for layouts that style the period separately:
/// (`"5:07"`, `"AM"`) — or (`"5:07"`, `"ص"`) in Arabic.
(String, String) splitTwelveHour(BuildContext context, int hour, int minute) {
  final h12 = hour % 12 == 0 ? 12 : hour % 12;
  final period = t(context, hour < 12 ? 'am' : 'pm');
  return (
    westernDigits('$h12:${minute.toString().padLeft(2, '0')}'),
    period,
  );
}
