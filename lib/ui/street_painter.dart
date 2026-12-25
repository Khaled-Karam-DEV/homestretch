import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../map/signs.dart';
import '../map/town.dart';
import '../map/unroll.dart';
import 'look.dart';
import 'town_shot.dart';

/// A door on the round, as the street shows it.
class Door {
  const Door({
    required this.number,
    required this.at,
    required this.right,
    this.words = const [],
    this.photo,
    this.done = false,
    this.skipped = false,
    this.fill = 1,
    this.house = -1,
  });
  final int number, at;
  final bool right, done, skipped;
  final List<String> words;
  final ui.Image? photo;
  final int house; // which building of the town it is
  final double fill; // 0 to 1 while the photo is laid into the bay
}

/// Looks down on the street from behind the van.
class Lens {
  Lens({required this.centre, required this.at, required this.zoom, required double tilt})
    : _s = sin(tilt),
      _c = cos(tilt),
      _far = 840 / zoom;
  final Offset centre, at; // a place in the town, and where it stands on the screen
  final double zoom, _s, _c, _far;

  /// How much smaller things are there. Below [near] is behind the viewer.
  double depth(Offset p, [double z = 0]) => 1 - ((p.dy - centre.dy) * _s + z * _c) / _far;
  static const near = .12;

  Offset call(Offset p, [double z = 0]) {
    final w = max(near, depth(p, z));
    return Offset(at.dx + zoom * (p.dx - centre.dx) / w, at.dy + zoom * ((p.dy - centre.dy) * _c - z * _s) / w);
  }

  /// The same for everything that lies flat, as one matrix.
  Float64List get ground {
    final k = -_s / _far, x = -centre.dx, y = -centre.dy;
    // Columns of a 4 x 4 matrix acting on (px, py, 0, 1).
    return Float64List.fromList([
      zoom, 0, 0, 0, //
      at.dx * k, zoom * _c + at.dy * k, 0, k, //
      0, 0, 1, 0, //
      zoom * x + at.dx * (1 + k * y), zoom * _c * y + at.dy * (1 + k * y), 0, 1 + k * y,
    ]);
  }

  /// How far ahead the top of the screen reaches, in metres.
  double get reach {
    final up = at.dy / zoom, d = _c - up * _s / _far;
    return d <= .02 ? 900 : min(900, up / d);
  }

  double get behind => _s == 0 ? 900 : min(900, (1 - near * 1.4) * _far / _s);
}

/// The town's flat shapes, made once.
class TownPaths {
  TownPaths(Town t)
    : half = t.half,
      named = [
        for (final r in t.roads)
          if (r.name != null && r.kind >= -1) r,
      ]..sort((a, b) => b.kind - a.kind),
      land = _all(t.land),
      green = _all(t.green),
      piers = _lines(t.piers),
      houses = _all(t.buildings),
      roads = [
        for (var k = -3; k <= 3; k++)
          _lines([
            for (final r in t.roads)
              if (r.kind == k) r.points,
          ]),
      ];
  final Offset half;
  final List<Road> named; // the wide ones first
  final Path land, green, piers, houses;
  final List<Path> roads;
  static Path _all(List<List<Offset>> s) => Path()..addAll(s, true);
  static Path _lines(List<List<Offset>> s) => Path()..addAll(s, false);
}

extension on Path {
  void addAll(List<List<Offset>> shapes, bool close) {
    for (final s in shapes) {
      addPolygon(s, close);
    }
  }
}

/// The land, the fields, the houses and the roads, in metres.
void drawTown(Canvas c, TownPaths town, double zoom) {
  Paint fill(Color t) => Paint()..color = t;
  c.drawPath(town.land, Paint()..color = Tone.paving);
  c.drawPath(town.green, fill(Tone.field));
  Paint line(Color t, double w) => Paint()
    ..color = t
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round
    ..strokeWidth = max(w, 1 / zoom);
  c.drawPath(town.piers, line(Tone.kerb, 3));
  c.drawPath(town.houses, fill(const Color(0xFFC4BFB2)));
  const widths = [2.0, 1.5, 4.0, 4.5, 7.0, 8.0, 9.0];
  for (var i = 0; i < 7; i++) {
    c.drawPath(town.roads[i], line(Tone.paint, widths[i]));
  }
}

/// The van from above. [angle] is the way it drives, 0 is east.
void drawVan(Canvas c, Offset o, double angle, double scale) {
  c.save();
  c.translate(o.dx, o.dy);
  c.rotate(angle + pi / 2);
  c.scale(scale);
  RRect box(Rect r, double round) => RRect.fromRectAndRadius(r, Radius.circular(round));
  c.drawRRect(box(const Rect.fromLTWH(-9, -14, 18, 28), 5), Paint()..color = Tone.paint);
  c.drawRRect(box(const Rect.fromLTWH(-7, -12, 14, 24), 3), Paint()..color = Tone.van);
  c.drawRect(const Rect.fromLTWH(-5, -8, 10, 4), Paint()..color = const Color(0xFFCDE6DB));
  c.restore();
}

class StreetPainter extends CustomPainter {
  StreetPainter({
    required this.town,
    required this.unroll,
    required this.turns,
    required this.doors,
    required this.van,
    double? eye,
    required this.straight,
    required this.padding,
    this.paint3 = 1,
    this.showVan = true,
    this.shot,
    this.pixels = 1,
    this.leaving = false,
  }) : eye = eye ?? van;

  final TownPaths town;
  final Unroll unroll;
  final List<Turn> turns;
  final List<Door> doors;
  final double van; // metres along the round
  final double eye; // where the viewer looks from, the van itself unless the driver looks ahead
  final double straight; // 0 on the map, 1 one straight street
  final double paint3; // how much of the next note is laid
  final EdgeInsets padding; // what the words above and below cover
  final bool showVan;
  final TownShot? shot; // the town around the round, before it is a street
  final bool leaving; // the map is about to go
  final double pixels; // real ones in one of the screen's

  static const half = 5.6, kerb = 1.1;

  static double _part(double t, double a, double b) {
    final x = ((t - a) / (b - a)).clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    final k = _part(straight, .12, .62), drop = _part(straight, .5, 1), fade = 1 - _part(straight, .02, .34);
    final pose = unroll.pose(k, eye / Unroll.step);
    (int, Offset) on(double metres) {
      final sample = (metres / Unroll.step).clamp(0.0, pose.at.length - 1.0), i = sample.floor();
      return (i, Offset.lerp(pose.at[i], pose.at[min(i + 1, pose.at.length - 1)], sample - i)!);
    }

    final (i0, here) = on(eye);
    final lens = _lens(size, pose, here, k, drop);
    canvas.drawRect(Offset.zero & size, Paint()..color = Color.lerp(Tone.sea, Tone.paving, 1 - fade)!);
    canvas.save();
    canvas.transform(lens.ground);
    if (fade > 0) {
      // No tilt yet, so the view is a plain rectangle of the town.
      final view = Rect.fromCenter(
        center: lens.centre + (size.center(Offset.zero) - lens.at) / lens.zoom,
        width: size.width / lens.zoom,
        height: size.height / lens.zoom,
      );
      shot?.draw(
        canvas,
        town,
        view,
        lens.zoom * pixels,
        fade: fade,
        still: straight == 0,
        keep: leaving || straight > 0,
      );
    }
    if (drop > 0) _slabs(canvas, lens, here, drop);
    final wide = ui.lerpDouble(max(2.2, 3.4 / lens.zoom), half, drop)!;
    final from = drop < 1 ? 0 : max(0, i0 - (lens.behind / Unroll.step).ceil());
    final to = drop < 1 ? pose.at.length - 1 : min(pose.at.length - 1, i0 + (lens.reach / Unroll.step).ceil() + 8);
    if (drop > 0) {
      final ahead = i0 + (lens.reach / Unroll.step).ceil() + 8, back = i0 - (lens.behind / Unroll.step).ceil();
      _lanes(canvas, pose, wide, max<int>(from, back), min<int>(to, ahead), drop);
    }
    _road(canvas, pose, wide, from, to, drop, lens, here.dy);
    if (drop > .3) {
      // Words beyond the haze cannot be read, and making them ready takes time.
      final ahead = i0 + min<int>(80, (lens.reach / Unroll.step).ceil() + 8),
          back = i0 - (lens.behind / Unroll.step).ceil();
      _paint(canvas, pose, i0, max<int>(from, back), min<int>(to, ahead), drop);
    }
    canvas.restore();
    if (drop < 1) _numbers(canvas, lens, pose, 1 - drop);
    _houses(canvas, lens, pose, from, to, k, drop, size);
    if (showVan) {
      final (i, at) = on(van);
      // Not when it is behind the viewer.
      if (lens.depth(at + const Offset(0, 4)) > Lens.near * 1.5) _van(canvas, lens, at, pose.angle[i], drop);
    }
    if (drop > 0) {
      // The far end goes into the haze, wherever the horizon is on this screen.
      final end = lens(pose.at[to]).dy.clamp(padding.top, size.height * .6);
      final far = Rect.fromLTWH(0, 0, size.width, end + 80);
      canvas.drawRect(
        far,
        Paint()
          ..shader = ui.Gradient.linear(
            far.topCenter,
            far.bottomCenter,
            [Tone.paving.withValues(alpha: drop), Tone.paving.withValues(alpha: 0)],
            [(end + 4) / far.height, 1],
          ),
      );
    }
  }

  Lens _lens(Size size, Pose pose, Offset here, double k, double drop) {
    // While it straightens, the whole round stays in the picture.
    final hole = padding.deflateSize(size);
    var box = Rect.fromPoints(pose.at.first, pose.at.first);
    for (var i = 0; i < pose.at.length; i += 6) {
      box = box.expandToInclude(Rect.fromCircle(center: pose.at[i], radius: 1));
    }
    final fit = min(hole.width / (box.width + 160), hole.height / (box.height + 200)).clamp(.05, 1.6);
    const close = 13.5;
    final scale = max(.5, min(size.width, size.height) / 393);
    final middle = Offset(size.width / 2, padding.top + hole.height / 2),
        low = Offset(size.width / 2, padding.top + hole.height * .86);
    return Lens(
      centre: Offset.lerp(box.center, here, _part(drop, 0, .6))!,
      at: Offset.lerp(middle, low, drop)!,
      zoom: fit * pow(close * min(1.6, scale) / fit, drop).toDouble(),
      tilt: drop * .92,
    );
  }

  void _slabs(Canvas c, Lens lens, Offset here, double a) {
    final p = Paint()
      ..color = Tone.kerb.withValues(alpha: .38 * a)
      ..strokeWidth = .07;
    final top = here.dy - min(150, lens.reach), low = here.dy + min(60.0, lens.behind);
    final lines = <double>[];
    for (var y = (top / 2.4).floor() * 2.4; y < low; y += 2.4) {
      lines.addAll([here.dx - 60, y, here.dx + 60, y]);
    }
    for (var x = -25; x <= 25; x++) {
      lines.addAll([here.dx + x * 2.4, top, here.dx + x * 2.4, low]);
    }
    c.drawRawPoints(ui.PointMode.lines, Float32List.fromList(lines), p);
  }

  /// The road through every [stride]th sample: closer than a few pixels they only cost time.
  static Path _along(Pose pose, int from, int to, int stride) {
    final p = Path()..moveTo(pose.at[from].dx, pose.at[from].dy);
    for (var i = from + stride; i < to; i += stride) {
      p.lineTo(pose.at[i].dx, pose.at[i].dy);
    }
    p.lineTo(pose.at[to].dx, pose.at[to].dy);
    return p;
  }

  static Paint _stroke(Color c, double w, [StrokeCap cap = StrokeCap.butt]) => Paint()
    ..color = c
    ..style = PaintingStyle.stroke
    ..strokeJoin = StrokeJoin.round
    ..strokeCap = cap
    ..strokeWidth = w;

  void _lanes(Canvas c, Pose pose, double wide, int from, int to, double k) {
    for (final pass in [0, 1]) {
      for (final l in unroll.lanes) {
        if (l.at < from || l.at > to) continue;
        final path = Path()..addPolygon([for (final p in l.shape) pose.place(l.at, p)], false);
        final w = wide * (l.kind < 0 ? .7 : 1.25);
        c.drawPath(
          path,
          pass == 0
              ? _stroke(Tone.kerb.withValues(alpha: k), w + kerb * 1.6)
              : _stroke(Tone.tarmac.withValues(alpha: k), w),
        );
      }
    }
  }

  void _road(Canvas c, Pose pose, double wide, int from, int to, double drop, Lens lens, double level) {
    final path = drop == 1
        ? (Path()
            ..moveTo(pose.at[from].dx, pose.at[from].dy)
            ..lineTo(pose.at[to].dx, pose.at[to].dy))
        : _along(pose, from, to, max(1, (1.2 / lens.zoom).round()));
    c.drawPath(
      path,
      _stroke(
        Color.lerp(Tone.paint, Tone.kerb, drop)!,
        wide * 2 + ui.lerpDouble(3 / lens.zoom, kerb * 2, drop)!,
        StrokeCap.round,
      ),
    );
    c.drawPath(path, _stroke(Tone.tarmac, wide * 2, StrokeCap.round));
    if (drop <= .3) return;
    final a = (drop - .3) / .7, line = Paint()..color = Tone.yellow.withValues(alpha: a);
    final x = pose.at[from].dx, top = pose.at[to].dy, h = pose.at[from].dy - top;
    // Wear and grain, the same at every place of the road.
    final grain = <double>[], ahead = min(230.0, lens.reach), back = min(60.0, lens.behind);
    final wear = Paint()..color = Tone.tarmacDark.withValues(alpha: .55 * a);
    for (var cell = ((eye - back) / 3).floor(); cell < (eye + ahead) / 3; cell++) {
      final r = Random(cell), y = level - (cell * 3 - eye);
      if (y < top || y > top + h) continue;
      for (var n = 0; n < 9; n++) {
        grain
          ..add(x - half + r.nextDouble() * 2 * half)
          ..add(y - r.nextDouble() * 3);
      }
      if (r.nextInt(17) == 0) {
        c.drawRect(
          Rect.fromLTWH(x - half + 1 + r.nextDouble() * 5, y, 2 + r.nextDouble() * 3, 4 + r.nextDouble() * 6),
          wear,
        );
      }
    }
    c.drawRawPoints(
      ui.PointMode.points,
      Float32List.fromList(grain),
      Paint()
        ..color = const Color(0xFF6A6D72).withValues(alpha: .8 * a)
        ..strokeWidth = .13,
    );
    for (final at in [-half + .45, -half + .95]) {
      c.drawRect(Rect.fromLTWH(x + at, top, .22, h), line);
    }
  }

  void _paint(Canvas c, Pose pose, int i0, int from, int to, double drop) {
    final a = ((drop - .5) * 2).clamp(0.0, 1.0);
    if (a == 0) return;
    final taken = <(double, double)>[]; // metres along the round, already painted
    bool free(double s, double e) => taken.every((t) => e <= t.$1 || s >= t.$2);
    double y(double metres) {
      final s = metres / Unroll.step, i = s.floor().clamp(0, pose.at.length - 2);
      return ui.lerpDouble(pose.at[i].dy, pose.at[i + 1].dy, s - i)!;
    }

    final x = pose.at[i0].dx;
    final next = doors.indexWhere((d) => !d.done && !d.skipped);
    for (final (n, d) in doors.indexed) {
      final m = d.at * Unroll.step;
      if (d.at < from - 4 || d.at > to + 4) continue;
      _bay(c, x, y(m), d, n == next, a);
      taken.add((m - 7, m + 7));
      if (d.done || d.skipped) continue;
      var end = m - 8.0;
      for (final (i, w) in d.words.indexed) {
        final part = n == next ? (paint3 * d.words.length - (d.words.length - 1 - i)).clamp(0.0, 1.0) : 1.0;
        _word(c, w, Rect.fromLTRB(x - half + 1.7, y(end), x + half - .8, y(end - 8.2)), a, part);
        end -= 10.4;
      }
      if (d.words.isNotEmpty) taken.add((end, m - 7));
    }
    for (final t in turns) {
      if (t.at < from || t.at > to) continue;
      final m = t.at * Unroll.step;
      for (final back in const [13.0, 26.0]) {
        if (!free(m - back - 5, m - back + 5)) continue;
        _arrow(c, Offset(x + .4, y(m - back)), t, a);
        taken.add((m - back - 5, m - back + 5));
        break;
      }
      final name = _short(t.into);
      if (name != null && free(m + 4, m + 13)) {
        _word(c, name, Rect.fromLTRB(x - half + 2, y(m + 4), x + half - 1.1, y(m + 11)), a * .92, 1);
        taken.add((m + 4, m + 12));
      }
    }
  }

  static String? _short(String? name) {
    if (name == null) return null;
    const cut = {
      'STREET': 'ST',
      'ROAD': 'RD',
      'LANE': 'LN',
      'SAINT': 'ST',
      'HIGHER': 'HR',
      'LOWER': 'LR',
      'TERRACE': 'TCE',
      'AVENUE': 'AVE',
    };
    final s = name.toUpperCase().replaceAll('’', "'").split(' ').map((w) => cut[w] ?? w).join(' ');
    return s.length > 14 ? null : s;
  }

  void _bay(Canvas c, double x, double y, Door d, bool next, double a) {
    const w = 5.0, h = 12.0;
    final box = Rect.fromLTWH(d.right ? x + half - w - .2 : x - half + 1.5, y - h / 2, w, h);
    final p = Paint()..color = (next ? Tone.yellow : Tone.paint).withValues(alpha: a);
    if (d.photo case final photo? when d.done) {
      // The photo is what fills the bay. Nothing else does.
      final f = Curves.easeOutCubic.transform(d.fill);
      final shown = Rect.fromLTRB(box.left, box.bottom - box.height * f, box.right, box.bottom);
      c.drawRect(box.inflate(.28), Paint()..color = Tone.paint.withValues(alpha: a));
      c.save();
      c.clipRect(shown);
      paintImage(canvas: c, rect: box, image: photo, fit: BoxFit.fill, filterQuality: FilterQuality.medium, opacity: a);
      c.restore();
      return;
    }
    const t = .3;
    void dash(Rect r) => c.drawRect(r, p);
    if (d.done) c.drawRect(box, Paint()..color = Tone.van.withValues(alpha: a));
    for (var i = 0; i < 5; i++) {
      final yy = box.top + i * (h + .8) / 5;
      dash(Rect.fromLTWH(box.left, yy, t, 1.3));
      dash(Rect.fromLTWH(box.right - t, yy, t, 1.3));
    }
    for (var i = 0; i < 3; i++) {
      final xx = box.left + i * (w + .5) / 3;
      dash(Rect.fromLTWH(xx, box.top, 1, t * 1.6));
      dash(Rect.fromLTWH(xx, box.bottom - t * 1.6, 1, t * 1.6));
    }
    if (d.skipped) {
      final cross = _stroke(Tone.paint.withValues(alpha: a), .45);
      c.drawLine(box.deflate(1).topLeft, box.deflate(1).bottomRight, cross);
      c.drawLine(box.deflate(1).topRight, box.deflate(1).bottomLeft, cross);
    } else {
      _word(c, '${d.number}', box.deflate(1.05), a, 1, color: next ? Tone.yellow : Tone.paint);
    }
  }

  static final _letters = <String, ui.Image>{};

  /// The word as a picture. Letters this large, seen at a slant, are dropped by
  /// some graphics drivers in the browser; a picture never is.
  static ui.Image _picture(String word, Color color) => _letters.putIfAbsent('$word ${color.toARGB32()}', () {
    if (_letters.length > 120) {
      for (final i in _letters.values) {
        i.dispose();
      }
      _letters.clear();
    }
    final t = TextPainter(
      text: TextSpan(
        text: word,
        style: face(_size, 900, color: color, height: 1),
      ),
      textDirection: TextDirection.ltr,
      textScaler: TextScaler.noScaling,
    )..layout();
    final rec = ui.PictureRecorder();
    t.paint(Canvas(rec), const Offset(4, -_size * .045));
    final p = rec.endRecording();
    final image = p.toImageSync(t.width.ceil() + 8, (_size * .74).ceil());
    p.dispose();
    t.dispose();
    return image;
  });
  static const _size = 180.0;

  /// Makes a word ready before it is needed. False when it already was.
  static bool warm(String word, {bool next = false}) {
    final color = next ? Tone.yellow : Tone.paint, had = _letters.length;
    _picture(word, color);
    return _letters.length != had;
  }

  /// Letters as long as real road letters, so they read from a low seat.
  void _word(Canvas c, String word, Rect box, double a, double part, {Color color = Tone.paint}) {
    if (part <= 0 || a <= 0) return;
    final r = Rect.fromLTRB(box.left, min(box.top, box.bottom), box.right, max(box.top, box.bottom));
    final p = _picture(word, color), w = p.width.toDouble(), h = p.height.toDouble();
    final wide = min(r.width, r.height * w / h * .62);
    // Paint is laid from near to far.
    final from = Rect.fromLTRB(0, h * (1 - part), w, h);
    final to = Rect.fromLTRB(r.center.dx - wide / 2, r.top + r.height * (1 - part), r.center.dx + wide / 2, r.bottom);
    c.drawImageRect(
      p,
      from,
      to,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, a),
    );
  }

  /// Also a picture: slanted shapes with a corner cut in come out in stripes on some of them.
  static ui.Image _arrowPicture({required bool right, required bool back}) =>
      _letters.putIfAbsent('arrow $right $back', () {
        const scale = 24.0;
        final d = right ? 1.0 : -1.0;
        final p = Path()
          ..addPolygon([
            for (final (x, y)
                in back
                    ? const [
                        (-.45, 4.0),
                        (-.45, -3.6),
                        (2.35, -3.6),
                        (2.35, .4),
                        (3.3, .4),
                        (1.9, 3.6),
                        (.5, .4),
                        (1.45, .4),
                        (1.45, -2.0),
                        (.45, -2.0),
                        (.45, 4.0),
                      ]
                    : const [
                        (-.45, 4.0),
                        (-.45, -2.6),
                        (1.6, -2.6),
                        (1.6, -4.6),
                        (3.6, -1.6),
                        (1.6, 1.4),
                        (1.6, -.8),
                        (.45, -.8),
                        (.45, 4.0),
                      ])
              Offset((x * d + 4) * scale, (y + 5) * scale),
          ], true);
        final rec = ui.PictureRecorder();
        Canvas(rec).drawPath(p, Paint()..color = Tone.paint);
        final done = rec.endRecording();
        final image = done.toImageSync((8 * scale).round(), (10 * scale).round());
        done.dispose();
        return image;
      });

  void _arrow(Canvas c, Offset o, Turn t, double a) {
    final p = _arrowPicture(right: t.right, back: t.back);
    c.drawImageRect(
      p,
      Offset.zero & Size(p.width.toDouble(), p.height.toDouble()),
      o - const Offset(4, 5) & const Size(8, 10),
      Paint()
        ..filterQuality = FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, a),
    );
  }

  static final _digits = <(int, bool, int), TextPainter>{};

  void _numbers(Canvas c, Lens lens, Pose pose, double a) {
    final next = doors.indexWhere((d) => !d.done && !d.skipped);
    for (final (n, d) in doors.indexed.toList().reversed) {
      final o = lens(pose.at[d.at]), r = Rect.fromCenter(center: o, width: 24, height: 26);
      final shape = RRect.fromRectAndRadius(r, const Radius.circular(4));
      c.drawRRect(shape.inflate(2), Paint()..color = Tone.tarmac.withValues(alpha: a));
      c.drawRRect(
        shape,
        Paint()
          ..color =
              (d.done
                      ? Tone.van
                      : n == next
                      ? Tone.yellow
                      : Tone.paint)
                  .withValues(alpha: a),
      );
      final fine = (a * 8).ceil();
      final t = _digits[(d.number, d.done, fine)] ??= TextPainter(
        text: TextSpan(
          text: '${d.number}',
          style: face(16, 800, height: 1, color: (d.done ? Tone.paint : Tone.ink).withValues(alpha: fine / 8)),
        ),
        textDirection: TextDirection.ltr,
        textScaler: TextScaler.noScaling,
      )..layout();
      t.paint(c, o - Offset(t.width / 2, t.height / 2 - 1));
    }
  }

  void _houses(Canvas c, Lens lens, Pose pose, int from, int to, double k, double drop, Size size) {
    final a = _part(straight, .5, .72);
    if (a == 0) return;
    // Houses stand up to some 60 metres from the road.
    final about = (Offset.zero & size).inflate(60 * lens.zoom + 80), seen = <(double, Beside, List<Offset>)>[];
    for (final h in unroll.houses) {
      if (h.at < from || h.at > to) continue;
      if (!about.contains(lens(pose.at[h.at]))) continue;
      var middle = 0.0;
      for (final p in h.shape) {
        middle += p.dy;
      }
      final side = middle < 0 ? -1.0 : 1.0;
      var edge = double.infinity;
      for (final p in h.shape) {
        edge = min(edge, p.dy * side);
      }
      final push = Offset(0, side * max(0, half + kerb + 1.6 - edge) * k);
      final flat = [for (final p in h.shape) pose.place(h.at, p + push)];
      seen.add((flat.fold(-double.infinity, (m, p) => max(m, p.dy)), h, flat));
    }
    seen.sort((a, b) => a.$1.compareTo(b.$1));
    final next = doors.indexWhere((d) => !d.done && !d.skipped);
    // The next house is yellow, a finished one green.
    final marked = {
      for (final (n, d) in doors.indexed)
        if (d.done || n == next) d.house: d.done,
    };
    final body = Paint(), clip = Offset.zero & size;
    for (final (_, h, flat) in seen) {
      if (flat.any((p) => lens.depth(p, 9) < Lens.near)) continue;
      final z = drop * (5 + (h.source * 37 % 9) * .5);
      final low = [for (final p in flat) lens(p)], high = [for (final p in flat) lens(p, z)];
      final roof = Path()..addPolygon(high, true), box = roof.getBounds();
      if (!box.inflate(60).overlaps(clip)) continue;

      final door = marked[h.source];
      if (z > .2) {
        var turn = 0.0; // which way round its corners go
        for (var i = 0; i < flat.length; i++) {
          final p = flat[i], q = flat[(i + 1) % flat.length];
          turn += p.dx * q.dy - q.dx * p.dy;
        }
        final walls = [for (var i = 0; i < flat.length; i++) i]
          ..sort(
            (i, j) =>
                (flat[i].dy + flat[(i + 1) % flat.length].dy).compareTo(flat[j].dy + flat[(j + 1) % flat.length].dy),
          );
        for (final i in walls) {
          final j = (i + 1) % flat.length;
          // Only the walls that look this way.
          final (l, r, u) = (low[i], low[j], high[j]);
          if (((r - l).dx * (u - l).dy - (r - l).dy * (u - l).dx) * turn >= 0) continue;
          final wall = Path()..addPolygon([low[i], low[j], high[j], high[i]], true);
          final along = flat[j] - flat[i], light = along.distance == 0 ? 0.0 : (along.dy.abs() / along.distance);
          final (dark, bright) = door == null
              ? (const Color(0xFFB9B3A6), const Color(0xFFCFCABD))
              : door
              ? (const Color(0xFF3E8567), const Color(0xFF5B9C80))
              : (const Color(0xFFC79D0B), const Color(0xFFE0B71F));
          c.drawPath(wall, body..color = Color.lerp(dark, bright, light)!.withValues(alpha: a));
        }
      }
      c.drawPath(
        roof,
        body
          ..color = Color.lerp(
            const Color(0xFFC4BFB2),
            door == null
                ? Tone.stone
                : door
                ? const Color(0xFF8DBFA8)
                : const Color(0xFFF9DC6B),
            drop,
          )!.withValues(alpha: a),
      );
    }
  }

  /// The van keeps to its lane, and pulls out beside the bay of a door.
  double _side() {
    var side = .5;
    for (final d in doors) {
      final near = (1 - ((d.at * Unroll.step - van).abs() - 9) / 22).clamp(0.0, 1.0);
      if (near > 0) side = ui.lerpDouble(side, d.right ? -2.1 : 3.2, near * near * (3 - 2 * near))!;
    }
    return side;
  }

  void _van(Canvas c, Lens lens, Offset here, double angle, double drop) {
    if (drop < .5) {
      drawVan(c, lens(here), angle, 1 + drop);
      return;
    }
    const w = 1.75, back = 3.6, front = -3.6, z0 = .35, z1 = 3.3;
    final x = here.dx + _side(), y = here.dy;
    Offset p(double dx, double dy, double z) => lens(Offset(x + dx, y + dy), z);
    Path quad(List<Offset> o) => Path()..addPolygon(o, true);
    final fill = Paint();
    c.drawPath(
      quad([p(-w - .3, back + .3, 0), p(w + .5, back + .3, 0), p(w + .5, front, 0), p(-w - .3, front, 0)]),
      fill..color = const Color(0x55202225),
    );
    for (final s in [-1.0, 1.0]) {
      c.drawPath(
        quad([p(s * w, back, z0), p(s * w, front, z0), p(s * w, front, z1), p(s * w, back, z1)]),
        fill..color = const Color(0xFF17614A),
      );
    }
    c.drawPath(
      quad([p(-w, back, z1), p(w, back, z1), p(w, front + 1.2, z1), p(-w, front + 1.2, z1)]),
      fill..color = const Color(0xFF2C9269),
    );
    // Two ribs on the roof
    for (final s in [-.8, .8]) {
      c.drawPath(
        quad([
          p(s - .1, back - .5, z1),
          p(s + .1, back - .5, z1),
          p(s + .1, front + 1.8, z1),
          p(s - .1, front + 1.8, z1),
        ]),
        fill..color = Tone.van,
      );
    }
    c.drawPath(quad([p(-w, back, z0), p(w, back, z0), p(w, back, z1), p(-w, back, z1)]), fill..color = Tone.van);
    for (final s in [-1.0, 1.0]) {
      c.drawPath(
        quad([p(s * .16, back, 1.75), p(s * 1.45, back, 1.75), p(s * 1.45, back, 2.95), p(s * .16, back, 2.95)]),
        fill..color = const Color(0xFFCDE6DB),
      );
      c.drawPath(
        quad([p(s * 1.3, back, .75), p(s * 1.66, back, .75), p(s * 1.66, back, 1.35), p(s * 1.3, back, 1.35)]),
        fill..color = const Color(0xFFD9412F),
      );
    }
    c.drawPath(
      quad([p(-.55, back, .7), p(.55, back, .7), p(.55, back, 1.1), p(-.55, back, 1.1)]),
      fill..color = Tone.yellow,
    );
    c.drawPath(
      quad([p(-.04, back, z0), p(.04, back, z0), p(.04, back, z1), p(-.04, back, z1)]),
      fill..color = const Color(0xFF17614A),
    );
  }

  @override
  bool shouldRepaint(StreetPainter old) => true;
}
