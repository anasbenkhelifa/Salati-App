import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// CLAUDE.md: every number shown is in Western digits (0-9), Arabic too.
/// UI strings are shown through t() without westernDigits(), so they must
/// not carry Eastern Arabic (٠-٩) or Persian (۰-۹) digits themselves.
void main() {
  test('no Eastern Arabic digits in UI strings', () {
    final eastern = RegExp('[٠-٩۰-۹]');
    final lines = File('lib/core/localization/strings.dart').readAsLinesSync();
    final offenders = [
      for (var i = 0; i < lines.length; i++)
        if (!lines[i].trimLeft().startsWith('//') && eastern.hasMatch(lines[i]))
          '${i + 1}: ${lines[i].trim()}',
    ];
    expect(offenders, isEmpty);
  });
}
