import 'dart:math';
import 'dart:typed_data';

import 'act.dart';
import 'order.dart';
import 'refusal.dart';

class _Order {
  _Order(this.a, this.number, this.token, this.addedAt);
  final DateTime addedAt;
  final AddOrder a;
  final int number;
  final String token;
  OrderState state = OrderState.shelf;
  Reason? returned;
  DateTime? doneAt;
  _Round? round;
  int position = 0;
  Deliver? proof;
  DateTime? takenAt;
  bool get finished => state == OrderState.delivered || state == OrderState.cancelled;
}

class _Round {
  _Round(this.id, this.driver, this.openedAt);
  final String id;
  final Driver driver;
  final DateTime openedAt;
  DateTime? setOffAt, finishedAt;
  final takings = <String, int>{};
  final broughtBack = <_Order>[];

  VanPlace? van;
}

/// The rules of the shop, in memory. It says yes and no to the same things as
/// the database, in the same order, and the shared cases prove it. The demo
/// runs on it, and so does the driver's phone while it has no signal.
class Ledger {
  Ledger({required this.shopName, required this.home, required this.now, this.random});

  final String shopName;
  final Place home;
  final DateTime Function() now;
  final Random? random;

  static const owner = 'owner';
  final _drivers = <Driver>[];
  final _orders = <String, _Order>{};
  final _rounds = <_Round>[];
  final _acts = <String, (String, String, String)>{};
  int _next = 1;

  void addDriver(Driver d) => _drivers.add(d);

  /// Null is yes. [who] is [owner] or a driver's id.
  Refusal? act(String who, Act a) {
    if (who != owner && !_drivers.any((d) => d.id == who)) return Refusal.notAllowed;
    final mark = (who, a.kind, a.about);
    if (_acts[a.id] case final before?) return before == mark ? null : Refusal.badInput;
    final no = who == owner ? _owner(a) : _driver(who, a);
    if (no == null) _acts[a.id] = mark;
    return no;
  }

  Refusal? _owner(Act a) => switch (a) {
    AddOrder() => _add(a),
    CancelOrder() => _withOrder(a.order, (o) {
      if (o.state == OrderState.loaded) return Refusal.alreadyOut;
      o.state = OrderState.cancelled;
      o.doneAt = now();
      return null;
    }),
    HandOut() => _handOut(a),
    TakeBack() => _withOrder(a.order, (o) {
      if (o.state == OrderState.shelf) return Refusal.notOut;
      if (o.round!.setOffAt != null) return Refusal.driverLeft;
      _unload(o);
      return null;
    }),
    Arrange() => _arrange(a),
    LetGo() => _letGo(a),
    DriverAct() => Refusal.notAllowed,
  };

  Refusal? _withOrder(String id, Refusal? Function(_Order) then) {
    final o = _orders[id];
    if (o == null) return Refusal.notFound;
    return o.finished ? Refusal.alreadyDone : then(o);
  }

  /// Counted in letters as the database counts them, not in halves of them.
  static bool _text(String s, int most, {int least = 1}) {
    final n = s.trim().runes.length;
    return n >= least && n <= most;
  }

  static bool _onEarth(Place p) => p.lat.abs() <= 90 && p.lng.abs() <= 180;

  Refusal? _add(AddOrder a) {
    if (_orders.containsKey(a.order)) return Refusal.badInput;
    final yesterday = now().subtract(const Duration(days: 1));
    if (_orders.values.where((o) => !o.finished).length >= 500 ||
        _orders.values.where((o) => o.addedAt.isAfter(yesterday)).length >= 300) {
      return Refusal.tooMany;
    }
    final fine =
        _text(a.customer, 60) &&
        _text(a.street, 60) &&
        _text(a.items, 200) &&
        _text(a.note, 140, least: 0) && //
        a.cash >= 0 &&
        a.cash <= 500000 &&
        _onEarth(a.place);
    if (!fine) return Refusal.badInput;
    _orders[a.order] = _Order(a, _next++, newId(random).replaceAll('-', ''), now());
    return null;
  }

  _Round? _open(String driver) => _rounds.where((r) => r.driver.id == driver && r.finishedAt == null).firstOrNull;
  List<_Order> _stops(_Round r) => [
    for (final o in _orders.values)
      if (o.round == r) o,
  ]..sort((a, b) => a.position - b.position);

  Refusal? _handOut(HandOut a) {
    final driver = _drivers.where((d) => d.id == a.driver).firstOrNull;
    if (driver == null) return Refusal.notFound;
    return _withOrder(a.order, (o) {
      if (o.state == OrderState.loaded) return Refusal.alreadyOut;
      var r = _open(driver.id);
      if (r?.setOffAt != null) return Refusal.driverLeft;
      if (r == null) _rounds.add(r = _Round(newId(random), driver, now()));
      final stops = _stops(r);
      if (stops.length >= 40) return Refusal.vanFull;
      o
        ..round = r
        ..position = (stops.lastOrNull?.position ?? 0) + 1
        ..state = OrderState.loaded;
      return null;
    });
  }

  void _unload(_Order o) {
    final r = o.round!;
    o
      ..round = null
      ..state = OrderState.shelf;
    _finishIfEmpty(r);
  }

  void _finishIfEmpty(_Round r) {
    if (_stops(r).any((o) => o.state == OrderState.loaded)) return;
    r.van = null;
    if (r.setOffAt != null) {
      r.finishedAt = now();
    } else {
      _rounds.remove(r);
    }
  }

  Refusal? _arrange(Arrange a) {
    final r = _rounds.where((r) => r.id == a.round && r.finishedAt == null).firstOrNull;
    if (r == null) return Refusal.notFound;
    if (r.setOffAt != null) return Refusal.driverLeft;
    final here = {for (final o in _stops(r)) o.a.order};
    if (a.orders.length != here.length || !here.containsAll(a.orders) || a.orders.toSet().length != here.length) {
      return Refusal.changed;
    }
    for (final (i, id) in a.orders.indexed) {
      _orders[id]!.position = i + 1;
    }
    return null;
  }

  Refusal? _letGo(LetGo a) {
    final d = _drivers.where((d) => d.id == a.driver).firstOrNull;
    if (d == null) return Refusal.notFound;
    if (_open(d.id) != null) return Refusal.stillOut;
    _drivers.remove(d);
    return null;
  }

  Refusal? _driver(String who, Act a) => switch (a) {
    SetOff() => _setOff(who, a),
    Deliver() => _atTheDoor(who, a.order, (o, r) => _deliver(o, r, a)),
    BringBack() => _atTheDoor(who, a.order, (o, r) {
      o.returned = a.reason;
      r.broughtBack.add(o);
      _unload(o);
      return null;
    }),
    _ => Refusal.notAllowed,
  };

  Refusal? _setOff(String who, SetOff a) {
    final r = _open(who);
    if (r == null || r.id != a.round) return Refusal.notFound;
    if (r.setOffAt != null) return Refusal.alreadyDone;
    r.setOffAt = _between(r.openedAt, a.at ?? now(), now());
    return null;
  }

  /// A phone's clock can be wrong.
  static DateTime _between(DateTime first, DateTime t, DateTime last) =>
      t.isAfter(last) ? last : (t.isBefore(first) ? first : t);

  Refusal? _atTheDoor(String who, String order, Refusal? Function(_Order, _Round) then) {
    final o = _orders[order];
    if (o == null) return Refusal.notYours;
    if (o.finished) return Refusal.alreadyDone;
    final r = o.round;
    if (r == null || r.driver.id != who) return Refusal.notYours;
    return r.setOffAt == null ? Refusal.notStarted : then(o, r);
  }

  Refusal? _deliver(_Order o, _Round r, Deliver a) {
    if (!usablePhoto(a.photo)) return Refusal.noProof;
    if (a.cash != o.a.cash) return Refusal.wrongCash;
    if (a.place case final p? when !_onEarth(p)) return Refusal.badInput;
    final at = now();
    o
      ..proof = a
      ..takenAt = _between(r.setOffAt!, a.takenAt, at)
      ..state = OrderState.delivered
      ..doneAt = at;
    if (a.cash > 0) r.takings[a.order] = a.cash;
    _finishIfEmpty(r);
    return null;
  }

  Refusal? reportPlace(String who, Place p) {
    if (!_drivers.any((d) => d.id == who)) return Refusal.notAllowed;
    if (!_onEarth(p)) return Refusal.badInput;
    final r = _open(who);
    if (r?.setOffAt == null) return Refusal.notStarted;
    r!.van = VanPlace(p, now());
    return null;
  }

  static int metres(Place a, Place b) {
    final x = (a.lng - b.lng) * 111195 * cos((a.lat + b.lat) / 2 * pi / 180), y = (a.lat - b.lat) * 111195;
    return sqrt(x * x + y * y).round();
  }

  Order _show(_Order o, {bool withToken = false}) => Order(
    id: o.a.order,
    number: o.number,
    customer: o.a.customer.trim(),
    street: o.a.street.trim(),
    items: o.a.items.trim(),
    note: o.a.note.trim(), //
    place: o.a.place,
    cash: o.a.cash,
    state: o.state,
    returned: o.returned,
    doneAt: o.doneAt,
    token: withToken ? o.token : null,
    round: o.round?.id,
    position: o.round == null ? null : o.position,
    takenAt: o.takenAt,
    away: o.proof?.place == null ? null : metres(o.proof!.place!, o.a.place),
  );

  Round _showRound(_Round r) => Round(
    id: r.id,
    driver: r.driver.id,
    name: r.driver.name,
    setOffAt: r.setOffAt,
    finishedAt: r.finishedAt, //
    takings: r.takings.values.fold(0, (a, b) => a + b),
    van: r.van,
  );

  Shop get _shop => Shop(name: shopName, home: home, now: now());

  Board board() => Board(
    shop: _shop,
    drivers: [..._drivers]..sort((a, b) => a.name.compareTo(b.name)),
    rounds: [for (final r in _rounds) _showRound(r)],
    orders: [for (final o in _orders.values) _show(o, withToken: true)],
  );

  Load load(String who) {
    final last = _rounds.where((r) => r.driver.id == who && r.finishedAt != null).lastOrNull;
    final r = _open(who) ?? last;
    return Load(
      me: who,
      shop: _shop,
      round: r == null ? null : _showRound(r),
      owed: r?.setOffAt == null ? last?.takings.values.fold(0, (a, b) => a! + b) ?? 0 : 0,
      orders: r == null ? const [] : [for (final o in _stops(r)) _show(o)],
    );
  }

  Tracking? track(String token) {
    final o = _orders.values.where((o) => o.token == token).firstOrNull;
    if (o == null) return null;
    final r = o.round;
    final before = o.state == OrderState.loaded && r!.setOffAt != null
        ? _stops(r).where((x) => x.state == OrderState.loaded && x.position < o.position).length
        : null;
    double round3(double v) => (v * 1000).roundToDouble() / 1000;
    final van = before == null ? null : r!.van;
    // Near another door of the round it would show where somebody else lives.
    final near =
        before == 0 &&
        van != null &&
        ![..._stops(r!), ...r.broughtBack].any((x) => x != o && metres(van.place, x.a.place) < 150);
    return Tracking(
      shop: _shop,
      number: o.number,
      customer: o.a.customer.trim(),
      street: o.a.street.trim(),
      items: o.a.items.trim(),
      cash: o.a.cash, //
      door: o.a.place,
      state: o.state,
      returned: o.returned,
      before: before,
      driver: o.state == OrderState.loaded || o.state == OrderState.delivered ? r!.driver.name.split(' ').first : null,
      takenAt: o.takenAt,
      van: van == null
          ? null
          : VanPlace(near ? van.place : Place(round3(van.place.lat), round3(van.place.lng)), van.at, exact: near),
    );
  }

  Uint8List? photo(String order) => _orders[order]?.proof?.photo;
  Uint8List? trackPhoto(String token) => _orders.values.where((o) => o.token == token).firstOrNull?.proof?.photo;
}
