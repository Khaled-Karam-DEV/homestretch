import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/map/unroll.dart';

import '../town.dart';

const _home = Offset(-324, -131);

Unroll _round(Random r, int stops) => Unroll(
  kinsale,
  kinsale.streets.drive([
    _home,
    for (var i = 0; i < stops; i++) Offset(r.nextDouble() * 900 - 600, r.nextDouble() * 900 - 450),
    _home,
  ]),
);

void main() {
  test('a door beside the shop, or no door at all, still makes a street', () {
    const p = Offset(-324, -131);
    for (final u in [
      Unroll(kinsale, kinsale.streets.drive(const [])),
      Unroll(kinsale, kinsale.streets.drive(const [p, p])),
      Unroll(kinsale, kinsale.streets.drive(const [p, p, p, p])),
    ]) {
      expect(u.line.length, greaterThan(1));
      for (final straight in [0.0, .4, 1.0]) {
        expect(u.pose(straight, 0).at.every((o) => o.isFinite), isTrue);
      }
    }
  });

  final r = Random(3);
  final rounds = [for (var i = 0; i < 8; i++) _round(r, 1 + i)];

  test('on the map it lies exactly on the streets', () {
    for (final u in rounds) {
      for (final anchor in [0.0, u.line.length / 3, u.line.length - 1.0]) {
        final p = u.pose(0, anchor);
        for (var i = 0; i < p.at.length; i++) {
          expect((p.at[i] - u.line[i]).distance, lessThan(.1));
        }
      }
    }
  });

  test('straightened, it goes straight up, three metres at a time, and stays where the van is', () {
    for (final u in rounds) {
      final anchor = u.line.length ~/ 2, p = u.pose(1, anchor.toDouble());
      expect((p.at[anchor] - u.line[anchor]).distance, lessThan(.001));
      for (var i = 1; i < p.at.length; i++) {
        expect(p.at[i].dx, closeTo(p.at[i - 1].dx, .001));
        expect(p.at[i - 1].dy - p.at[i].dy, closeTo(Unroll.step, .001));
      }
    }
  });

  test('it never stretches or jumps on the way', () {
    final u = rounds.last;
    var before = u.pose(0, 40);
    for (var k = 0.02; k <= 1; k += .02) {
      final now = u.pose(k, 40);
      for (var i = 1; i < now.at.length; i++) {
        final d = (now.at[i] - now.at[i - 1]).distance;
        expect(d, lessThan(Unroll.step + .3));
      }
      expect((now.at[60] - before.at[60]).distance, lessThan(40));
      before = now;
    }
  });

  test('stops are where the drive stops', () {
    for (final u in rounds) {
      expect(u.stops.length, u.drive.stops.length);
      for (final (n, s) in u.stops.indexed) {
        // The corners are rounded, so a stop at a dead end moves a little.
        expect((u.line[s] - u.drive.path[u.drive.stops[n]]).distance, lessThan(6));
      }
    }
  });

  test('a house stays on its side of the road, and both ends of the change agree', () {
    final u = rounds[4], map = u.pose(0, 10), street = u.pose(1, 10);
    expect(u.houses, isNotEmpty);
    for (final h in u.houses) {
      final real = kinsale.buildings[h.source];
      expect((map.place(h.at, h.shape.first) - real.first).distance, lessThan(.2));
      final side = h.shape.map((p) => p.dy).reduce((a, b) => a + b);
      final x = [for (final p in h.shape) street.place(h.at, p).dx - street.at[h.at].dx].reduce((a, b) => a + b);
      expect(x * side, greaterThanOrEqualTo(0));
    }
  });

  test('an empty van, one stop, and the same door twice do not break it', () {
    for (final places in [
      <Offset>[],
      [_home],
      [_home, _home],
      [_home, const Offset(-316, -498), const Offset(-316, -498), _home],
    ]) {
      final u = Unroll(kinsale, kinsale.streets.drive(places));
      for (final k in [0.0, .5, 1.0]) {
        final p = u.pose(k, 0);
        expect(p.at.every((o) => o.isFinite), isTrue);
      }
    }
  });

  test('side streets leave from the road, and a known crossing is among them', () {
    for (final u in rounds.skip(1)) {
      expect(u.lanes, isNotEmpty);
      for (final l in u.lanes) {
        expect(l.shape.first.distance, lessThan(6));
        expect(l.shape.length, greaterThan(1));
      }
    }
    final crossed = {for (final u in rounds) ...u.lanes.map((l) => l.name)}..remove(null);
    expect(crossed.length, greaterThan(10));
    expect(crossed, contains('Church Street'));
  });
}
