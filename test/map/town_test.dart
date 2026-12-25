import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../town.dart';

void main() {
  test('a street can be typed instead of tapped', () {
    for (final s in [
      'Pier Road',
      '14 pier road',
      'The Mall, blue gate',
      "higher o'connell street 3",
      'HIGHER O’CONNELL STREET',
    ]) {
      final p = kinsale.middleOf(s);
      expect(p, isNotNull, reason: s);
      expect(s.toLowerCase().replaceAll('’', "'"), contains(kinsale.streetAt(p!)!.toLowerCase()));
    }
    expect(kinsale.middleOf('Nowhere Avenue'), isNull);
    expect(kinsale.middleOf(''), isNull);
  });

  test('the map file is whole and carries its credit', () {
    expect(kinsale.name, 'Kinsale');
    expect(kinsale.credit, '© OpenStreetMap contributors');
    expect(kinsale.roads.length, greaterThan(500));
    expect(kinsale.buildings.length, greaterThan(2000));
    expect(kinsale.land, isNotEmpty);
  });

  test('degrees and metres turn into each other', () {
    final (lat, lng) = kinsale.degrees(const Offset(-324, -131));
    final back = kinsale.metres(lat, lng);
    expect((back - const Offset(-324, -131)).distance, lessThan(.01));
    // One thousandth of a degree north is about 111 metres.
    expect(kinsale.metres(lat + .001, lng).dy - back.dy, closeTo(-111.2, .1));
  });

  test('a van can reach 200 random places and come home again', () {
    final r = Random(4), home = const Offset(-324, -131), streets = kinsale.streets;
    for (var i = 0; i < 200; i++) {
      final p = Offset((r.nextDouble() - .5) * 2 * kinsale.half.dx, (r.nextDouble() - .5) * 2 * kinsale.half.dy);
      final d = streets.drive([home, p, home]);
      expect(d.stops, hasLength(3));
      expect(d.path[d.stops[1]], streets.points[streets.nearest(p)]);
      expect(d.path.last, d.path.first);
      for (var k = 1; k < d.path.length; k++) {
        expect((d.path[k] - d.path[k - 1]).distance, lessThan(60), reason: 'no jumps');
      }
    }
  });

  test('one-way streets are respected', () {
    final streets = kinsale.streets;
    final oneWay = kinsale.roads.firstWhere(
      (r) => r.kind > 0 && r.oneWay == 1 && r.points.length > 3 && r.name != null,
    );
    final a = oneWay.points.first, b = oneWay.points[2];
    final with_ = streets.drive([a, b]).length, against = streets.drive([b, a]).length;
    expect(against, greaterThan(with_));
  });

  test('the order it finds is as short as the best of all orders', () {
    final r = Random(9), home = const Offset(-324, -131), streets = kinsale.streets;
    Iterable<List<int>> all(List<int> left) sync* {
      if (left.isEmpty) yield const [];
      for (final i in left) {
        yield* all([...left]..remove(i)).map((o) => [i, ...o]);
      }
    }

    for (var round = 0; round < 8; round++) {
      final places = [for (var i = 0; i < 5; i++) Offset(r.nextDouble() * 900 - 600, r.nextDouble() * 900 - 450)];
      final t = streets.times([home, ...places]);
      double seconds(List<int> o) {
        final all = [0, for (final i in o) i + 1, 0];
        return [for (var i = 1; i < all.length; i++) t[all[i - 1]][all[i]]].reduce((a, b) => a + b);
      }

      final best = all([0, 1, 2, 3, 4]).map(seconds).reduce(min);
      expect(seconds(streets.order(home, places)), closeTo(best, best * .02));
    }
  });

  test('no road is drawn as a field', () {
    // 14 tracks and some cycleways were green before.
    expect(kinsale.roads.where((r) => r.kind == -2), isNotEmpty);
    for (final g in kinsale.green) {
      expect((g.first - g.last).distance, lessThan(.2), reason: 'a field is a closed shape');
    }
  });

  test('driving along one street keeps its name through every corner', () {
    final cork = kinsale.roads
        .where((r) => r.name == 'Pier Road' && r.oneWay == 0)
        .reduce((a, b) => a.length > b.length ? a : b);
    final d = kinsale.streets.drive([cork.points.first, cork.points.last]);
    expect(d.names.toSet(), {'Pier Road'});
  });
}
