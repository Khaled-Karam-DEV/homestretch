import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:homestretch/data/depot.dart';
import 'package:homestretch/data/supabase_depot.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/main.dart';
import 'package:homestretch/ui/real_pages.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../town.dart';

class _Channel extends Fake implements RealtimeChannel {
  @override
  RealtimeChannel onBroadcast({required String event, required void Function(Map<String, dynamic>) callback}) => this;
  @override
  RealtimeChannel subscribe([void Function(RealtimeSubscribeStatus, Object?)? callback, Duration? timeout]) => this;
}

class _Auth extends Fake implements GoTrueClient {
  @override
  Session? get currentSession => null;
  @override
  User? get currentUser => null;
}

class _Client extends Fake implements SupabaseClient {
  @override
  GoTrueClient get auth => _Auth();
  @override
  RealtimeChannel channel(String name, {RealtimeChannelConfig opts = const RealtimeChannelConfig()}) => _Channel();
  @override
  Future<String> removeChannel(RealtimeChannel channel) async => '';
}

class _Links extends Wire {
  _Links() : super(_Client());
  final asked = <Object?>[];
  @override
  Future<Json> map(String name, [Map<String, Object?>? params, Duration limit = Duration.zero]) async {
    asked.add(params?['link']);
    throw const Unreachable();
  }
}

/// A customer's link stays in the address, or a reload would lose the order.
void main() {
  const one = '0123456789abcdef0123456789abcdef', two = 'fedcba9876543210fedcba9876543210';

  testWidgets('a link opens its order, keeps its address, and gives way to the next link', (t) async {
    final wire = _Links(), addresses = <String>[];
    t.platformDispatcher.defaultRouteNameTestValue = '/t/$one';
    addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.navigation, (c) async {
      if (c.method == 'routeInformationUpdated') addresses.add('${(c.arguments as Map)['uri']}');
      return null;
    });
    await t.pumpWidget(Homestretch(town: kinsale, wire: wire));
    await t.pump();
    expect(find.byType(LinkPage), findsOneWidget);
    expect(wire.asked, [one]);
    expect(addresses.last, '/t/$one');

    // The browser says that the address changed under the app.
    await t.binding.handlePushRoute('/t/$two');
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(wire.asked, contains(two));
    expect(addresses.last, '/t/$two');
    expect(t.takeException(), isNull);
  });

  testWidgets('any other address is the start page', (t) async {
    t.platformDispatcher.defaultRouteNameTestValue = '/t/short';
    addTearDown(t.platformDispatcher.clearDefaultRouteNameTestValue);
    await t.pumpWidget(Homestretch(town: kinsale, wire: _Links()));
    await t.pump();
    expect(find.text('Open your shop'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('no part of the app is without its own font, or the web version asks Google for one', (t) async {
    final fonts = await rootBundle.loadString('FontManifest.json');
    expect(fonts, contains('"family":"Roboto"'));
  });
}
