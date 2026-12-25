import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/data/keep.dart';
import 'package:homestretch/data/van.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/ledger.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';
import 'package:sembast/sembast_memory.dart';

import '../rules/world.dart';
import 'line.dart';

void main() {
  late Ledger ledger;
  late Line line;
  late DatabaseFactory phone;
  late List<String> orders;
  final open = <Van>[];

  Future<Van> switchOn() async {
    final v = Van(line, await Keep.open(phone, 'van.db'));
    open.add(v);
    await v.open();
    return v;
  }

  setUp(() {
    phone = newDatabaseFactoryMemory();
    ledger = Ledger(shopName: 'Nettle & Pike', home: shopHome, now: DateTime.now);
    final ife = Driver(newId(), 'Ife Adeyemi');
    ledger.addDriver(ife);
    line = Line(ledger, ife.id);
    orders = [];
    for (var i = 0; i < 3; i++) {
      final a = anOrder(cash: 1000);
      expect(ledger.act(boss, a), isNull);
      expect(ledger.act(boss, HandOut(a.order, ife.id)), isNull);
      orders.add(a.order);
    }
  });
  tearDown(() {
    for (final v in open) {
      v.dispose();
    }
    open.clear();
  });

  /// Waits for it, however busy the computer is.
  Future<void> until(bool Function() there) async {
    for (var i = 0; i < 1500 && !there(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(there(), isTrue);
  }

  Order seen(Van v, int i) => v.load!.orders.firstWhere((o) => o.id == orders[i]);

  test('a whole round without signal, through a closed app, arrives once and in order', () async {
    var v = await switchOn();
    line.cut = true;
    await v.act(SetOff(v.load!.round!.id));
    await v.act(aDelivery(orders[0], cash: 1000));
    await v.act(BringBack(orders[1], Reason.nobody));
    await v.send();
    expect(v.signal, isFalse);
    expect(
      [seen(v, 0).state, seen(v, 1).returned, v.load!.round!.takings],
      [OrderState.delivered, Reason.nobody, 1000],
    );
    expect(ledger.load(line.who).round!.left, isFalse, reason: 'the shop knows nothing yet');

    v = await switchOn(); // the battery died, the phone starts again, still no signal
    expect(v.waiting, hasLength(3));
    expect((v.waiting[1].act as Deliver).photo, jpeg());
    expect(seen(v, 0).state, OrderState.delivered);
    await v.act(aDelivery(orders[2], cash: 1000));
    expect(v.load!.round!.over, isTrue);

    line.cut = false;
    await v.send();
    expect([v.waiting, v.refused, v.signal], [isEmpty, isEmpty, isTrue]);
    expect(line.heard, hasLength(4));
    final truth = ledger.load(line.who);
    expect([truth.round!.takings, truth.round!.over], [2000, true]);
  });

  test('the yes gets lost: the phone asks again, and the cash is counted once', () async {
    final v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    line.loseAnswers = true;
    await v.act(aDelivery(orders[0], cash: 1000));
    await v.send();
    expect(v.waiting, hasLength(1));
    line.loseAnswers = false;
    await v.send();
    expect(v.waiting, isEmpty);
    expect(line.heard.toSet(), hasLength(2));
    expect(line.heard.length, greaterThan(2));
    expect([ledger.load(line.who).round!.takings, v.load!.round!.takings], [1000, 1000]);
  });

  test('a no stays, with its photo, until it is put away, and does not hold up the rest', () async {
    var v = await switchOn();
    line.cut = true;
    await v.act(SetOff(v.load!.round!.id));
    await v.act(aDelivery(orders[0], cash: 999));
    await v.act(aDelivery(orders[1], cash: 1000));
    line.cut = false;
    await v.send();
    await v.refresh();
    expect(v.waiting, isEmpty);
    expect(v.refused.single.refused, Refusal.wrongCash);
    expect([seen(v, 0).state, seen(v, 1).state], [OrderState.loaded, OrderState.delivered]);
    v = await switchOn();
    expect((v.refused.single.act as Deliver).photo, jpeg());
    await v.putAway(v.refused.single);
    v = await switchOn();
    expect(v.refused, isEmpty);
  });

  test('the sign-in ends in the middle of a round: the driver carries on, and a new code sends it all', () async {
    var v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    line.signedIn = false;
    await v.act(aDelivery(orders[0], cash: 1000));
    await v.send();
    expect([v.signedOut, v.waiting.length, seen(v, 0).state], [true, 1, OrderState.delivered]);
    line.signedIn = true;
    v = await switchOn();
    expect([v.signedOut, v.waiting.length], [false, 0]);
    expect(ledger.load(line.who).round!.takings, 1000);
  });

  test('another driver on this phone does not send, or use up, what the first one did', () async {
    var v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    line.cut = true;
    await v.act(aDelivery(orders[0], cash: 1000));
    await v.send();
    final first = line.who;
    final tomasz = Driver(newId(), 'Tomasz Wilk');
    ledger.addDriver(tomasz);
    line
      ..cut = false
      ..who = tomasz.id;
    v = Van(line, await Keep.open(phone, 'van.db', user: 'another account'));
    open.add(v);
    await v.open();
    expect([v.waiting.length, v.othersWaiting, v.refused.length], [0, 1, 0]);
    line.who = first;
    v = Van(line, await Keep.open(phone, 'van.db', user: 'the first one again'));
    open.add(v);
    await v.open();
    expect([v.waiting.length, v.othersWaiting], [0, 0]);
    expect(ledger.load(first).round!.takings, 1000);
  });

  test('a phone that is not let in forgets the round, but not the delivery', () async {
    var v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    line.letIn = false;
    await v.act(aDelivery(orders[0], cash: 1000));
    await v.send();
    expect([v.shutOut, v.load, v.waiting.length], [true, null, 1]);
    line.letIn = true;
    v = await switchOn();
    expect([v.shutOut, v.waiting.length], [false, 0]);
    expect(ledger.load(line.who).round!.takings, 1000);
  });

  test('the last place before the van stops is sent too, a moment later', () async {
    final v = Van(line, await Keep.open(phone, 'van.db'), reportEvery: const Duration(milliseconds: 60));
    open.add(v);
    await v.open();
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    for (final lat in [51.701, 51.702, 51.703]) {
      await v.seen(Fix(Place(lat, -8.5), DateTime.now()));
    }
    expect([for (final p in line.places) p.lat], [51.701]);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect([for (final p in line.places) p.lat], [51.701, 51.703]);
  });

  test('news that was already old does not undo what was done since', () async {
    final v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    final hold = line.hold = Completer<void>();
    final asked = v.refresh();
    await pumpEventQueue();
    line.hold = null;
    await v.act(aDelivery(orders[0], cash: 1000));
    await v.send();
    final states = <OrderState>{};
    v.addListener(() => states.add(seen(v, 0).state));
    hold.complete();
    await asked;
    expect(states, {OrderState.delivered});
  });

  test('a door that was left stays on the road behind the van', () async {
    final v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.act(BringBack(orders[0], Reason.address));
    await v.send();
    await v.refresh();
    expect([for (final o in v.load!.orders) o.id], orders);
    expect(seen(v, 0).returned, Reason.address);
    expect((await switchOn()).load!.orders, hasLength(3));
  });

  test('what waits goes out by itself once there is a signal, without a touch', () async {
    final v = await switchOn();
    line.cut = true;
    await v.act(SetOff(v.load!.round!.id));
    await v.send();
    expect([v.waiting.length, line.heard.length], [1, 0]);
    line.cut = false;
    await until(() => v.waiting.isEmpty);
    expect([v.waiting.length, line.heard.length, v.signal], [0, 1, true]);
  });

  test('without any news it still asks the shop now and then', () async {
    final v = Van(line, await Keep.open(phone, 'van.db'), askEvery: const Duration(milliseconds: 40));
    open.add(v);
    await v.open();
    final a = anOrder();
    ledger
      ..act(boss, a)
      ..act(boss, HandOut(a.order, line.who));
    await until(() => v.load!.orders.length == 4);
  });

  test('after a start without signal it asks whose phone this is before it sends', () async {
    var v = await switchOn();
    line.cut = true;
    await v.act(SetOff(v.load!.round!.id));
    v = await switchOn();
    final sol = Driver(newId(), 'Sol');
    ledger.addDriver(sol);
    line
      ..who = sol.id
      ..cut = false;
    await v.send();
    expect(line.heard, isEmpty);
    expect([v.waiting.length, v.othersWaiting], [0, 1]);
  });

  test('a no is still there after the app was closed', () async {
    final v = await switchOn();
    await v.act(SetOff(v.load!.round!.id));
    await v.act(aDelivery(orders[0], cash: 999));
    await v.send();
    line.cut = true;
    expect((await switchOn()).refused.single.refused, Refusal.wrongCash);
  });

  test('the shop hears where the van is only on a round, and not too often', () async {
    final v = await switchOn();
    final t = DateTime.now();
    await v.seen(Fix(shopHome, t));
    expect(line.places, isEmpty);
    await v.act(SetOff(v.load!.round!.id));
    for (var s = 0; s < 12; s++) {
      await v.seen(Fix(shopHome, t.add(Duration(seconds: s))));
    }
    expect(line.places, hasLength(3));
  });
}
