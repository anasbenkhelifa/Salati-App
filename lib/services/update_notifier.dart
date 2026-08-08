import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_service.dart';

/// Posts a notification when a new version is available and remembers the tap
/// so the app can jump straight into the download on launch.
///
/// The in-app check only runs behind the tour/battery/rating chain on a
/// foreground launch, so a user who rarely reopens the app never learned an
/// update existed. This surfaces it in the shade instead.
class UpdateNotifier {
  static const String channelId = 'app_update';
  static const String _channelName = 'App updates';
  static const String _channelDescription =
      'Tells you when a new version of Salati is available';
  static const int notificationId = 4001;

  /// Payload marking the update notification, read back on tap.
  static const String payload = 'open_update';

  /// Latest version we have already notified about — so the same update
  /// doesn't re-notify on every launch.
  static const String _keyNotifiedVersion = 'update_notified_version';

  /// Set when the user taps the notification; consumed once by the UI.
  static bool _launchedFromUpdateTap = false;

  static bool consumeLaunchedFromUpdateTap() {
    final v = _launchedFromUpdateTap;
    _launchedFromUpdateTap = false;
    return v;
  }

  static void markLaunchedFromUpdateTap() {
    _launchedFromUpdateTap = true;
  }

  /// Handles a notification tap. Returns true when it was ours.
  static bool handleNotificationResponse(NotificationResponse response) {
    if (response.payload != payload) return false;
    markLaunchedFromUpdateTap();
    return true;
  }

  final FlutterLocalNotificationsPlugin _plugin;

  UpdateNotifier(this._plugin);

  /// Checks for an update and posts a notification if there is a new one.
  ///
  /// Safe to call on every launch: it only notifies once per version, and a
  /// forced update always re-notifies since that one must not be missed.
  Future<UpdateInfo> checkAndNotify({required String languageCode}) async {
    final info = await UpdateService.checkForUpdate();
    if (!info.available) return info;

    final latest = UpdateService.latestVersion();
    if (latest.isEmpty) return info;

    try {
      final prefs = await SharedPreferences.getInstance();
      final alreadyNotified = prefs.getString(_keyNotifiedVersion);
      if (!info.forced && alreadyNotified == latest) {
        debugPrint('[UpdateNotifier] Already notified about $latest');
        return info;
      }

      await _show(latest, languageCode);
      await prefs.setString(_keyNotifiedVersion, latest);
    } catch (e) {
      debugPrint('[UpdateNotifier] Failed to notify: $e');
    }
    return info;
  }

  /// Removes the notification once the update has been dealt with.
  Future<void> cancel() async {
    try {
      await _plugin.cancel(notificationId);
    } catch (_) {}
  }

  Future<void> _show(String version, String languageCode) async {
    final (title, body) = switch (languageCode) {
      'ar' => (
          'تحديث جديد لتطبيق صلاتي ($version)',
          'اضغط هنا لتثبيت التحديث',
        ),
      'fr' => (
          'Nouvelle version de Salati ($version)',
          'Appuyez ici pour installer la mise à jour',
        ),
      _ => (
          'Salati update available ($version)',
          'Tap here to install the update',
        ),
    };

    const androidDetails = AndroidNotificationDetails(
      channelId,
      _channelName,
      channelDescription: _channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      autoCancel: true,
      icon: '@mipmap/ic_launcher',
    );

    await _plugin.show(
      notificationId,
      title,
      body,
      const NotificationDetails(
        android: androidDetails,
        iOS: DarwinNotificationDetails(),
      ),
      payload: payload,
    );
    debugPrint('[UpdateNotifier] Notified about $version');
  }
}
