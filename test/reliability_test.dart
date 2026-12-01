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
      'lastMissedAt': now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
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

  test('missed adhan comes only from the native tracker', () {
    // A settings change/travel moves the last prayer past the last fired
    // alarm: no longer a false "missed" (only lastMissedAt counts).
    final moved = ReliabilityReport(
      lastPrayerAt: now.subtract(const Duration(minutes: 30)),
      lastFiredAt: now.subtract(const Duration(minutes: 50)),
    );
    expect(moved.missedLastAdhan(now), isFalse);
    final missed = ReliabilityReport(
      lastMissedAt: now.subtract(const Duration(hours: 2)),
      lastFiredAt: now.subtract(const Duration(hours: 8)),
    );
    expect(missed.missedLastAdhan(now), isTrue);
    final recovered = ReliabilityReport(
      lastMissedAt: now.subtract(const Duration(hours: 5)),
      lastFiredAt: now.subtract(const Duration(hours: 1)),
    );
    expect(recovered.missedLastAdhan(now), isFalse);
    final old = ReliabilityReport(
      lastMissedAt: now.subtract(const Duration(days: 2)),
    );
    expect(old.missedLastAdhan(now), isFalse);
  });

  test('no cache yet is not reported as a low cache', () {
    expect(ids(ReliabilityReport.fromMap({'manufacturer': 'google'})), isEmpty);
    expect(ids(const ReliabilityReport(cacheDaysLeft: 0)), ['cache']);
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
