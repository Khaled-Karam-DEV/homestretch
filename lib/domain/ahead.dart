import 'act.dart';
import 'order.dart';

/// The van as it will be once [a] has reached the shop. The driver sees this at
/// once, signal or not. It never says no: that is the shop's answer to give.
Load ahead(Load l, DriverAct a, DateTime now) {
  final r = l.round;
  if (r == null) return l;
  Load change(String order, Order Function(Order) how, {int cash = 0}) {
    if (!l.orders.any((o) => o.id == order && o.state == OrderState.loaded)) return l;
    final orders = [for (final o in l.orders) o.id == order ? how(o) : o];
    final over = !orders.any((o) => o.state == OrderState.loaded);
    return Load(
      me: l.me,
      shop: l.shop,
      orders: orders,
      round: r.copy(takings: r.takings + cash, finishedAt: over ? now : null),
    );
  }

  return switch (a) {
    SetOff() =>
      a.round == r.id && !r.left
          ? Load(
              me: l.me,
              shop: l.shop,
              orders: l.orders,
              round: r.copy(setOffAt: now),
            )
          : l,
    Deliver() => change(
      a.order,
      (o) => o.copy(state: OrderState.delivered, takenAt: a.takenAt, doneAt: now),
      cash: a.cash,
    ),
    BringBack() => change(a.order, (o) => o.copy(state: OrderState.shelf, returned: a.reason)),
  };
}

/// [fresh] from the shop, plus the doors of this round that were left without
/// delivering: the shop has those orders back, but they are still on the road
/// behind the van, and the road must not change under it.
Load withLeftDoors(Load fresh, Load? old) {
  final r = fresh.round;
  if (r == null || !r.left || old?.round?.id != r.id) return fresh;
  final there = {for (final o in fresh.orders) o.id};
  final left = [
    for (final o in old!.orders)
      if (!there.contains(o.id)) o.copy(state: OrderState.shelf),
  ];
  if (left.isEmpty) return fresh;
  return Load(
    me: fresh.me,
    shop: fresh.shop,
    round: r,
    orders: [...fresh.orders, ...left]..sort((a, b) => (a.position ?? 0).compareTo(b.position ?? 0)),
  );
}
