import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/services/foreground_service_bridge.dart';
import '../../data/services/hijri_date_service.dart';

/// Applies the user's live-notification mode to the native countdown service.
///
/// The countdown itself is computed and drawn natively
/// (AdhanForegroundService + LiveNotification.kt) from the shared prayer
/// cache, using a system chronometer — so it keeps working while the app is
/// closed, without a Dart timer re-posting it every second. This class only
/// tells the native side when the mode, language, location or cache changed.
///
/// Modes (`live_notification_mode` pref, read natively too):
///   0 = Off, 1 = Always, 2 = Dynamic (shown around prayer times only).
class LiveNotificationProvider extends ChangeNotifier {
  static const String modeKey = 'live_notification_mode';

  int _mode = 1;
  bool _isRunning = false;
  bool _applying = false;

  int get mode => _mode;
  bool get isRunning => _isRunning;

  /// Start (or re-apply) the live notification according to the saved mode.
  /// Parameters are kept for call-site compatibility; the native service
  /// reads location/language from the shared cache itself.
  Future<void> start({
    String locationName = '',
    bool isArabic = false,
    double latitude = 0,
    double longitude = 0,
  }) =>
      _apply();

  /// Re-read the mode (after the user changed it in Controls) and apply it.
  Future<void> refreshMode() => _apply();

  bool _reapply = false;

  Future<void> _apply() async {
    // Serialize: a mode change during an in-flight apply must not be lost.
    if (_applying) {
      _reapply = true;
      return;
    }
    _applying = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _mode = prefs.getInt(modeKey) ?? 1;

      // Keep the native Hijri title cache warm
      try {
        await HijriDateService().cacheUpcomingDays();
      } catch (e) {
        debugPrint('[LiveNotificationProvider] Hijri cache refresh failed: $e');
      }

      if (_mode == 0) {
        await ForegroundServiceBridge.stopService();
        _isRunning = false;
      } else {
        // Native decides visibility (Dynamic mode shows only near prayers)
        await ForegroundServiceBridge.startService(title: '', body: '');
        _isRunning = true;
      }
      notifyListeners();
    } finally {
      _applying = false;
      if (_reapply) {
        _reapply = false;
        await _apply();
      }
    }
  }

  /// Language changed: the native side re-reads `app_language`.
  void updateLanguage(bool isArabic) {
    if (_mode != 0) ForegroundServiceBridge.refreshNotification();
  }

  /// Location/cache changed: the native side re-reads the cache.
  Future<void> updateLocation({
    required String locationName,
    required double latitude,
    required double longitude,
  }) async {
    if (_mode != 0) await ForegroundServiceBridge.refreshNotification();
  }

  /// Kept for lifecycle call sites; there is no Dart timer any more.
  void pauseTimer() {}

  /// App resumed: make sure the native content is current.
  void resumeTimer() {
    if (_mode != 0) ForegroundServiceBridge.refreshNotification();
  }

  /// Stop the live notification (does not change the saved mode).
  Future<void> stop() async {
    await ForegroundServiceBridge.stopService();
    _isRunning = false;
  }
}
