import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The app disables google_fonts runtime fetching (main.dart), so every
/// family/weight it renders must be bundled under the exact filename
/// google_fonts looks up: '<Family>-<WeightName>.ttf'.
void main() {
  const required = [
    // Tajawal: app-wide text theme (normal, w500, w600→nearest, bold, w800)
    'Tajawal-Regular', 'Tajawal-Medium', 'Tajawal-Bold', 'Tajawal-ExtraBold',
    'Tajawal-Light',
    // Space Grotesk: countdown digits (weights passed by callers)
    'SpaceGrotesk-Regular', 'SpaceGrotesk-Medium', 'SpaceGrotesk-SemiBold',
    'SpaceGrotesk-Bold',
    // Amiri: journal ayah (w600 → Bold/Regular)
    'Amiri-Regular', 'Amiri-Bold',
  ];

  test('bundled font files exist and are real TTFs', () {
    for (final name in required) {
      final f = File('assets/google_fonts/$name.ttf');
      expect(f.existsSync(), isTrue, reason: '$name.ttf missing');
      final head = f.openSync()..setPositionSync(0);
      final magic = head.readSync(4);
      head.closeSync();
      // TrueType (0x00010000) or OpenType CFF ('OTTO')
      expect(
        magic[0] == 0 && magic[1] == 1 || String.fromCharCodes(magic) == 'OTTO',
        isTrue,
        reason: '$name.ttf is not a font file',
      );
    }
  });

  test('font folder is declared as an asset and fetching is disabled', () {
    expect(File('pubspec.yaml').readAsStringSync(),
        contains('- assets/google_fonts/'));
    expect(File('lib/main.dart').readAsStringSync(),
        contains('GoogleFonts.config.allowRuntimeFetching = false'));
  });
}
