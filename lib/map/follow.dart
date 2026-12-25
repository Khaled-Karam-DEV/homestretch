import 'dart:math';
import 'dart:ui';

import 'unroll.dart';

/// Puts a place from GPS on the round. The same street can come twice in one
/// round, so it looks ahead from where the van was, and not past the next door.
class Follow {
  Follow(this.unroll);
  final Unroll unroll;
  double metres = 0;

  /// How far the van is from the street the round wanted it on.
  double off = 0;
  static const far = 60.0;

  /// [after] is the door that was done last and [until] the next one, in metres
  /// along the round. The way to a door is often also the way back from it.
  /// A door can also be done from up the road, with the last steps on foot.
  /// Then the van is still where it was, and is looked for there first.
  void see(Offset p, {required double after, required double until}) {
    if (unroll.line.length < 2) return;
    if (metres < after - far) {
      final was = metres;
      _match(p, metres - 40, after);
      if (off < far / 2) return;
      metres = was;
    }
    _match(p, max(after, metres - 40), until);
  }

  void _match(Offset p, double start, double until) {
    final line = unroll.line;
    final from = (start / Unroll.step).floor().clamp(0, line.length - 1);
    final to = min(line.length - 1, (max(until, metres) + 40) ~/ Unroll.step);
    var best = from;
    var near = double.infinity;
    for (var i = from; i <= to; i++) {
      // Of two equally near places the earlier one: a van does not jump ahead.
      final d = (line[i] - p).distance + max(0, i * Unroll.step - metres) * .02;
      if (d < near) {
        near = d;
        best = i;
      }
    }
    off = (line[best] - p).distance;
    if (off > far) return;
    // Between two samples, so that it glides.
    final a = line[max(0, best - 1)], b = line[min(line.length - 1, best + 1)], ab = b - a;
    final t = ab.distanceSquared == 0
        ? .5
        : (((p - a).dx * ab.dx + (p - a).dy * ab.dy) / ab.distanceSquared).clamp(0.0, 1.0);
    metres = (max(0, best - 1) + t * (min(line.length - 1, best + 1) - max(0, best - 1))) * Unroll.step;
  }
}
