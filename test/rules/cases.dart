import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:test/test.dart';

import 'world.dart';

/// Every rule of the shop, once. Run against [LedgerWorld] and the database.
void rules(Future<World> Function() open) {
  late World w;
  late String ife, tomasz;
  setUp(() async {
    w = await open();
    ife = await w.driver('Ife Adeyemi');
    tomasz = await w.driver('Tomasz Wilk');
  });

  Future<void> yes(String who, Act a) async => expect(await w.act(who, a), isNull, reason: a.kind);
  Future<void> no(String who, Act a, Refusal why) async => expect(await w.act(who, a), why, reason: a.kind);
  Future<String> add({
    int cash = 0,
    String customer = 'Oonagh Breen',
    Place place = const Place(51.7053, -8.5210),
  }) async {
    final a = anOrder(cash: cash, customer: customer, place: place);
    await yes(boss, a);
    return a.order;
  }

  Future<Order> see(String id) async => (await w.board()).orders.firstWhere((o) => o.id == id);
  Future<Round> roundOf(String driver) async => (await w.load(driver)).round!;
  Future<List<String>> out(String driver, int n, {int cash = 0}) async {
    final ids = [for (var i = 0; i < n; i++) await add(cash: cash)];
    for (final id in ids) {
      await yes(boss, HandOut(id, driver));
    }
    await yes(driver, SetOff((await roundOf(driver)).id));
    return ids;
  }

  group('adding', () {
    test('gives the next number and a link of its own', () async {
      final a = await see(await add(cash: 2340)), b = await see(await add());
      expect([a.number, b.number], [1, 2]);
      expect(a.token, hasLength(32));
      expect(a.token, isNot(b.token));
      expect([a.state, a.cash, a.note], [OrderState.shelf, 2340, 'Green door, ring twice']);
    });
    test('refuses what cannot be an order', () async {
      for (final bad in [
        anOrder(customer: '  '),
        anOrder(customer: 'x' * 61),
        for (final empty in ['\n', '\t', '\u00a0 \u2003']) anOrder(customer: empty),
        anOrder(customer: '🥖' * 61),
        anOrder(cash: -1),
        anOrder(cash: 500001),
        anOrder(place: const Place(91, 0)),
      ]) {
        await no(boss, bad, Refusal.badInput);
      }
      expect((await w.board()).orders, isEmpty);
    });
    test('counts letters, not halves of them, and drops the space around', () async {
      expect((await see(await add(customer: '🥖' * 60))).customer, '🥖' * 60);
      expect((await see(await add(customer: '\u00a0Maeve\n'))).customer, 'Maeve');
    });
    test('has an end: three hundred orders in a day', () async {
      for (var i = 0; i < 300; i++) {
        await yes(boss, anOrder());
      }
      await no(boss, anOrder(), Refusal.tooMany);
    });
    test('a refused order does not use up a number', () async {
      await no(boss, anOrder(customer: ''), Refusal.badInput);
      expect((await see(await add())).number, 1);
    });
    test('the same order cannot be added twice under another act', () async {
      final a = anOrder();
      await yes(boss, a);
      await no(boss, anOrder(order: a.order), Refusal.badInput);
    });
  });

  group('one order, one van', () {
    test('a second driver is refused, and so is the same one again', () async {
      final o = await add();
      await yes(boss, HandOut(o, ife));
      await no(boss, HandOut(o, tomasz), Refusal.alreadyOut);
      await no(boss, HandOut(o, ife), Refusal.alreadyOut);
      expect((await w.load(ife)).orders.single.id, o);
      expect((await w.load(tomasz)).orders, isEmpty);
    });
    test('taken back, it can go to the other van, and the empty round is gone', () async {
      final o = await add();
      await no(boss, TakeBack(o), Refusal.notOut);
      await yes(boss, HandOut(o, ife));
      await yes(boss, TakeBack(o));
      expect((await w.board()).rounds, isEmpty);
      await yes(boss, HandOut(o, tomasz));
      expect((await see(o)).state, OrderState.loaded);
    });
    test('nothing goes into or out of a van that has left', () async {
      final [o] = await out(ife, 1);
      await no(boss, HandOut(await add(), ife), Refusal.driverLeft);
      await no(boss, TakeBack(o), Refusal.driverLeft);
      await no(boss, CancelOrder(o), Refusal.alreadyOut);
    });
    test('a van holds forty', () async {
      for (var i = 0; i < 40; i++) {
        await yes(boss, HandOut(await add(), ife));
      }
      await no(boss, HandOut(await add(), ife), Refusal.vanFull);
    });
    test('an order or a driver that is not there', () async {
      await no(boss, HandOut(newId(), ife), Refusal.notFound);
      await no(boss, HandOut(await add(), newId()), Refusal.notFound);
      await no(boss, CancelOrder(newId()), Refusal.notFound);
    });
  });

  group('the order of the doors', () {
    test('can be changed until the van leaves', () async {
      final ids = [for (var i = 0; i < 3; i++) await add()];
      for (final o in ids) {
        await yes(boss, HandOut(o, ife));
      }
      final r = await roundOf(ife), turned = ids.reversed.toList();
      await yes(boss, Arrange(r.id, turned));
      expect([for (final o in (await w.load(ife)).orders) o.id], turned);
      await yes(ife, SetOff(r.id));
      await no(boss, Arrange(r.id, ids), Refusal.driverLeft);
    });
    test('an old list changes nothing', () async {
      final a = await add(), b = await add(), c = await add();
      await yes(boss, HandOut(a, ife));
      await yes(boss, HandOut(b, ife));
      final r = await roundOf(ife);
      for (final list in [
        <String>[a],
        <String>[],
        <String>[a, a],
        <String>[a, c],
        <String>[a, b, b],
      ]) {
        await no(boss, Arrange(r.id, list), Refusal.changed);
      }
      await no(boss, Arrange(newId(), [a, b]), Refusal.notFound);
    });
  });

  group('delivered', () {
    test('needs a photo that is a photo', () async {
      final [o] = await out(ife, 1);
      final cut = jpeg()..last = 0;
      for (final bad in [jpeg(1023), jpeg(307201), cut]) {
        await no(ife, aDelivery(o, photo: bad), Refusal.noProof);
      }
      expect((await see(o)).state, OrderState.loaded);
      await yes(ife, aDelivery(o, photo: jpeg(307200)));
      expect((await see(o)).state, OrderState.delivered);
    });
    test('only from the van that has it, and only after it left', () async {
      final o = await add();
      await no(ife, aDelivery(o), Refusal.notYours);
      await no(ife, aDelivery(newId()), Refusal.notYours);
      await yes(boss, HandOut(o, ife));
      await no(ife, aDelivery(o), Refusal.notStarted);
      await yes(ife, SetOff((await roundOf(ife)).id));
      await no(tomasz, aDelivery(o), Refusal.notYours);
      await yes(ife, aDelivery(o));
      await no(ife, aDelivery(o), Refusal.alreadyDone);
      await no(ife, BringBack(o, Reason.nobody), Refusal.alreadyDone);
      await no(boss, HandOut(o, tomasz), Refusal.alreadyDone);
      await no(boss, CancelOrder(o), Refusal.alreadyDone);
    });
    test('the cash must be the cash of the order, and is counted once', () async {
      final [a, b] = await out(ife, 2, cash: 2340);
      await no(ife, aDelivery(a), Refusal.wrongCash);
      await no(ife, aDelivery(a, cash: 2341), Refusal.wrongCash);
      final d = aDelivery(a, cash: 2340);
      await yes(ife, d);
      await yes(ife, d); // the phone did not hear the first yes
      expect((await roundOf(ife)).takings, 2340);
      await yes(ife, aDelivery(b, cash: 2340));
      expect((await roundOf(ife)).takings, 4680);
    });
    test('a phone with a wrong clock cannot move the hour', () async {
      final before = DateTime.now().subtract(const Duration(minutes: 5));
      final [a, b] = await out(ife, 2);
      await yes(ife, aDelivery(a, taken: DateTime(2020)));
      await yes(ife, aDelivery(b, taken: DateTime(2099)));
      for (final id in [a, b]) {
        final t = (await see(id)).takenAt!;
        expect(t.isAfter(before) && t.isBefore(DateTime.now().add(const Duration(minutes: 5))), isTrue);
      }
    });
    test('says how far from the door the photo was', () async {
      final [a, b] = await out(ife, 2);
      await yes(ife, aDelivery(a, place: const Place(51.7063, -8.5210)));
      await yes(ife, aDelivery(b));
      expect((await see(a)).away, inInclusiveRange(110, 112));
      expect((await see(b)).away, isNull);
      await no(ife, aDelivery(b, place: const Place(95, 0)), Refusal.alreadyDone);
    });
  });

  group('the round', () {
    test('ends when the last order is dealt with', () async {
      final [a, b] = await out(ife, 2);
      await yes(ife, aDelivery(a));
      expect((await roundOf(ife)).over, isFalse);
      await yes(ife, BringBack(b, Reason.nobody));
      expect((await roundOf(ife)).over, isTrue);
      final back = await see(b);
      expect([back.state, back.returned, back.round], [OrderState.shelf, Reason.nobody, null]);
      await yes(boss, HandOut(b, tomasz));
      await yes(boss, HandOut(await add(), ife)); // a new round for Ife
      expect((await roundOf(ife)).left, isFalse);
    });
    test('starts once, and only by its own driver', () async {
      await yes(boss, HandOut(await add(), ife));
      final r = await roundOf(ife);
      await no(tomasz, SetOff(r.id), Refusal.notFound);
      await yes(ife, SetOff(r.id));
      await no(ife, SetOff(r.id), Refusal.alreadyDone);
    });
    test('left when the phone says it did, though the signal came back only later', () async {
      await yes(boss, HandOut(await add(), ife));
      final open = await roundOf(ife);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final left = DateTime.now();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      final taken = DateTime.now();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      await yes(ife, SetOff(open.id, at: left));
      final l = await w.load(ife);
      expect(l.round!.setOffAt!.difference(left).inMilliseconds.abs(), lessThan(5));
      await yes(ife, aDelivery(l.orders.single.id, taken: taken));
      expect((await see(l.orders.single.id)).takenAt!.difference(taken).inMilliseconds.abs(), lessThan(5));
    });
    test('cannot have left before it was opened, nor later than now', () async {
      final start = DateTime.now().subtract(const Duration(minutes: 1));
      for (final (who, clock) in [(ife, DateTime(2020)), (tomasz, DateTime(2099))]) {
        await yes(boss, HandOut(await add(), who));
        await yes(who, SetOff((await roundOf(who)).id, at: clock));
        final t = (await roundOf(who)).setOffAt!;
        expect(t.isAfter(start) && t.isBefore(DateTime.now().add(const Duration(minutes: 1))), isTrue);
      }
    });
    test('its cash is owed until the next one leaves', () async {
      final [a] = await out(ife, 1, cash: 2340);
      await yes(ife, aDelivery(a, cash: 2340));
      expect([(await roundOf(ife)).takings, (await w.load(ife)).owed], [2340, 0]);
      await yes(boss, HandOut(await add(), ife));
      expect([(await roundOf(ife)).takings, (await w.load(ife)).owed], [0, 2340]);
      expect((await w.load(tomasz)).owed, 0);
      await yes(ife, SetOff((await roundOf(ife)).id));
      expect((await w.load(ife)).owed, 0);
    });
    test('a driver with a round cannot be let go; without one, their phone is out', () async {
      final [o] = await out(ife, 1);
      await no(boss, LetGo(ife), Refusal.stillOut);
      await yes(ife, aDelivery(o));
      await yes(boss, LetGo(ife));
      await no(boss, LetGo(ife), Refusal.notFound);
      await no(ife, SetOff(newId()), Refusal.notAllowed);
      expect([for (final d in (await w.board()).drivers) d.id], [tomasz]);
    });
  });

  group('who may do what', () {
    test('a driver cannot do the shop’s work, nor the shop the driver’s', () async {
      final o = await add();
      for (final a in [
        anOrder(),
        CancelOrder(o),
        HandOut(o, ife),
        TakeBack(o),
        Arrange(newId(), [o]),
        LetGo(tomasz),
      ]) {
        await no(ife, a, Refusal.notAllowed);
      }
      for (final a in [SetOff(newId()), aDelivery(o), BringBack(o, Reason.refused)]) {
        await no(boss, a, Refusal.notAllowed);
      }
    });
  });

  group('the same act twice', () {
    test('happens once', () async {
      final a = anOrder();
      await yes(boss, a);
      await yes(boss, a);
      expect((await w.board()).orders, hasLength(1));
      final h = HandOut(a.order, ife);
      await yes(boss, h);
      await yes(boss, h);
    });
    test('its id cannot be used for something else', () async {
      final a = anOrder();
      await yes(boss, a);
      await no(boss, CancelOrder(a.order, id: a.id), Refusal.badInput);
      await no(ife, SetOff(newId(), id: a.id), Refusal.badInput);
    });
    test('a refusal is not remembered: the same act can work later', () async {
      final o = await add();
      await yes(boss, HandOut(o, ife));
      final d = aDelivery(o);
      await no(ife, d, Refusal.notStarted);
      await yes(ife, SetOff((await roundOf(ife)).id));
      await yes(ife, d);
    });
  });

  group('the customer', () {
    // Two doors half a kilometre apart, and the round has started.
    Future<(String, String)> two() async {
      final a = await add(), b = await add(place: const Place(51.7100, -8.5210));
      for (final o in [a, b]) {
        await yes(boss, HandOut(o, ife));
      }
      await yes(ife, SetOff((await roundOf(ife)).id));
      return (a, b);
    }

    test('sees the doors before theirs, never the exact van until they are next', () async {
      final (a, b) = await two();
      final link = (await see(b)).token!;
      await yesReport(w, ife, const Place(51.70561, -8.52149));
      var t = (await w.track(link))!;
      expect([t.before, t.driver, t.van!.exact], [1, 'Ife', false]);
      expect([t.van!.place.lat, t.van!.place.lng], [51.706, -8.521]);
      await yes(ife, aDelivery(a));
      t = (await w.track(link))!;
      // Next now, but the van still stands at the other customer's door.
      expect([t.before, t.van!.exact, t.van!.place.lat], [0, false, 51.706]);
      await yesReport(w, ife, const Place(51.70761, -8.52149));
      t = (await w.track(link))!;
      expect([t.before, t.van!.exact, t.van!.place.lat], [0, true, 51.70761]);
      expect(await w.trackPhoto(link), isNull);
      await yes(ife, aDelivery(b));
      t = (await w.track(link))!;
      expect([t.state, t.before, t.van], [OrderState.delivered, null, null]);
      expect(await w.trackPhoto(link), jpeg());
    });
    test('never sees the van at a door that was left, or at one that comes later', () async {
      final (a, b) = await two();
      final links = [
        for (final o in [a, b]) (await see(o)).token!,
      ];
      await yesReport(w, ife, const Place(51.70991, -8.52101)); // b first, although a is next
      expect((await w.track(links[0]))!.van!.exact, isFalse);
      await yesReport(w, ife, const Place(51.70531, -8.52101));
      expect((await w.track(links[0]))!.van!.exact, isTrue);
      await yes(ife, BringBack(a, Reason.nobody));
      expect((await w.track(links[1]))!.van!.exact, isFalse);
    });
    test('sees no van before it leaves, and nothing at all with a wrong link', () async {
      final o = await add();
      await yes(boss, HandOut(o, ife));
      final t = (await w.track((await see(o)).token!))!;
      expect([t.before, t.van, t.state], [null, null, OrderState.loaded]);
      expect(await w.track('0' * 32), isNull);
      expect(await w.track(''), isNull);
    });
  });

  group('the van', () {
    test('is only followed on a round, by the server’s clock', () async {
      expect(await w.report(ife, shopHome), Refusal.notStarted);
      expect(await w.report(boss, shopHome), Refusal.notAllowed);
      final [o] = await out(ife, 1);
      expect(await w.report(ife, const Place(0, 200)), Refusal.badInput);
      await yesReport(w, ife, const Place(51.60, -8.42));
      await yesReport(w, ife, const Place(51.70, -8.52));
      final van = (await roundOf(ife)).van!;
      expect(van.place.lat, 51.70);
      expect((await w.board()).shop.now.difference(van.at).inSeconds.abs(), lessThan(5));
      await yes(ife, aDelivery(o));
      expect((await roundOf(ife)).van, isNull);
    });
  });
}

Future<void> yesReport(World w, String who, Place p) async => expect(await w.report(who, p), isNull);
