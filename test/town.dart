import 'dart:io';

import 'package:homestretch/map/town.dart';

/// The real map file, read once for all tests in a file.
final kinsale = Town.parse(File('assets/map/town.json').readAsStringSync());
