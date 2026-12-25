import 'dart:async';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:sembast/sembast_memory.dart';

import '../domain/act.dart';
import '../domain/ledger.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';
import '../map/town.dart';
import 'depot.dart';
import 'keep.dart';
import 'van.dart';

/// Draws what a camera would see at a door.
typedef DrawDoor = Future<Uint8List> Function(int seed);

/// An invented shop on an ordinary morning, in the real streets of Kinsale.
/// It lives in memory and obeys the same rules as the database. Two vans drive
/// by themselves, much faster than in life; everything they do goes through the
/// same phone memory and the same line to the shop as in the real app.
class DemoDay {
  DemoDay._(this.town, this.draw);

  static Future<DemoDay> open(Town town, DrawDoor draw) async {
    final day = DemoDay._(town, draw);
    await day._fill();
    return day;
  }

  final Town town;
  final DrawDoor draw;
  final _news = StreamController<void>.broadcast();
  var _clock = DateTime.now().copyWith(hour: 10, minute: 40, second: 0, millisecond: 0, microsecond: 0);
  late final Ledger ledger;
  late final DemoDriver ife, tomasz;
  late final ShopDepot shop = _DemoShop(this);

  /// Stops the vans while the visitor is busy with something.
  final paused = ValueNotifier(false);
  int holds = 0;

  static const _shopAt = Offset(-324, -131);
  static const _ifesDoors = [
    Offset(-316, -498), Offset(136, -403), Offset(72, -243), Offset(325, -58), //
    Offset(155, 109), Offset(101, 370), Offset(-247, 13), Offset(-363, 49),
  ];

  /// In the order of the doors, whichever way round that turns out to be.
  static const _people = [
    ('Aoife Lynch', 'Green door, ring twice', 'Bread, eggs, a bag of lemons', 2340),
    ('Marek Nowak', 'Mind the step', 'Two crates of seltzer, coffee', 0),
    ('Oonagh Breen', 'Leave it on the bench', 'Leeks, butter, smoked haddock', 1890),
    ('Priya Nair', 'Knock loudly', 'Rice, ginger, coriander, yoghurt', 0),
    ('Donal Keane', 'Round the back', 'Potatoes, a whole cabbage, bacon', 3175),
    ('Saoirse Flynn', 'Bell is broken, knock', 'Oat milk, pears, a birthday cake', 0),
    ('Colm Daly', 'Dog is friendly', 'Dog food, apples, brown bread', 1260),
    ('Bríd Casey', 'Next to the blue gate', 'Tea, scones, raspberry jam', 0),
  ];

  static const _tomaszDoors = [
    (Offset(-680, -177), 'Ruth Okafor', 'Side door', 'Onions, tomatoes, basil', 0),
    (Offset(-701, -280), 'Finbarr Walsh', 'Ring once', 'Porridge oats, honey', 940),
    (Offset(-413, -745), 'Hana Suzuki', '', 'Salmon, spring onions, limes', 0),
    (Offset(-322, -798), 'Gearóid Burke', 'Leave with number next door', 'Flour, yeast, sea salt', 1520),
  ];
  static const _shelf = [
    (Offset(-443, -159), 'Niamh Hurley', 'Top bell', 'Goat’s cheese, crackers, grapes', 1115),
    (Offset(-215, -217), 'Lukas Meyer', '', 'Carrots, celery, a chicken', 0),
    (Offset(-404, 507), 'Eithne Power', 'Up the steep steps', 'Marmalade, milk, two loaves', 860),
  ];

  DateTime now() => _clock;
  Place placeOf(Offset p) {
    final (lat, lng) = town.degrees(p);
    return Place(lat, lng);
  }

  Offset metres(Place p) => town.metres(p.lat, p.lng);

  void _must(Refusal? no) {
    if (no != null) throw StateError('The demo broke its own rules: ${no.code}');
  }

  Future<void> _fill() async {
    ledger = Ledger(shopName: 'Nettle & Pike', home: placeOf(_shopAt), now: now, random: Random(7));
    ife = await DemoDriver._open(this, const Driver('ife', 'Ife Adeyemi'), waitAtShop: 14, waitAtDoor: 12);
    tomasz = await DemoDriver._open(this, const Driver('tomasz', 'Tomasz Wilk'), waitAtShop: 6, waitAtDoor: 3);
    final start = _clock;
    _clock = start.subtract(const Duration(minutes: 55));
    String add(Offset p, String who, String note, String items, int cash) {
      final a = AddOrder(
        customer: who,
        street: town.streetAt(p) ?? town.name,
        items: items,
        note: note,
        place: placeOf(p),
        cash: cash,
        order: newId(ledger.random),
        id: newId(ledger.random),
      );
      _must(ledger.act(Ledger.owner, a));
      return a.order;
    }

    for (final (p, who, note, items, cash) in _tomaszDoors) {
      _must(ledger.act(Ledger.owner, HandOut(add(p, who, note, items, cash), tomasz.driver.id)));
    }
    final order = town.streets.order(_shopAt, _ifesDoors);
    for (final (n, i) in order.indexed) {
      final (who, note, items, cash) = _people[n];
      _must(ledger.act(Ledger.owner, HandOut(add(_ifesDoors[i], who, note, items, cash), ife.driver.id)));
    }
    for (final (p, who, note, items, cash) in _shelf) {
      add(p, who, note, items, cash);
    }
    // Tomasz has been on the road for a while.
    _clock = start.subtract(const Duration(minutes: 9));
    final round = ledger.load(tomasz.driver.id);
    _must(ledger.act(tomasz.driver.id, SetOff(round.round!.id)));
    _clock = start.subtract(const Duration(minutes: 3));
    final first = round.orders.first;
    _must(
      ledger.act(
        tomasz.driver.id,
        Deliver(first.id, photo: await draw(first.number), takenAt: _clock, cash: first.cash, place: first.place),
      ),
    );
    _clock = start;
    await ife.van.open();
    await tomasz.van.open();
  }

  /// The order whose customer the visitor looks over the shoulder of.
  Order get followed => ledger.board().orders.firstWhere((o) => o.customer == 'Oonagh Breen');
  CustomerDepot customer(Order o) => _DemoCustomer(this, o.token!);

  void _changed() {
    if (!_news.isClosed) _news.add(null);
  }

  /// Moves the day on. [real] is the time that passed for the visitor.
  void tick(Duration real) {
    if (paused.value || holds > 0) return;
    final s = min(.1, real.inMicroseconds / 1e6);
    _clock = _clock.add(Duration(microseconds: (s * 1e6).round()));
    ife._tick(s);
    tomasz._tick(s);
  }

  void close() {
    ife.van.dispose();
    tomasz.van.dispose();
    unawaited(_news.close());
  }
}

/// A driver who knows what to do, until the visitor takes the wheel.
class DemoDriver implements DriverDepot {
  DemoDriver._(this._day, this.driver, this._waitAtShop, this._waitAtDoor);

  static Future<DemoDriver> _open(
    DemoDay day,
    Driver who, {
    required double waitAtShop,
    required double waitAtDoor,
  }) async {
    day.ledger.addDriver(who);
    final d = DemoDriver._(day, who, waitAtShop, waitAtDoor);
    final keep = await Keep.open(newDatabaseFactoryMemory(), '${who.id}.db');
    return d..van = Van(d, keep, now: day.now, reportEvery: const Duration(seconds: 1));
  }

  final DemoDay _day;
  final Driver driver;
  final double _waitAtShop, _waitAtDoor;
  late final Van van;

  /// What the phone's GPS would say.
  final fix = ValueNotifier<Fix?>(null);

  /// Seconds until the demo does the next thing itself, while the van stands.
  final standing = ValueNotifier<int?>(null);

  /// The visitor's switch. Off, nothing gets in or out of this phone.
  final signal = ValueNotifier(true);
  void setSignal({required bool on}) {
    signal.value = on;
    if (on) unawaited(van.send().then((_) => van.refresh()));
  }

  Drive? _drive;
  String _plan = '';
  double _metres = 0, _speed = 0, _stood = 0;
  bool _busy = false;
  static const _fastest = 40.0; // metres a second: a demo, not a driver

  void _tick(double s) {
    final l = van.load, r = l?.round;
    if (l == null || r == null || r.over) {
      standing.value = null;
      _stood = 0;
      return;
    }
    final plan = '${r.id} ${[for (final o in l.orders) o.id].join(' ')}';
    if (plan != _plan) {
      final fresh = !_plan.startsWith(r.id);
      _plan = plan;
      final shop = _day.metres(l.shop.home);
      _drive = _day.town.streets.drive([shop, for (final o in l.orders) _day.metres(o.place), shop]);
      if (fresh) {
        final done = l.orders.lastIndexWhere((o) => o.state != OrderState.loaded);
        _metres = r.left ? _drive!.along[_drive!.stops[done + 1]] : 0;
        _speed = _stood = 0;
      }
      _tell();
    }
    if (!r.left) return _stand(s, _waitAtShop, () => SetOff(r.id));
    final next = l.orders.indexWhere((o) => o.state == OrderState.loaded);
    if (next < 0) return;
    final to = _drive!.along[_drive!.stops[next + 1]], left = to - _metres;
    if (left < .3) {
      final o = l.orders[next];
      return _stand(s, _waitAtDoor, () => photograph(o));
    }
    standing.value = null;
    _stood = 0;
    // Pulls away gently and slows down in time.
    _speed = min(min(_speed + 14 * s, _fastest), sqrt(2 * 11 * left) + .4);
    _metres = min(to, _metres + _speed * s);
    _tell();
  }

  void _stand(double s, double wait, FutureOr<DriverAct> Function() then) {
    _speed = 0;
    _stood += s;
    standing.value = max(0, (wait - _stood).ceil());
    if (_stood < wait || _busy) return;
    _busy = true;
    Future.sync(then).then(van.act).whenComplete(() {
      _busy = false;
      _stood = 0;
    });
  }

  Future<Deliver> photograph(Order o) async =>
      Deliver(o.id, photo: await _day.draw(o.number), takenAt: _day.now(), cash: o.cash, place: fix.value?.place);

  void _tell() {
    final d = _drive!;
    var i = 1;
    while (i < d.path.length - 1 && d.along[i] < _metres) {
      i++;
    }
    final a = d.along[i - 1], b = d.along[i];
    final p = Offset.lerp(d.path[i - 1], d.path[i], b == a ? 1 : ((_metres - a) / (b - a)).clamp(0, 1))!;
    final f = fix.value = Fix(_day.placeOf(p), _day.now());
    unawaited(van.seen(f));
  }

  void _listenFirst() {
    if (!signal.value) throw const Unreachable('the visitor cut the signal');
  }

  @override
  Stream<void> get news => _day._news.stream.where((_) => signal.value);
  @override
  Future<Load> load() async {
    _listenFirst();
    return _day.ledger.load(driver.id);
  }

  @override
  Future<Refusal?> act(DriverAct a) async {
    _listenFirst();
    final no = _day.ledger.act(driver.id, a);
    _day._changed();
    return no;
  }

  @override
  Future<void> report(Place p) async {
    _listenFirst();
    if (_day.ledger.reportPlace(driver.id, p) == null) _day._changed();
  }
}

class _DemoShop implements ShopDepot {
  _DemoShop(this._day);
  final DemoDay _day;
  @override
  Stream<void> get news => _day._news.stream;
  @override
  Future<Board> board() async => _day.ledger.board();
  @override
  Future<Refusal?> act(Act a) async {
    final no = _day.ledger.act(Ledger.owner, a);
    _day._changed();
    return no;
  }

  @override
  Future<Uint8List?> photo(String order) async => _day.ledger.photo(order);
  @override
  Future<Board> earlier([DateTime? before]) async => throw const Unreachable('the demo has one morning');
  @override
  Future<(String?, Refusal?)> invite(String name, {String? driver}) async => (null, Refusal.notAllowed);
  @override
  Future<(String?, Refusal?)> newCode() async => (null, Refusal.notAllowed);
  @override
  Future<(String?, Refusal?)> firstCode({bool kept = false}) async => (null, Refusal.notAllowed);
  @override
  String? link(Order o) => '#/t/${o.token}';
}

class _DemoCustomer implements CustomerDepot {
  _DemoCustomer(this._day, this._token);
  final DemoDay _day;
  final String _token;
  @override
  Stream<void> get news => _day._news.stream;
  @override
  Future<Tracking?> track() async => _day.ledger.track(_token);
  @override
  Future<Uint8List?> photo() async => _day.ledger.trackPhoto(_token);
}
