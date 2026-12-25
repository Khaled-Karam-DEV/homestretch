import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:postgres/postgres.dart';

import '../rules/world.dart';

/// Where the test database is. `dart tool/check.dart database` starts one.
Endpoint get _endpoint => Endpoint(
  host: '127.0.0.1',
  port: int.parse(Platform.environment['TEST_DB_PORT'] ?? '55433'),
  database: 'postgres',
  username: 'postgres',
  password: 'test',
);

Future<Connection> connect() =>
    Connection.open(_endpoint, settings: const ConnectionSettings(sslMode: SslMode.disable));

/// A phone: one signed-in user on its own connection, with a user's rights only.
class Phone {
  Phone(this.db, this.user);

  static Future<Phone> open({bool signedIn = true}) async {
    final db = await connect();
    if (!signedIn) return Phone(db, null);
    final user = newId();
    await db.execute(Sql.named('insert into auth.users (id) values (@id::uuid)'), parameters: {'id': user});
    return Phone(db, user);
  }

  final Connection db;
  final String? user;

  Future<Object?> run(String sql, [Map<String, Object?> values = const {}]) => db.runTx((tx) async {
    await tx.execute('set local role ${user == null ? 'anon' : 'authenticated'}');
    await tx.execute(
      Sql.named("select set_config('request.jwt.claims', @c, true)"),
      parameters: {
        'c': user == null ? '' : jsonEncode({'sub': user}),
      },
    );
    final rows = await tx.execute(Sql.named(sql), parameters: values);
    return rows.isEmpty || rows.first.isEmpty ? null : rows.first.first;
  });

  Future<Json> ask(String sql, [Map<String, Object?> values = const {}]) async =>
      (await run('select $sql', values))! as Json;

  Future<Json> act(Act a) => raw(a.id, a.kind, a.body);
  Future<Json> raw(String? id, String kind, Object? body) =>
      ask('public.act(@id::uuid, @kind, @body::jsonb)', {'id': id, 'kind': kind, 'body': jsonEncode(body)});

  Future<String> openShop() async =>
      (await ask("public.open_shop('Nettle & Pike', 'Maeve', @lat::float8, @lng::float8)", {
            'lat': shopHome.lat,
            'lng': shopHome.lng,
          }))['code']!
          as String;
}

Refusal? answer(Json j) => j['ok'] == true ? null : Refusal.of(j['no'])!;

class PostgresWorld implements World {
  PostgresWorld._(this.owner);
  static Future<PostgresWorld> open() async {
    final owner = await Phone.open();
    await owner.openShop();
    return PostgresWorld._(owner);
  }

  final Phone owner;
  final phones = <String, Phone>{};
  Phone of(String who) => who == boss ? owner : phones[who]!;

  Future<void> close() async {
    for (final p in [owner, ...phones.values]) {
      await p.db.close();
    }
  }

  @override
  Future<String> driver(String name) async {
    final code = (await owner.ask('public.invite_driver(@n)', {'n': name}))['code'];
    final phone = await Phone.open();
    final said = await phone.ask('public.use_code(@c)', {'c': code});
    if (said['role'] != 'driver') throw StateError('$said');
    final id = (await board()).drivers.firstWhere((d) => d.name == name).id;
    phones[id] = phone;
    return id;
  }

  @override
  Future<Refusal?> act(String who, Act a) async => answer(await of(who).act(a));
  @override
  Future<Refusal?> report(String who, Place p, DateTime at) async => answer(
    await of(who).ask('public.report_place(@lat::float8, @lng::float8, @at::timestamptz)', {
      'lat': p.lat,
      'lng': p.lng,
      'at': at.toUtc().toIso8601String(),
    }),
  );
  @override
  Future<Board> board() async => Board.of(await owner.ask('public.board()'));
  @override
  Future<Load> load(String who) async => Load.of(await of(who).ask('public.my_round()'));

  /// A customer has no account at all.
  @override
  Future<Tracking?> track(String token) async {
    final j = await _customer((c) => c.ask('public.track(@t)', {'t': token}));
    return j['no'] == 'not_found' ? null : Tracking.of(j);
  }

  @override
  Future<Uint8List?> trackPhoto(String token) async {
    final v = await _customer((c) => c.run('select public.track_photo(@t)', {'t': token}));
    return v == null ? null : base64Decode(v as String);
  }

  Future<T> _customer<T>(Future<T> Function(Phone) then) async {
    final c = await Phone.open(signedIn: false);
    try {
      return await then(c);
    } finally {
      await c.db.close();
    }
  }
}
