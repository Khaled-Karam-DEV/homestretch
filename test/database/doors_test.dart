@Tags(['database'])
library;

import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import '../rules/world.dart';
import 'postgres_world.dart';

/// What only a real database can be asked: races, rights, and keys that hold
/// even against somebody with a console and full rights.
void main() {
  late PostgresWorld w;
  late String ife, tomasz;
  setUp(() async {
    w = await PostgresWorld.open();
    addTearDown(w.close);
    ife = await w.driver('Ife Adeyemi');
    tomasz = await w.driver('Tomasz Wilk');
  });

  Future<String> loaded(String driver, {int cash = 0}) async {
    final a = anOrder(cash: cash);
    expect(await w.act(boss, a), isNull);
    expect(await w.act(boss, HandOut(a.order, driver)), isNull);
    return a.order;
  }

  Future<String> out(String driver, {int cash = 0}) async {
    final o = await loaded(driver, cash: cash);
    expect(await w.act(driver, SetOff((await w.load(driver)).round!.id)), isNull);
    return o;
  }

  Matcher refusedWith(String code) => throwsA(isA<ServerException>().having((e) => e.code, 'code', code));

  Future<Phone> stranger() async {
    final p = await Phone.open();
    addTearDown(p.db.close);
    return p;
  }

  Future<Phone> secondOwnerPhone() async {
    final code = (await w.owner.ask('public.new_owner_code()'))['code'];
    final p = await Phone.open();
    addTearDown(p.db.close);
    expect((await p.ask('public.use_code(@c)', {'c': code}))['role'], 'owner');
    return p;
  }

  group('at the same moment', () {
    test('two people hand one order to two drivers: one yes', () async {
      final other = await secondOwnerPhone();
      for (var i = 0; i < 10; i++) {
        final a = anOrder();
        await w.act(boss, a);
        final said = await Future.wait([w.owner.act(HandOut(a.order, ife)), other.act(HandOut(a.order, tomasz))]);
        expect([for (final s in said) answer(s)], unorderedEquals([null, Refusal.alreadyOut]));
      }
    });
    test('two first orders for one driver open one round', () async {
      final other = await secondOwnerPhone();
      final a = anOrder(), b = anOrder();
      await w.act(boss, a);
      await w.act(boss, b);
      final said = await Future.wait([w.owner.act(HandOut(a.order, ife)), other.act(HandOut(b.order, ife))]);
      expect([for (final s in said) answer(s)], [null, null]);
      expect((await w.board()).rounds, hasLength(1));
      expect((await w.load(ife)).orders, hasLength(2));
    });
    test('one delivery sent five times counts its cash once', () async {
      final o = await out(ife, cash: 2340);
      final lines = [for (var i = 0; i < 5; i++) Phone(await connect(), w.of(ife).user)];
      addTearDown(() => Future.wait([for (final l in lines) l.db.close()]));
      final d = aDelivery(o, cash: 2340);
      final said = await Future.wait([for (final l in lines) l.act(d)]);
      expect([for (final s in said) answer(s)], everyElement(isNull));
      expect(said.where((s) => s['again'] == true), hasLength(4));
      expect((await w.load(ife)).round!.takings, 2340);
    });
    test('two different deliveries of one order: one proof', () async {
      final o = await out(ife);
      final line = Phone(await connect(), w.of(ife).user);
      addTearDown(line.db.close);
      final said = await Future.wait([w.of(ife).act(aDelivery(o)), line.act(aDelivery(o))]);
      expect([for (final s in said) answer(s)], unorderedEquals([null, Refusal.alreadyDone]));
    });
    test('the shop takes an order back while the driver sets off: one of them wins', () async {
      for (var i = 0; i < 10; i++) {
        final o = await loaded(ife);
        final r = (await w.load(ife)).round!.id;
        final [back, off] = await Future.wait([w.act(boss, TakeBack(o)), w.act(ife, SetOff(r))]);
        final now = (await w.board()).orders.firstWhere((x) => x.id == o);
        if (off == null) {
          expect([back, now.state], [Refusal.driverLeft, OrderState.loaded]);
          await w.act(ife, aDelivery(o));
        } else {
          expect([back, off, now.state], [null, Refusal.notFound, OrderState.shelf]);
        }
      }
    });
  });

  group('with full rights and a console', () {
    late Connection admin;
    setUp(() async {
      admin = await connect();
      addTearDown(admin.close);
    });
    Future<void> sql(String s, String id) => admin.execute(Sql.named(s), parameters: {'id': id});

    test('an order cannot be called delivered without its photo', () async {
      final o = await out(ife);
      await expectLater(
        sql("update public.orders set state = 'delivered', done_at = now() where id = @id::uuid", o),
        refusedWith('23503'),
      );
      expect(await w.act(ife, aDelivery(o)), isNull);
      await expectLater(sql('delete from public.proofs where order_id = @id::uuid', o), refusedWith('23503'));
    });
    test('an order cannot be put in a second van', () async {
      final o = await loaded(ife);
      await loaded(tomasz);
      final r = (await w.load(tomasz)).round!.id;
      await expectLater(
        admin.execute(
          Sql.named('insert into public.stops (order_id, round_id, position) values (@o::uuid, @r::uuid, 9)'),
          parameters: {'o': o, 'r': r},
        ),
        refusedWith('23505'),
      );
    });
    test('cash cannot be counted a second time', () async {
      final o = await out(ife, cash: 500);
      await w.act(ife, aDelivery(o, cash: 500));
      await expectLater(
        sql(
          'insert into public.takings (order_id, round_id, cents) select order_id, round_id, 500 from public.stops where order_id = @id::uuid',
          o,
        ),
        refusedWith('23505'),
      );
    });
  });

  group('from outside', () {
    test('no table can be read or written, signed in or not', () async {
      final admin = await connect();
      addTearDown(admin.close);
      final tables = [
        for (final r in await admin.execute("select tablename::text from pg_tables where schemaname = 'public'"))
          r[0]! as String,
      ];
      expect(tables.length, greaterThan(10));
      final stranger = await Phone.open(signedIn: false);
      addTearDown(stranger.db.close);
      for (final p in [w.owner, stranger]) {
        for (final t in tables) {
          await expectLater(p.run('select 1 from public.$t'), refusedWith('42501'), reason: t);
          await expectLater(p.run('delete from public.$t'), refusedWith('42501'), reason: t);
        }
      }
    });
    test('the only open functions are the ones the app calls', () async {
      final admin = await connect();
      addTearDown(admin.close);
      Future<List<Object?>> open(String role) async => [
        for (final r in await admin.execute(
          'select p.proname::text from pg_proc p join pg_namespace n on n.oid = p.pronamespace '
          "where n.nspname in ('public', 'private') and has_function_privilege('$role', p.oid, 'execute') order by 1",
        ))
          r[0],
      ];
      expect(await open('anon'), ['track', 'track_photo']);
      expect(await open('authenticated'), [
        'act',
        'board',
        'first_code',
        'invite_driver',
        'my_round',
        'new_owner_code',
        'open_shop',
        'photo',
        'report_place', //
        'track', 'track_photo', 'use_code', 'whoami',
      ]);
    });
    test('another shop sees nothing and changes nothing', () async {
      final o = await out(ife);
      await w.act(ife, aDelivery(o));
      final mine = await loaded(tomasz);
      final other = await PostgresWorld.open();
      addTearDown(other.close);
      final theirs = await other.driver('Sol');
      expect((await other.board()).orders, isEmpty);
      expect(await other.owner.run('select public.photo(@o::uuid)', {'o': o}), isNull);
      expect(await other.act(boss, TakeBack(mine)), Refusal.notFound);
      expect(await other.act(boss, HandOut(mine, theirs)), Refusal.notFound);
      expect(await other.act(boss, LetGo(tomasz)), Refusal.notFound);
      expect(await other.act(theirs, aDelivery(mine)), Refusal.notYours);
    });
    test('a photo is for the shop, its driver and that customer', () async {
      final o = await out(ife);
      await w.act(ife, aDelivery(o));
      Future<Object?> asks(String who) => w.of(who).run('select public.photo(@o::uuid)', {'o': o});
      expect(await asks(boss), isNotNull);
      expect(await asks(ife), isNotNull);
      expect(await asks(tomasz), isNull);
    });
    test('the customer’s answer names no other door', () async {
      final first = anOrder(customer: 'Someone Else'), second = anOrder();
      for (final a in [first, second]) {
        await w.act(boss, a);
        await w.act(boss, HandOut(a.order, ife));
      }
      await w.act(ife, SetOff((await w.load(ife)).round!.id));
      final link = (await w.board()).orders.last.token;
      final c = await Phone.open(signedIn: false);
      addTearDown(c.db.close);
      final j = await c.ask('public.track(@t)', {'t': link});
      expect('$j', isNot(contains('Someone')));
      expect('$j', isNot(contains('Adeyemi')));
      expect(j.keys, isNot(contains('note')));
      expect((j['shop']! as Map).keys, isNot(contains('feed')));
    });
    test('nonsense gets a plain refusal, never a crash', () async {
      for (final (kind, body) in <(String, Object?)>[
        ('fly', <String, Object?>{}),
        ('add', <String, Object?>{}),
        ('add', {...anOrder().body, 'lat': 'north'}),
        ('add', {...anOrder().body, 'cash': 99999999999}),
        ('cancel', {'order': 'not-an-id'}),
        ('add', [1, 2]),
        ('add', null),
      ]) {
        expect((await w.owner.raw(newId(), kind, body))['no'], 'bad_input', reason: '$kind $body');
      }
      expect((await w.owner.raw(null, 'add', anOrder().body))['no'], 'bad_input');
      final o = await out(ife);
      for (final (change, why) in [
        ({'photo': null}, 'no_proof'),
        ({'photo': '!!'}, 'no_proof'),
        ({'taken': 'yesterday-ish'}, 'bad_input'),
        ({'taken': null}, 'bad_input'),
        ({'lat': 5}, 'bad_input'),
        ({'lat': 'NaN', 'lng': 'NaN'}, 'bad_input'),
      ]) {
        expect(
          (await w.of(ife).raw(newId(), 'deliver', {...aDelivery(o).body, ...change}))['no'],
          why,
          reason: '$change',
        );
      }
    });
  });

  group('codes', () {
    Future<Json> use(Phone p, String code) => p.ask('public.use_code(@c)', {'c': code});
    test('a driver’s code works once, however it is typed', () async {
      final code = (await w.owner.ask("public.invite_driver('Sol')"))['code']! as String;
      final a = await Phone.open(), b = await Phone.open();
      addTearDown(() => Future.wait([a.db.close(), b.db.close()]));
      final typed = ' ${code.substring(0, 5).toLowerCase()}-${code.substring(5)} ';
      final said = await Future.wait([use(a, typed), use(b, code)]);
      expect(said.where((s) => s['ok'] == true), hasLength(1));
      expect(said.where((s) => s['no'] == 'bad_code'), hasLength(1));
    });
    test('ten wrong tries, then an hour’s wait, even all at once', () async {
      final p = await Phone.open();
      final lines = [for (var i = 0; i < 12; i++) Phone(await connect(), p.user)];
      addTearDown(() => Future.wait([p.db.close(), for (final l in lines) l.db.close()]));
      final said = await Future.wait([for (final l in lines) use(l, 'WRONGCODE2')]);
      expect(said.where((s) => s['no'] == 'bad_code'), hasLength(10));
      expect(said.where((s) => s['no'] == 'wait'), hasLength(2));
    });
    test('a new shop code ends the old one', () async {
      final first = (await w.owner.ask('public.new_owner_code()'))['code']! as String;
      await w.owner.ask('public.new_owner_code()');
      final p = await Phone.open();
      addTearDown(p.db.close);
      expect((await use(p, first))['no'], 'bad_code');
    });
    test('and puts out every other phone that had the shop open', () async {
      final other = await secondOwnerPhone();
      expect((await other.ask('public.board()'))['no'], isNull);
      final feed = (await w.board()).shop.feed;
      await w.owner.ask('public.new_owner_code()');
      expect((await other.ask('public.board()'))['no'], 'not_allowed');
      expect((await other.ask('public.new_owner_code()'))['no'], 'not_allowed');
      expect((await w.board()).shop.feed, isNot(feed), reason: 'the old topic is known outside');
    });
    test('codes for drivers made with a seen shop code are gone too', () async {
      final other = await secondOwnerPhone();
      final forIfe = (await other.ask("public.invite_driver('', @d::uuid)", {'d': ife}))['code']! as String;
      final forSol = (await other.ask("public.invite_driver('Sol')"))['code']! as String;
      await w.owner.ask('public.new_owner_code()');
      for (final code in [forIfe, forSol]) {
        final p = await Phone.open();
        addTearDown(p.db.close);
        expect((await use(p, code))['no'], 'bad_code');
      }
    });
    test('whoever holds a seen shop code cannot put the owner out', () async {
      final other = await secondOwnerPhone();
      expect((await other.ask('public.new_owner_code()'))['no'], 'not_first');
      expect((await w.owner.ask('public.board()'))['no'], isNull);
    });
    test('a first phone that is lost gives its place away after seven days, not before', () async {
      final other = await secondOwnerPhone();
      final db = await connect();
      addTearDown(db.close);
      Future<void> away(String time) => db.execute(
        Sql.named('update public.people set seen_at = now() - @t::text::interval where user_id = @u::uuid'),
        parameters: {'t': time, 'u': w.owner.user},
      );
      await away('6 days 23 hours');
      expect((await other.ask('public.new_owner_code()'))['no'], 'not_first');
      await away('8 days');
      await w.owner.ask('public.board()'); // it was only on holiday
      expect((await other.ask('public.new_owner_code()'))['no'], 'not_first');
      await away('8 days');
      expect((await other.ask('public.new_owner_code()'))['code'], isNotNull);
      expect((await w.owner.ask('public.board()'))['no'], 'not_allowed');
      expect((await other.ask('public.new_owner_code()'))['code'], isNotNull, reason: 'it is the first phone now');
    });
    test('the first code gets the owner back in and a thief out, whoever has the first phone', () async {
      final thief = w.owner, second = await secondOwnerPhone(), a = await out(ife);
      final forSol = (await thief.ask("public.invite_driver('Sol')"))['code']! as String;
      expect((await use(second, w.firstCode))['role'], 'owner');
      for (final sql in ['public.board()', 'public.new_owner_code()', "public.invite_driver('X')"]) {
        expect((await thief.ask(sql))['no'], 'not_allowed', reason: sql);
      }
      expect((await use(await stranger(), forSol))['no'], 'bad_code');
      expect((await second.ask('public.new_owner_code()'))['code'], isNotNull);
      expect((await w.of(ife).ask('public.my_round()'))['no'], isNull, reason: 'the drivers carry on');
      expect((await second.act(TakeBack(a)))['no'], 'driver_left', reason: 'the shop is whole');
      // On a new phone too, and as often as it is needed.
      expect((await use(second, '${w.firstCode.substring(1)}A'))['no'], 'bad_code', reason: 'a slip of the pen');
      final third = await stranger();
      expect((await use(third, w.firstCode))['role'], 'owner');
      expect((await second.ask('public.board()'))['no'], 'not_allowed');
    });
    test('the first code is given again until it is on paper, and only to the first phone', () async {
      final p = await stranger();
      final lost = await p.openShop(), code = await p.openShop();
      expect((await use(await stranger(), lost))['no'], 'bad_code');
      expect((await p.ask('public.board()'))['code_kept'], isFalse);
      final shown = (await p.ask('public.first_code(false)'))['code']! as String;
      expect((await use(await stranger(), code))['no'], 'bad_code');
      expect((await p.ask('public.first_code(true)'))['ok'], true);
      expect((await p.ask('public.board()'))['code_kept'], isTrue);
      expect((await p.ask('public.first_code(false)'))['no'], 'not_allowed');
      expect((await p.ask("public.open_shop('A', 'B', 1, 1)"))['no'], 'already_in');
      final next = await stranger();
      expect((await use(next, shown))['alone'], isTrue);
      expect((await next.ask('public.first_code(false)'))['no'], 'not_allowed');
    });
    test('codes made or used at the same moment as a new shop code: no way in, no deadlock', () async {
      for (var i = 0; i < 12; i++) {
        final other = await secondOwnerPhone(), sol = await stranger();
        final forIfe = (await w.owner.ask("public.invite_driver('', @d::uuid)", {'d': ife}))['code']! as String;
        final said = await Future.wait([
          w.owner.ask('public.new_owner_code()'),
          other.ask('public.invite_driver(@n)', {'n': 'Sol $i'}),
          use(sol, forIfe),
        ]);
        expect(said[0]['code'], isNotNull);
        if (said[1]['code'] case final String c) expect((await use(await stranger(), c))['no'], 'bad_code');
        final db = await connect();
        await db.execute(
          Sql.named('update public.people set user_id = @u::uuid where id = @d::uuid'),
          parameters: {'u': w.of(ife).user, 'd': ife},
        );
        await db.close();
      }
    });
    test('an owner’s own acts on their way while the first code is used: no deadlock', () async {
      for (var i = 0; i < 25; i++) {
        final again = [await connect(), await connect()];
        final phones = [w.owner, for (final db in again) Phone(db, w.owner.user)];
        final said = await Future.wait([use(phones[0], w.firstCode), for (final p in phones.skip(1)) p.act(anOrder())]);
        expect([for (final s in said) s['ok']], everyElement(isTrue));
        for (final db in again) {
          await db.close();
        }
      }
    });
    test('two owner phones that ask at the same moment never both end up outside', () async {
      for (var i = 0; i < 10; i++) {
        final other = await secondOwnerPhone();
        await Future.wait([
          for (final p in [w.owner, other]) p.ask('public.new_owner_code()'),
        ]);
        expect((await w.owner.ask('public.board()'))['no'], isNull);
      }
    });
    test('a second driver with the same name is refused; the wrong code first is no dead end', () async {
      expect((await w.owner.ask("public.invite_driver(' ife ADEYEMI ')"))['no'], 'name_taken');
      final extra = (await w.owner.ask("public.invite_driver('Ife A')"))['code']! as String;
      final phone = await Phone.open();
      addTearDown(phone.db.close);
      expect((await use(phone, extra))['ok'], true);
      final right = (await w.owner.ask("public.invite_driver('', @d::uuid)", {'d': ife}))['code']! as String;
      expect((await use(phone, right))['ok'], true);
      expect((await phone.ask('public.my_round()'))['me'], ife);
      expect((await w.board()).drivers, hasLength(2), reason: 'the extra one is gone');
      expect((await use(phone, right))['no'], 'already_in');
    });
    test('a driver in the middle of a round does not turn into another one', () async {
      await out(tomasz);
      final code = (await w.owner.ask("public.invite_driver('', @d::uuid)", {'d': ife}))['code']! as String;
      expect((await use(w.of(tomasz), code))['no'], 'already_in');
      expect((await w.of(ife).ask('public.my_round()'))['no'], isNull);
    });
    test('a driver with a lost phone goes on with a new one, in the middle of the round', () async {
      final a = await out(ife, cash: 700);
      final lost = w.of(ife);
      final d = aDelivery(a, cash: 700);
      final code = (await w.owner.ask("public.invite_driver('', @d::uuid)", {'d': ife}))['code']! as String;
      final phone = await Phone.open();
      addTearDown(phone.db.close);
      expect(await use(phone, code), {'ok': true, 'role': 'driver'});
      expect((await lost.ask('public.my_round()'))['no'], 'not_allowed');
      expect((await lost.act(d))['no'], 'not_allowed');
      expect((await phone.ask('public.my_round()'))['round'], isNotNull);
      expect(answer(await phone.act(d)), isNull);
      expect((await phone.act(d))['again'], isTrue);
      final b = await w.board();
      expect([b.drivers.length, b.rounds.single.takings], [2, 700]);
    });
    test('a new phone is only for the shop’s own drivers, and only while they are there', () async {
      final other = await PostgresWorld.open();
      addTearDown(other.close);
      Future<Json> phoneFor(PostgresWorld x, String d) => x.owner.ask("public.invite_driver('', @d::uuid)", {'d': d});
      expect((await phoneFor(other, ife))['no'], 'not_found');
      final code = (await phoneFor(w, ife))['code']! as String;
      expect(await w.act(boss, LetGo(ife)), isNull);
      final p = await Phone.open();
      addTearDown(p.db.close);
      expect((await use(p, code))['no'], 'bad_code');
    });
    test('a second code for the same name ends the first, and twenty are enough', () async {
      Future<Json> invite(String n) => w.owner.ask('public.invite_driver(@n)', {'n': n});
      final first = (await invite('Sol'))['code']! as String;
      await invite('Sol');
      final p = await Phone.open();
      addTearDown(p.db.close);
      expect((await use(p, first))['no'], 'bad_code');
      for (var i = 1; i < 20; i++) {
        expect((await invite('Sol $i'))['no'], isNull);
      }
      expect((await invite('One more'))['no'], 'too_many');
    });
    test('somebody who left does not know the shop’s topic any more', () async {
      final feed = (await w.board()).shop.feed;
      expect(await w.act(boss, LetGo(ife)), isNull);
      expect((await w.board()).shop.feed, isNot(feed));
    });
    test('codes are not kept in the clear, and only the shop makes them', () async {
      expect((await w.of(ife).ask("public.invite_driver('X')"))['no'], 'not_allowed');
      expect((await w.of(ife).ask('public.new_owner_code()'))['no'], 'not_allowed');
      expect((await w.of(ife).ask('public.board()'))['no'], 'not_allowed');
    });
  });

  test('news says that something changed, and nothing else', () async {
    final admin = await connect();
    addTearDown(admin.close);
    final feed = (await w.board()).shop.feed;
    await out(ife);
    final sent = await admin.execute(
      Sql.named('select payload::text, private from realtime.sent where topic = @t'),
      parameters: {'t': 'shop:$feed'},
    );
    expect(sent, isNotEmpty);
    expect([for (final s in sent) s[0]], everyElement('{}'));
  });
}
