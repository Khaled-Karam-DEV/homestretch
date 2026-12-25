import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/data/supabase_depot.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/ui/look.dart';
import 'package:homestretch/ui/real_pages.dart';
import 'package:homestretch/ui/street_painter.dart';
import 'package:homestretch/ui/town_map.dart';

import '../town.dart';

/// A server that says what the test wrote down for it, one answer after the other.
class Said implements Wire {
  Said(this.answers);
  final List<(String, Json?)> answers; // null: the answer got lost
  @override
  Future<void> signIn() async {}
  @override
  Future<Json> map(String name, [Map<String, Object?>? params, Duration limit = Duration.zero]) async {
    final (asked, said) = answers.removeAt(0);
    expect(name, asked);
    return said ?? (throw const Unreachable());
  }

  @override
  Future<String?> role() async => (await map('whoami'))['role'] as String?;
  @override
  Object? noSuchMethod(Invocation i) => throw UnimplementedError('${i.memberName}');
}

void main() {
  final paths = TownPaths(kinsale);
  String? went;
  setUp(() => went = null);

  Future<void> show(WidgetTester t, Widget w, {double text = 1, Size size = const Size(393, 1400)}) async {
    t.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await t.pumpWidget(MaterialApp(theme: homestretchTheme, home: w));
    await t.pump(const Duration(milliseconds: 50));
  }

  Future<void> press(WidgetTester t, String words) async {
    await t.ensureVisible(find.text(words));
    await t.tap(find.text(words));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  Widget code(List<(String, Json?)> said) => CodePage(wire: Said(said), onIn: (r) => went = r);
  Widget shop(List<(String, Json?)> said) =>
      OpenShopPage(town: kinsale, paths: paths, wire: Said(said), onIn: (r) => went = r);

  testWidgets('a code lets the phone in; a wrong one says what to do', (t) async {
    await show(
      t,
      code([
        ('use_code', {'no': 'bad_code'}),
        ('use_code', {'ok': true, 'role': 'driver'}),
      ]),
    );
    await press(t, 'Go in');
    expect(find.text('Write the code the shop gave you.'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'abc');
    await press(t, 'Go in');
    expect(find.text('That code does not work. Ask for a new one.'), findsOneWidget);
    await press(t, 'Go in');
    expect(went, 'driver');
  });

  testWidgets('the first code says that everyone else is out', (t) async {
    await show(
      t,
      code([
        ('use_code', {'ok': true, 'role': 'owner', 'alone': true}),
      ]),
    );
    await t.enterText(find.byType(TextField), 'abc');
    await press(t, 'Go in');
    expect(find.textContaining('Every other phone that had the shop open is out'), findsOneWidget);
    expect(went, isNull);
    await press(t, 'Go to the shop');
    expect(went, 'owner');
  });

  testWidgets('a code whose yes got lost lets the phone in the second time', (t) async {
    await show(
      t,
      code([
        ('use_code', null),
        ('use_code', {'no': 'already_in'}),
        ('whoami', {'ok': true, 'role': 'driver'}),
      ]),
    );
    await t.enterText(find.byType(TextField), 'abc');
    await press(t, 'Go in');
    expect(find.textContaining('No answer'), findsOneWidget);
    expect(went, isNull);
    await press(t, 'Go in');
    expect(went, 'driver');
  });

  Future<void> fill(WidgetTester t) async {
    await t.enterText(find.widgetWithText(TextField, 'Name of the shop'), 'Nettle & Pike');
    await t.enterText(find.widgetWithText(TextField, 'Your name'), 'Maeve');
    await t.enterText(find.widgetWithText(TextField, 'Street of the shop'), 'Pearse Street');
    await t.pump();
  }

  testWidgets('a shop needs a place, and shows its code once it is open', (t) async {
    await show(
      t,
      shop([
        ('open_shop', {'ok': true, 'code': 'ABCDEFGHJKMNPQRSTUVW'}),
        ('first_code', {'ok': true}),
      ]),
    );
    await press(t, 'Open the shop');
    expect(find.textContaining('A shop needs its name'), findsOneWidget);
    await fill(t);
    expect(t.widget<TownMap>(find.byType(TownMap)).pins, hasLength(1));
    await press(t, 'Open the shop');
    expect(find.text('Your shop is open'), findsOneWidget);
    await press(t, 'I wrote it down');
    expect(went, 'owner');
  });

  testWidgets('a shop whose yes got lost still gives its owner a code', (t) async {
    await show(
      t,
      shop([
        ('open_shop', null),
        ('open_shop', {'ok': true, 'code': 'ABCDEFGHJKMNPQRSTUVW'}),
      ]),
    );
    await fill(t);
    await press(t, 'Open the shop');
    expect(find.textContaining('No answer'), findsOneWidget);
    await press(t, 'Open the shop');
    expect(find.text('Your shop is open'), findsOneWidget);
  });

  testWidgets('both pages fit a small phone with the largest text', (t) async {
    await show(t, code([]), text: 2, size: const Size(320, 568));
    expect(t.takeException(), isNull);
    await show(t, shop([]), text: 2, size: const Size(320, 568));
    expect(t.takeException(), isNull);
  });
}
