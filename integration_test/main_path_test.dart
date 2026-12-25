import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/main.dart' as app;
import 'package:integration_test/integration_test.dart';

/// The whole app, in a real browser or on a real phone: from the first screen
/// to a door that is proven, with the signal lost on the way.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the main path', (t) async {
    /// The street never stands still, so this waits for words, not for silence.
    Future<void> until(Finder f, {int seconds = 20}) async {
      final end = DateTime.now().add(Duration(seconds: seconds));
      while (f.evaluate().isEmpty) {
        if (DateTime.now().isAfter(end)) fail('never came: $f');
        await t.pump(const Duration(milliseconds: 50));
      }
      await t.pump(const Duration(milliseconds: 500));
    }

    Future<void> tap(Finder f) async {
      await until(f);
      await t.tap(f.first);
      await t.pump(const Duration(milliseconds: 100));
    }

    await app.main();
    await tap(find.text('See a shop’s morning'));
    await tap(find.text('Set off'));
    await until(find.text('Aoife Lynch'));
    expect(find.text('© OpenStreetMap contributors'), findsWidgets);

    await tap(find.text('Cut the signal'));
    await tap(find.text('Photograph the door'));
    await until(find.byType(Image));
    await tap(find.text('Deliver, €23.40 taken'));
    await until(find.text('No signal. 1 saved on this phone.'));
    await until(find.text('Marek Nowak'));

    await tap(find.text('Signal back'));
    final customer = find.text('1 door', skipOffstage: false);
    await until(customer);
    if (find.text('Shop').evaluate().isNotEmpty) await tap(find.text('Shop'));
    await t.scrollUntilVisible(find.text('€23.40 in cash'), 150, scrollable: find.byType(Scrollable).first);
    expect(find.text('€23.40 in cash'), findsOneWidget);
  });

  // Only a browser hands the focus back to its own page at the end of a view.
  testWidgets('Tab goes through the three views and comes out again', (t) async {
    await app.main();
    for (var i = 0; i < 40 && find.text('See a shop’s morning').evaluate().isEmpty; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.tap(find.text('See a shop’s morning'));
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    if (find.text('Shop').evaluate().isEmpty) fail('the demo did not open');
    int? view() {
      final at = FocusManager.instance.primaryFocus?.context;
      for (var i = 0; i < 3 && at != null; i++) {
        final pane = find.byKey(ValueKey(i)).evaluate().firstOrNull;
        var inside = false;
        at.visitAncestorElements((e) => !(inside = e == pane));
        if (inside) return i;
      }
      return at == null ? null : -1;
    }

    final seen = <int?>[];
    for (var i = 0; i < 90; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump(const Duration(milliseconds: 20));
      seen.add(view());
    }
    expect(seen, containsAll([0, 1, 2]), reason: '$seen');
    expect(seen.skip(seen.lastIndexOf(2)), contains(-1), reason: 'back on the strip: $seen');
  }, skip: !kIsWeb);
}
