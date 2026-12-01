import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/data/services/night_times.dart';

void main() {
  DateTime utc(int d, int h, int m) => DateTime.utc(2026, 3, d, h, m);

  test('middle and last third of a night that spans midnight', () {
    // Maghrib 18:00, Fajr 05:00 next day: 11 h night
    final n = NightTimes.between(utc(1, 18, 0), utc(2, 5, 0))!;
    expect(n.middle, utc(1, 23, 30));
    expect(n.lastThird, utc(2, 1, 20)); // 18:00 + 7h20
  });

  test('rounds to the nearest minute', () {
    // 10h01 night: middle = +5h00m30s -> 23:01 (rounded half up)
    final n = NightTimes.between(utc(1, 18, 0), utc(2, 4, 1))!;
    expect(n.middle, utc(1, 23, 1));
    // 2/3 of 601 min = 400.67 min -> 18:00 + 6h41
    expect(n.lastThird, utc(2, 0, 41));
  });

  test('uses instants, so a DST night is not shifted', () {
    // Europe springs forward 2026-03-29 01:00 UTC; instants don't care
    final n = NightTimes.between(
        DateTime.utc(2026, 3, 28, 18, 0), DateTime.utc(2026, 3, 29, 3, 0))!;
    expect(n.middle, DateTime.utc(2026, 3, 28, 22, 30));
  });

  test('rejects missing or inconsistent instants', () {
    expect(NightTimes.between(utc(2, 5, 0), utc(1, 18, 0)), isNull);
    expect(NightTimes.between(utc(1, 18, 0), utc(3, 5, 0)), isNull);
  });
}
