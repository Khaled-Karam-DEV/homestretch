/// What the three views show. Read from the database's answers, and made the
/// same way by the demo's [Ledger].
library;

enum OrderState { shelf, loaded, delivered, cancelled }

enum Reason {
  nobody('Nobody home', 'Nobody opened the door.'),
  refused('They didn’t want it', 'It was not taken at the door.'),
  address('Couldn’t find the door', 'The driver could not find your door.'),
  damaged('Something was damaged', 'Something was damaged on the way.');

  const Reason(this.words, this.toCustomer);

  /// For the shop and the driver, and for the customer it is about.
  final String words, toCustomer;
}

typedef Json = Map<String, Object?>;

DateTime? _time(Object? v) => v == null ? null : DateTime.parse(v as String).toLocal();
double _num(Object? v) => (v! as num).toDouble();
T? _name<T extends Enum>(List<T> all, Object? v) => all.where((e) => e.name == v).firstOrNull;
List<Json> _list(Object? v) => [for (final e in v! as List<Object?>) (e! as Map).cast<String, Object?>()];

class Place {
  const Place(this.lat, this.lng);
  factory Place.of(Json j) => Place(_num(j['lat']), _num(j['lng']));
  final double lat, lng;
}

class Order {
  const Order({
    required this.id,
    required this.number,
    required this.customer,
    required this.street,
    required this.items,
    required this.place,
    this.note = '',
    this.cash = 0,
    this.state = OrderState.shelf,
    this.returned,
    this.doneAt,
    this.token,
    this.round,
    this.position,
    this.takenAt,
    this.away,
  });

  factory Order.of(Json j) => Order(
    id: j['id']! as String,
    number: j['number']! as int,
    customer: j['customer']! as String,
    street: j['street']! as String,
    items: j['items']! as String,
    note: j['note']! as String,
    place: Place.of(j),
    cash: j['cash']! as int,
    state: OrderState.values.byName(j['state']! as String),
    returned: _name(Reason.values, j['returned']),
    doneAt: _time(j['done']),
    token: j['token'] as String?,
    round: j['round'] as String?,
    position: j['position'] as int?,
    takenAt: _time(j['taken']),
    away: j['away'] as int?,
  );

  final String id, customer, street, items, note;
  final int number;
  final Place place;
  final int cash; // cents still to collect
  final OrderState state;
  final Reason? returned;
  final DateTime? doneAt, takenAt;
  final String? token, round;
  final int? position;
  final int? away; // metres between the photo and the door

  Order copy({OrderState? state, Reason? returned, DateTime? doneAt, DateTime? takenAt}) => Order(
    id: id,
    number: number,
    customer: customer,
    street: street,
    items: items,
    place: place,
    note: note,
    cash: cash,
    state: state ?? this.state,
    returned: returned ?? this.returned,
    doneAt: doneAt ?? this.doneAt,
    token: token,
    round: round,
    position: position,
    takenAt: takenAt ?? this.takenAt,
    away: away,
  );

  Json toJson() => {
    'id': id, 'number': number, 'customer': customer, 'street': street, 'items': items, 'note': note, //
    'lat': place.lat, 'lng': place.lng, 'cash': cash, 'state': state.name, 'returned': returned?.name,
    'done': doneAt?.toUtc().toIso8601String(), 'token': token, 'round': round, 'position': position,
    'taken': takenAt?.toUtc().toIso8601String(), 'away': away,
  };
}

class VanPlace {
  const VanPlace(this.place, this.at, {this.exact = true});
  static VanPlace? of(Object? v) {
    if (v == null) return null;
    final j = (v as Map).cast<String, Object?>();
    return VanPlace(Place.of(j), _time(j['at'])!, exact: j['exact'] as bool? ?? true);
  }

  final Place place;
  final DateTime at;
  final bool exact;
}

class Round {
  const Round({
    required this.id,
    required this.driver,
    required this.name,
    this.setOffAt,
    this.finishedAt,
    this.takings = 0,
    this.van,
  });
  factory Round.of(Json j) => Round(
    id: j['id']! as String,
    driver: j['driver']! as String,
    name: j['name']! as String,
    setOffAt: _time(j['setOff']),
    finishedAt: _time(j['finished']),
    takings: j['takings']! as int,
    van: VanPlace.of(j['van']),
  );
  final String id, driver, name;
  final DateTime? setOffAt, finishedAt;
  final int takings; // cents
  final VanPlace? van;
  Round copy({DateTime? setOffAt, DateTime? finishedAt, int? takings}) => Round(
    id: id,
    driver: driver,
    name: name,
    setOffAt: setOffAt ?? this.setOffAt,
    finishedAt: finishedAt ?? this.finishedAt,
    takings: takings ?? this.takings,
    van: van,
  );
  bool get left => setOffAt != null;
  bool get over => finishedAt != null;

  Json toJson() => {
    'id': id, 'driver': driver, 'name': name, 'takings': takings, //
    'setOff': setOffAt?.toUtc().toIso8601String(), 'finished': finishedAt?.toUtc().toIso8601String(),
    'van': van == null ? null : {'lat': van!.place.lat, 'lng': van!.place.lng, 'at': van!.at.toUtc().toIso8601String()},
  };
}

class Shop {
  const Shop({required this.name, required this.home, required this.now, this.feed});
  factory Shop.of(Object? v) {
    final j = (v! as Map).cast<String, Object?>();
    return Shop(name: j['name']! as String, home: Place.of(j), now: _time(j['now'])!, feed: j['feed'] as String?);
  }
  final String name;
  final Place home;
  final DateTime now; // the server's clock
  final String? feed;

  Json toJson() => {'name': name, 'lat': home.lat, 'lng': home.lng, 'now': now.toUtc().toIso8601String(), 'feed': feed};
}

class Driver {
  const Driver(this.id, this.name);
  final String id, name;
}

/// The shop's day.
class Board {
  const Board({
    required this.shop,
    required this.drivers,
    required this.rounds,
    required this.orders,
    this.codeKept = true,
  });
  factory Board.of(Json j) => Board(
    shop: Shop.of(j['shop']),
    drivers: [for (final d in _list(j['drivers'])) Driver(d['id']! as String, d['name']! as String)],
    rounds: [for (final r in _list(j['rounds'])) Round.of(r)],
    orders: [for (final o in _list(j['orders'])) Order.of(o)],
    codeKept: j['code_kept'] != false,
  );

  /// False until the owner says that the shop's first code is on paper.
  final bool codeKept;
  final Shop shop;
  final List<Driver> drivers;
  final List<Round> rounds;
  final List<Order> orders;

  List<Order> stopsOf(Round r) => [
    for (final o in orders)
      if (o.round == r.id) o,
  ]..sort((a, b) => a.position!.compareTo(b.position!));
  Round? openRound(String driver) => rounds.where((r) => r.driver == driver && !r.over).firstOrNull;
}

/// The driver's own van.
class Load {
  const Load({required this.me, required this.shop, this.round, this.orders = const [], this.owed = 0});
  factory Load.of(Json j) => Load(
    me: j['me']! as String,
    shop: Shop.of(j['shop']),
    round: j['round'] == null ? null : Round.of((j['round']! as Map).cast<String, Object?>()),
    orders: [for (final o in _list(j['orders'])) Order.of(o)],
    owed: j['owed'] as int? ?? 0,
  );

  /// Cash of the round before, in cents, while the new one has not left.
  final int owed;
  final String me; // the driver, whatever phone they have
  final Shop shop;
  final Round? round;
  final List<Order> orders;
  Json toJson() => {
    'me': me,
    'shop': shop.toJson(),
    'round': round?.toJson(),
    'owed': owed,
    'orders': [for (final o in orders) o.toJson()],
  };
}

/// What a customer's link opens.
class Tracking {
  const Tracking({
    required this.shop,
    required this.number,
    required this.customer,
    required this.street,
    required this.items,
    required this.cash,
    required this.door,
    required this.state,
    this.returned,
    this.before,
    this.driver,
    this.takenAt,
    this.van,
  });
  factory Tracking.of(Json j) => Tracking(
    shop: Shop.of(j['shop']),
    number: j['number']! as int,
    customer: j['customer']! as String,
    street: j['street']! as String,
    items: j['items']! as String,
    cash: j['cash']! as int,
    door: Place.of(j),
    state: OrderState.values.byName(j['state']! as String),
    returned: _name(Reason.values, j['returned']),
    before: j['before'] as int?,
    driver: j['driver'] as String?,
    takenAt: _time(j['taken']),
    van: VanPlace.of(j['van']),
  );
  final Shop shop;
  final int number, cash;
  final String customer, street, items;
  final Place door;
  final OrderState state;
  final Reason? returned;
  final int? before; // doors before this one, once the van has left
  final String? driver;
  final DateTime? takenAt;
  final VanPlace? van;
}

String euros(int cents) => '€${cents ~/ 100}.${(cents % 100).toString().padLeft(2, '0')}';
String clock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// A day as people say it: "Friday 25 December".
String dayOf(DateTime t) =>
    '${const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][t.weekday - 1]} ${t.day} '
    '${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][t.month - 1]}';
