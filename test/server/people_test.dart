@Tags(['server'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/data/keep.dart';
import 'package:homestretch/data/supabase_depot.dart';
import 'package:homestretch/data/van.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:sembast/sembast_memory.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../rules/world.dart';

/// Several people at once against a real Supabase: its accounts, its functions
/// over HTTP and its live channel, with the very classes the app uses.
void main() {
  final url = Platform.environment['SUPABASE_URL'], key = Platform.environment['SUPABASE_KEY'];
  if (url == null || key == null) {
    test('the real server', () {}, skip: 'SUPABASE_URL and SUPABASE_KEY are not set');
    return;
  }

  final wires = <Wire>[];
  Future<Wire> phone() async {
    final w = Wire(SupabaseClient(url, key, authOptions: const AuthClientOptions(authFlowType: AuthFlowType.implicit)));
    wires.add(w);
    await w.signIn();
    return w;
  }

  tearDown(() async {
    for (final w in wires) {
      await w.client.dispose();
    }
    wires.clear();
  });

  Future<(Wire, SupabaseShop)> aShop() async {
    final w = await phone();
    final j = await w.map('open_shop', {
      'shop_name': 'Nettle & Pike',
      'owner_name': 'Sheila',
      'at_lat': shopHome.lat,
      'at_lng': shopHome.lng,
    });
    expect(Wire.answer(j), isNull);
    return (w, SupabaseShop(w, 'https://shop.test/'));
  }

  Future<(Wire, String)> aDriver(SupabaseShop shop, String name) async {
    final (code, no) = await shop.invite(name);
    expect(no, isNull);
    final w = await phone();
    expect(Wire.answer(await w.map('use_code', {'code': code})), isNull);
    return (w, (await shop.board()).drivers.firstWhere((d) => d.name == name).id);
  }

  Future<void> until(String what, bool Function() ok) async {
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (!ok()) {
      if (DateTime.now().isAfter(end)) fail('waited for: $what');
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  test('an order goes from the shelf to the door, and everybody hears of it', () async {
    final (_, shop) = await aShop();
    final (ife, ifeId) = await aDriver(shop, 'Ife');
    var shopNews = 0, customerNews = 0;
    shop.news.listen((_) => shopNews++);

    final add = anOrder(cash: 1890);
    expect(await shop.act(add), isNull);
    final token = (await shop.board()).orders.single.token!;
    expect(shop.link((await shop.board()).orders.single), 'https://shop.test/#/t/$token');

    // The customer has only the link. No account.
    final open = Wire(SupabaseClient(url, key));
    wires.add(open);
    final customer = SupabaseCustomer(open, token);
    customer.news.listen((_) => customerNews++);
    expect((await customer.track())!.state, OrderState.shelf);
    await until('both channels to open', () => customerNews > 0 && shopNews > 0);

    final van = Van(SupabaseDriver(ife), await Keep.open(newDatabaseFactoryMemory(), 'v'));
    await van.open();
    expect(van.load!.round, isNull);

    customerNews = 0;
    expect(await shop.act(HandOut(add.order, ifeId)), isNull);
    await until('the van to hear of its order', () => van.load?.orders.length == 1);
    await until('the customer to hear', () => customerNews > 0);

    await van.act(SetOff(van.load!.round!.id));
    await van.act(Deliver(add.order, photo: jpeg(200 * 1024), takenAt: DateTime.now(), cash: 1890));
    await until('the van to have sent everything', () => van.waiting.isEmpty);
    expect(van.refused, isEmpty);

    final t = (await customer.track())!;
    expect(t.state, OrderState.delivered);
    expect(await customer.photo(), jpeg(200 * 1024));
    expect(await shop.photo(add.order), jpeg(200 * 1024));
    expect((await shop.board()).rounds.single.takings, 1890);
    van.dispose();
  });

  test('ten phones ask for one order at the same moment, and one gets it', () async {
    final (_, shop) = await aShop();
    final (_, a) = await aDriver(shop, 'Ife');
    final (_, b) = await aDriver(shop, 'Tomasz');
    final add = anOrder();
    await shop.act(add);
    final said = await Future.wait([for (var i = 0; i < 10; i++) shop.act(HandOut(add.order, i.isEven ? a : b))]);
    expect(said.where((r) => r == null), hasLength(1));
    expect(said.whereType<Refusal>().toSet(), {Refusal.alreadyOut});
    expect((await shop.board()).rounds.where((r) => !r.over), hasLength(1));
  });

  test('one delivery sent eight times at once is one delivery', () async {
    final (_, shop) = await aShop();
    final (ife, id) = await aDriver(shop, 'Ife');
    final add = anOrder(cash: 500);
    await shop.act(add);
    await shop.act(HandOut(add.order, id));
    final driver = SupabaseDriver(ife);
    await driver.act(SetOff((await driver.load()).round!.id));
    final d = Deliver(add.order, photo: jpeg(), takenAt: DateTime.now(), cash: 500);
    expect(await Future.wait([for (var i = 0; i < 8; i++) driver.act(d)]), everyElement(isNull));
    expect((await shop.board()).rounds.single.takings, 500);
  });

  test('nobody reaches past the functions, or into another shop', () async {
    final (one, shop) = await aShop();
    final (_, other) = await aShop();
    final (ife, _) = await aDriver(shop, 'Ife');
    final add = anOrder();
    await shop.act(add);
    expect((await other.board()).orders, isEmpty);
    expect(await other.act(CancelOrder(add.order)), isNotNull);
    expect(await other.photo(add.order), isNull);
    expect(await SupabaseDriver(ife).act(SetOff(newId())), isNotNull);
    await expectLater(SupabaseShop(ife, '').board(), throwsA(isA<ShutOut>()));
    for (final w in [one, ife]) {
      for (final table in ['shops', 'orders', 'stops', 'proofs', 'takings', 'acts', 'members']) {
        await expectLater(w.client.from(table).select(), throwsA(isA<PostgrestException>()), reason: table);
      }
    }
  });

  test('a driver whose phone is lost goes on with a new one', () async {
    final (_, shop) = await aShop();
    final (old, id) = await aDriver(shop, 'Ife');
    final add = anOrder(cash: 500);
    await shop.act(add);
    await shop.act(HandOut(add.order, id));
    await SupabaseDriver(old).act(SetOff((await SupabaseDriver(old).load()).round!.id));
    final (code, no) = await shop.invite('', driver: id);
    expect(no, isNull);
    final fresh = await phone();
    expect(Wire.answer(await fresh.map('use_code', {'code': code})), isNull);
    final d = Deliver(add.order, photo: jpeg(), takenAt: DateTime.now(), cash: 500);
    await expectLater(SupabaseDriver(old).act(d), throwsA(isA<ShutOut>()));
    expect((await SupabaseDriver(fresh).load()).orders.single.id, add.order);
    expect(await SupabaseDriver(fresh).act(d), isNull);
    expect((await shop.board()).rounds.single.takings, 500);
  });

  test('a driver who was let go is shut out, and a used code is worth nothing', () async {
    final (_, shop) = await aShop();
    final (code, _) = await shop.invite('Ife');
    final ife = await phone();
    expect(Wire.answer(await ife.map('use_code', {'code': code})), isNull);
    expect(Wire.answer(await (await phone()).map('use_code', {'code': code})), Refusal.badCode);
    await SupabaseDriver(ife).load();
    expect(await shop.act(LetGo((await shop.board()).drivers.single.id)), isNull);
    await expectLater(SupabaseDriver(ife).load(), throwsA(isA<ShutOut>()));
  });
}
