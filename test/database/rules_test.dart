@Tags(['database'])
library;

import 'package:test/test.dart';

import '../rules/cases.dart';
import 'postgres_world.dart';

void main() => rules(() async {
  final w = await PostgresWorld.open();
  addTearDown(w.close);
  return w;
});
