import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:hijri/hijri_calendar.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Hijri date model
class HijriDate {
  final int day;
  final int month;
  final int year;
  final String monthNameAr;
  final String monthNameEn;
  final String weekdayAr;
  final String weekdayEn;

  HijriDate({
    required this.day,
    required this.month,
    required this.year,
    required this.monthNameAr,
    required this.monthNameEn,
    required this.weekdayAr,
    required this.weekdayEn,
  });

  /// Format for display (Arabic) - simple format with RLM marks
  /// Output: "3 رجب 1447" (day month year, readable order)
  String formatArabic() {
    // Use RLM (Right-to-Left Mark) to ensure proper Arabic display
    // The string is: day monthName year (all with western digits)
    return '\u200F$day $monthNameAr $year\u200F';
  }

  /// Format for display (English) - LTR, no special handling needed
  String formatEnglish() => '$day $monthNameEn $year AH';

  /// Factory from UmmahAPI response (legacy support for cache)
  factory HijriDate.fromUmmahApi(Map<String, dynamic> json) {
    final hijri = json['data']?['hijri'] ?? {};
    final gregorian = json['data']?['gregorian'] ?? {};

    return HijriDate(
      day: hijri['day'] ?? 1,
      month: hijri['month'] ?? 1,
      year: hijri['year'] ?? 1446,
      monthNameAr: hijri['month_name_arabic'] ?? '',
      monthNameEn: hijri['month_name'] ?? '',
      weekdayAr: '', 
      weekdayEn: gregorian['day_of_week'] ?? '',
    );
  }

  /// Factory from cached JSON
  factory HijriDate.fromCacheJson(Map<String, dynamic> json) {
    return HijriDate(
      day: json['day'] ?? 1,
      month: json['month'] ?? 1,
      year: json['year'] ?? 1446,
      monthNameAr: json['monthNameAr'] ?? '',
      monthNameEn: json['monthNameEn'] ?? '',
      weekdayAr: json['weekdayAr'] ?? '',
      weekdayEn: json['weekdayEn'] ?? '',
    );
  }

  /// Convert to JSON
  Map<String, dynamic> toJson() => {
    'day': day,
    'month': month,
    'year': year,
    'monthNameAr': monthNameAr,
    'monthNameEn': monthNameEn,
    'weekdayAr': weekdayAr,
    'weekdayEn': weekdayEn,
  };
}

/// Service to fetch Hijri dates natively (offline)
/// Uses package: hijri (replaces UmmahAPI)
class HijriDateService {
  /// Fetch Hijri date natively for a given Gregorian date
  Future<HijriDate?> getHijriDate(DateTime gregorianDate) async {
    // The hijri package keeps its locale in a global; extract the localized
    // strings eagerly per locale and restore whatever was set before, so
    // other HijriCalendar users (e.g. the calendar sheet) aren't affected.
    final previousLanguage = HijriCalendar.language;
    try {
      HijriCalendar.setLocal('ar');
      final hijriAr = HijriCalendar.fromDate(gregorianDate);
      final monthNameAr = hijriAr.getLongMonthName();
      final weekdayAr = hijriAr.getDayName();

      HijriCalendar.setLocal('en');
      final hijriEn = HijriCalendar.fromDate(gregorianDate);
      final monthNameEn = hijriEn.getLongMonthName();
      
      return HijriDate(
        day: hijriEn.hDay,
        month: hijriEn.hMonth,
        year: hijriEn.hYear,
        monthNameAr: monthNameAr,
        monthNameEn: monthNameEn,
        weekdayAr: weekdayAr,
        weekdayEn: DateFormat('EEEE', 'en_US').format(gregorianDate),
      );
    } catch (e) {
      return null;
    } finally {
      HijriCalendar.setLocal(previousLanguage);
    }
  }

  /// Get the currently saved user offset for Hijri date (in days)
  Future<int> getHijriOffset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt('hijri_offset') ?? 0;
    } catch (e) {
      return 0;
    }
  }

  /// Called after the user changes the offset (the prayer-times provider
  /// re-applies it to Hijri-dependent calculation rules).
  static Future<void> Function()? onOffsetChanged;

  /// Save the user offset for Hijri date (in days)
  Future<void> setHijriOffset(int offsetDays) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('hijri_offset', offsetDays);

      // Auto-refresh the multi-day Android cache so live notification updates instantly
      await cacheUpcomingDays();
      await onOffsetChanged?.call();
    } catch (e) {
      debugPrint('[HijriDateService] Error saving offset: $e');
    }
  }

  /// Fetch Hijri date natively for a given Gregorian date, with user offset applied.
  /// This ensures all parts of the app (UI, notifications) share the exact same date.
  Future<HijriDate?> getAdjustedHijriDate(DateTime gregorianDate) async {
    final offsetDays = await getHijriOffset();
    // Mathematically, adjusting the Gregorian input by N days shifts the resulting Hijri date by N days
    // Calendar-day arithmetic (Duration(days:) is 23/25 h across DST)
    final adjustedGregorian = DateTime(gregorianDate.year,
        gregorianDate.month, gregorianDate.day + offsetDays, 12);
    return getHijriDate(adjustedGregorian);
  }

  /// Number of days of Hijri dates to pre-cache for the native Android side
  /// (same window as the multi-day prayer-time cache).
  static const int daysToCacheAhead = 180;

  /// Single-key map {yyyy-MM-dd: {day, month, year, monthNameAr, monthNameEn}}
  /// read natively (live notification title, widget). One write instead of
  /// one pref per day.
  static const String byDateKey = 'hijri_by_date';

  static String _dateKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Cache the next [daysToCacheAhead] days of (offset-adjusted) Hijri dates
  /// for the native side, which has no Hijri calendar of its own.
  Future<void> cacheUpcomingDays() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final offsetDays = await getHijriOffset();

      final byDate = <String, Map<String, dynamic>>{};
      for (int i = -1; i < daysToCacheAhead; i++) {
        final date = DateTime(now.year, now.month, now.day + i, 12);
        final hijriDate = await getHijriDate(
          DateTime(date.year, date.month, date.day + offsetDays, 12),
        );
        if (hijriDate == null) continue;
        byDate[_dateKey(date)] = {
          'day': hijriDate.day,
          'month': hijriDate.month,
          'year': hijriDate.year,
          'monthNameAr': hijriDate.monthNameAr,
          'monthNameEn': hijriDate.monthNameEn,
        };
      }
      await prefs.setString(byDateKey, jsonEncode(byDate));

      // Remove the legacy one-key-per-day entries (superseded by the map)
      for (final key in prefs.getKeys().toList()) {
        if (key.startsWith('hijri_date_')) await prefs.remove(key);
      }

      await prefs.setInt('cached_hijri_updated_at', DateTime.now().millisecondsSinceEpoch);
      debugPrint('[HijriDateService] Cached ${byDate.length} days of Hijri dates');
    } catch (e) {
      debugPrint('[HijriDateService] Error caching upcoming Hijri days: $e');
    }
  }

  /// Keep for legacy API backward compatibility
  Future<void> clearCache() async {}
}
