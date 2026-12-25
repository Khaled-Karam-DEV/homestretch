// Films the real app at 60 frames a second, out of a widget test:
//   FFMPEG=path/to/ffmpeg FOOTAGE=folder flutter test film/shoot.dart --plain-name pull
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/demo_day.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/ui/customer_view.dart';
import 'package:homestretch/ui/door_picture.dart';
import 'package:homestretch/ui/driver_view.dart';
import 'package:homestretch/ui/look.dart';
import 'package:homestretch/ui/shop_view.dart';
import 'package:homestretch/ui/street_painter.dart';
import 'package:homestretch/ui/street_view.dart';

import '../test/town.dart';

const frame = Duration(microseconds: 16667);
final _env = Platform.environment;
final _whole = GlobalKey();
final _paths = TownPaths(kinsale);
final _straight = ValueNotifier(false);
const _tall = Size(540, 960); // nothing but the road, as large as the film

/// One day of the demo shop, moved on by the camera and by nothing else.
class Take {
  Take(this.t, this.name, this.day);
  final WidgetTester t;
  final String name;
  final DemoDay day;
  static final ratio = double.parse(_env['RATIO'] ?? '3');
  Process? _film;
  int n = 0;
  Offset? finger;
  DateTime? clock; // what the demo's clock shows when the film starts
  double speed = 1; // below 1 the day goes slower than the film
  final touches = <List<num>>[]; // frame, x, y
  final marks = <String, int>{};

  void mark(String m) => marks[m] = n;

  Future<void> roll() => t.runAsync(() async {
    final s = t.view.physicalSize;
    clock = day.now();
    _film = await Process.start(_env['FFMPEG']!, [
      ...['-v', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgba', '-s', '${s.width.round()}x${s.height.round()}'],
      ...[
        '-r',
        '60',
        '-i',
        '-',
        '-vf',
        'pad=ceil(iw/2)*2:ceil(ih/2)*2,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p',
      ],
      ...['-colorspace', 'bt709', '-color_primaries', 'bt709', '-color_trc', 'bt709'],
      ...['-c:v', 'libx264', '-preset', 'fast', '-crf', '12', '-g', '10', '${_env['FOOTAGE']}/$name.mp4'],
    ]);
    _film!.stderr.transform(utf8.decoder).listen(stdout.write);
  });

  Future<void> run(int frames) async {
    final b = t.renderObject<RenderRepaintBoundary>(find.byKey(_whole));
    for (var i = 0; i < frames; i++) {
      if (n % 60 == 0) stdout.writeln('$name $n ${DateTime.now()}');
      day.tick(frame * speed);
      await t.pump(frame * speed);
      await t.runAsync(() async {
        if (_film == null) return Future<void>.delayed(const Duration(milliseconds: 1));
        final im = await b.toImage(pixelRatio: ratio), d = await im.toByteData();
        im.dispose();
        _film!.stdin.add(d!.buffer.asUint8List());
        if (n % 8 == 0) await _film!.stdin.flush();
      });
      if (finger case final f?) touches.add([n, f.dx.round(), f.dy.round()]);
      n++;
    }
  }

  Future<void> until(bool Function() done) async {
    for (var i = 0; !done(); i++) {
      if (i > 12000) throw StateError('never happened');
      await run(1);
    }
  }

  Future<void> tap(Finder f, String m) async {
    finger = t.getCenter(f);
    final g = await t.startGesture(finger!);
    mark(m);
    await run(6);
    await g.up();
    finger = null;
  }

  Future<void> cut() async {
    if (_film != null) {
      await t.runAsync(() async {
        await _film!.stdin.close();
        if (await _film!.exitCode != 0) throw StateError('ffmpeg stopped');
        File('${_env['FOOTAGE']}/$name.json').writeAsStringSync(
          jsonEncode({
            'frames': n,
            'marks': marks,
            'touches': touches,
            'clock': clock!.difference(DateTime(clock!.year, clock!.month, clock!.day)).inMilliseconds / 1000,
          }),
        );
      });
    }
    await t.pumpWidget(const SizedBox());
    day.close();
    await t.pump(const Duration(seconds: 30));
  }

  int get next => day.ife.van.load!.orders.indexWhere((o) => o.state == OrderState.loaded);
  bool get atDoor => day.ife.standing.value != null;
}

void main() {
  final photos = <int, Uint8List>{};
  void film(
    String name,
    String who,
    Future<void> Function(Take) act, {
    Size size = const Size(393, 852),
    EdgeInsets pad = EdgeInsets.zero,
  }) => testWidgets(name, (t) async {
    t.view
      ..devicePixelRatio = Take.ratio
      ..physicalSize = size * Take.ratio
      ..padding = t.view.viewPadding = who == 'street'
          ? FakeViewPadding.zero
          : FakeViewPadding(top: 50 * Take.ratio, bottom: 20 * Take.ratio);
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final fonts = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List<Object?>;
      for (final f in fonts.cast<Map<String, Object?>>()) {
        final l = FontLoader(f['family']! as String);
        for (final a in (f['fonts']! as List<Object?>).cast<Map<String, Object?>>()) {
          l.addFont(rootBundle.load(a['asset']! as String));
        }
        await l.load();
      }
      for (var i = 1; i <= 15; i++) {
        photos[i] ??= await doorPhoto(i);
      }
    });
    DemoDay? opened;
    unawaited(DemoDay.open(kinsale, (i) async => photos[i]!).then((d) => opened = d));
    while (opened == null) {
      await t.pump(const Duration(milliseconds: 5));
    }
    final day = opened!;
    final view = switch (who) {
      'shop' => ShopView(town: kinsale, paths: _paths, depot: day.shop),
      'street' => ListenableBuilder(
        listenable: Listenable.merge([day.ife.van, _straight]),
        builder: (context, _) => StreetView(
          town: kinsale,
          paths: _paths,
          load: day.ife.van.load!,
          fix: day.ife.fix,
          straight: _straight.value,
          photos: const {},
          ahead: ValueNotifier(null),
          padding: pad,
        ),
      ),
      'customer' => CustomerView(town: kinsale, paths: _paths, depot: day.customer(day.followed)),
      _ => DriverView(
        town: kinsale,
        paths: _paths,
        van: day.ife.van,
        fix: day.ife.fix,
        now: day.now,
        takePhoto: (o) async => photos[o.number],
        busy: (yes) => day.holds += yes ? 1 : -1,
      ),
    };
    await t.pumpWidget(
      RepaintBoundary(
        key: _whole,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: homestretchTheme,
          home: Scaffold(body: SafeArea(bottom: false, child: view)),
        ),
      ),
    );
    final take = Take(t, name, day);
    await take.run(20);
    take.n = 0;
    await act(take);
    await take.cut();
  }, timeout: const Timeout(Duration(minutes: 9)));

  final setOff = find.text('Set off'), photo = find.text('Photograph the door');
  Future<void> leave(Take k) async {
    await k.tap(setOff, 'off');
  }

  film('pull', 'driver', (k) async {
    await k.roll();
    await k.run(50);
    await k.tap(setOff, 'off');
    await k.run(380);
  });

  film('door', 'driver', (k) async {
    await leave(k);
    await k.until(() => k.next == 1);
    await k.run(70);
    k.n = 0;
    await k.roll();
    await k.until(() => k.atDoor);
    k.mark('there');
    await k.run(60);
  });

  film('photo', 'driver', (k) async {
    await leave(k);
    await k.until(() => k.next == 2 && !k.atDoor);
    await k.until(() => k.atDoor);
    k.n = 0;
    await k.roll();
    await k.run(30);
    await k.tap(photo, 'photo');
    await k.run(66);
    await k.tap(find.textContaining('Deliver,'), 'deliver');
    await k.run(150);
  });

  film('cut', 'driver', (k) async {
    await leave(k);
    await k.until(() => k.next == 3 && !k.atDoor);
    await k.until(() => k.atDoor);
    k.n = 0;
    await k.roll();
    await k.run(12);
    k
      ..mark('cut')
      ..day.ife.setSignal(on: false);
    await k.run(20);
    await k.tap(photo, 'photo');
    await k.run(38);
    await k.tap(find.text('Deliver'), 'deliver');
    await k.run(54);
    k
      ..mark('back')
      ..day.ife.setSignal(on: true);
    await k.run(100);
  });

  film('h-pull', 'street', size: _tall, pad: const EdgeInsets.fromLTRB(20, 300, 20, 40), (k) async {
    k.speed = .832; // the way from the tangle to the street takes five beats
    _straight.value = false;
    final u = Way(kinsale, k.day.ife.van.load!).unroll;
    File('${_env['FOOTAGE']}/route.json').writeAsStringSync(
      jsonEncode({
        'line': [
          for (final p in u.line) [p.dx.round(), p.dy.round()],
        ],
        'stops': u.stops,
      }),
    );
    await k.roll();
    await k.run(30);
    unawaited(k.day.ife.van.act(SetOff(k.day.ife.van.load!.round!.id)));
    _straight.value = true;
    k.mark('go');
    await k.run(420);
  });

  film('h-end', 'street', size: _tall, pad: const EdgeInsets.fromLTRB(0, 430, 0, 10), (k) async {
    _straight.value = true;
    unawaited(k.day.ife.van.act(SetOff(k.day.ife.van.load!.round!.id)));
    await k.until(() => k.next == 1);
    await k.run(60);
    k.n = 0;
    await k.roll();
    await k.run(300);
  });

  // Three phones, the same seconds of the same day.
  for (final who in ['shop', 'driver', 'customer']) {
    film('three-$who', who, (k) async {
      final l = k.day.ledger.load('ife');
      unawaited(k.day.ife.van.act(SetOff(l.round!.id)));
      await k.until(() => k.next == 2 && !k.atDoor);
      await k.run(20);
      k.n = 0;
      await k.roll();
      await k.until(() => k.atDoor);
      k.mark('there');
      await k.run(24);
      final o = k.day.ife.van.load!.orders[2];
      k.mark('deliver');
      unawaited(k.day.ife.photograph(o).then(k.day.ife.van.act));
      await k.run(190);
    });
  }
}
