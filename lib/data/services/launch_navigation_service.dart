import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pages a launcher shortcut (or widget) can ask the app to open.
enum LaunchPage { qibla, times, reliability }

/// Bridges Android launcher shortcuts to in-app navigation: the page asked
/// for at cold start ([initialPage]) and while running ([requests]).
class LaunchNavigationService {
  LaunchNavigationService._();
  static final LaunchNavigationService instance = LaunchNavigationService._();

  static const _channel = MethodChannel('com.example.adhan_app/navigation');
  final _requests = StreamController<LaunchPage>.broadcast();
  bool _listening = false;

  /// Pages requested while the app is already open.
  Stream<LaunchPage> get requests {
    if (!_listening) {
      _listening = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'openPage') {
          final page = parse(call.arguments as String?);
          if (page != null) _requests.add(page);
        }
        return null;
      });
    }
    return _requests.stream;
  }

  /// Page requested by the shortcut that launched the app (once), or null.
  Future<LaunchPage?> initialPage() async {
    try {
      return parse(await _channel.invokeMethod<String>('initialPage'));
    } catch (e) {
      debugPrint('[LaunchNavigationService] initialPage failed: $e');
      return null;
    }
  }

  static LaunchPage? parse(String? value) => switch (value) {
        'qibla' => LaunchPage.qibla,
        'times' => LaunchPage.times,
        'reliability' => LaunchPage.reliability,
        _ => null,
      };
}
