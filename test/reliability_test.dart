import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/data/services/reliability_service.dart';

void main() {
  final now = DateTime(2026, 6, 1, 15, 0);

  List<String> ids(ReliabilityReport r) => r.issues(now).map((i) => i.id).toList();

  test('healthy device has no issues', () {
    expect(ids(const ReliabilityReport(manufacturer: 'google')), isEmpty);
  });

  test('parses the native map', () {
    final r = ReliabilityReport.fromMap({
      'sdk': 35,
      'manufacturer': 'xiaomi',
      'exactAlarms': false,
      'ignoringBatteryOptimizations': false,
      'notificationsEnabled': true,
      'blockedChannels': ['adhan'],
      'standbyBucket': 45,
      'backgroundRestricted': true,
      'lastFiredAt': now.subtract(const Duration(hours: 5)).millisecondsSinceEpoch,
      'lastPrayerAt': now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
      'cacheDaysLeft': 3,
      'oemSettingsAvailable': true,
    });
    final issues = r.issues(now);
    expect(issues.map((i) => i.id), containsAll(
        ['channel', 'restricted', 'missed', 'exact', 'bucket', 'battery', 'oem', 'cache']));
    // most severe first
    expect(issues.first.severity, ReliabilitySeverity.critical);
    expect(issues.last.severity, ReliabilitySeverity.info);
    // missed adhan on an aggressive OEM points at its autostart screen
    expect(issues.firstWhere((i) => i.id == 'missed').fixTarget, 'oem');
  });

  test('notifications off hides the channel-specific issue', () {
    final r = ReliabilityReport(
      notificationsEnabled: false,
      blockedChannels: const ['adhan'],
    );
    expect(ids(r), ['notifications']);
  });

  test('missed adhan needs a fired history and a few minutes of grace', () {
    final fresh = ReliabilityReport(
      lastPrayerAt: now.subtract(const Duration(minutes: 1)),
      lastFiredAt: now.subtract(const Duration(hours: 4)),
    );
    expect(fresh.missedLastAdhan(now), isFalse);
    final neverFired = ReliabilityReport(
      lastPrayerAt: now.subtract(const Duration(hours: 1)),
    );
    expect(neverFired.missedLastAdhan(now), isFalse);
    final ok = ReliabilityReport(
      lastPrayerAt: now.subtract(const Duration(hours: 1)),
      lastFiredAt: now.subtract(const Duration(hours: 1)),
    );
    expect(ok.missedLastAdhan(now), isFalse);
  });

  test('battery optimization is only a warning on aggressive OEMs', () {
    ReliabilitySeverity sev(String oem) => ReliabilityReport(
          manufacturer: oem,
          ignoringBatteryOptimizations: false,
        ).issues(now).firstWhere((i) => i.id == 'battery').severity;
    expect(sev('samsung'), ReliabilitySeverity.warning);
    expect(sev('google'), ReliabilitySeverity.info);
  });
}
