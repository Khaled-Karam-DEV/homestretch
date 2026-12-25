import 'depot.dart';

/// An invented shop that lives in memory.
class DemoDepot implements Depot {
  @override
  Future<String> shopName() async => 'Nettle & Pike';
}
