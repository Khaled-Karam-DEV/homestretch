import 'dart:math';

import 'unroll.dart';

/// A place where the driver has to turn. The straight street hides the bends,
/// so each one is painted on the road and written at the top.
class Turn {
  const Turn(this.at, this.angle, this.into);
  final int at; // sample of the corner
  final double angle; // right is positive
  final String? into;
  bool get right => angle > 0;
  bool get back => angle.abs() > 2.6;
}

List<Turn> turnsOf(Unroll u) {
  const reach = 4; // samples on each side, 12 metres
  final h = u.heading, out = <Turn>[];
  double bend(int i) => h[min(i + reach, h.length - 1)] - h[max(i - reach, 0)];
  bool junction(int i) => u.lanes.any((l) => (l.at - i).abs() <= reach + 1);
  for (var i = reach; i < h.length - reach; i++) {
    final b = bend(i).abs();
    if (b < .75) continue;
    var top = i;
    while (i + 1 < h.length - reach && bend(i + 1).abs() >= .75) {
      i++;
      if (bend(i).abs() > bend(top).abs()) top = i;
    }
    final before = u.names[max(0, top - 6)], after = u.names[min(h.length - 1, top + 6)];
    if (before != after || junction(top)) out.add(Turn(top, bend(top), after));
  }
  return out;
}

/// The door note as road paint: short lines of capitals, three at most.
/// A note that does not fit gives its last part that does, because
/// "green door, ring twice" ends with what to do.
List<String> roadWords(String note, {int width = 10, int most = 3}) {
  List<String>? wrap(String s) {
    final words = s
        .toUpperCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}€ ]', unicode: true), ' ')
        .split(' ')
        .where((w) => w.isNotEmpty);
    final lines = <String>[];
    for (final w in words) {
      if (w.length > width + 3) return null;
      if (lines.isNotEmpty && lines.last.length + 1 + w.length <= width) {
        lines.last = '${lines.last} $w';
      } else {
        lines.add(w);
      }
    }
    return lines.length > most ? null : lines;
  }

  for (final part in [note, ...note.split(RegExp('[,.;]')).reversed]) {
    final lines = wrap(part);
    if (lines != null && lines.isNotEmpty) return lines;
  }
  return const [];
}

/// The building beside sample [at] that belongs to a door on that side.
int houseAt(Unroll u, int at, {required bool right}) {
  var best = -1;
  var far = 1e9;
  for (final h in u.houses) {
    if ((h.at - at).abs() > 12) continue;
    final m = h.shape.reduce((a, b) => a + b) / h.shape.length.toDouble();
    if ((m.dy > 0) != right) continue;
    final d = m.dy.abs() + (h.at - at).abs() * Unroll.step * 2;
    if (d < far) {
      far = d;
      best = h.source;
    }
  }
  return best;
}
