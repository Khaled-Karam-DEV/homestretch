import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/data/supabase_depot.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
    says(200, '{"no":"not_allowed"}');
    await expectLater(SupabaseDriver(wire).load(), throwsA(isA<ShutOut>()));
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
    final a = SetOff(newId());
    await wire.act(a);
    expect(await got.future, {
      'act_id': a.id,
      'kind': 'set_off',
      'body': {'round': a.round},
    });
  });
}
