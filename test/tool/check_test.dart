import 'package:flutter_test/flutter_test.dart';

import '../../tool/check.dart';
import '../../tool/make_map.dart' show roadKind;

void main() {
  test('the guard finds a planted key and a path, and leaves normal text alone', () {
    // Put together here, so this file does not trip the guard itself.
    expect(problemsIn('key = ${'ghp_'}${'a1B2' * 8}'), hasLength(1));
    for (final planted in [
      '${'github_'}pat_${'a1B2' * 6}',
      '${'sk-'}ant-${'a1B2' * 6}',
      '${'postgres:'}//app:hunter2@db.example.com/app',
      '${'D:'}${r'\'}work${r'\'}x',
      '${'E:'}/any/folder',
      '${'/Us'}ers/someone/x',
    ]) {
      expect(problemsIn('x = $planted'), hasLength(1), reason: planted);
    }
    expect(problemsIn('postgres://postgres:postgres@127.0.0.1:55433/postgres'), isEmpty);
    expect(problemsIn('at C:${r'\Users\'}someone${r'\x'}'), hasLength(1));
    expect(problemsIn('sk_LastFragColor and a normal sentence'), isEmpty);
  });

  test('settings and signing keys may not be committed, the example may', () {
    expect(['.env', 'a/.env.local', 'my.jks', 'android/key.properties'].every(forbiddenName), isTrue);
    expect(['.env.example', 'lib/main.dart'].any(forbiddenName), isFalse);
  });

  test('a street closed to motors is for feet, and the most exact sign counts', () {
    expect(roadKind({'highway': 'residential'}), 1);
    expect(roadKind({'highway': 'residential', 'motor_vehicle': 'no'}), -2);
    expect(roadKind({'highway': 'service', 'access': 'no'}), -2);
    expect(roadKind({'highway': 'service', 'access': 'no', 'motor_vehicle': 'yes'}), 0);
    expect(roadKind({'highway': 'track'}), -2);
    expect(roadKind({'leisure': 'park'}), isNull);
  });
}
