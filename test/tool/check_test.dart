import 'package:flutter_test/flutter_test.dart';

import '../../tool/check.dart';

void main() {
  test('the guard finds a planted key and a path, and leaves normal text alone', () {
    // Put together here, so this file does not trip the guard itself.
    expect(problemsIn('key = ${'ghp_'}${'a1B2' * 8}'), hasLength(1));
    expect(problemsIn('at C:${r'\Users\'}someone${r'\x'}'), hasLength(1));
    expect(problemsIn('sk_LastFragColor and a normal sentence'), isEmpty);
  });

  test('settings and signing keys may not be committed, the example may', () {
    expect(['.env', 'a/.env.local', 'my.jks', 'android/key.properties'].every(forbiddenName), isTrue);
    expect(['.env.example', 'lib/main.dart'].any(forbiddenName), isFalse);
  });
}
