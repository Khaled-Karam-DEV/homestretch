import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sembast/sembast.dart';

import '../domain/order.dart';
import 'depot.dart';
import 'files_io.dart' if (dart.library.js_interop) 'files_web.dart';
import 'keep.dart';
import 'photo.dart';

/// The driver's memory on this phone. One file, whoever signs in: a delivery
/// made before the sign-in ended must still find its way out.
Future<Keep> openKeep(String user) async {
  final path = await place('van.db');
  return Keep.open(files, path, disk: diskAt(path), user: user);
}

/// Who this phone belongs to: 'owner' or 'driver'. Kept here so that the app
/// opens on the right screen without a signal.
class Me {
  static final _me = stringMapStoreFactory.store('me').record('role');
  static Future<Database> _db() async => files.openDatabase(await place('me.db'));

  /// The role of [user]. Without one, a driver whose sign-in ended is still a
  /// driver: their round and what waits to be sent are on this phone.
  static Future<String?> role(String? user) async {
    final r = await _me.get(await _db());
    if (r == null) return null;
    return r['user'] == user || (user == null && r['role'] == 'driver') ? r['role'] as String? : null;
  }

  static Future<void> remember(String user, String role) async => _me.put(await _db(), {'user': user, 'role': role});
}

/// GPS, and in words why there is none. The street can be used without it.
class PhonePlace {
  final fix = ValueNotifier<Fix?>(null);
  final trouble = ValueNotifier<String?>(null);
  StreamSubscription<Position>? _on;
  Timer? _again, _still;
  bool _wanted = false;

  Future<void> start() async {
    if (_wanted) return;
    _wanted = true;
    // GPS is silent while the van is parked. It is asked, so that a van that
    // stands is not taken for one that is lost, and a lost one not for one that stands.
    _still = Timer.periodic(const Duration(seconds: 10), (_) => _ask());
    await _try();
  }

  Future<void> _ask() async {
    final last = fix.value?.at;
    if (_on == null || (last != null && DateTime.now().difference(last) < const Duration(seconds: 9))) return;
    try {
      _here(
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, timeLimit: Duration(seconds: 9)),
        ),
      );
    } on Object {
      // No place this time. The shop sees that the van has gone quiet.
    }
  }

  void _here(Position p) {
    // A place that may be a street away would only make the van jump.
    if (!_wanted || p.accuracy > 80) return;
    trouble.value = null;
    fix.value = Fix(Place(p.latitude, p.longitude), DateTime.now());
  }

  Future<void> _try() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _wait('Location is off on this phone. The van stays at the last door.');
      }
      var may = await Geolocator.checkPermission();
      if (may == LocationPermission.denied) may = await Geolocator.requestPermission();
      if (may == LocationPermission.denied || may == LocationPermission.deniedForever) {
        return _wait('This app may not see where you are. You can allow it in the phone’s settings.');
      }
      if (!_wanted) return;
      unawaited(_on?.cancel());
      _on = Geolocator.getPositionStream(
        locationSettings: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? AndroidSettings(
                distanceFilter: 5,
                intervalDuration: const Duration(seconds: 2),
              ) // by itself, only every 5
            : const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5),
      ).listen(_here, onError: (Object _) => _wait('GPS stopped. It is tried again by itself.'));
    } on Object {
      _wait('GPS did not start. It is tried again by itself.');
    }
  }

  void _wait(String why) {
    trouble.value = why;
    unawaited(_on?.cancel());
    _on = null;
    _again?.cancel();
    if (_wanted) _again = Timer(const Duration(seconds: 12), _try);
  }

  /// Asked for only while there is a round to follow.
  void follow(Round? r) {
    if (r != null && r.left && !r.over) {
      unawaited(start());
    } else {
      stop();
    }
  }

  /// The round is over: nobody needs to know where the phone is.
  void stop() {
    _wanted = false;
    _again?.cancel();
    _still?.cancel();
    unawaited(_on?.cancel());
    _on = null;
    trouble.value = null;
  }

  void dispose() {
    stop();
    fix.dispose();
    trouble.dispose();
  }
}

/// The camera is there, but this app may not use it, or it failed.
class NoCamera implements Exception {
  const NoCamera(this.words);
  final String words;
}

/// One photo from the camera, cleaned. Null when the driver changed their mind.
Future<Uint8List?> takePhoto(Order _) async {
  final XFile? shot;
  try {
    shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      maxWidth: 1280,
      maxHeight: 1280,
      imageQuality: 85,
      requestFullMetadata: false,
    );
  } on PlatformException catch (e) {
    throw NoCamera(
      e.code.contains('denied')
          ? 'This app may not use the camera. You can allow it in the phone’s settings.'
          : 'The camera did not open. Try again.',
    );
  }
  if (shot == null) return null;
  final clean = await compute(cleanPhoto, await shot.readAsBytes());
  if (clean == null) throw const NoCamera('That was not a photo this app can use. Take it again.');
  return clean;
}
