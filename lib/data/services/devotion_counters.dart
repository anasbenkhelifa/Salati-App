import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Make-up (qada) prayers still owed, per prayer. Stored locally only
/// (`qada_counts`), never synced or reported.
@immutable
class QadaCounts {
  static const prayers = ['fajr', 'dhuhr', 'asr', 'maghrib', 'isha'];
  static const prefsKey = 'qada_counts';
  static const maxPerPrayer = 99999;

  final Map<String, int> counts;

  QadaCounts([Map<String, int>? counts])
      : counts = Map.unmodifiable({
          for (final p in prayers)
            p: (counts?[p] ?? 0).clamp(0, maxPerPrayer),
        });

  int operator [](String prayer) => counts[prayer] ?? 0;
  int get total => counts.values.fold(0, (a, b) => a + b);

  QadaCounts adjust(String prayer, int delta) =>
      QadaCounts({...counts, prayer: this[prayer] + delta});

  /// One of each prayer (a whole missed day).
  QadaCounts addDays(int days) =>
      QadaCounts({for (final p in prayers) p: this[p] + days});

  String toJson() => jsonEncode(counts);

  static QadaCounts fromJson(String? raw) {
    if (raw == null) return QadaCounts();
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return QadaCounts({
        for (final e in m.entries)
          if (e.value is num) e.key: (e.value as num).toInt(),
      });
    } catch (_) {
      return QadaCounts();
    }
  }

  static Future<QadaCounts> load() async {
    final prefs = await SharedPreferences.getInstance();
    return fromJson(prefs.getString(prefsKey));
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefsKey, toJson());
  }
}

/// The three phrases said after each prayer (33 times each), then a free
/// counter. Index into [TasbihState.phrases].
enum TasbihPhrase { subhanallah, alhamdulillah, allahuakbar, free }

/// Tasbih counter state (pure; persisted as JSON in `tasbih_state`).
@immutable
class TasbihState {
  static const prefsKey = 'tasbih_state';
  static const targets = [33, 99, 0]; // 0 = no limit

  final TasbihPhrase phrase;

  /// Count of the selected [phrase].
  final int count;
  final int total;
  final int target;

  /// Counts of the OTHER phrases (phrase index → count), so switching to
  /// another phrase and back does not lose where you were.
  final Map<int, int> saved;

  const TasbihState({
    this.phrase = TasbihPhrase.subhanallah,
    this.count = 0,
    this.total = 0,
    this.target = 33,
    this.saved = const {},
  });

  bool get hasTarget => target > 0 && phrase != TasbihPhrase.free;
  bool get reachedTarget => hasTarget && count >= target;

  /// Count kept for [p] (the live count for the selected phrase).
  int countOf(TasbihPhrase p) => p == phrase ? count : (saved[p.index] ?? 0);

  /// [saved] without the given phrases (they start again from 0).
  Map<int, int> _savedWithout(Iterable<TasbihPhrase> phrases) {
    final m = Map<int, int>.of(saved);
    for (final p in phrases) {
      m.remove(p.index);
    }
    return m;
  }

  /// Outcome of a tap, for the haptic/visual feedback.
  ({TasbihState state, bool reached, bool advanced}) tap() {
    // Target met on the previous tap: this tap starts the next phrase
    // (SubhanAllah → Alhamdulillah → Allahu Akbar → SubhanAllah…).
    if (reachedTarget) {
      final next = TasbihPhrase.values[(phrase.index + 1) % 3];
      return (
        state: TasbihState(
          phrase: next,
          count: 1,
          total: total + 1,
          target: target,
          saved: _savedWithout([phrase, next]),
        ),
        reached: false,
        advanced: true,
      );
    }
    final s = TasbihState(
      phrase: phrase,
      count: count + 1,
      total: total + 1,
      target: target,
      saved: saved,
    );
    return (state: s, reached: s.reachedTarget, advanced: false);
  }

  /// Target met: move on to the next phrase at 0 (the sheet calls this by
  /// itself a moment after the target is reached). The finished phrase
  /// starts again from 0 next time.
  TasbihState advanced() {
    if (!reachedTarget) return this;
    final next = TasbihPhrase.values[(phrase.index + 1) % 3];
    return TasbihState(
      phrase: next,
      total: total,
      target: target,
      saved: _savedWithout([phrase, next]),
    );
  }

  /// Select another phrase, keeping this one's count for when you return.
  TasbihState withPhrase(TasbihPhrase p) {
    if (p == phrase) return this;
    final m = _savedWithout([p]);
    if (count > 0) {
      m[phrase.index] = count;
    } else {
      m.remove(phrase.index);
    }
    return TasbihState(
      phrase: p,
      count: saved[p.index] ?? 0,
      total: total,
      target: target,
      saved: m,
    );
  }

  /// A new target restarts every phrase (a kept 50 would be past a 33).
  TasbihState withTarget(int t) =>
      TasbihState(phrase: phrase, count: 0, total: total, target: t);

  TasbihState reset() => TasbihState(phrase: phrase, target: target);

  String toJson() => jsonEncode({
        'phrase': phrase.index,
        'count': count,
        'total': total,
        'target': target,
        if (saved.isNotEmpty)
          'saved': {for (final e in saved.entries) '${e.key}': e.value},
      });

  static TasbihState fromJson(String? raw) {
    if (raw == null) return const TasbihState();
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final p = (m['phrase'] as num?)?.toInt() ?? 0;
      final t = (m['target'] as num?)?.toInt() ?? 33;
      final saved = <int, int>{};
      final rawSaved = m['saved'];
      if (rawSaved is Map) {
        rawSaved.forEach((k, v) {
          final i = int.tryParse('$k');
          final n = (v as num?)?.toInt() ?? 0;
          if (i != null && i >= 0 && i < TasbihPhrase.values.length && n > 0) {
            saved[i] = n.clamp(0, 1 << 30);
          }
        });
      }
      final phrase =
          TasbihPhrase.values[p.clamp(0, TasbihPhrase.values.length - 1)];
      saved.remove(phrase.index);
      return TasbihState(
        phrase: phrase,
        count: ((m['count'] as num?)?.toInt() ?? 0).clamp(0, 1 << 30),
        total: ((m['total'] as num?)?.toInt() ?? 0).clamp(0, 1 << 30),
        target: targets.contains(t) ? t : 33,
        saved: saved,
      );
    } catch (_) {
      return const TasbihState();
    }
  }
}
