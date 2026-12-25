import 'dart:collection';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

/// A road from the map file. [kind] 3 is a main road, 0 a lane, below 0 is on foot only.
class Road {
  const Road(this.name, this.kind, this.oneWay, this.points);
  final String? name;
  final int kind, oneWay;
  final List<Offset> points;

  double get length {
    var sum = 0.0;
    for (var i = 1; i < points.length; i++) {
      sum += (points[i] - points[i - 1]).distance;
    }
    return sum;
  }
}

/// A piece of a real town: OpenStreetMap data that ships with the app, in metres
/// from the middle, y going down. It needs no network.
class Town {
  Town._(
    this.name,
    this.credit,
    this.taken,
    this._lat0,
    this._lng0,
    this.half,
    this.land,
    this.green,
    this.piers,
    this.buildings,
    this.roads,
  );

  factory Town.parse(String source) {
    final j = jsonDecode(source) as Map<String, dynamic>;
    List<Offset> unpack(Object? raw) {
      final n = (raw! as List).cast<int>();
      return [for (var i = 0; i + 1 < n.length; i += 2) Offset(n[i] / 10, n[i + 1] / 10)];
    }

    List<List<Offset>> shapes(String key) => [for (final s in j[key] as List) unpack(s)];
    final centre = (j['centre'] as List).cast<num>(), half = unpack(j['half']).single;
    return Town._(
      j['name'] as String,
      j['credit'] as String,
      j['taken'] as String,
      centre[0].toDouble(),
      centre[1].toDouble(),
      half, //
      shapes('land'),
      shapes('green'),
      shapes('piers'),
      shapes('buildings'),
      [
        for (final r in (j['roads'] as List).cast<Map<String, dynamic>>())
          Road(r['n'] as String?, r['k'] as int, r['o'] as int? ?? 0, unpack(r['p'])),
      ],
    );
  }

  final String name, credit, taken;
  final double _lat0, _lng0;
  final Offset half;
  final List<List<Offset>> land, green, piers, buildings;
  final List<Road> roads;
  static const _perLat = 111195.0;
  late final double _perLng = _perLat * cos(_lat0 * pi / 180);

  Offset metres(double lat, double lng) => Offset((lng - _lng0) * _perLng, (_lat0 - lat) * _perLat);
  (double lat, double lng) degrees(Offset p) => (_lat0 - p.dy / _perLat, _lng0 + p.dx / _perLng);
  bool contains(Offset p) => p.dx.abs() <= half.dx && p.dy.abs() <= half.dy;

  late final Streets streets = Streets(this);

  /// The middle of the street that [typed] names, such as "14 Pier Road". For
  /// people who cannot tap a map.
  Offset? middleOf(String typed) {
    String plain(String s) => ' ${s.toLowerCase().replaceAll(RegExp("[^a-z]+"), ' ').trim()} ';
    final words = plain(typed.replaceAll(RegExp("['’]"), ''));
    Road? best;
    var name = '';
    for (final r in roads) {
      if (r.name == null || r.kind < 0) continue;
      final n = plain(r.name!.replaceAll(RegExp("['’]"), ''));
      if (!words.contains(n) || n.length < name.length) continue;
      if (n.length > name.length || r.points.length > best!.points.length) best = r;
      name = n;
    }
    if (best == null) return null;
    final p = best.points, i = (p.length - 1) ~/ 2;
    return Offset.lerp(p[i], p[i + 1], .5);
  }

  /// The named street nearest to [p].
  String? streetAt(Offset p) {
    String? best;
    var far = double.infinity;
    for (final r in roads) {
      if (r.name == null || r.kind < 0) continue;
      for (var i = 1; i < r.points.length; i++) {
        final a = r.points[i - 1], ab = r.points[i] - a, ap = p - a;
        final t = ab.distanceSquared == 0
            ? 0.0
            : ((ap.dx * ab.dx + ap.dy * ab.dy) / ab.distanceSquared).clamp(0.0, 1.0);
        final d = (a + ab * t - p).distanceSquared;
        if (d < far) {
          far = d;
          best = r.name;
        }
      }
    }
    return best;
  }
}

/// The roads as a network a van can drive, one-way streets included.
class Streets {
  Streets(Town town) {
    for (final r in town.roads) {
      if (r.kind < 0) continue;
      int? last;
      for (var i = 0; i < r.points.length; i++) {
        final p = r.points[i];
        if (!town.contains(p)) {
          last = null;
          continue;
        }
        if (last != null) {
          final from = points[last], steps = max(1, ((p - from).distance / _gap).ceil());
          for (var k = 1; k < steps; k++) {
            last = _link(last!, _node(Offset.lerp(from, p, k / steps)!), r);
          }
          _link(last!, _node(p), r);
        }
        last = _node(p);
      }
    }
    _usable = _largestLoop();
  }

  static const _gap = 8.0; // metres between nodes, so a stop is never far from one
  static const _speed = {0: 4.0, 1: 7.0, 2: 9.0, 3: 11.0}; // metres a second
  final points = <Offset>[];
  final _ids = <Offset, int>{};
  final _out = <List<(int, double, String?)>>[], _in = <List<int>>[]; // to, seconds, street
  late final Uint8List _usable;

  int _node(Offset p) => _ids.putIfAbsent(p, () {
    points.add(p);
    _out.add([]);
    _in.add([]);
    return points.length - 1;
  });

  int _link(int a, int b, Road r) {
    if (a == b) return b;
    final cost = (points[a] - points[b]).distance / _speed[r.kind]!;
    if (r.oneWay >= 0) {
      _out[a].add((b, cost, r.name));
      _in[b].add(a);
    }
    if (r.oneWay <= 0) {
      _out[b].add((a, cost, r.name));
      _in[a].add(b);
    }
    return b;
  }

  /// Nodes a van can both reach and leave again. The rest would be a trap.
  Uint8List _largestLoop() {
    final best = Uint8List(points.length), tried = Uint8List(points.length);
    var size = 0;
    Uint8List flood(int from, Iterable<int> Function(int) next) {
      final seen = Uint8List(points.length)..[from] = 1;
      final queue = [from];
      while (queue.isNotEmpty) {
        for (final n in next(queue.removeLast())) {
          if (seen[n] == 0) {
            seen[n] = 1;
            queue.add(n);
          }
        }
      }
      return seen;
    }

    for (var i = 0; i < points.length; i++) {
      if (tried[i] == 1) continue;
      final ahead = flood(i, (n) => _out[n].map((e) => e.$1)), back = flood(i, (n) => _in[n]);
      var count = 0;
      for (var n = 0; n < points.length; n++) {
        if (ahead[n] & back[n] == 1) {
          tried[n] = 1;
          count++;
        }
      }
      if (count > size) {
        size = count;
        for (var n = 0; n < points.length; n++) {
          best[n] = ahead[n] & back[n];
        }
      }
    }
    return best;
  }

  int nearest(Offset p) {
    var best = -1;
    var far = double.infinity;
    for (var i = 0; i < points.length; i++) {
      if (_usable[i] == 0) continue;
      final d = (points[i] - p).distanceSquared;
      if (d < far) {
        far = d;
        best = i;
      }
    }
    return best;
  }

  /// Seconds from [from] to every node, and the way back to it.
  (Float64List, Int32List) _spread(int from) {
    final cost = Float64List(points.length)..fillRange(0, points.length, double.infinity);
    final before = Int32List(points.length)..fillRange(0, points.length, -1);
    final queue = SplayTreeSet<(double, int)>((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2 - b.$2);
    cost[from] = 0;
    queue.add((0, from));
    while (queue.isNotEmpty) {
      final first = queue.first;
      queue.remove(first);
      final (c, n) = first;
      for (final (to, step, _) in _out[n]) {
        final next = c + step;
        if (next < cost[to]) {
          queue.remove((cost[to], to));
          cost[to] = next;
          before[to] = n;
          queue.add((next, to));
        }
      }
    }
    return (cost, before);
  }

  /// Seconds from each of [places] to each other one, standing still not counted.
  List<List<double>> times(List<Offset> places) {
    final nodes = [for (final p in places) nearest(p)];
    return [
      for (final a in nodes)
        () {
          final cost = _spread(a).$1;
          return [for (final b in nodes) cost[b]];
        }(),
    ];
  }

  /// The quickest drive through [places] in this order.
  Drive drive(List<Offset> places) {
    final nodes = [for (final p in places) nearest(p)], path = <int>[], marks = <int>[0];
    if (nodes.isEmpty) return Drive(const [], const [], const []);
    path.add(nodes.first);
    for (var i = 1; i < nodes.length; i++) {
      final before = _spread(nodes[i - 1]).$2, leg = <int>[];
      for (var n = nodes[i]; n != nodes[i - 1] && n >= 0; n = before[n]) {
        leg.add(n);
      }
      path.addAll(leg.reversed);
      marks.add(path.length - 1);
    }
    return Drive([for (final n in path) points[n]], [for (var i = 0; i < path.length; i++) _street(path, i)], marks);
  }

  /// The street a van is on when it comes to point [i] of [path]. A corner
  /// belongs to two streets, so the name comes from the way between two points.
  String? _street(List<int> path, int i) {
    if (path.length < 2) return null;
    final from = path[max(0, i - 1)], to = path[max(1, i)];
    final ways = _out[from].where((e) => e.$1 == to);
    return ways.isEmpty ? null : ways.reduce((a, b) => a.$2 <= b.$2 ? a : b).$3;
  }

  /// A good order for [places], starting and ending at [home]: nearest first,
  /// then turned round piece by piece while that saves time.
  List<int> order(Offset home, List<Offset> places) {
    final n = places.length;
    if (n < 2) return [for (var i = 0; i < n; i++) i];
    final cost = times([home, ...places]);
    double length(List<int> o) {
      var sum = cost[0][o.first] + cost[o.last][0];
      for (var i = 1; i < o.length; i++) {
        sum += cost[o[i - 1]][o[i]];
      }
      return sum;
    }

    final left = {for (var i = 1; i <= n; i++) i};
    var best = <int>[];
    for (var at = 0; left.isNotEmpty;) {
      at = left.reduce((a, b) => cost[at][a] <= cost[at][b] ? a : b);
      left.remove(at);
      best.add(at);
    }
    var now = length(best);
    for (var better = true; better;) {
      better = false;
      for (var i = 0; i < n; i++) {
        for (var j = i; j < n; j++) {
          for (final candidate in [
            if (j > i) [...best.take(i), ...best.sublist(i, j + 1).reversed, ...best.skip(j + 1)],
            for (var k = 0; k <= n - (j - i + 1); k++)
              if (k != i)
                () {
                  final rest = [...best.take(i), ...best.skip(j + 1)];
                  return [...rest.take(k), ...best.sublist(i, j + 1), ...rest.skip(k)];
                }(),
          ]) {
            final c = length(candidate);
            if (c < now - 1e-6) {
              now = c;
              best = candidate;
              better = true;
            }
          }
        }
      }
    }
    return [for (final i in best) i - 1];
  }
}

/// The road a van takes. [stops] are the positions in [path] where it stops.
class Drive {
  Drive(this.path, this.names, this.stops);
  final List<Offset> path;
  final List<String?> names;
  final List<int> stops;
  late final List<double> along = () {
    var s = 0.0;
    return [for (var i = 0; i < path.length; i++) i == 0 ? 0.0 : s += (path[i] - path[i - 1]).distance];
  }();
  double get length => path.isEmpty ? 0 : along.last;
}
