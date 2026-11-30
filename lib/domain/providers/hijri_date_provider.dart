import 'dart:async';
import 'package:flutter/widgets.dart';
import '../../data/services/hijri_date_service.dart';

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

  /// Load today's Hijri date. Cheap when already loaded for today; reloads
  /// after midnight. Also arms the midnight/resume rollover.
  Future<void> initialize() {
    _ensureRollover();
    final today = _day(now());
    if (_hijriDate != null && _loadedFor == today) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final today = _day(now());
    _isLoading = true;
    _error = null;
    if (_hijriDate == null) notifyListeners();

    try {
      final date = await _service.getAdjustedHijriDate(now());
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

  void _ensureRollover() {
    _lifecycle ??= AppLifecycleListener(onResume: checkForNewDay);
  }

  void _scheduleMidnight() {
    _midnightTimer?.cancel();
    final current = now();
    final next = DateTime(current.year, current.month, current.day + 1, 0, 0, 5);
    _midnightTimer = Timer(next.difference(current), checkForNewDay);
  }

  /// Reload if the calendar day changed since the date was computed.
  void checkForNewDay() {
    final loaded = _loadedFor;
    if (loaded == null || _day(now()) != loaded) {
      initialize();
    } else {
      _scheduleMidnight();
    }
  }

  /// Refresh the Hijri date
  Future<void> refresh() async {
    _loadedFor = null;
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
