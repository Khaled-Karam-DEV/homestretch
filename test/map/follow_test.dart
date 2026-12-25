import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/map/follow.dart';
import 'package:homestretch/map/signs.dart';
import 'package:homestretch/map/town.dart';
import 'package:homestretch/map/unroll.dart';

import '../town.dart';

void main() {
  final u = Unroll(
    kinsale,
    kinsale.streets.drive(const [Offset(-324, -131), Offset(136, -403), Offset(72, -243), Offset(-324, -131)]),
  );

  test('a van with a shaky GPS is followed from door to door, and never jumps', () {
    final f = Follow(u), r = Random(1);
    for (var stop = 1; stop < u.stops.length; stop++) {
      final until = u.metresAt(stop);
      for (var m = u.metresAt(stop - 1); m <= until; m += 9) {
        final before = f.metres;
        f.see(
          u.line[m ~/ Unroll.step] + Offset(r.nextDouble() * 12 - 6, r.nextDouble() * 12 - 6),
          after: u.metresAt(stop - 1),
          until: until,
        );
        expect(f.metres, closeTo(m, 25), reason: 'near stop $stop at $m');
        expect((f.metres - before).abs(), lessThan(50));
      }
    }
  });

  test('far from the round it stays where it was, and says so', () {
    final f = Follow(u)..see(u.line[20], after: 0, until: u.metresAt(1));
    final m = f.metres;
    f.see(const Offset(3000, 3000), after: 0, until: u.metresAt(1));
    expect(f.metres, m);
    expect(f.off, greaterThan(Follow.far));
  });

  test('a door done from up the road does not pull the van to it', () {
    final f = Follow(u), door = u.metresAt(1), m = door - 150;
    f.see(u.line[m ~/ Unroll.step], after: 0, until: door);
    f.see(u.line[m ~/ Unroll.step], after: door, until: u.metresAt(2));
    expect(f.metres, closeTo(m, 5));
    expect(f.off, lessThan(5));
  });

  test('a corner is said once, with its side and the street it goes into', () {
    // North on A, right into B, left into C.
    final path = [
      for (var y = 300; y >= 0; y -= 10) Offset(0, y.toDouble()),
      for (var x = 10; x <= 200; x += 10) Offset(x.toDouble(), 0),
      for (var y = 10; y <= 200; y += 10) Offset(200, -y.toDouble()),
    ];
    final names = [for (final p in path) p.dy > -1 && p.dx == 0 ? 'A' : (p.dy == 0 ? 'B' : 'C')];
    final turns = turnsOf(Unroll(kinsale, Drive(path, names, [0, path.length - 1])));
    expect([for (final t in turns) (t.right, t.back, t.into)], [(true, false, 'B'), (false, false, 'C')]);
    expect(turns.first.at * Unroll.step, closeTo(300, 6));
    expect(turnsOf(u).length, greaterThan(4));
  });

  test('a door note becomes a few short words, and keeps what to do', () {
    expect(roadWords('Green door, ring twice'), ['GREEN DOOR', 'RING TWICE']);
    expect(roadWords('Please go round the back past the bins and the blue boat, knock hard'), ['KNOCK HARD']);
    expect(roadWords(''), isEmpty);
    expect(roadWords('Llanfairpwllgwyngyll'), isEmpty);
  });
}
