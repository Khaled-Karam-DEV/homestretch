import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/photo.dart';
import 'package:homestretch/domain/act.dart';
import 'package:image/image.dart' as img;

void main() {
  test('a phone’s photo becomes small and upright, and tells nothing but what it shows', () {
    final raw = img.Image(width: 3000, height: 2000);
    final r = Random(4);
    for (final p in raw) {
      p.setRgb(r.nextInt(256), p.x % 256, p.y % 256); // noise, the hardest thing to make small
    }
    raw.exif.imageIfd
      ..orientation = 6
      ..make = 'SecretPhone';
    raw.exif.gpsIfd['GPSLatitude'] = img.IfdValueRational(51, 1);
    final sent = img.encodeJpg(raw);
    expect(String.fromCharCodes(sent), contains('SecretPhone'));

    final clean = cleanPhoto(sent)!;
    expect(usablePhoto(clean), isTrue);
    expect(String.fromCharCodes(clean), isNot(contains('SecretPhone')));
    final back = img.decodeJpg(clean)!;
    expect([back.width, back.height], [lessThan(back.height), 1280]);
    expect(back.exif.gpsIfd.isEmpty, isTrue);
  });

  test('what is not a photo is not sent', () {
    expect(cleanPhoto(Uint8List.fromList(List.filled(5000, 7))), isNull);
    expect(cleanPhoto(Uint8List(0)), isNull);
  });
}
