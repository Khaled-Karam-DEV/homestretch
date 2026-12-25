import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'order.dart';

final _random = Random.secure();

/// A random id (uuid, version 4). The phone makes it, so a repeat is known as one.
String newId([Random? r]) {
  final b = [for (var i = 0; i < 16; i++) (r ?? _random).nextInt(256)];
  b[6] = b[6] & 15 | 64;
  b[8] = b[8] & 63 | 128;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Something a person wants to change. Sending the same one twice does it once.
sealed class Act {
  Act(String? id) : id = id ?? newId();
  final String id;
  String get kind;
  String get about;
  Json get body;
}

class AddOrder extends Act {
  AddOrder({
    required this.customer,
    required this.street,
    required this.items,
    required this.place,
    this.note = '',
    this.cash = 0,
    String? order,
    String? id,
  }) : order = order ?? newId(),
       super(id);
  final String order, customer, street, items, note;
  final Place place;
  final int cash;
  @override
  String get kind => 'add';
  @override
  String get about => order;
  @override
  Json get body => {
    'order': order,
    'customer': customer,
    'street': street,
    'items': items,
    'note': note,
    'lat': place.lat,
    'lng': place.lng,
    'cash': cash,
  };
}

class CancelOrder extends Act {
  CancelOrder(this.order, {String? id}) : super(id);
  final String order;
  @override
  String get kind => 'cancel';
  @override
  String get about => order;
  @override
  Json get body => {'order': order};
}

class HandOut extends Act {
  HandOut(this.order, this.driver, {String? id}) : super(id);
  final String order, driver;
  @override
  String get kind => 'hand_out';
  @override
  String get about => order;
  @override
  Json get body => {'order': order, 'driver': driver};
}

class TakeBack extends Act {
  TakeBack(this.order, {String? id}) : super(id);
  final String order;
  @override
  String get kind => 'take_back';
  @override
  String get about => order;
  @override
  Json get body => {'order': order};
}

class Arrange extends Act {
  Arrange(this.round, this.orders, {String? id}) : super(id);
  final String round;
  final List<String> orders;
  @override
  String get kind => 'arrange';
  @override
  String get about => round;
  @override
  Json get body => {'round': round, 'orders': orders};
}

class LetGo extends Act {
  LetGo(this.driver, {String? id}) : super(id);
  final String driver;
  @override
  String get kind => 'let_go';
  @override
  String get about => driver;
  @override
  Json get body => {'driver': driver};
}

/// What a driver does. These wait on the phone when there is no signal.
sealed class DriverAct extends Act {
  DriverAct(super.id);

  static DriverAct of(String id, String kind, Json b) => switch (kind) {
    'set_off' => SetOff(b['round']! as String, at: b['at'] == null ? null : DateTime.parse(b['at']! as String), id: id),
    'deliver' => Deliver(
      b['order']! as String,
      photo: base64Decode(b['photo']! as String),
      takenAt: DateTime.parse(b['taken']! as String),
      place: b['lat'] == null ? null : Place.of(b),
      cash: b['cash']! as int,
      id: id,
    ),
    'bring_back' => BringBack(b['order']! as String, Reason.values.byName(b['reason']! as String), id: id),
    _ => throw FormatException('Not something a driver does: $kind'),
  };
}

class SetOff extends DriverAct {
  SetOff(this.round, {this.at, String? id}) : super(id);
  final String round;

  /// When the van left, by the phone's clock. Without it, the moment the act arrives.
  final DateTime? at;
  @override
  String get kind => 'set_off';
  @override
  String get about => round;
  @override
  Json get body => {'round': round, 'at': at?.toUtc().toIso8601String()};
}

class Deliver extends DriverAct {
  Deliver(this.order, {required this.photo, required this.takenAt, required this.cash, this.place, String? id})
    : super(id);
  final String order;
  final Uint8List photo;
  final DateTime takenAt;
  final int cash;
  final Place? place;
  @override
  String get kind => 'deliver';
  @override
  String get about => order;
  @override
  late final Json body = {
    'order': order,
    'photo': base64Encode(photo),
    'taken': takenAt.toUtc().toIso8601String(),
    'cash': cash,
    'lat': place?.lat,
    'lng': place?.lng,
  };
}

class BringBack extends DriverAct {
  BringBack(this.order, this.reason, {String? id}) : super(id);
  final String order;
  final Reason reason;
  @override
  String get kind => 'bring_back';
  @override
  String get about => order;
  @override
  Json get body => {'order': order, 'reason': reason.name};
}

/// The size and the marks of a real JPEG, the same as the database asks for.
bool usablePhoto(Uint8List p) =>
    p.length >= 1024 &&
    p.length <= 307200 &&
    p[0] == 0xff &&
    p[1] == 0xd8 &&
    p[2] == 0xff &&
    p[p.length - 2] == 0xff &&
    p.last == 0xd9;
