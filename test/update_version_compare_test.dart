import 'package:flutter_test/flutter_test.dart';
import 'package:adhan_app/services/update_service.dart';

void main() {
  bool newer(String r, String i) =>
      UpdateService.isNewer(remote: r, installed: i);

  test('version numbers decide first', () {
    expect(newer('3.0.4', '3.0.3+9'), isTrue);
    expect(newer('3.1', '3.0.9+40'), isTrue);
    expect(newer('3.0.2+50', '3.0.3+9'), isFalse);
    expect(newer('3.0.3', '3.0.3+9'), isFalse);
  });

  test('same version: a higher build number is an update', () {
    expect(newer('3.0.3+10', '3.0.3+9'), isTrue);
    expect(newer('3.0.3+9', '3.0.3+9'), isFalse);
    expect(newer('3.0.3+8', '3.0.3+9'), isFalse);
  });
}
