import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'look.dart';
import 'street_painter.dart';

/// The town as a picture. It has thousands of houses, and drawing them again
/// for every frame is more than a phone's browser can do. The picture is taken
/// a little larger than the view, and again when the view leaves it.
class TownShot {
  ui.Image? _image;
  Rect _covers = Rect.zero;
  double _sharp = 0;

  /// Draws the town in metres. [view] is the part on the screen, [scale] how
  /// many real pixels a metre has, and [still] whether it has to be exact. With
  /// [keep] the old picture will do, because it is about to go.
  void draw(
    Canvas c,
    TownPaths town,
    Rect view,
    double scale, {
    double fade = 1,
    bool still = true,
    bool keep = false,
  }) {
    final off = scale / max(_sharp, 1e-9);
    final fits = still ? (off - 1).abs() < .01 : off > .4 && off < 2;
    if (_image == null || !keep && (!fits || !_holds(view))) _take(town, view, scale);
    final i = _image!;
    c.drawImageRect(
      i,
      Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble()),
      _covers,
      Paint()
        ..filterQuality = still ? FilterQuality.low : FilterQuality.medium
        ..color = Color.fromRGBO(0, 0, 0, fade),
    );
  }

  bool _holds(Rect r) =>
      r.left >= _covers.left && r.top >= _covers.top && r.right <= _covers.right && r.bottom <= _covers.bottom;

  void _take(TownPaths town, Rect view, double scale) {
    _image?.dispose();
    final wide = view.inflate(max(view.width, view.height) * .18);
    // Graphics chips take pictures up to a size. A very large screen gets a softer one.
    final s = min(scale, 4000 / max(wide.width, wide.height));
    final w = (wide.width * s).ceil(), h = (wide.height * s).ceil();
    _covers = Rect.fromLTWH(wide.left, wide.top, w / s, h / s);
    _sharp = scale;
    final rec = ui.PictureRecorder(), c = Canvas(rec);
    c.scale(s);
    c.translate(-_covers.left, -_covers.top);
    final half = town.half;
    c.drawRect(_covers, Paint()..color = Tone.paving);
    // The sea ends where the map does.
    c.drawRect(Rect.fromLTRB(-half.dx, -half.dy, half.dx, half.dy), Paint()..color = Tone.sea);
    drawTown(c, town, s);
    final p = rec.endRecording();
    _image = p.toImageSync(w, h);
    p.dispose();
  }

  void dispose() {
    _image?.dispose();
    _image = null;
  }
}
