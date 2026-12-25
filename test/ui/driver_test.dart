import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/keep.dart';
import 'package:homestretch/data/phone.dart' show NoCamera;
import 'package:homestretch/data/van.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/ledger.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/ui/driver_view.dart';
import 'package:homestretch/ui/look.dart';
import 'package:homestretch/ui/street_painter.dart';
import 'package:sembast/sembast_memory.dart';

import '../data/line.dart';
import '../rules/world.dart';
import '../town.dart';

/// A phone that can run out of space.
class _MaybeFull extends Van {
  _MaybeFull(super.depot, super.keep);
  bool full = false;
  final done = <DriverAct>[];
  @override
  Future<void> act(DriverAct a) {
    if (full) throw const NotKept();
    done.add(a);
    return super.act(a);
  }
}

/// The driver's screen when something says no: the shop, the camera, the GPS.
void main() {
  final paths = TownPaths(kinsale);
  late Van van;
  late Line line;
  late String order;

  var codes = 0;
  Future<void> show(WidgetTester t, {TakePhoto? photo, String? noPlace, Fix? fix, bool off = true}) async {
    codes = 0;
    t.view
      ..physicalSize = const Size(393, 852)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.runAsync(() async {
      final ledger = Ledger(shopName: 'Nettle & Pike', home: shopHome, now: DateTime.now);
      final ife = Driver(newId(), 'Ife Adeyemi');
      ledger.addDriver(ife);
      final a = anOrder(cash: 1000);
      ledger
        ..act(boss, a)
        ..act(boss, HandOut(a.order, ife.id));
      order = a.order;
      line = Line(ledger, ife.id);
      van = _MaybeFull(line, await Keep.open(newDatabaseFactoryMemory(), 'van.db'));
      await van.open();
      if (off) await van.act(SetOff(van.load!.round!.id));
    });
    await t.pumpWidget(
      MaterialApp(
        theme: homestretchTheme,
        home: Scaffold(
          body: DriverView(
            town: kinsale,
            paths: paths,
            van: van,
            fix: ValueNotifier<Fix?>(fix),
            noPlace: ValueNotifier(noPlace),
            takePhoto: photo ?? (_) async => jpeg(),
            onCode: () => codes++,
          ),
        ),
      ),
    );
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 85));
    }
  }

  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    van.dispose();
    await t.pump(const Duration(milliseconds: 50));
  }

  testWidgets('a no from the shop is shown with its photo, until the driver puts it away', (t) async {
    await show(t);
    await t.runAsync(() async {
      await van.act(aDelivery(order, cash: 999));
      await van.send();
    });
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('The shop said no'), findsOneWidget);
    await t.tap(find.text('Look'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('The cash does not match this order.'), findsOneWidget);
    expect(find.textContaining('Show it to the shop'), findsOneWidget);
    await t.tap(find.text('Put it away'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('The shop said no'), findsNothing);
    expect(van.refused, isEmpty);
    await leave(t);
  });

  testWidgets('a sign-in that ended, and a phone that was let go: both lead to a new code', (t) async {
    await show(t);
    line.signedIn = false;
    await t.runAsync(() async {
      await van.act(aDelivery(order, cash: 1000));
      await van.send();
    });
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('The sign-in ended, 1 saved on this phone'), findsOneWidget);
    await t.tap(find.text('I have a code'));
    line
      ..signedIn = true
      ..letIn = false;
    await t.runAsync(van.send);
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('This phone is not with the shop any more'), findsOneWidget);
    expect(find.textContaining('1 thing you did on the round will be sent then'), findsOneWidget);
    await t.tap(find.text('I have a code'));
    await t.pump(const Duration(milliseconds: 100));
    expect(codes, 2);
    await leave(t);
  });

  testWidgets('with the keyboard: a closed dialog gives the place back', (t) async {
    await show(t);
    bool on(String words) => find
        .descendant(
          of: find.widgetWithText(TextButton, words),
          matching: find.byElementPredicate((e) => e == FocusManager.instance.primaryFocus?.context),
        )
        .evaluate()
        .isNotEmpty;
    for (var i = 0; i < 9 && !on('It can’t be delivered'); i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
    }
    expect(on('It can’t be delivered'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(BottomSheet), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(BottomSheet), findsNothing);
    expect(on('It can’t be delivered'), isTrue);
    await leave(t);
  });

  Future<void> photograph(WidgetTester t, {Future<void> Function()? meanwhile}) async {
    await t.tap(find.text('Photograph the door'));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    await meanwhile?.call();
    await t.tap(find.textContaining('Deliver,'));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('what could not be written down is said, and the door stays open', (t) async {
    await show(t);
    (van as _MaybeFull).full = true;
    await photograph(t);
    expect(find.textContaining('This phone could not save that'), findsOneWidget);
    expect(find.text('Photograph the door'), findsOneWidget);
    await leave(t);
  });

  testWidgets('the photo carries the place only if it is fresh', (t) async {
    for (final (age, known) in [(5, true), (40, false)]) {
      await show(t, fix: Fix(shopHome, DateTime.now().subtract(Duration(seconds: age))));
      await photograph(t);
      final d = (van as _MaybeFull).done.whereType<Deliver>().single;
      expect(d.place != null, known, reason: '$age seconds old');
      await leave(t);
    }
  });

  testWidgets('an order that was dealt with while the photo was looked at is not delivered again', (t) async {
    await show(t);
    await photograph(
      t,
      meanwhile: () => t.runAsync(() async {
        await van.act(BringBack(order, Reason.nobody));
        await van.send();
      }),
    );
    expect((van as _MaybeFull).done.whereType<Deliver>(), isEmpty);
    await leave(t);
  });

  testWidgets('the cash of the last round is still named when the next one is in the van', (t) async {
    await show(t);
    await t.runAsync(() async {
      await van.act(aDelivery(order, cash: 1000));
      await van.send();
      final b = anOrder();
      line.ledger
        ..act(boss, b)
        ..act(boss, HandOut(b.order, line.who));
      await van.refresh();
    });
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('€10.00 from the last round to hand over at the shop.'), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    await leave(t);
  });

  testWidgets('"Set off" carries the time it was tapped', (t) async {
    await show(t, off: false);
    await t.tap(find.text('Set off'));
    await t.pump(const Duration(milliseconds: 300));
    final at = (van as _MaybeFull).done.whereType<SetOff>().single.at!;
    expect(DateTime.now().difference(at).inSeconds, lessThan(20));
    await leave(t);
  });

  testWidgets('a camera that is closed without a photo delivers nothing', (t) async {
    await show(t, photo: (_) async => null);
    await t.tap(find.text('Photograph the door'));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Can you see the order?'), findsNothing);
    expect(find.text('Photograph the door'), findsOneWidget);
    expect(van.waiting.where((k) => k.act is Deliver), isEmpty);
    await leave(t);
  });

  testWidgets('without a camera or a place it says why, and the driver can try again', (t) async {
    var tries = 0;
    await show(
      t,
      noPlace: 'Location is off.',
      photo: (_) async => tries++ == 0 ? throw const NoCamera('The camera is not allowed.') : jpeg(),
    );
    expect(find.text('Location is off.'), findsOneWidget);
    await t.tap(find.text('Photograph the door'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('The camera is not allowed.'), findsOneWidget);
    await t.tap(find.text('Photograph the door'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Can you see the order?'), findsOneWidget);
    expect(tries, 2);
    await leave(t);
  });
}
