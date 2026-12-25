import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/demo_day.dart';
import 'package:homestretch/domain/order.dart';

import '../rules/world.dart';
import '../town.dart';

void main() {
  late DemoDay day;
  setUp(() async => day = await DemoDay.open(kinsale, (_) async => jpeg()));
  tearDown(() => day.close());

  Future<void> pass(int seconds) async {
    for (var i = 0; i < seconds * 20; i++) {
      day.tick(const Duration(milliseconds: 50));
      if (i % 4 == 0) await pumpEventQueue(times: 3);
    }
  }

  test('left alone, both rounds are finished within six minutes, by the rules', () async {
    await pass(360);
    final b = day.ledger.board();
    expect(b.rounds, hasLength(2));
    for (final r in b.rounds) {
      expect(r.over, isTrue, reason: r.name);
      expect(r.takings, b.stopsOf(r).fold(0, (s, o) => s + o.cash));
      for (final o in b.stopsOf(r)) {
        expect(o.state, OrderState.delivered);
        expect(o.away, lessThan(120));
      }
    }
    expect(b.orders.where((o) => o.state == OrderState.shelf), hasLength(3));
  });

  test('without signal Ife carries on, the shop does not know, and then it does', () async {
    await pass(16);
    expect(day.ife.van.load!.round!.left, isTrue);
    day.ife.setSignal(on: false);
    await pass(75);
    final mine = day.ife.van.load!.orders.where((o) => o.state == OrderState.delivered).length;
    int theirs() => day.ledger.load('ife').orders.where((o) => o.state == OrderState.delivered).length;
    expect(mine, greaterThan(0));
    expect(theirs(), 0);
    day.ife.setSignal(on: true);
    await pumpEventQueue();
    expect(theirs(), mine);
    expect(day.ife.van.waiting, isEmpty);
  });

  test('it stands still while it is paused', () async {
    await pass(20);
    final before = day.ife.fix.value!.place.lat;
    day.paused.value = true;
    await pass(5);
    expect(day.ife.fix.value!.place.lat, before);
  });
}
