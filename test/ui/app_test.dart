import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/main.dart';
import 'package:homestretch/ui/demo_page.dart';
import 'package:homestretch/ui/driver_view.dart';
import 'package:homestretch/ui/look.dart';
import 'package:homestretch/ui/new_order.dart';
import 'package:homestretch/ui/parts.dart';
import 'package:homestretch/ui/street_painter.dart';

import '../rules/world.dart';
import '../town.dart';

void main() {
  final paths = TownPaths(kinsale);

  Future<void> show(WidgetTester t, Widget w, {Size size = const Size(393, 852), double text = 1}) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await t.pumpWidget(MaterialApp(theme: homestretchTheme, home: w));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> pass(WidgetTester t, int seconds) async {
    for (var i = 0; i < seconds * 12; i++) {
      await t.pump(const Duration(milliseconds: 85));
    }
  }

  /// Closes the page, and lets the last write to the phone end.
  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 5));
    }
  }

  Widget demo() => DemoPage(town: kinsale, paths: paths, draw: (_) async => jpeg());
  Finder pane(int i) => find.byKey(ValueKey(i), skipOffstage: false);
  Finder within(int i, String s) =>
      find.descendant(of: pane(i), matching: find.text(s, skipOffstage: false), skipOffstage: false);

  testWidgets('the start page leads into the demo with one tap', (t) async {
    await show(t, const SizedBox());
    await t.pumpWidget(Homestretch(town: kinsale));
    await t.pump();
    expect(find.text('Homestretch'), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    expect(find.text('Open your shop'), findsNothing, reason: 'there is no server in this copy');
  });

  testWidgets('the main path: set off, photograph, deliver, and the other two see it', (t) async {
    await show(t, demo());
    expect(find.text('8 doors'), findsOneWidget);
    await t.tap(find.text('Set off'));
    await pass(t, 3);
    expect(find.text('Aoife Lynch'), findsWidgets);
    await t.tap(find.text('Photograph the door'));
    await pass(t, 1);
    expect(find.text('Can you see the order?'), findsOneWidget);
    // Twice, as fast as a thumb can.
    await t.tap(find.text('Deliver, €23.40 taken'));
    await t.tap(find.text('Deliver, €23.40 taken'), warnIfMissed: false);
    await pass(t, 2);
    expect(find.text('Marek Nowak'), findsWidgets);
    expect(within(2, '1 door'), findsOneWidget);
    await t.tap(find.text('Shop'));
    await pass(t, 1);
    await t.scrollUntilVisible(
      find.text('€23.40 in cash'),
      200,
      scrollable: find.descendant(of: pane(0), matching: find.byType(Scrollable)).first,
    );
    expect(within(0, '€23.40 in cash'), findsOneWidget);
    await leave(t);
  });

  testWidgets('without signal the driver sees how much is saved, and the shop is not told', (t) async {
    await show(t, demo());
    await t.tap(find.text('Set off'));
    await pass(t, 2);
    await t.tap(find.text('Cut the signal'));
    await t.tap(find.text('Photograph the door'));
    await pass(t, 1);
    await t.tap(find.textContaining('Deliver,'));
    await pass(t, 2);
    expect(find.text('No signal. 1 saved on this phone.'), findsOneWidget);
    expect(within(2, '2 doors'), findsOneWidget);
    await t.tap(find.text('Signal back'));
    await pass(t, 1);
    expect(find.textContaining('No signal'), findsNothing);
    expect(within(2, '1 door'), findsOneWidget);
    await leave(t);
  });

  testWidgets('an order goes back with a reason, and lies on the shelf again', (t) async {
    await show(t, demo());
    await t.tap(find.text('Set off'));
    await pass(t, 2);
    await t.tap(find.text('It can’t be delivered'));
    await pass(t, 1);
    await t.tap(find.text('Nobody home'));
    await pass(t, 2);
    await t.tap(find.text('Shop'));
    await pass(t, 1);
    expect(within(0, 'Not delivered: nobody home'), findsOneWidget);
    await leave(t);
  });

  for (final (size, text) in const [
    (Size(320, 640), 1.0),
    (Size(320, 640), 2.0),
    (Size(393, 852), 1.0),
    (Size(768, 1024), 1.3),
    (Size(844, 390), 1.0),
    (Size(1440, 860), 1.0),
  ]) {
    testWidgets('nothing is cut off at ${size.width.round()} wide with text at $text', (t) async {
      await show(t, demo(), size: size, text: text);
      if (size.width < 1100) {
        for (final tab in ['Shop', 'Customer', 'Driver']) {
          await t.tap(find.text(tab).first);
          await pass(t, 1);
        }
      }
      await t.ensureVisible(find.text('Set off'));
      await t.tap(find.text('Set off'));
      await pass(t, 3);
      await t.ensureVisible(find.text('Photograph the door'));
      await t.tap(find.text('Photograph the door'));
      await pass(t, 1);
      expect(t.takeException(), isNull);
      await leave(t);
    });
  }

  testWidgets('very long words fit', (t) async {
    final long = Order(
      id: 'x',
      number: 9999,
      customer: 'Wilhelmina-Alexandrina ' * 2,
      street: 'Lower Catholic Walk Upper Terrace', //
      items: 'Potatoes ' * 22,
      place: shopHome,
      note: 'Behind the house ' * 8,
      cash: 500000,
    );
    await show(
      t,
      PhotoCheck(order: long, photo: jpeg()),
      size: const Size(320, 568),
      text: 2,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('Back does not throw a half-written order away without a question', (t) async {
    await show(t, demo());
    await t.tap(find.text('Shop'));
    await pass(t, 1);
    Future<void> press(Finder f) async {
      await t.tap(f);
      await pass(t, 1);
    }

    await press(find.text('Add an order'));
    await press(find.byTooltip('Back').last);
    expect(find.text('New order'), findsNothing, reason: 'nothing was written, so nothing is asked');

    await press(find.text('Add an order'));
    await t.enterText(find.widgetWithText(TextFormField, 'Customer'), 'Mary');
    await t.pump();
    await press(find.byTooltip('Back').last);
    await press(find.text('Keep writing'));
    expect(find.text('Mary'), findsOneWidget);
    await press(find.byTooltip('Back').last);
    await press(find.text('Leave it'));
    expect(find.text('New order'), findsNothing);
    await leave(t);
  });

  testWidgets('Back reaches the view in front, not the ones behind it', (t) async {
    await show(t, demo());
    await t.tap(find.text('Shop'));
    await pass(t, 1);
    await t.tap(find.text('Add an order'));
    await pass(t, 1);
    await t.enterText(find.widgetWithText(TextFormField, 'Customer'), 'Mary');
    await t.pump();
    await t.tap(find.text('Driver'));
    await pass(t, 1);
    await t.tap(find.text('Set off'));
    await pass(t, 2);
    await t.tap(find.text('It can’t be delivered'));
    await pass(t, 1);
    await t.binding.handlePopRoute();
    await pass(t, 1);
    expect(find.text('Why does it go back?'), findsNothing);
    expect(find.text('Leave this order?', skipOffstage: false), findsNothing);
    await leave(t);
  });

  testWidgets('Tab goes through all three views and out again', (t) async {
    await show(t, demo(), size: const Size(1440, 900));
    bool onStrip() {
      final c = FocusManager.instance.primaryFocus?.context;
      return c != null &&
          c.findAncestorWidgetOfExactType<Navigator>() != null &&
          c.findAncestorWidgetOfExactType<IndexedStack>() == null &&
          c.findAncestorWidgetOfExactType<NavigatorPopHandler>() == null;
    }

    final seen = <bool>[];
    for (var i = 0; i < 90; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      seen.add(onStrip());
    }
    // On the strip, into the views, and on the strip once more.
    expect(seen.indexOf(true), isNonNegative);
    expect(seen.lastIndexOf(true), greaterThan(seen.indexOf(false, seen.indexOf(true))));
    await leave(t);
  });

  testWidgets('a button that is working takes no second tap', (t) async {
    var n = 0;
    await show(
      t,
      Scaffold(
        body: WorkButton('Go', () async {
          n++;
          await Future<void>.delayed(const Duration(seconds: 1));
        }),
      ),
    );
    await t.tap(find.text('Go'));
    await t.tap(find.text('Go'));
    await t.pump();
    await t.tap(find.text('Go'));
    await t.pump(const Duration(seconds: 2));
    expect(n, 1);
  });

  test('money as people write it', () {
    for (final (s, c) in const [
      ('', 0),
      ('12', 1200),
      ('12.5', 1250),
      ('€ 12,50', 1250),
      ('0.05', 5),
      ('5000', 500000),
    ]) {
      expect(centsOf(s), c, reason: s);
    }
    for (final s in ['1.234', '-3', 'ten', '1,2,3', '1e3']) {
      expect(centsOf(s), isNull, reason: s);
    }
    expect([euros(2340), euros(5), euros(500000)], ['€23.40', '€0.05', '€5000.00']);
  });

  test('a customer’s link is read, and nothing that only looks like one', () {
    const t = '0123456789abcdef0123456789abcdef';
    expect(tokenIn('/t/$t'), t);
    expect([tokenIn('/t/${t}0'), tokenIn('/'), tokenIn(null)], everyElement(isNull));
  });
}
