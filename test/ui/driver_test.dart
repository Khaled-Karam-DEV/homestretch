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

/// The driver's screen when something says no: the shop, the camera, the GPS.
void main() {
  final paths = TownPaths(kinsale);
  late Van van;
  late Line line;
  late String order;

  var codes = 0;
  Future<void> show(WidgetTester t, {TakePhoto? photo, String? noPlace}) async {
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
      van = Van(line, await Keep.open(newDatabaseFactoryMemory(), 'van.db'));
      await van.open();
      await van.act(SetOff(van.load!.round!.id));
    });
    await t.pumpWidget(
      MaterialApp(
        theme: homestretchTheme,
        home: Scaffold(
          body: DriverView(
            town: kinsale,
            paths: paths,
            van: van,
            fix: ValueNotifier<Fix?>(null),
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
