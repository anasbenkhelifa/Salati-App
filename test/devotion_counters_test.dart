import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/data/services/devotion_counters.dart';

void main() {
  group('QadaCounts', () {
    test('adjusts per prayer, never below zero', () {
      var q = QadaCounts();
      q = q.adjust('fajr', 3).adjust('isha', 1).adjust('isha', -5);
      expect(q['fajr'], 3);
      expect(q['isha'], 0);
      expect(q.total, 3);
    });

    test('a full day adds one of each prayer', () {
      final q = QadaCounts().addDays(2);
      expect(q.total, 10);
      for (final p in QadaCounts.prayers) {
        expect(q[p], 2);
      }
    });

    test('round-trips JSON and tolerates junk', () {
      final q = QadaCounts().adjust('asr', 7);
      expect(QadaCounts.fromJson(q.toJson())['asr'], 7);
      expect(QadaCounts.fromJson('not json').total, 0);
      expect(QadaCounts.fromJson('{"fajr": "x", "dhuhr": 2}')['dhuhr'], 2);
      expect(QadaCounts.fromJson(null).total, 0);
    });
  });

  group('TasbihState', () {
    test('33 of each phrase, then moves on by itself', () {
      var s = const TasbihState();
      var reached = 0;
      for (var i = 0; i < 33; i++) {
        final r = s.tap();
        s = r.state;
        if (r.reached) reached++;
      }
      expect(s.count, 33);
      expect(reached, 1);
      expect(s.reachedTarget, isTrue);
      final next = s.tap();
      expect(next.advanced, isTrue);
      expect(next.state.phrase, TasbihPhrase.alhamdulillah);
      expect(next.state.count, 1);
      expect(next.state.total, 34);
    });

    test('Allahu Akbar wraps back to SubhanAllah', () {
      final s = const TasbihState(
          phrase: TasbihPhrase.allahuakbar, count: 33, target: 33);
      expect(s.tap().state.phrase, TasbihPhrase.subhanallah);
    });

    test('each phrase keeps its own count when switching', () {
      var s = const TasbihState();
      for (var i = 0; i < 7; i++) {
        s = s.tap().state;
      }
      s = s.withPhrase(TasbihPhrase.alhamdulillah);
      expect(s.count, 0);
      s = s.tap().state.tap().state; // 2
      s = s.withPhrase(TasbihPhrase.subhanallah);
      expect(s.count, 7, reason: 'back where it was');
      expect(s.countOf(TasbihPhrase.alhamdulillah), 2);
      expect(s.total, 9);
      // Survives saving and loading
      final loaded = TasbihState.fromJson(s.toJson());
      expect(loaded.count, 7);
      expect(loaded.withPhrase(TasbihPhrase.alhamdulillah).count, 2);
      // A new target restarts every phrase
      expect(s.withTarget(99).withPhrase(TasbihPhrase.alhamdulillah).count, 0);
    });

    test('advanced() moves on by itself once the target is met', () {
      const done = TasbihState(count: 33, total: 33, target: 33);
      final next = done.advanced();
      expect(next.phrase, TasbihPhrase.alhamdulillah);
      expect(next.count, 0);
      expect(next.total, 33); // the automatic move is not a tap
      // Not at the target (or no limit): unchanged
      const mid = TasbihState(count: 10, target: 33);
      expect(mid.advanced(), same(mid));
      const free = TasbihState(phrase: TasbihPhrase.free, count: 50, target: 0);
      expect(free.advanced(), same(free));
    });

    test('free count and no-limit target never stop', () {
      var s = const TasbihState(phrase: TasbihPhrase.free);
      for (var i = 0; i < 200; i++) {
        s = s.tap().state;
      }
      expect(s.count, 200);
      expect(s.reachedTarget, isFalse);
      var u = const TasbihState().withTarget(0);
      for (var i = 0; i < 100; i++) {
        u = u.tap().state;
      }
      expect(u.phrase, TasbihPhrase.subhanallah);
      expect(u.count, 100);
    });

    test('reset keeps phrase, target and clears counts', () {
      final s = const TasbihState(
              phrase: TasbihPhrase.alhamdulillah, count: 10, total: 50, target: 99)
          .reset();
      expect((s.phrase, s.count, s.total, s.target),
          (TasbihPhrase.alhamdulillah, 0, 0, 99));
    });

    test('round-trips JSON and rejects bad values', () {
      final s = const TasbihState(
          phrase: TasbihPhrase.allahuakbar, count: 5, total: 70, target: 99);
      final back = TasbihState.fromJson(s.toJson());
      expect((back.phrase, back.count, back.total, back.target),
          (TasbihPhrase.allahuakbar, 5, 70, 99));
      expect(TasbihState.fromJson('{"phrase": 42, "target": 7}').target, 33);
      expect(TasbihState.fromJson('{"phrase": 42}').phrase, TasbihPhrase.free);
      expect(TasbihState.fromJson('oops').count, 0);
    });
  });
}
