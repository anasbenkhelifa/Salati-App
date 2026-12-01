import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Self-update for sideloaded installs: downloads the new APK in-app and
/// hands it to Android's system installer (the one OS confirmation dialog
/// is mandatory and cannot be skipped).
class ApkUpdateService {
  static const _channel = MethodChannel('com.example.adhan_app/updater');

  /// Whether the app may launch APK installs (Android 8+ per-app setting).
  static Future<bool> canRequestPackageInstalls() async {
    try {
      return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
          false;
    } catch (e) {
      debugPrint('[ApkUpdateService] canRequestPackageInstalls failed: $e');
      return false;
    }
  }

  /// Opens the system "install unknown apps" page for this app.
  static Future<void> openInstallPermissionSettings() async {
    try {
      await _channel.invokeMethod('openInstallPermissionSettings');
    } catch (e) {
      debugPrint('[ApkUpdateService] openInstallPermissionSettings: $e');
    }
  }

  /// Package that installed this app (e.g. "com.android.vending" for Google
  /// Play), or null for adb/file-manager installs.
  static Future<String?> installerPackage() async {
    try {
      return await _channel.invokeMethod<String>('installerPackage');
    } catch (e) {
      debugPrint('[ApkUpdateService] installerPackage failed: $e');
      return null;
    }
  }

  /// Whether in-app APK self-update may be offered: never for store installs
  /// (Google Play forbids apps updating themselves outside Play — Play
  /// delivers the update) and only when the build declares
  /// REQUEST_INSTALL_PACKAGES (Play builds don't).
  static Future<bool> isSelfUpdateSupported() async {
    try {
      return await _channel.invokeMethod<bool>('isSelfUpdateSupported') ?? false;
    } catch (e) {
      debugPrint('[ApkUpdateService] isSelfUpdateSupported failed: $e');
      return false;
    }
  }

  static Future<File> _apkFile() async {
    final dir = await getApplicationSupportDirectory();
    final updatesDir = Directory('${dir.path}/updates');
    if (!updatesDir.existsSync()) updatesDir.createSync(recursive: true);
    return File('${updatesDir.path}/salati_update.apk');
  }

  /// Delete a previously downloaded APK (after install, or a stale one).
  static Future<void> cleanup() async {
    try {
      final f = await _apkFile();
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  /// Streams the APK to app storage, reporting progress 0..1.
  /// Returns the file path, or null on failure. HTTPS only; fails (instead
  /// of hanging forever behind a forced-update dialog) when the server stalls,
  /// and rejects truncated downloads.
  static Future<String?> downloadApk(
    String url,
    void Function(double progress) onProgress,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') {
      debugPrint('[ApkUpdateService] Refusing non-HTTPS update URL');
      return null;
    }
    final client = http.Client();
    IOSink? sink;
    try {
      final file = await _apkFile();
      if (file.existsSync()) file.deleteSync();

      final response = await client
          .send(http.Request('GET', uri))
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        debugPrint('[ApkUpdateService] HTTP ${response.statusCode}');
        return null;
      }

      final total = response.contentLength ?? 0;
      var received = 0;
      sink = file.openWrite();
      // Abort if no data arrives for 30 s
      await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) onProgress(received / total);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (total > 0 && received != total) {
        debugPrint('[ApkUpdateService] Truncated download: $received/$total');
        await cleanup();
        return null;
      }
      debugPrint('[ApkUpdateService] Downloaded $received bytes');
      return file.path;
    } catch (e) {
      debugPrint('[ApkUpdateService] Download failed: $e');
      try {
        await sink?.close();
      } catch (_) {}
      await cleanup();
      return null;
    } finally {
      client.close();
    }
  }

  /// Verifies the downloaded file's SHA-256 against [expectedHex] (from Remote
  /// Config). Returns true when [expectedHex] is empty (check not configured)
  /// or matches. A mismatch means a corrupted or tampered download — never
  /// install it. Android's installer also rejects an APK not signed with the
  /// app's key, so this is fail-fast defense-in-depth. Streams the file
  /// (APKs are tens of MB).
  static Future<bool> verifySha256(String path, String expectedHex) async {
    final expected = expectedHex.trim().toLowerCase();
    if (expected.isEmpty) return true;
    try {
      final digest = await sha256.bind(File(path).openRead()).first;
      final ok = digest.toString() == expected;
      if (!ok) {
        debugPrint('[ApkUpdateService] SHA-256 mismatch: expected $expected got $digest');
        await cleanup();
      }
      return ok;
    } catch (e) {
      debugPrint('[ApkUpdateService] SHA-256 check failed: $e');
      return false;
    }
  }

  /// Checks the downloaded APK natively before installing: same package,
  /// same signing key, newer version code. Returns null when it can update
  /// this install, else "unreadable", "package", "signature" or "version".
  /// A wrong APK would otherwise fail in the system installer with a vague
  /// "App not installed".
  static Future<String?> checkDownloadedApk(String path) async {
    try {
      return await _channel
          .invokeMethod<String>('checkDownloadedApk', {'path': path});
    } catch (e) {
      debugPrint('[ApkUpdateService] checkDownloadedApk failed: $e');
      return null; // older native side: let the installer decide
    }
  }

  /// Hands the APK to the system installer.
  static Future<bool> installApk(String path) async {
    try {
      return await _channel
              .invokeMethod<bool>('installApk', {'path': path}) ??
          false;
    } catch (e) {
      debugPrint('[ApkUpdateService] installApk failed: $e');
      return false;
    }
  }
}
