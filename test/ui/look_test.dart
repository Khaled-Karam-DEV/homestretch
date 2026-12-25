import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/ui/look.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (max(x, y) + .05) / (min(x, y) + .05);
}

void main() {
  test('every pair of text and ground can be read', () {
    const pairs = {
      'ink on paving': (Tone.ink, Tone.paving),
      'ink on yellow': (Tone.ink, Tone.yellow),
      'quiet on paving': (Tone.quiet, Tone.paving),
      'quiet on stone': (Tone.quiet, Tone.stone),
      'paint on tarmac': (Tone.paint, Tone.tarmac),
      'done on paving': (Tone.done, Tone.paving),
      'done on stone': (Tone.done, Tone.stone),
      'red on paving': (Tone.red, Tone.paving),
      'red on stone': (Tone.red, Tone.stone),
      'paint on van': (Tone.paint, Tone.van),
      'ink on sea': (Tone.ink, Tone.sea),
    };
    pairs.forEach((name, pair) => expect(_contrast(pair.$1, pair.$2), greaterThanOrEqualTo(4.5), reason: name));
  });
}
