import 'dart:typed_data';

import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/ledger.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';

/// One shop, seen from outside. The cases run on the Dart rules and on the
/// real database, and neither knows which one it is.
abstract class World {
  Future<String> driver(String name);

  /// Null is yes.
  Future<Refusal?> act(String who, Act a);
  Future<Refusal?> report(String who, Place p, DateTime at);
  Future<Board> board();
  Future<Load> load(String who);
  Future<Tracking?> track(String token);
  Future<Uint8List?> trackPhoto(String token);
}

const boss = Ledger.owner;
const shopHome = Place(51.7040, -8.5230);

class LedgerWorld implements World {
  final ledger = Ledger(shopName: 'Nettle & Pike', home: shopHome, now: DateTime.now);

  @override
  Future<String> driver(String name) async {
    final d = Driver(newId(), name);
    ledger.addDriver(d);
    return d.id;
  }

  @override
  Future<Refusal?> act(String who, Act a) async => ledger.act(who, a);
  @override
  Future<Refusal?> report(String who, Place p, DateTime at) async => ledger.reportPlace(who, p, at);
  @override
  Future<Board> board() async => ledger.board();
  @override
  Future<Load> load(String who) async => ledger.load(who);
  @override
  Future<Tracking?> track(String token) async => ledger.track(token);
  @override
  Future<Uint8List?> trackPhoto(String token) async => ledger.trackPhoto(token);
}

/// The smallest thing both sides take for a photo.
Uint8List jpeg([int size = 1024]) => Uint8List(size)
  ..setAll(0, [0xff, 0xd8, 0xff])
  ..setAll(size - 2, [0xff, 0xd9]);

AddOrder anOrder({
  String customer = 'Oonagh Breen',
  int cash = 0,
  Place place = const Place(51.7053, -8.5210),
  String? order,
  String? id,
}) => AddOrder(
  customer: customer,
  street: 'Cork Street',
  items: 'Bread, milk, a lemon',
  note: 'Green door, ring twice',
  place: place,
  cash: cash,
  order: order,
  id: id,
);

Deliver aDelivery(String order, {int cash = 0, Uint8List? photo, DateTime? taken, Place? place, String? id}) =>
    Deliver(order, photo: photo ?? jpeg(), takenAt: taken ?? DateTime.now(), cash: cash, place: place, id: id);
