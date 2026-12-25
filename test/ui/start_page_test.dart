import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/demo_depot.dart';
import 'package:homestretch/main.dart';

import '../town.dart';

void main() {
  for (final (name, size, text) in [
    ('a phone', const Size(393, 852), 1.0),
    ('a tiny phone with huge text', const Size(320, 568), 2.0),
  ]) {
    testWidgets('it starts on $name', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      t.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearAllTestValues);
      await t.pumpWidget(Homestretch(town: kinsale, depot: DemoDepot()));
      await t.pump();
      expect(find.text('Nettle & Pike, Kinsale'), findsOneWidget);
      expect(find.text('Homestretch'), findsOneWidget);
      expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
