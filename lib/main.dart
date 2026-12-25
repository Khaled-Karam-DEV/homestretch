import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data/demo_depot.dart';
import 'data/depot.dart';
import 'map/town.dart';
import 'ui/look.dart';
import 'ui/start_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Overpass'], await rootBundle.loadString('assets/fonts/OFL.txt'));
  });
  final town = Town.parse(await rootBundle.loadString('assets/map/town.json'));
  runApp(Homestretch(town: town, depot: DemoDepot()));
}

class Homestretch extends StatelessWidget {
  const Homestretch({required this.town, required this.depot, super.key});
  final Town town;
  final Depot depot;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Homestretch',
    debugShowCheckedModeBanner: false,
    theme: homestretchTheme,
    home: StartPage(town: town, depot: depot),
  );
}
