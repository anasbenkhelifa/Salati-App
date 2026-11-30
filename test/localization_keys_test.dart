import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/core/localization/strings.dart';

/// Every key looked up in the UI must exist in Arabic, English AND French,
/// and no language map may carry a key the others lack.
void main() {
  final keys = localizationKeysByLanguage;

  test('ar, en and fr maps define exactly the same keys', () {
    final all = {for (final set in keys.values) ...set};
    for (final lang in ['ar', 'en', 'fr']) {
      final missing = all.difference(keys[lang]!);
      expect(missing, isEmpty, reason: '"$lang" is missing $missing');
    }
  });

  test('no translation is empty', () {
    for (final lang in ['ar', 'en', 'fr']) {
      for (final key in keys[lang]!) {
        expect(tLang(lang, key).trim(), isNotEmpty, reason: '$lang/$key');
      }
    }
  });

  test('every literal key used in lib/ exists in all three languages', () {
    // t(context, 'key'), tf(context, 'key', ...), tLang(lang, 'key')
    final usage = RegExp(
      r"""\b(?:t|tf)\(\s*\w+\s*,\s*'([^'$]+)'|\btLang\(\s*\w+\s*,\s*'([^'$]+)'""",
    );
    final used = <String, String>{};
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      for (final m in usage.allMatches(source)) {
        used[m.group(1) ?? m.group(2)!] = entity.path;
      }
    }
    expect(used, isNotEmpty);
    for (final entry in used.entries) {
      for (final lang in ['ar', 'en', 'fr']) {
        expect(
          keys[lang]!.contains(entry.key),
          isTrue,
          reason: '"${entry.key}" (used in ${entry.value}) missing in $lang',
        );
      }
    }
  });

  test('dynamic key families are complete', () {
    for (final lang in ['ar', 'en', 'fr']) {
      for (var m = 1; m <= 12; m++) {
        expect(keys[lang], contains('hijriMonth$m'));
      }
      for (final event in [
        'islamicNewYear', 'ashura', 'mawlid', 'israMiraj', //
        'ramadanStart', 'laylatAlQadr', 'eidAlFitr', 'eidAlAdha',
      ]) {
        expect(keys[lang], contains('event_$event'));
      }
      for (final method in [
        'mwl', 'isna', 'egypt', 'ummAlQura', 'karachi', 'dubai', 'qatar', //
        'kuwait', 'singapore', 'tehran', 'turkey', 'algeria', 'france',
        'jakim',
      ]) {
        expect(keys[lang], contains('method_$method'));
      }
    }
  });

  test('placeholders match across languages', () {
    final placeholder = RegExp(r'\{(\w+)\}');
    for (final key in keys['en']!) {
      Set<String> names(String lang) => placeholder
          .allMatches(tLang(lang, key))
          .map((m) => m.group(1)!)
          .toSet();
      expect(names('ar'), names('en'), reason: 'ar/$key');
      expect(names('fr'), names('en'), reason: 'fr/$key');
    }
  });
}
