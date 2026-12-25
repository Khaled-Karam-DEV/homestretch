import 'dart:math';
import 'dart:ui';

import 'town.dart';

/// Something that stands beside the road and turns with it: a house, or the
/// first metres of a side street. [shape] is ahead/right of sample [at].
class Beside {
  const Beside(this.at, this.shape, {this.name, this.source = -1, this.kind = 0});
  final int at, source, kind;
  final List<Offset> shape;
  final String? name;
}

/// The whole drive, able to straighten from the shape it has on the map into
/// one straight street, without stretching. Lengths stay true all the way.
class Unroll {
  Unroll(Town town, this.drive) {
    _sample();
    _stand(town);
  }

  static const step = 3.0; // metres between samples
  final Drive drive;
  late final List<Offset> line;
  late final List<double> heading; // no jumps: a full turn adds 2π
  late final List<int> stops;
  late final List<String?> names;
  final houses = <Beside>[], lanes = <Beside>[];
  final _grid = <(int, int), List<int>>{};

  double get length => (line.length - 1) * step;
  double metresAt(int stop) => stops[stop] * step;

  late final List<double> _ways; // direction of each step, close to [heading]

  void _sample() {
    if (drive.path.isEmpty) {
      // Nothing in the van: one step, so that everything below still holds.
      line = const [Offset.zero, Offset(0, -step)];
      heading = const [-pi / 2, -pi / 2];
      names = const [null, null];
      stops = const [];
      _ways = const [-pi / 2];
      return;
    }
    final path = drive.path, along = drive.along;
    Offset at(double s) {
      var lo = 0, hi = path.length - 1;
      while (hi - lo > 1) {
        final m = (lo + hi) >> 1;
        along[m] <= s ? lo = m : hi = m;
      }
      final span = along[hi] - along[lo];
      return span == 0 ? path[lo] : Offset.lerp(path[lo], path[hi], ((s - along[lo]) / span).clamp(0, 1))!;
    }

    // Round the corners a little, the way a van takes them.
    final raw = [for (var s = 0.0; s <= drive.length; s += step) at(s)];
    // Every door next to the shop: still a street of one step.
    if (raw.length < 2) raw.add(raw.first + const Offset(0, -step));
    var soft = raw;
    for (var pass = 0; pass < 3; pass++) {
      soft = [
        for (var i = 0; i < soft.length; i++)
          i == 0 || i == soft.length - 1 ? soft[i] : (soft[i - 1] + soft[i] * 2 + soft[i + 1]) / 4,
      ];
    }
    line = soft;
    names = [for (var i = 0; i < line.length; i++) drive.names[_index(along, i * step)]];
    stops = [for (final s in drive.stops) (along[s] / step).round().clamp(0, line.length - 1)];
    final h = <double>[];
    for (var i = 0; i < line.length; i++) {
      final d = line[min(i + 1, line.length - 1)] - line[max(i - 1, 0)];
      var a = d.distance < .3 && h.isNotEmpty ? h.last : atan2(d.dy, d.dx);
      if (h.isNotEmpty) a = h.last + _turn(a - h.last);
      h.add(a);
    }
    heading = h;
    _ways = [
      for (var i = 0; i < line.length - 1; i++)
        h[i] + _turn(atan2(line[i + 1].dy - line[i].dy, line[i + 1].dx - line[i].dx) - h[i]),
    ];
    for (var i = 0; i < line.length; i++) {
      (_grid[_cell(line[i])] ??= []).add(i);
    }
  }

  static int _index(List<double> along, double s) {
    var i = 0;
    var hi = along.length - 1;
    while (i < hi) {
      final m = (i + hi + 1) >> 1;
      along[m] <= s ? i = m : hi = m - 1;
    }
    return min(i + 1, along.length - 1);
  }

  static double _turn(double a) => a - 2 * pi * (a / (2 * pi)).roundToDouble();
  static const _size = 32.0;
  (int, int) _cell(Offset p) => ((p.dx / _size).floor(), (p.dy / _size).floor());

  /// Every time the drive passes within [reach] metres of [p], the closest sample.
  List<int> _passes(Offset p, double reach) {
    final (x, y) = _cell(p);
    final near = <int>[];
    for (var i = -1; i <= 1; i++) {
      for (var j = -1; j <= 1; j++) {
        for (final n in _grid[(x + i, y + j)] ?? const <int>[]) {
          if ((line[n] - p).distance < reach) near.add(n);
        }
      }
    }
    near.sort();
    final out = <int>[];
    int? last;
    for (final n in near) {
      if (last == null || n - last > 4) {
        out.add(n);
      } else if ((line[n] - p).distance < (line[out.last] - p).distance) {
        out.last = n;
      }
      last = n;
    }
    return out;
  }

  Offset _local(int i, Offset p) {
    final d = p - line[i], c = cos(heading[i]), s = sin(heading[i]);
    return Offset(d.dx * c + d.dy * s, d.dy * c - d.dx * s);
  }

  void _stand(Town town) {
    for (final (n, b) in town.buildings.indexed) {
      final middle = b.reduce((a, c) => a + c) / b.length.toDouble();
      for (final at in _passes(middle, 30)) {
        houses.add(Beside(at, [for (final p in b) _local(at, p)], source: n));
      }
    }
    for (final (n, r) in town.roads.indexed) {
      if (r.kind < -1) continue;
      for (final points in [r.points, r.points.reversed.toList()]) {
        var i = 0;
        while (i < points.length - 1) {
          final here = _passes(points[i], 5);
          if (here.isEmpty ||
              _passes(
                Offset.lerp(points[i], points[i + 1], min(1, 9 / max(.1, (points[i + 1] - points[i]).distance)))!,
                6,
              ).isNotEmpty) {
            i++;
            continue;
          }
          final run = [points[i]];
          var far = 0.0, k = i + 1;
          for (; k < points.length && far < 45; k++) {
            final d = (points[k] - run.last).distance;
            if (d <= 0) continue;
            run.add(Offset.lerp(run.last, points[k], min(1, (45 - far) / d))!);
            far += d;
          }
          for (final at in here) {
            lanes.add(Beside(at, [for (final p in run) _local(at, p)], name: r.name, source: n, kind: r.kind));
          }
          i++;
        }
      }
    }
    houses.sort((a, b) => a.at - b.at);
    lanes.sort((a, b) => a.at - b.at);
  }

  /// The drive at one moment of straightening. [k] is 0 on the map and 1 when it
  /// is one straight street going up. It opens outwards from sample [anchor].
  Pose pose(double k, double anchor, {double spread = .6}) {
    final n = line.length, a = anchor.clamp(0, n - 1).toDouble(), i0 = a.floor();
    final angle = List<double>.filled(n, 0), done = List<double>.filled(n, 0), at = List<Offset>.filled(n, Offset.zero);
    final up = -pi / 2 + 2 * pi * ((heading[i0] + pi / 2) / (2 * pi)).roundToDouble();
    if (k >= 1) {
      // Straight: no corner to work out.
      final home = Offset.lerp(line[i0], line[min(i0 + 1, n - 1)], a - i0)!;
      return Pose([for (var i = 0; i < n; i++) Offset(home.dx, home.dy - (i - a) * step)], List<double>.filled(n, up));
    }
    final longest = max(a, n - 1 - a);
    for (var i = 0; i < n; i++) {
      final late = longest == 0 ? 0.0 : (i - a).abs() / longest * spread;
      final t = ((k * (1 + spread)) - late).clamp(0.0, 1.0), e = t * t * (3 - 2 * t);
      done[i] = e;
      angle[i] = heading[i] + (up - heading[i]) * e;
    }
    // On the map the samples are not exactly one step apart (the corners are
    // rounded), so each keeps its own length and that eases to a true step.
    double way(int i) => _ways[i] + (up - _ways[i]) * (done[i] + done[i + 1]) / 2;
    double span(int i) => (line[i + 1] - line[i]).distance;
    final home = Offset.lerp(line[i0], line[min(i0 + 1, n - 1)], a - i0)!;
    double long(int i) => span(i) + (step - span(i)) * k;
    at[i0] = i0 == n - 1 ? home : home - Offset(cos(way(i0)), sin(way(i0))) * ((a - i0) * long(i0));
    for (var i = i0; i < n - 1; i++) {
      final m = way(i);
      at[i + 1] = at[i] + Offset(cos(m), sin(m)) * long(i);
    }
    for (var i = i0; i > 0; i--) {
      final m = way(i - 1);
      at[i - 1] = at[i] - Offset(cos(m), sin(m)) * long(i - 1);
    }
    return Pose(at, angle);
  }
}

class Pose {
  const Pose(this.at, this.angle);
  final List<Offset> at;
  final List<double> angle;
  Offset place(int i, Offset local) {
    final c = cos(angle[i]), s = sin(angle[i]);
    return at[i] + Offset(local.dx * c - local.dy * s, local.dx * s + local.dy * c);
  }
}
