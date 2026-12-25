import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:homestretch/data/phone.dart';
import 'package:homestretch/domain/order.dart';

/// A GPS that counts who listens to it.
class _Gps extends GeolocatorPlatform {
  int listening = 0;
  // ignore: close_sinks
  late final _out = StreamController<Position>.broadcast(onListen: () => listening++, onCancel: () => listening--);
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => _out.stream;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('GPS is asked only while the round lasts, and again on the next one', () async {
    final gps = GeolocatorPlatform.instance = _Gps(), place = PhonePlace();
    final waiting = Round(id: 'r', driver: 'd', name: 'Ife');
    final away = waiting.copy(setOffAt: DateTime.now()), over = away.copy(finishedAt: DateTime.now());
    for (final (round, on) in [(null, 0), (waiting, 0), (away, 1), (away, 1), (over, 0), (away, 1)]) {
      place.follow(round);
      await pumpEventQueue();
      expect(gps.listening, on);
    }
    expect(gps.listening, 1);
    place.dispose();
    await pumpEventQueue();
    expect(gps.listening, 0);
  });

  test('the phone opens for whoever it belongs to; without a sign-in only a driver carries on', () async {
    final dir = Directory.systemTemp.createTempSync('homestretch');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      paths,
      (_) async => dir.path,
    );
    expect(await Me.role('a'), isNull);
    await Me.remember('a', 'driver');
    expect([await Me.role('a'), await Me.role(null), await Me.role('b')], ['driver', 'driver', null]);
    await Me.remember('a', 'owner');
    expect([await Me.role('a'), await Me.role(null), await Me.role('b')], ['owner', null, null]);
  });
}
