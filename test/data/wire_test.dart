import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/data/supabase_depot.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../rules/world.dart';

class _Limits extends Wire {
  _Limits(super.client);
  final limits = <Duration>[];
  @override
  Future<Json> map(String name, [Map<String, Object?>? params, Duration limit = Duration.zero]) async {
    limits.add(limit);
    return {'ok': true};
  }
}

/// What the app makes of every answer a server can give. A wrong guess here
/// would throw a delivery away, or send it for ever.
void main() {
  late HttpServer server;
  late Wire wire;
  late void Function(HttpRequest) reply;
  setUp(() async {
    server = await HttpServer.bind('127.0.0.1', 0);
    server.listen((r) => reply(r));
    wire = Wire(SupabaseClient('http://127.0.0.1:${server.port}', 'test'));
  });
  tearDown(() async {
    await wire.client.dispose();
    await server.close(force: true);
  });

  void says(int status, String body) => reply = (r) {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(body);
    unawaited(r.response.close());
  };

  // A sign-in this phone believes in for another two hours.
  final session = () {
    String b(Object o) => base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
    final exp = DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/ 1000;
    return {
      'access_token': '${b({'alg': 'HS256'})}.${b({'exp': exp, 'sub': 'x'})}.${b('s')}',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'r',
      'user': {
        'id': 'x',
        'app_metadata': <String, Object?>{},
        'user_metadata': <String, Object?>{},
        'aud': 'a',
        'created_at': '2026-01-01T00:00:00Z',
      },
    };
  }();
  Future<void> signIn() async {
    says(200, jsonEncode(session));
    await wire.signIn();
  }

  void write(HttpRequest r, int status, Object body) {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    unawaited(r.response.close());
  }

  test('a phone whose clock is behind gets a new sign-in when the server asks for one', () async {
    await signIn();
    var asked = 0, renewed = 0;
    reply = (r) {
      if (r.uri.path.contains('/auth/')) {
        renewed++;
        return write(r, 200, session);
      }
      asked++;
      renewed == 0 ? write(r, 401, {'code': 'PGRST303', 'message': 'JWT expired'}) : write(r, 200, {'ok': true});
    };
    expect(await SupabaseDriver(wire).act(SetOff(newId())), isNull);
    expect([asked, renewed], [2, 1]);
  });

  test('a sign-in that ended is not "no signal", and the delivery is not refused', () async {
    await signIn();
    reply = (r) => r.uri.path.contains('/auth/')
        ? write(r, 400, {'code': 'refresh_token_not_found', 'message': 'Invalid Refresh Token'})
        : write(r, 401, {'code': 'PGRST303', 'message': 'JWT expired'});
    final driver = SupabaseDriver(wire);
    await expectLater(driver.act(SetOff(newId())), throwsA(isA<SignedOut>()));
    await expectLater(driver.act(SetOff(newId())), throwsA(isA<SignedOut>()));
    await expectLater(driver.load(), throwsA(isA<SignedOut>()));
  });

  test('yes is yes, and a no with a name is a no', () async {
    says(200, '{"ok":true}');
    expect(await wire.act(SetOff(newId())), isNull);
    says(200, '{"no":"wrong_cash"}');
    expect(await wire.act(SetOff(newId())), Refusal.wrongCash);
    says(200, '{"no":"a_rule_from_next_year"}');
    expect(await wire.act(SetOff(newId())), Refusal.badInput);
  });

  test('everything else means later', () async {
    for (final (status, body) in [
      (500, '{"message":"broken"}'),
      (503, 'busy'),
      (401, '{"code":"PGRST301","message":"JWT expired"}'),
      (403, '{"code":"42501","message":"permission denied"}'),
      (404, '{"code":"PGRST202","message":"no such function"}'),
      (429, '{}'),
      (200, 'null'),
      (200, '[]'),
      (200, '{}'),
      (200, '<html>Sign in to the hotel’s Wi-Fi</html>'),
    ]) {
      says(status, body);
      await expectLater(wire.act(SetOff(newId())), throwsA(isA<Unreachable>()), reason: '$status $body');
    }
  });

  test('a server that never answers is not waited for for ever', () async {
    reply = (_) {};
    await expectLater(wire.map('act', const {}, const Duration(milliseconds: 200)), throwsA(isA<Unreachable>()));
  });

  test('a phone the shop let go is told so, not "no signal"', () async {
    await signIn();
    says(200, '{"no":"not_allowed"}');
    await expectLater(SupabaseDriver(wire).load(), throwsA(isA<ShutOut>()));
    await expectLater(SupabaseDriver(wire).act(SetOff(newId())), throwsA(isA<ShutOut>()));
  });

  test('a photo gets more time than a word', () async {
    final slow = _Limits(wire.client);
    await slow.act(aDelivery(newId()));
    await slow.act(SetOff(newId()));
    expect(slow.limits, [const Duration(seconds: 75), const Duration(seconds: 15)]);
  });

  test('the act is sent as the database wants it', () async {
    final got = Completer<Object?>();
    reply = (r) async {
      got.complete(jsonDecode(await utf8.decodeStream(r)));
      r.response
        ..headers.contentType = ContentType.json
        ..write('{"ok":true}');
      await r.response.close();
    };
    final a = SetOff(newId(), at: DateTime.utc(2026, 12, 25, 10, 40));
    await wire.act(a);
    final said = (await got.future)! as Map<String, Object?>;
    final sent = DateTime.parse((said['body']! as Map).remove('sent') as String);
    expect(DateTime.now().difference(sent).inSeconds.abs(), lessThan(30));
    expect(said, {
      'act_id': a.id,
      'kind': 'set_off',
      'body': {'round': a.round, 'at': '2026-12-25T10:40:00.000Z'},
    });
  });
}
