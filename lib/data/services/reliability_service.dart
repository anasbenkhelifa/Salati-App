import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// How much an issue threatens the adhan firing on time.
enum ReliabilitySeverity { critical, warning, info }

/// One problem found by the reliability check. [titleKey]/[descKey] are
/// localization keys; [fixTarget] is passed to [ReliabilityService.openSettings]
/// ('notifications' | 'exactAlarms' | 'battery' | 'oem' | 'app'), or null when
/// there is nothing to open.
@immutable
class ReliabilityIssue {
  final String id;
  final ReliabilitySeverity severity;
  final String titleKey;
  final String descKey;
  final String? fixTarget;

  const ReliabilityIssue({
    required this.id,
    required this.severity,
    required this.titleKey,
    required this.descKey,
    this.fixTarget,
  });
}

/// Native device state relevant to adhan reliability (see Diagnostics.kt).
@immutable
class ReliabilityReport {
  final int sdk;
  final String manufacturer;
  final bool exactAlarms;
  final bool ignoringBatteryOptimizations;
  final bool notificationsEnabled;
  final List<String> blockedChannels;
  final int? standbyBucket;
  final bool backgroundRestricted;
  final DateTime? lastFiredAt;
  final DateTime? lastPrayerAt;
  final DateTime? nextPrayerAt;

  /// Time of the newest prayer whose armed alarm never arrived (native
  /// MissedAdhanTracker: phone was on, the alarm was really set for it).
  final DateTime? lastMissedAt;

  /// Days of pre-calculated times left; -1 = nothing cached yet.
  final int cacheDaysLeft;
  final bool oemSettingsAvailable;

  const ReliabilityReport({
    this.sdk = 0,
    this.manufacturer = '',
    this.exactAlarms = true,
    this.ignoringBatteryOptimizations = true,
    this.notificationsEnabled = true,
    this.blockedChannels = const [],
    this.standbyBucket,
    this.backgroundRestricted = false,
    this.lastFiredAt,
    this.lastPrayerAt,
    this.nextPrayerAt,
    this.lastMissedAt,
    this.cacheDaysLeft = 180,
    this.oemSettingsAvailable = false,
  });

  static DateTime? _time(Object? v) =>
      v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

  factory ReliabilityReport.fromMap(Map<dynamic, dynamic> m) => ReliabilityReport(
        sdk: (m['sdk'] as num?)?.toInt() ?? 0,
        manufacturer: (m['manufacturer'] as String?) ?? '',
        exactAlarms: m['exactAlarms'] as bool? ?? true,
        ignoringBatteryOptimizations:
            m['ignoringBatteryOptimizations'] as bool? ?? true,
        notificationsEnabled: m['notificationsEnabled'] as bool? ?? true,
        blockedChannels:
            (m['blockedChannels'] as List?)?.whereType<String>().toList() ??
                const [],
        standbyBucket: (m['standbyBucket'] as num?)?.toInt(),
        backgroundRestricted: m['backgroundRestricted'] as bool? ?? false,
        lastFiredAt: _time(m['lastFiredAt']),
        lastPrayerAt: _time(m['lastPrayerAt']),
        nextPrayerAt: _time(m['nextPrayerAt']),
        lastMissedAt: _time(m['lastMissedAt']),
        cacheDaysLeft: (m['cacheDaysLeft'] as num?)?.toInt() ?? -1,
        oemSettingsAvailable: m['oemSettingsAvailable'] as bool? ?? false,
      );

  /// Phone makers known to kill background alarms unless the app is
  /// whitelisted in their own settings (dontkillmyapp.com).
  static const aggressiveOems = {
    'xiaomi', 'redmi', 'poco', 'huawei', 'honor', 'oppo', 'realme',
    'oneplus', 'vivo', 'iqoo', 'samsung', 'meizu', 'asus', 'tecno',
    'infinix', 'itel', 'nothing',
  };

  bool get isAggressiveOem => aggressiveOems.contains(manufacturer);

  /// An armed adhan alarm never arrived (killed alarms, force stop, OEM
  /// battery saver) in the last 24 h, and none has arrived since. Settings
  /// changes, travel, the phone being off and restored backups don't count:
  /// the native side only flags occurrences it actually armed.
  bool missedLastAdhan(DateTime now) {
    final missed = lastMissedAt;
    if (missed == null) return false;
    if (now.difference(missed) > const Duration(hours: 24)) return false;
    final fired = lastFiredAt;
    return fired == null || fired.isBefore(missed);
  }

  /// Problems, most severe first. Empty = everything looks good.
  List<ReliabilityIssue> issues(DateTime now) {
    final out = <ReliabilityIssue>[];
    if (!notificationsEnabled) {
      out.add(const ReliabilityIssue(
        id: 'notifications',
        severity: ReliabilitySeverity.critical,
        titleKey: 'relNotificationsOff',
        descKey: 'relNotificationsOffDesc',
        fixTarget: 'notifications',
      ));
    } else if (blockedChannels.any((c) => c == 'adhan' || c == 'prayerTime')) {
      out.add(const ReliabilityIssue(
        id: 'channel',
        severity: ReliabilitySeverity.critical,
        titleKey: 'relChannelBlocked',
        descKey: 'relChannelBlockedDesc',
        fixTarget: 'notifications',
      ));
    }
    if (backgroundRestricted) {
      out.add(const ReliabilityIssue(
        id: 'restricted',
        severity: ReliabilitySeverity.critical,
        titleKey: 'relBackgroundRestricted',
        descKey: 'relBackgroundRestrictedDesc',
        fixTarget: 'app',
      ));
    }
    if (missedLastAdhan(now)) {
      out.add(ReliabilityIssue(
        id: 'missed',
        severity: ReliabilitySeverity.critical,
        titleKey: 'relMissedAdhan',
        descKey: 'relMissedAdhanDesc',
        fixTarget: oemSettingsAvailable ? 'oem' : 'battery',
      ));
    }
    if (!exactAlarms) {
      out.add(const ReliabilityIssue(
        id: 'exact',
        severity: ReliabilitySeverity.warning,
        titleKey: 'relExactAlarmsOff',
        descKey: 'relExactAlarmsOffDesc',
        fixTarget: 'exactAlarms',
      ));
    }
    // 45 = STANDBY_BUCKET_RESTRICTED
    if ((standbyBucket ?? 0) >= 45) {
      out.add(const ReliabilityIssue(
        id: 'bucket',
        severity: ReliabilitySeverity.warning,
        titleKey: 'relStandbyRestricted',
        descKey: 'relStandbyRestrictedDesc',
        fixTarget: 'app',
      ));
    }
    if (!ignoringBatteryOptimizations) {
      out.add(ReliabilityIssue(
        id: 'battery',
        severity: isAggressiveOem
            ? ReliabilitySeverity.warning
            : ReliabilitySeverity.info,
        titleKey: 'relBatteryOptimized',
        descKey: 'relBatteryOptimizedDesc',
        fixTarget: 'battery',
      ));
    }
    if (isAggressiveOem && oemSettingsAvailable) {
      out.add(const ReliabilityIssue(
        id: 'oem',
        severity: ReliabilitySeverity.info,
        titleKey: 'relOemAutostart',
        descKey: 'relOemAutostartDesc',
        fixTarget: 'oem',
      ));
    }
    if (cacheDaysLeft >= 0 && cacheDaysLeft < 14) {
      out.add(const ReliabilityIssue(
        id: 'cache',
        severity: ReliabilitySeverity.info,
        titleKey: 'relCacheLow',
        descKey: 'relCacheLowDesc',
      ));
    }
    out.sort((a, b) => a.severity.index.compareTo(b.severity.index));
    return out;
  }
}

/// Bridge to the native Diagnostics (MethodChannel `…/alarm`).
class ReliabilityService {
  static const _channel = MethodChannel('com.example.adhan_app/alarm');

  /// Current device state, or null if unavailable (non-Android, error).
  static Future<ReliabilityReport?> check() async {
    try {
      final map = await _channel.invokeMethod<Map>('getDiagnostics');
      return map == null ? null : ReliabilityReport.fromMap(map);
    } catch (e) {
      debugPrint('[ReliabilityService] check failed: $e');
      return null;
    }
  }

  /// Open the system/phone-maker settings page for [target].
  static Future<bool> openSettings(String target) async {
    try {
      return await _channel
              .invokeMethod<bool>('openSettings', {'target': target}) ??
          false;
    } catch (e) {
      debugPrint('[ReliabilityService] openSettings($target) failed: $e');
      return false;
    }
  }
}
