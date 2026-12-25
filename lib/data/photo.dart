import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../domain/act.dart';

/// The photo as it is sent: upright, at most 1280 pixels long, under the shop's
/// limit, and without what a phone hides in a picture (place, time, model).
/// Null when it is not a picture at all.
Uint8List? cleanPhoto(Uint8List raw) {
  const longest = 1280;
  final img.Image? read;
  try {
    read = img.decodeImage(raw);
  } on Object {
    return null;
  }
  if (read == null) return null;
  var p = img.bakeOrientation(read);
  if (max(p.width, p.height) > longest) {
    p = p.width > p.height
        ? img.copyResize(p, width: longest, interpolation: img.Interpolation.average)
        : img.copyResize(p, height: longest, interpolation: img.Interpolation.average);
  }
  p
    ..exif = img.ExifData()
    ..iccProfile = null
    ..textData = null;
  for (final quality in const [82, 70, 55, 40, 25]) {
    final out = img.encodeJpg(p, quality: quality);
    if (usablePhoto(out)) return out;
  }
  return null;
}
