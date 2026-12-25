import 'dart:async';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../data/depot.dart';
import '../domain/order.dart';
import '../map/follow.dart';
import '../map/signs.dart';
import '../map/town.dart';
import '../map/unroll.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'town_shot.dart';

/// The road of one round: shop, doors, shop.
class Way {
  Way(Town town, Load load) : orders = load.orders {
    Offset at(Place p) => town.metres(p.lat, p.lng);
    final home = at(load.shop.home);
    unroll = Unroll(town, town.streets.drive([home, for (final o in orders) at(o.place), home]));
    turns = turnsOf(unroll);
    for (final (i, o) in orders.indexed) {
      final s = unroll.stops[i + 1], d = at(o.place) - unroll.line[s], a = unroll.heading[s];
      final side = d.dy * cos(a) - d.dx * sin(a);
      final left = houseAt(unroll, s, right: false), right = houseAt(unroll, s, right: true);
      final onRight = side.abs() > 3 ? side > 0 : right >= 0;
      _right.add(onRight);
      _houses.add(onRight ? right : left);
      _words.add([...roadWords(o.note), if (o.cash > 0) euros(o.cash)]);
    }
  }

  final List<Order> orders;
  late final Unroll unroll;
  late final List<Turn> turns;
  final _right = <bool>[], _houses = <int>[], _words = <List<String>>[];

  bool right(int door) => _right[door];
  double door(int i) => unroll.metresAt(i + 1);

  /// The last door behind the van, or the shop.
  double behind(int next) => next <= 0 ? 0 : door(next - 1);

  List<Door> doors(List<Order> now, Map<String, ui.Image> photos, double Function(String) fill) => [
    for (final (i, o) in now.indexed)
      Door(
        number: i + 1,
        at: unroll.stops[i + 1],
        right: _right[i],
        house: _houses[i],
        words: _words[i],
        done: o.state == OrderState.delivered,
        skipped: o.state != OrderState.delivered && o.state != OrderState.loaded,
        photo: photos[o.id],
        fill: fill(o.id),
      ),
  ];

  static String planOf(Load l) => '${l.round?.id} ${[for (final o in l.orders) o.id].join(' ')}';
}

/// What the driver has to know right now.
@immutable
class Ahead {
  const Ahead({required this.metres, this.turn, this.door, this.off = false});
  final int metres; // rounded, so that it does not flicker
  final Turn? turn; // comes before the door
  final int? door;
  final bool off;
  @override
  bool operator ==(Object other) =>
      other is Ahead && other.metres == metres && other.turn == turn && other.door == door && other.off == off;
  @override
  int get hashCode => Object.hash(metres, turn, door, off);
}

/// The round as one straight street, or as it lies in the town, and the way
/// from the one to the other.
class StreetView extends StatefulWidget {
  const StreetView({
    required this.town,
    required this.paths,
    required this.load,
    required this.fix,
    required this.straight,
    required this.photos,
    required this.padding,
    required this.ahead,
    super.key,
  });

  final Town town;
  final TownPaths paths;
  final Load load;
  final ValueListenable<Fix?> fix;
  final bool straight;
  final Map<String, Uint8List> photos;
  final EdgeInsets padding;
  final ValueNotifier<Ahead?> ahead;

  @override
  State<StreetView> createState() => StreetViewState();
}

class StreetViewState extends State<StreetView> with SingleTickerProviderStateMixin {
  late final Ticker _ticker; // made at once: made late, it would be made while closing
  late Way _way;
  late Follow _follow;
  String _plan = '';
  Duration _last = Duration.zero;
  double _van = 0, _straight = 0, _note = 0, _look = 0, _lookLeft = 0;
  int _next = -1;
  final _shot = TownShot();
  final _photos = <String, ui.Image>{};
  final _fills = <String, double>{};
  bool _calm = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    widget.fix.addListener(_seen);
    _straight = widget.straight ? 1 : 0;
    _note = _straight;
    _plot(first: true);
    _show(first: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _calm = calm(context);
  }

  @override
  void didUpdateWidget(StreetView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fix != widget.fix) {
      oldWidget.fix.removeListener(_seen);
      widget.fix.addListener(_seen);
    }
    if (oldWidget.straight != widget.straight && widget.straight) _note = 0;
    if (_plan != Way.planOf(widget.load)) _plot();
    final before = _next;
    _next = _nextDoor();
    if (_next != before && before >= 0) {
      _note = 0;
      _look = 0;
      _mix();
    }
    _show();
    _see();
    _wake();
  }

  int _nextDoor() => widget.load.orders.indexWhere((o) => o.state == OrderState.loaded);

  void _plot({bool first = false}) {
    _plan = Way.planOf(widget.load);
    _way = Way(widget.town, widget.load);
    _next = _nextDoor();
    _follow = Follow(_way.unroll);
    // Without a word from GPS the van stands at the last door it did.
    final left = widget.load.round?.left ?? false;
    _follow.metres = !left ? 0 : (_next < 0 ? _way.behind(widget.load.orders.length) : _way.behind(_next));
    _see();
    _van = _follow.metres;
    _look = 0;
    _mix();
  }

  Timer? _warm;

  /// The paint of the next doors is mixed while nothing moves.
  void _mix() {
    _warm?.cancel();
    _warm = Timer.periodic(const Duration(milliseconds: 90), (t) {
      final next = max(0, _next);
      for (final (n, d) in _way.doors(widget.load.orders, const {}, (_) => 0).indexed.skip(next).take(3)) {
        if (StreetPainter.warm('${d.number}', next: n == next)) return;
        for (final w in d.words) {
          if (StreetPainter.warm(w)) return;
        }
      }
      t.cancel();
    });
  }

  void _seen() {
    _see();
    _wake();
  }

  void _see() {
    final after = _way.behind(_next < 0 ? widget.load.orders.length : _next);
    final f = widget.fix.value;
    if ((widget.load.round?.left ?? false) && _next >= 0) {
      if (f != null) {
        _follow.see(widget.town.metres(f.place.lat, f.place.lng), after: after, until: _way.door(_next));
      }
      if (f == null || _follow.off > Follow.far) _follow.metres = max(_follow.metres, after);
    }
    _say();
  }

  void _say() {
    final m = _follow.metres;
    Ahead? now;
    if (_next >= 0) {
      final door = _way.door(_next);
      final turn = _way.turns.where((t) => t.at * Unroll.step > m + 4 && t.at * Unroll.step < door - 4).firstOrNull;
      final far = max(0.0, (turn == null ? door : turn.at * Unroll.step) - m);
      final off = widget.fix.value != null && _follow.off > Follow.far;
      now = Ahead(
        metres: far < 25 && turn == null ? 0 : max(10, (far / 10).round() * 10),
        turn: turn,
        door: _next,
        off: off,
      );
    }
    if (now == widget.ahead.value) return;
    // The words above belong to another widget, which may be building now.
    scheduleMicrotask(() {
      if (mounted) widget.ahead.value = now;
    });
  }

  /// Photos are made ready to paint. A new one is laid into its bay.
  void _show({bool first = false}) {
    for (final MapEntry(key: id, value: bytes) in widget.photos.entries) {
      if (_fills.containsKey(id)) continue;
      _fills[id] = first ? 1 : 0;
      unawaited(_decode(id, bytes));
    }
  }

  Future<void> _decode(String id, Uint8List bytes) async {
    try {
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 360);
      final image = (await codec.getNextFrame()).image;
      codec.dispose();
      if (!mounted) return image.dispose();
      _photos[id] = image;
      _wake();
    } on Object {
      // A photo that does not open leaves a plain green bay.
    }
  }

  void _wake() {
    if (_ticker.isActive || !mounted) return;
    _last = Duration.zero;
    unawaited(_ticker.start());
  }

  void _tick(Duration t) {
    final s = min(.05, (t - _last).inMicroseconds / 1e6);
    _last = t;
    setState(() {
      final goal = widget.straight ? 1.0 : 0.0;
      if (_calm) {
        // Less movement: things change places, they do not travel.
        _straight = goal;
        _van = _follow.metres;
        _note = 1;
        for (final id in _photos.keys) {
          _fills[id] = 1;
        }
      } else {
        _straight = goal > _straight ? min(goal, _straight + s / 2.4) : max(goal, _straight - s / 1.5);
        _van += (_follow.metres - _van) * (1 - exp(-s * 6));
        if (_straight > .8) _note = min(1, _note + s / .8);
        for (final id in _photos.keys) {
          _fills[id] = min(1, _fills[id]! + s / .55);
        }
      }
      if (_lookLeft > 0) {
        _lookLeft -= s;
      } else {
        _look *= _calm ? 0 : exp(-s * 5);
        if (_look.abs() < .1) _look = 0;
      }
      final still =
          _straight == goal &&
          (_van - _follow.metres).abs() < .05 &&
          (_note == 1 || !widget.straight) &&
          _look == 0 &&
          _photos.keys.every((id) => _fills[id] == 1);
      if (still) _ticker.stop();
    });
  }

  /// A finger on the street looks along it. Let go, it comes back to the van.
  void _drag(double pixels) {
    if (_straight < 1) return;
    _look = (_look + pixels / 9).clamp(-_van, _way.unroll.length - _van);
    _lookLeft = 4;
    _wake();
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.load.round?.left ?? false;
    return Semantics(
      label: widget.straight ? 'The round as one straight street' : 'The round on the map of ${widget.town.name}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragUpdate: (d) => _drag(d.delta.dy),
        child: CustomPaint(
          size: Size.infinite,
          painter: StreetPainter(
            town: widget.paths,
            unroll: _way.unroll,
            turns: _way.turns,
            doors: _way.doors(widget.load.orders, _photos, (id) => _fills[id] ?? 1),
            van: _van,
            eye: _van + _look,
            straight: _straight,
            shot: _shot,
            leaving: widget.straight,
            pixels: MediaQuery.devicePixelRatioOf(context),
            padding: widget.padding,
            paint3: left || widget.straight ? _note : 0,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.fix.removeListener(_seen);
    _ticker.dispose();
    _warm?.cancel();
    _shot.dispose();
    for (final i in _photos.values) {
      i.dispose();
    }
    super.dispose();
  }
}
