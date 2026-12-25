import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'data/depot.dart';
import 'data/phone.dart';
import 'data/supabase_depot.dart';
import 'map/town.dart';
import 'ui/demo_page.dart';
import 'ui/look.dart';
import 'ui/real_pages.dart';
import 'ui/shop_view.dart';
import 'ui/start_page.dart';
import 'ui/street_painter.dart';

const _url = String.fromEnvironment('SUPABASE_URL'), _key = String.fromEnvironment('SUPABASE_KEY');

/// Where the web version lives. Customers' links start with it.
const _page = String.fromEnvironment('PAGE_URL');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Overpass'], await rootBundle.loadString('assets/fonts/OFL.txt'));
    yield const LicenseEntryWithLineBreaks(
      ['The map'],
      'Map data © OpenStreetMap contributors, under the Open Database Licence 1.0.\n\n'
      'https://www.openstreetmap.org/copyright\n\nhttps://opendatacommons.org/licenses/odbl/1-0/',
    );
  });
  final town = Town.parse(await rootBundle.loadString('assets/map/town.json'));
  Wire? wire;
  String? trouble, role;
  if (_url.isEmpty != _key.isEmpty) {
    trouble = 'This copy was built with half of its server’s address, so only the demo works.';
  } else if (_url.isNotEmpty) {
    try {
      await Supabase.initialize(
        url: _url,
        publishableKey: _key,
        authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
        debug: false,
      );
      wire = Wire(Supabase.instance.client);
      role = await Me.role(wire.client.auth.currentUser?.id);
    } on Object {
      trouble = 'The shop’s server is not set up right, so only the demo works.';
    }
  }
  runApp(Homestretch(town: town, wire: wire, trouble: trouble, role: role));
}

/// The order in a customer's link: the page `/t/0123…`, behind the `#` in the address.
String? tokenIn(String? page) => RegExp(r'^/t/([0-9a-f]{32})$').firstMatch(page ?? '')?[1];

class Homestretch extends StatefulWidget {
  const Homestretch({required this.town, this.wire, this.trouble, this.role, super.key});
  final Town town;
  final Wire? wire;
  final String? trouble, role;
  @override
  State<Homestretch> createState() => _HomestretchState();
}

class _HomestretchState extends State<Homestretch> {
  late final _paths = TownPaths(widget.town);
  final _nav = GlobalKey<NavigatorState>();
  late String? _role = widget.role;
  int _entries = 0; // a new code starts the page anew

  @override
  void initState() {
    super.initState();
    if (widget.wire != null && _role == null) unawaited(_askRole());
  }

  /// An account is there, but this phone forgot whose it is.
  Future<void> _askRole() async {
    if (widget.wire!.client.auth.currentSession == null) return;
    try {
      final j = await widget.wire!.map('whoami');
      if (j['role'] case final String role) await _in(role);
    } on Unreachable {
      // The start page stays. A code or the next start finds out.
    }
  }

  Future<void> _in(String role) async {
    final user = widget.wire!.client.auth.currentUser?.id;
    if (user != null) await Me.remember(user, role);
    if (!mounted) return;
    setState(() {
      _role = role;
      _entries++;
    });
    _nav.currentState?.popUntil((r) => r.isFirst);
  }

  void _go(Widget page) => unawaited(_nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => page)));

  void _code() => _go(CodePage(wire: widget.wire!, onIn: _in));

  /// The page for an address. The route keeps the address as its name, so the
  /// browser keeps it too, and a reload finds the same order again. A new link
  /// in the same tab comes through here as well.
  Route<void> _open(RouteSettings to) {
    final token = tokenIn(to.name), wire = widget.wire;
    return MaterialPageRoute(
      settings: to,
      builder: (_) => token != null && wire != null
          ? LinkPage(town: widget.town, paths: _paths, wire: wire, token: token)
          : _home(link: token != null),
    );
  }

  Widget _home({bool link = false}) {
    final wire = widget.wire, town = widget.town;
    if (wire != null && _role == 'owner') {
      final page = _page.isNotEmpty ? _page : (kIsWeb ? Uri.base.removeFragment().toString() : '');
      return Scaffold(
        body: SafeArea(
          child: ShopView(
            key: ValueKey(_entries),
            town: town,
            paths: _paths,
            depot: SupabaseShop(wire, page),
            onCode: _code,
          ),
        ),
      );
    }
    if (wire != null && _role == 'driver') {
      return DriverPage(key: ValueKey(_entries), town: town, paths: _paths, wire: wire, onCode: _code);
    }
    return StartPage(
      town: town,
      paths: _paths,
      trouble: link ? 'This copy of the app is not connected to a shop, so the link can’t open.' : widget.trouble,
      onDemo: () => _go(DemoPage(town: town, paths: _paths)),
      onShop: wire == null ? null : () => _go(OpenShopPage(town: town, paths: _paths, wire: wire, onIn: _in)),
      onCode: wire == null ? null : _code,
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Homestretch',
    debugShowCheckedModeBanner: false,
    theme: homestretchTheme,
    navigatorKey: _nav,
    onGenerateRoute: _open,
    onGenerateInitialRoutes: (page) => [_open(RouteSettings(name: page))],
    // Android would lay a grey band over the top of the page.
    builder: (context, page) => AnnotatedRegion(value: barOn(dark: false), child: page!),
  );
}
