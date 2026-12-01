import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';

class RatingService {
  // Singleton instance
  static final RatingService _instance = RatingService._internal();
  static RatingService get instance => _instance;

  RatingService._internal();

  // Resolved lazily: constructing this service must not throw when Firebase
  // failed to initialize (the submit call reports the failure instead).
  FirebaseFirestore get _firestore => FirebaseFirestore.instance;
  FirebaseAnalytics get _analytics => FirebaseAnalytics.instance;

  /// Submits the rating and comment to Cloud Firestore and logs to Analytics.
  Future<void> submitRating({
    required int stars,
    required String comment,
  }) async {
    try {
      // Gather App Version
      String appVersion = 'unknown';
      try {
        final packageInfo = await PackageInfo.fromPlatform();
        appVersion = '${packageInfo.version}+${packageInfo.buildNumber}';
      } catch (e) {
        debugPrint('[RatingService] Failed to get PackageInfo: $e');
      }

      // Gather Device Model
      String deviceModel = 'unknown';
      try {
        final deviceInfo = DeviceInfoPlugin();
        if (Platform.isAndroid) {
          final androidInfo = await deviceInfo.androidInfo;
          deviceModel = '${androidInfo.manufacturer} ${androidInfo.model}';
        } else if (Platform.isIOS) {
          final iosInfo = await deviceInfo.iosInfo;
          deviceModel = iosInfo.utsname.machine;
        }
      } catch (e) {
        debugPrint('[RatingService] Failed to get DeviceInfo: $e');
      }

      final platformName = Platform.isAndroid ? 'android' : (Platform.isIOS ? 'ios' : 'other');

      // Save to Firestore (with timeout to prevent infinite hang)
      // Field limits mirror firestore.rules (anything larger is rejected)
      String clip(String s, int max) => s.length <= max ? s : s.substring(0, max);
      await _firestore.collection('ratings').add({
        'stars': stars.clamp(1, 5),
        'comment': clip(comment.trim(), 500),
        'timestamp': FieldValue.serverTimestamp(),
        'platform': clip(platformName, 16),
        'appVersion': clip(appVersion, 32),
        'deviceModel': clip(deviceModel, 80),
      }).timeout(const Duration(seconds: 10));

      // Log to Firebase Analytics
      await _analytics.logEvent(
        name: 'app_rated',
        parameters: {
          'stars': stars,
        },
      );
      
      debugPrint('[RatingService] Successfully submitted $stars-star rating.');
    } catch (e) {
      debugPrint('[RatingService] Exception submitting rating: $e');
      throw Exception('Failed to submit rating: $e');
    }
  }
}
