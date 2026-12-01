import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/services/adhan_alarm_service.dart';
import '../../data/services/hijri_date_service.dart';
import '../../data/services/prayer_schedule.dart';
import 'prayer_times_api_provider.dart';

/// Today's Hijri date, shared by every screen ([instance]).
///
/// Rolls over by itself: a timer fires just after local midnight, and the
/// date is re-checked whenever the app returns to the foreground (timers
/// don't run while the process is frozen), so Home, Prayer Times and the
/// Ramadan/Eid background tint never show yesterday's date.
class HijriDateProvider extends ChangeNotifier {
  final HijriDateService _service = HijriDateService();

  static final HijriDateProvider instance = HijriDateProvider._internal();

  /// Returns the shared [instance].
  factory HijriDateProvider() => instance;

  HijriDateProvider._internal();

  HijriDate? _hijriDate;
  bool _isLoading = false;
  String? _error;
  int _offset = 0;

  /// Gregorian day the current [_hijriDate] was computed for.
  DateTime? _loadedFor;
  Future<void>? _loading;
  Timer? _midnightTimer;
  AppLifecycleListener? _lifecycle;

  /// Clock source; replaceable in tests.
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  HijriDate? get hijriDate => _hijriDate;

  /// Today's Hijri date with the day changing at MIDNIGHT, whatever the
  /// Maghrib setting. "Tonight" events (Laylat al-Qadr on the 26th → the
  /// 27th night) are defined against this date.
  HijriDate? get calendarDayHijriDate => _calendarDayDate ?? _hijriDate;
  HijriDate? _calendarDayDate;

  /// Gregorian day [_calendarDayDate] was computed for. With the Maghrib day
  /// change on, the shown date and this one change at different moments
  /// (Maghrib vs midnight), so each is tracked separately.
  DateTime? _calendarLoadedFor;
  bool get isLoading => _isLoading;
  String? get error => _error;
  int get offset => _offset;

  /// Formatted date for Arabic
  String get arabicDate => _hijriDate?.formatArabic() ?? '—';

  /// Formatted date for English
  String get englishDate => _hijriDate?.formatEnglish() ?? '—';

  /// Get formatted date based on language
  String getFormattedDate(bool isArabic) {
    if (_hijriDate == null) return '—';
    return isArabic ? _hijriDate!.formatArabic() : _hijriDate!.formatEnglish();
  }

  /// Get weekday based on language
  String getWeekday(bool isArabic) {
    if (_hijriDate == null) return '';
    return isArabic ? _hijriDate!.weekdayAr : _hijriDate!.weekdayEn;
  }

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Pref: the Islamic day begins at Maghrib, so (when enabled) the Hijri
  /// date advances at today's Maghrib instead of at midnight. Read natively
  /// too (live notification title, widget).
  static const String maghribRolloverKey = 'hijri_maghrib_rollover';
  bool _maghribRollover = false;
  bool get maghribRollover => _maghribRollover;

  /// Today's Maghrib instant (null if prayer times aren't loaded).
  DateTime? _todayMaghrib(DateTime n) {
    final schedule = PrayerTimesApiProvider.instance.schedule;
    if (schedule == null) return null;
    final m = schedule.times[PrayerSchedule.maghrib];
    return _day(m) == _day(n) ? m : null;
  }

  /// The Gregorian day whose Hijri date is shown now (the next day after
  /// Maghrib when the Maghrib day change is on). Calendar sheets use it so
  /// they agree with the date on Home.
  DateTime get effectiveToday => _effectiveDay(now());

  /// The Gregorian day whose Hijri date should be shown at [n].
  DateTime _effectiveDay(DateTime n) {
    if (_maghribRollover) {
      final m = _todayMaghrib(n);
      if (m != null && !n.isBefore(m)) {
        return DateTime(n.year, n.month, n.day + 1);
      }
    }
    return _day(n);
  }

  /// Enable/disable the Maghrib day change and reload.
  Future<void> setMaghribRollover(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(maghribRolloverKey, enabled);
    _maghribRollover = enabled;
    await refresh();
    // Widget, live-notification title and the Direct Boot mirror read the
    // pref natively: re-sync them now rather than at the next alarm.
    await AdhanAlarmService.scheduleAllAlarms();
  }

  /// Load today's Hijri date. Cheap when already loaded for today; reloads
  /// after midnight. Also arms the midnight/resume rollover.
  Future<void> initialize() {
    _ensureRollover();
    final today = _effectiveDay(now());
    if (_hijriDate != null &&
        _loadedFor == today &&
        _calendarLoadedFor == _day(now())) {
      return Future.value();
    }
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _maghribRollover = prefs.getBool(maghribRolloverKey) ?? false;
    } catch (_) {}
    final today = _effectiveDay(now());
    _isLoading = true;
    _error = null;
    if (_hijriDate == null) notifyListeners();

    try {
      final date = await _service.getAdjustedHijriDate(today);
      final midnightDay = _day(now());
      _calendarDayDate = midnightDay == today
          ? date
          : await _service.getAdjustedHijriDate(midnightDay);
      _calendarLoadedFor = midnightDay;
      _offset = await _service.getHijriOffset();
      if (date != null) {
        _hijriDate = date;
        _loadedFor = today;
      } else {
        _error = 'Could not fetch Hijri date';
      }
    } catch (e) {
      _error = e.toString();
      debugPrint('[HijriDateProvider] Error: $e');
    }

    _isLoading = false;
    _scheduleMidnight();
    notifyListeners();
  }

  bool _listeningToSchedule = false;

  void _ensureRollover() {
    _lifecycle ??= AppLifecycleListener(onResume: checkForNewDay);
    // Today's Maghrib is only known once the prayer schedule for today is
    // loaded, which can happen after this date was computed (resume after
    // midnight): re-check whenever the schedule changes.
    if (!_listeningToSchedule) {
      _listeningToSchedule = true;
      PrayerTimesApiProvider.instance.addListener(_onScheduleChanged);
    }
  }

  DateTime? _scheduleMaghrib;

  void _onScheduleChanged() {
    if (!_maghribRollover) return;
    final m = PrayerTimesApiProvider.instance.schedule
        ?.times[PrayerSchedule.maghrib];
    if (m == _scheduleMaghrib) return; // unrelated change
    _scheduleMaghrib = m;
    checkForNewDay();
  }

  /// Next moment the shown date can change: midnight, or today's Maghrib
  /// when the Maghrib day change is enabled.
  void _scheduleMidnight() {
    _midnightTimer?.cancel();
    final current = now();
    var next = DateTime(current.year, current.month, current.day + 1, 0, 0, 5);
    final maghrib = _maghribRollover ? _todayMaghrib(current) : null;
    if (maghrib != null && maghrib.isAfter(current) && maghrib.isBefore(next)) {
      next = maghrib.add(const Duration(seconds: 2));
    }
    _midnightTimer = Timer(next.difference(current), checkForNewDay);
  }

  /// Reload if the calendar day changed since the date was computed.
  void checkForNewDay() {
    final loaded = _loadedFor;
    if (loaded == null ||
        _effectiveDay(now()) != loaded ||
        _calendarLoadedFor != _day(now())) {
      initialize();
    } else {
      _scheduleMidnight();
    }
  }

  /// Refresh the Hijri date
  Future<void> refresh() async {
    _loadedFor = null;
    _calendarLoadedFor = null;
    await initialize();
  }

  /// Change the manual offset natively and rebuild UI
  Future<void> setOffset(int newOffset) async {
    _offset = newOffset;
    await _service.setHijriOffset(newOffset);
    await refresh();
  }

  /// Reset all state (tests only).
  @visibleForTesting
  void resetForTesting() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
    _hijriDate = null;
    _loadedFor = null;
    _loading = null;
    _error = null;
    now = DateTime.now;
  }

  @override
  void dispose() {
    // Shared for the app's lifetime — never actually disposed.
    _midnightTimer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}
