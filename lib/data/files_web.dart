import 'package:sembast_web/sembast_web.dart';

import 'keep.dart';

final DatabaseFactory files = databaseFactoryWeb;
Future<String> place(String name) async => name;

/// The browser's own database says no by itself when it is full.
Disk? diskAt(String path) => null;
