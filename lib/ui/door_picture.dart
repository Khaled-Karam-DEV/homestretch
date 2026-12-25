import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;

import 'look.dart';

/// A drawn front door with the order on its step: what the demo's camera sees.
/// [seed] picks the colours, so every door on the round is another one.
void paintDoor(Canvas c, Size size, int seed, String label) {
  const walls = [
    Color(0xFFE8B9A0),
    Color(0xFF9DBBC9),
    Color(0xFFE9DFC6),
    Color(0xFFB9C7A0),
    Color(0xFFD9A6B2),
    Color(0xFFC9BEDB),
    Color(0xFFE6C878),
    Color(0xFFBFD3CC),
  ];
  const doors = [
    Color(0xFF1F5C4A),
    Color(0xFF8E2F25),
    Color(0xFF27476E),
    Color(0xFF5A3A67),
    Color(0xFFC58A12),
    Color(0xFF2B2D30),
    Color(0xFF3B7A8C),
    Color(0xFF7A4A24),
  ];
  final r = Random(seed * 7919), w = size.width, h = size.height;
  c.save();
  c.clipRect(Offset.zero & size);
  // Nobody holds a phone quite straight.
  c.translate(w / 2, h / 2);
  c.rotate((r.nextDouble() - .5) * .07);
  c.scale(1.08);
  c.translate(-w / 2, -h / 2);
  final p = Paint();
  void rect(double l, double t, double rr, double b, Color col) =>
      c.drawRect(Rect.fromLTRB(l * w, t * h, rr * w, b * h), p..color = col);
  final wall = walls[seed % walls.length], door = doors[(seed * 3 + 1) % doors.length];
  rect(-.1, -.1, 1.1, .84, wall);
  for (var i = 0; i < 260; i++) {
    final x = r.nextDouble() * w, y = r.nextDouble() * h * .84;
    c.drawRect(Rect.fromLTWH(x, y, 2 + r.nextDouble() * 5, 1.4), p..color = Colors.black.withValues(alpha: .045));
  }
  rect(-.1, .72, 1.1, .84, Color.lerp(wall, Tone.ink, .35)!);
  // Doorway, fanlight, door
  rect(.25, .10, .75, .84, Tone.paint);
  rect(.29, .14, .71, .84, Tone.ink);
  rect(.30, .15, .70, .235, const Color(0xFFBBD3D8));
  for (var i = 1; i < 4; i++) {
    rect(.30 + i * .1 - .006, .15, .30 + i * .1 + .006, .235, Tone.paint);
  }
  rect(.30, .25, .70, .84, door);
  final dark = Color.lerp(door, Colors.black, .28)!, light = Color.lerp(door, Colors.white, .16)!;
  for (final (l, t, rr, b) in const [
    (.34, .29, .48, .50),
    (.52, .29, .66, .50),
    (.34, .58, .48, .78),
    (.52, .58, .66, .78),
  ]) {
    rect(l, t, rr, b, dark);
    rect(l + .008, t + .006, rr, b, light);
    rect(l + .012, t + .009, rr - .01, b - .008, door);
  }
  rect(.43, .525, .57, .55, const Color(0xFFD9B24A));
  c.drawCircle(Offset(.655 * w, .545 * h), w * .02, p..color = const Color(0xFFD9B24A));
  // Bell and a lamp
  rect(.79, .46, .83, .52, Tone.ink);
  c.drawCircle(Offset(.81 * w, .49 * h), w * .011, p..color = Tone.paint);
  // Step and path
  rect(-.1, .84, 1.1, .90, const Color(0xFF8D897E));
  rect(.18, .84, .82, .89, const Color(0xFFCBC6B8));
  rect(.18, .885, .82, .90, const Color(0xFF9B968A));
  rect(-.1, .895, 1.1, 1.1, const Color(0xFF8D897E));
  // The crate, with something green in it
  final x = .33 + r.nextDouble() * .12, top = .73;
  for (var i = 0; i < 9; i++) {
    final at = Offset((x + .03 + i * .032) * w, (top - .005 - r.nextDouble() * .03) * h);
    c.drawCircle(
      at,
      w * (.028 + r.nextDouble() * .02),
      p..color = const [Color(0xFF4F7F3A), Color(0xFF7DA04B), Color(0xFFD97B2B), Color(0xFFB9372A)][(i + seed) % 4],
    );
  }
  c.drawRect(
    Rect.fromLTRB((x - .02) * w, .885 * h, (x + .37) * w, .90 * h),
    p..color = Colors.black.withValues(alpha: .25),
  );
  for (var i = 0; i < 4; i++) {
    rect(x, top + i * .04, x + .34, top + i * .04 + .033, const Color(0xFFC99A5B));
    rect(x, top + i * .04 + .026, x + .34, top + i * .04 + .033, const Color(0xFFA87B41));
  }
  for (final e in [x, x + .305]) {
    rect(e, top - .01, e + .035, top + .158, const Color(0xFFB98848));
  }
  // Evening light from the left
  c.drawPath(
    Path()..addPolygon([
      Offset(-.1 * w, .1 * h),
      Offset(.95 * w, -.1 * h),
      Offset(1.2 * w, -.1 * h),
      Offset(-.1 * w, .62 * h),
    ], true),
    p..color = Colors.white.withValues(alpha: .1),
  );
  c.restore();
  final t = TextPainter(
    text: TextSpan(
      text: label,
      style: face(w * .055, 700, color: Tone.paint, height: 1),
    ),
    textDirection: TextDirection.ltr,
    textScaler: TextScaler.noScaling,
  )..layout();
  final box = Rect.fromLTWH(w * .04, h * .93, t.width + w * .05, t.height + h * .022);
  c.drawRect(box, p..color = Tone.ink.withValues(alpha: .8));
  t.paint(c, box.topLeft + Offset(w * .025, h * .014));
  t.dispose();
}

/// The drawn door as the JPEG a camera would give.
Future<Uint8List> doorPhoto(int seed) async {
  const size = Size(720, 960);
  final rec = ui.PictureRecorder();
  paintDoor(Canvas(rec), size, seed, 'Demo photo');
  final picture = rec.endRecording();
  final image = await picture.toImage(size.width.toInt(), size.height.toInt());
  picture.dispose();
  final raw = await image.toByteData();
  image.dispose();
  return img.encodeJpg(
    img.Image.fromBytes(width: size.width.toInt(), height: size.height.toInt(), bytes: raw!.buffer, numChannels: 4),
    quality: 80,
  );
}
