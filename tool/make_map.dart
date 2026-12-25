// Makes the map that ships inside the app, from OpenStreetMap data.
//
//   dart run tool/make_map.dart "Kinsale" 51.6975,-8.5380,51.7125,-8.5020 assets/map/town.json
//
// It asks the public Overpass service once. Give a saved answer as the fourth
// argument to work without the internet. The result is OpenStreetMap data, so it
// keeps the ODbL licence and the credit that is written inside the file.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

typedef P = Point<double>;

const _drive = {
  'primary': 3, 'secondary': 3, 'tertiary': 2, 'unclassified': 1, 'residential': 1, //
  'living_street': 1,
  'service': 0,
  'pedestrian': -1,
  'footway': -2,
  'path': -2,
  'steps': -3,
  'track': -2,
  'cycleway': -2,
  'corridor': -2,
  'bridleway': -2, //
};

Future<void> main(List<String> args) async {
  if (args.length < 3) {
    stderr.writeln('Use: make_map.dart <name> <south,west,north,east> <out.json> [saved.json]');
    exit(64);
  }
  final box = args[1].split(',').map(double.parse).toList();
  final [south, west, north, east] = box;
  final raw = args.length > 3 ? await File(args[3]).readAsString() : await _ask(box);
  final data = jsonDecode(raw) as Map<String, dynamic>;

  // Metres from the middle of the box, y going down like a screen.
  final lat0 = (south + north) / 2, lng0 = (west + east) / 2;
  const perLat = 111195.0;
  final perLng = perLat * cos(lat0 * pi / 180);
  P metres(num lat, num lng) => P((lng - lng0) * perLng, (lat0 - lat) * perLat);
  final half = metres(south, east);
  bool inside(P p) => p.x.abs() <= half.x && p.y.abs() <= half.y;

  final roads = <Map<String, Object?>>[], buildings = <List<int>>[], green = <List<int>>[], piers = <List<int>>[];
  final coast = <List<P>>[];
  // Whole decimetres keep the file small and are finer than the survey.
  List<int> pack(Iterable<P> ps) => [
    for (final p in ps) ...[(p.x * 10).round(), (p.y * 10).round()],
  ];

  for (final e in (data['elements'] as List).cast<Map<String, dynamic>>()) {
    final tags = (e['tags'] as Map? ?? const <String, Object?>{}).cast<String, Object?>();
    final geometry = e['geometry'] as List?;
    if (geometry == null) continue;
    final line = [for (final g in geometry.cast<Map<String, dynamic>>()) metres(g['lat'] as num, g['lon'] as num)];
    if (tags['natural'] == 'coastline') coast.add(line);
    if (!line.any(inside)) continue;
    final kind = roadKind(tags);
    if (kind != null) {
      final service = tags['service'];
      if (service == 'parking_aisle' || service == 'driveway' || tags['access'] == 'private') continue;
      roads.add({
        if (tags['name'] != null) 'n': tags['name'],
        'k': kind,
        if (tags['oneway'] == 'yes' || tags['junction'] == 'roundabout') 'o': 1,
        if (tags['oneway'] == '-1') 'o': -1,
        'p': pack(line),
      });
    } else if (tags['building'] != null) {
      buildings.add(pack(_thin(line, .4)));
    } else if (tags['man_made'] == 'pier') {
      piers.add(pack(line));
    } else if (tags['highway'] == null && tags['natural'] != 'coastline' && tags['natural'] != 'water') {
      green.add(pack(_thin(line, 1)));
    }
  }
  final out = {
    'name': args[0],
    'credit': '© OpenStreetMap contributors',
    'licence': 'Open Database Licence (ODbL) 1.0, https://opendatacommons.org/licenses/odbl/1-0/',
    'source': 'https://www.openstreetmap.org/copyright',
    'taken': ((data['osm3s'] as Map?)?['timestamp_osm_base'] as String? ?? '').split('T').first,
    'centre': [lat0, lng0],
    'half': [(half.x * 10).round(), (half.y * 10).round()],
    'land': [for (final ring in _land(coast, half)) pack(_thin(ring, .5))],
    'green': green,
    'piers': piers,
    'buildings': buildings,
    'roads': roads,
  };
  final file = File(args[2]);
  await file.parent.create(recursive: true);
  await file.writeAsString(jsonEncode(out));
  stdout.writeln(
    '${file.path}: ${roads.length} roads, ${buildings.length} buildings, ${(await file.length()) ~/ 1024} KB',
  );
}

/// How big a road is, or below 0 when a van may not use it. The most exact
/// sign counts: a street closed to motors is a footpath for us.
int? roadKind(Map<String, Object?> tags) {
  final kind = _drive[tags['highway']];
  final sign = tags['motor_vehicle'] ?? tags['vehicle'] ?? tags['access'];
  return kind != null && kind >= 0 && (sign == 'no' || sign == 'private') ? -2 : kind;
}

Future<String> _ask(List<double> box) async {
  final query =
      '[out:json][timeout:90][bbox:${box.join(',')}];'
      '(way["highway"];way["building"];way["natural"~"^(coastline|wood|scrub)\$"];'
      'way["leisure"~"^(park|garden|pitch)\$"];way["landuse"~"^(grass|forest|meadow|cemetery)\$"];'
      'way["man_made"="pier"];);out body geom;';
  final client = HttpClient()..userAgent = 'homestretch-make-map/1.0';
  try {
    final request = await client.postUrl(Uri.parse('https://overpass-api.de/api/interpreter'));
    request.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
    request.write('data=${Uri.encodeQueryComponent(query)}');
    final answer = await request.close();
    final text = await answer.transform(utf8.decoder).join();
    if (answer.statusCode != 200) {
      throw HttpException('Overpass answered ${answer.statusCode}. Wait a minute and try again.');
    }
    return text;
  } finally {
    client.close();
  }
}

/// Drops points closer than [gap] metres to the last one kept.
List<P> _thin(List<P> line, double gap) {
  final out = [line.first];
  for (final p in line.skip(1)) {
    if (p.distanceTo(out.last) >= gap) out.add(p);
  }
  if (out.last != line.last) out.add(line.last);
  return out;
}

/// Joins the pieces of coast and closes them along the edge of the box.
/// OpenStreetMap draws a coast with the land on its left.
List<List<P>> _land(List<List<P>> pieces, P half) {
  final open = [
    for (final p in pieces) [...p],
  ];
  var joined = true;
  while (joined) {
    joined = false;
    outer:
    for (final a in open) {
      for (final b in open) {
        if (!identical(a, b) && a.last.distanceTo(b.first) < .01) {
          a.addAll(b.skip(1));
          open.remove(b);
          joined = true;
          break outer;
        }
      }
    }
  }
  final rings = <List<P>>[], runs = <List<P>>[];
  for (final line in open) {
    if (line.first.distanceTo(line.last) < .01 && line.every((p) => p.x.abs() <= half.x && p.y.abs() <= half.y)) {
      rings.add(line);
      continue;
    }
    List<P>? run;
    for (var i = 1; i < line.length; i++) {
      final cut = _clip(line[i - 1], line[i], half);
      if (cut == null) continue;
      final (a, b, entered, left) = cut;
      if (run == null || entered) runs.add(run = [a]);
      run.add(b);
      if (left) run = null;
    }
  }
  final corners = [P(half.x, half.y), P(half.x, -half.y), P(-half.x, -half.y), P(-half.x, half.y)];
  if (runs.isEmpty) return rings.isEmpty ? [corners] : rings;
  // Distance round the edge, anticlockwise as seen on the screen.
  double along(P p) {
    final w = half.x * 2, h = half.y * 2;
    if ((p.x - half.x).abs() < .01) return half.y - p.y;
    if ((p.y + half.y).abs() < .01) return h + half.x - p.x;
    if ((p.x + half.x).abs() < .01) return h + w + p.y + half.y;
    return 2 * h + w + p.x + half.x;
  }

  final round = 4 * (half.x + half.y), left = [...runs];
  while (left.isNotEmpty) {
    final ring = [...left.removeAt(0)], start = along(ring.first);
    while (true) {
      final from = along(ring.last);
      double ahead(double s) => (s - from) % round;
      final next = left.isEmpty ? null : left.reduce((a, b) => ahead(along(a.first)) < ahead(along(b.first)) ? a : b);
      final joins = next != null && ahead(along(next.first)) < ahead(start);
      final until = ahead(joins ? along(next.first) : start);
      final between = corners.where((c) => ahead(along(c)) < until).toList()
        ..sort((a, b) => ahead(along(a)).compareTo(ahead(along(b))));
      ring.addAll(between);
      if (!joins) break;
      ring.addAll(next);
      left.remove(next);
    }
    rings.add(ring);
  }
  return rings;
}

/// The part of a-b inside the box, and whether it came in or went out.
(P, P, bool, bool)? _clip(P a, P b, P half) {
  var from = 0.0, to = 1.0;
  final d = b - a;
  for (final (p, q) in [(-d.x, a.x + half.x), (d.x, half.x - a.x), (-d.y, a.y + half.y), (d.y, half.y - a.y)]) {
    if (p == 0) {
      if (q < 0) {
        return null;
      }
    } else {
      final r = q / p;
      p < 0 ? from = max(from, r) : to = min(to, r);
    }
  }
  return from > to ? null : (a + d * from, a + d * to, from > 0, to < 1);
}
