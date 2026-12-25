import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import '../town.dart';

void main() {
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

  test('the order it finds is never longer than the order it was given', () {
    final r = Random(9), home = const Offset(-324, -131), streets = kinsale.streets;
    for (var round = 0; round < 12; round++) {
      final places = [for (var i = 0; i < 8; i++) Offset(r.nextDouble() * 900 - 600, r.nextDouble() * 900 - 450)];
      double seconds(List<int> o) => streets.seconds([home, for (final i in o) places[i], home]);
      final order = streets.order(home, places);
      expect([...order]..sort(), [0, 1, 2, 3, 4, 5, 6, 7]);
      expect(seconds(order), lessThanOrEqualTo(seconds([0, 1, 2, 3, 4, 5, 6, 7]) + .001));
    }
  });
}
