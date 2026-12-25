import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../map/town.dart';
import 'look.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'town_shot.dart';

enum PinKind { shop, next, waiting, done, mine, picked }

class Pin {
  const Pin(this.at, this.kind, [this.text = '']);
  final Offset at;
  final PinKind kind;
  final String text;
}

class MapVan {
  const MapVan(this.at, {this.angle = 0, this.name = '', this.roughly = 0});
  final Offset at;
  final double angle;
  final String name;
  final double roughly; // metres it may be off, drawn as a ring
}

/// The real town, to move and pinch. North is up.
class TownMap extends StatefulWidget {
  const TownMap({
    required this.town,
    required this.paths,
    this.pins = const [],
    this.vans = const [],
    this.routes = const [],
    this.show,
    this.onPick,
    this.padding = const EdgeInsets.all(28),
    super.key,
  });
  final Town town;
  final TownPaths paths;
  final List<Pin> pins;
  final List<MapVan> vans;
  final List<List<Offset>> routes;
  final Rect? show; // the part to start on, in metres
  final ValueChanged<Offset>? onPick;
  final EdgeInsets padding;

  @override
  State<TownMap> createState() => _TownMapState();
}

class _TownMapState extends State<TownMap> with SingleTickerProviderStateMixin {
  /// A van is heard of once in a while. In between it rolls to where it was last seen.
  late final Ticker _ticker; // made at once: made late, it would be made while closing
  late List<MapVan> _vans = widget.vans;
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_roll);
  }

  void _roll(Duration t) {
    final s = min(.05, (t - _last).inMicroseconds / 1e6);
    _last = t;
    var still = true;
    setState(() {
      if (_goal case (final to, final zoom)) {
        final e = 1 - exp(-s * 3);
        _centre = Offset.lerp(_centre, to, e);
        _zoom += (zoom - _zoom) * e;
        still = (_centre! - to).distance * _zoom < .5 && (zoom / _zoom - 1).abs() < .002;
        if (still) _goal = null;
      }
      _vans = [
        for (final v in widget.vans)
          () {
            final old = _vans.where((o) => o.name == v.name).firstOrNull;
            final way = old == null ? Offset.zero : v.at - old.at;
            if (old == null || way.distance < .3 || way.distance > 900) {
              return MapVan(v.at, angle: old?.angle ?? v.angle, name: v.name, roughly: v.roughly);
            }
            still = false;
            return MapVan(
              old.at + way * (1 - exp(-s * 2.2)),
              angle: way.distance > 4 ? way.direction : old.angle,
              name: v.name,
              roughly: v.roughly,
            );
          }(),
      ];
    });
    if (still) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _shot.dispose();
    super.dispose();
  }

  final _shot = TownShot();
  Offset? _centre;
  double _zoom = 0;
  double _from = 1;
  Offset _hold = Offset.zero;
  Size _size = Size.zero;

  (Offset, double)? _goal; // where the view glides to

  (Offset, double) _fitted() {
    final r = widget.show ?? Rect.fromCenter(center: Offset.zero, width: 1600, height: 1200);
    final hole = widget.padding.deflateSize(_size);
    final zoom = min(hole.width / max(r.width, 120), hole.height / max(r.height, 120)).clamp(.12, 1.4);
    final shift = Offset(widget.padding.left - widget.padding.right, widget.padding.top - widget.padding.bottom) / 2;
    return (r.center - shift / zoom, zoom);
  }

  @override
  void didUpdateWidget(TownMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.show != widget.show && _size != Size.zero && !_touched) _goal = _fitted();
    if (calm(context)) {
      _vans = widget.vans;
      if (_goal case (final to, final zoom)) {
        _centre = to;
        _zoom = zoom;
      }
      _goal = null;
    } else if (!_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  Offset _metres(Offset p) => _centre! + (p - _size.center(Offset.zero)) / _zoom;

  bool _touched = false; // the person moved it, so it is theirs now

  void _to(double zoom, Offset hold, Offset at) => setState(() {
    _touched = true;
    _goal = null;
    _zoom = zoom.clamp(.12, 6);
    final c = hold - (at - _size.center(Offset.zero)) / _zoom, h = widget.town.half;
    _centre = Offset(c.dx.clamp(-h.dx, h.dx), c.dy.clamp(-h.dy, h.dy));
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      if (_size != box.biggest) {
        _size = box.biggest;
        final (to, zoom) = _fitted();
        _centre = to;
        _zoom = zoom;
        _goal = null;
      }
      return Listener(
        onPointerSignal: (e) {
          if (e is! PointerScrollEvent) return;
          GestureBinding.instance.pointerSignalResolver.register(
            e,
            (_) => _to(_zoom * pow(1.0015, -e.scrollDelta.dy), _metres(e.localPosition), e.localPosition),
          );
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // A tap from a screen reader has no place. Streets can be typed instead.
          excludeFromSemantics: true,
          onScaleStart: (d) {
            _from = _zoom;
            _hold = _metres(d.localFocalPoint);
          },
          onScaleUpdate: (d) => _to(_from * d.scale, _hold, d.localFocalPoint),
          onTapUp: widget.onPick == null ? null : (d) => widget.onPick!(_metres(d.localPosition)),
          child: CustomPaint(
            size: Size.infinite,
            painter: _TownPainter(
              widget,
              _vans,
              _centre!,
              _zoom,
              _shot,
              MediaQuery.devicePixelRatioOf(context),
              still: _goal == null,
            ),
          ),
        ),
      );
    },
  );
}

class _TownPainter extends CustomPainter {
  _TownPainter(this.map, this.vans, this.centre, this.zoom, this.shot, this.pixels, {required this.still});
  final TownShot shot;
  final double pixels;
  final bool still;
  final TownMap map;
  final List<MapVan> vans;
  final Offset centre;
  final double zoom;

  static Paint _line(Color c, double w) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = w;

  @override
  void paint(Canvas c, Size size) {
    c.clipRect(Offset.zero & size);
    c.drawColor(Tone.paving, BlendMode.src);
    Offset at(Offset p) => (p - centre) * zoom + size.center(Offset.zero);
    c.save();
    c.translate(size.width / 2, size.height / 2);
    c.scale(zoom);
    c.translate(-centre.dx, -centre.dy);
    final view = Rect.fromCenter(center: centre, width: size.width / zoom, height: size.height / zoom);
    shot.draw(c, map.paths, view, zoom * pixels, still: still);
    for (final r in map.routes) {
      final p = Path()..addPolygon(r, false);
      c.drawPath(p, _line(Tone.paint, 9 / zoom));
      c.drawPath(p, _line(Tone.tarmac, 6 / zoom));
    }
    c.restore();
    _names(c, size, at);
    for (final pin in map.pins.reversed) {
      _pin(c, at(pin.at), pin);
    }
    for (final v in vans) {
      final o = at(v.at);
      if (v.roughly > 0) {
        c.drawCircle(o, v.roughly * zoom, Paint()..color = Tone.van.withValues(alpha: .18));
        c.drawCircle(o, v.roughly * zoom, _line(Tone.van, 1.5));
      }
      drawVan(c, o, v.angle, 1.15);
      if (v.name.isNotEmpty) _label(c, v.name, o + const Offset(0, 28));
    }
  }

  void _pin(Canvas c, Offset o, Pin pin) {
    if (pin.kind == PinKind.shop && zoom < .5) {
      // From far away its name would lie over the doors around it.
      final box = Rect.fromCenter(center: o, width: 18, height: 18);
      c.drawRRect(RRect.fromRectAndRadius(box.inflate(2), const Radius.circular(4)), Paint()..color = Tone.paint);
      c.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(3)), Paint()..color = Tone.ink);
      return;
    }
    final (ground, ink) = switch (pin.kind) {
      PinKind.shop => (Tone.ink, Tone.paint),
      PinKind.next || PinKind.picked => (Tone.yellow, Tone.ink),
      PinKind.mine => (Tone.yellow, Tone.ink),
      PinKind.waiting => (Tone.paint, Tone.ink),
      PinKind.done => (Tone.van, Tone.paint),
    };
    final t = _text(pin.text, 15, ink);
    final r = Rect.fromCenter(center: o, width: max(26, t.width + 14), height: 27);
    final shape = RRect.fromRectAndRadius(r, const Radius.circular(4));
    c.drawRRect(shape.inflate(2), Paint()..color = Tone.tarmac);
    c.drawRRect(shape, Paint()..color = ground);
    t.paint(c, o - Offset(t.width / 2, t.height / 2 - 1));
  }

  void _label(Canvas c, String s, Offset o) {
    final t = _text(s, 13, Tone.paint);
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: o, width: t.width + 12, height: 20), const Radius.circular(4)),
      Paint()..color = Tone.done,
    );
    t.paint(c, o - Offset(t.width / 2, t.height / 2 - 1));
  }

  static final _texts = <String, TextPainter>{};
  static TextPainter _text(String s, double size, Color color) =>
      _texts.putIfAbsent('$s|$size|${color.toARGB32()}', () {
        if (_texts.length > 600) _texts.clear();
        return TextPainter(
          text: TextSpan(
            text: s,
            style: face(size, 700, color: color, height: 1),
          ),
          textDirection: TextDirection.ltr,
          textScaler: TextScaler.noScaling,
        )..layout();
      });

  /// Street names, where there is room for them.
  void _names(Canvas c, Size size, Offset Function(Offset) at) {
    if (zoom < .55) return;
    final taken = <Rect>[for (final p in map.pins) Rect.fromCenter(center: at(p.at), width: 60, height: 44)],
        done = <String, Offset>{};
    for (final r in map.paths.named) {
      final i = r.points.length ~/ 2,
          a = at(r.points[max(0, i - 1)]),
          b = at(r.points[min(i, r.points.length - 1)]),
          o = (a + b) / 2;
      if (!(Offset.zero & size).inflate(20).contains(o)) continue;
      if (done[r.name!] case final last? when (last - o).distance < 420) continue;
      final t = _text(r.name!, 12, Tone.quiet);
      if (r.length * zoom < t.width * .7) continue;
      var turn = (b - a).direction;
      if (turn > pi / 2) turn -= pi;
      if (turn < -pi / 2) turn += pi;
      final w = (t.width * cos(turn)).abs() + 14,
          h = (t.width * sin(turn)).abs() + 14,
          box = Rect.fromCenter(center: o, width: w, height: h);
      if (taken.any(box.overlaps)) continue;
      taken.add(box);
      done[r.name!] = o;
      c.save();
      c.translate(o.dx, o.dy);
      c.rotate(turn);
      c.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: const Offset(0, -1), width: t.width + 6, height: 14),
          const Radius.circular(3),
        ),
        Paint()..color = Tone.paint.withValues(alpha: .86),
      );
      t.paint(c, Offset(-t.width / 2, -t.height / 2));
      c.restore();
    }
  }

  @override
  bool shouldRepaint(_TownPainter old) => true;
}
