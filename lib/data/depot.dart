import 'dart:typed_data';

import '../domain/act.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';

/// No answer: no signal, a busy server, a lost sign-in. It means "later", and
/// never "no". A no has a name, and is a [Refusal].
class Unreachable implements Exception {
  const Unreachable([this.why = '']);
  final String why;
  @override
  String toString() => 'Unreachable: $why';
}

/// This phone does not belong to the shop, or not any more.
class ShutOut implements Exception {
  const ShutOut();
}

/// The doors to the data, one for each person. The demo and Supabase stand
/// behind them, and no screen knows which one it is talking to.
/// [news] says that something changed. Whoever hears it asks again.
abstract interface class ShopDepot {
  Stream<void> get news;
  Future<Board> board();
  Future<Refusal?> act(Act a);
  Future<Uint8List?> photo(String order);

  /// A code for a new driver, or the refusal.
  Future<(String?, Refusal?)> invite(String name);

  /// A new code to open this shop on another phone. The old one stops working.
  Future<(String?, Refusal?)> newCode();

  /// What the customer opens. Null when this copy does not know its address on the web.
  String? link(Order o);
}

abstract interface class DriverDepot {
  Stream<void> get news;
  Future<Load> load();
  Future<Refusal?> act(DriverAct a);
  Future<void> report(Place p, DateTime at);
}

abstract interface class CustomerDepot {
  Stream<void> get news;
  Future<Tracking?> track();
  Future<Uint8List?> photo();
}

/// Where the phone is.
class Fix {
  const Fix(this.place, this.at);
  final Place place;
  final DateTime at;
}
