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

/// The server does not know this phone's sign-in any more. Also "later": what is
/// waiting stays, and goes once somebody signs in with a code.
class SignedOut extends Unreachable {
  const SignedOut() : super('signed out');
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

  /// Finished rounds that the board does not show any more, newest first, some at a time.
  /// [before] is when the last one seen ended.
  Future<Board> earlier([DateTime? before]);

  /// A code for a new driver, or the refusal. With [driver], a new phone for somebody who drives already.
  Future<(String?, Refusal?)> invite(String name, {String? driver});

  /// A new code to open this shop on another phone. The old one stops working, and
  /// the other phones that opened the shop are out.
  Future<(String?, Refusal?)> newCode();

  /// The shop's first code, as a new one. With [paper], what the owner wrote down: if it
  /// is the right one, it is not shown again.
  Future<(String?, Refusal?)> firstCode({String? paper});

  /// What the customer opens. Null when this copy does not know its address on the web.
  String? link(Order o);
}

abstract interface class DriverDepot {
  Stream<void> get news;
  Future<Load> load();
  Future<Refusal?> act(DriverAct a);
  Future<void> report(Place p);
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
