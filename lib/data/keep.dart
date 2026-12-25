import 'package:sembast/sembast.dart';

import '../domain/act.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';

/// An act on its way to the shop.
class Kept {
  Kept(this.act, {this.refused, this.key});
  final DriverAct act;
  Refusal? refused;
  int? key; // its place in the line
}

/// The driver's memory on the phone. What is written here survives closing the
/// app, an empty battery and a day without signal.
class Keep {
  Keep._(this._db);
  static Future<Keep> open(DatabaseFactory files, String path) async => Keep._(await files.openDatabase(path));

  final Database _db;
  final _acts = intMapStoreFactory.store('acts');
  final _round = stringMapStoreFactory.store('round');

  Future<List<Kept>> acts() async => [
    for (final r in await _acts.find(_db, finder: Finder(sortOrders: [SortOrder(Field.key)])))
      Kept(
        DriverAct.of(r['id']! as String, r['kind']! as String, (r['body']! as Map).cast<String, Object?>()),
        refused: Refusal.of(r['refused']),
        key: r.key,
      ),
  ];

  /// Done only when it is on the disk.
  Future<void> add(Kept k) async =>
      k.key = await _acts.add(_db, {'id': k.act.id, 'kind': k.act.kind, 'body': k.act.body});

  Future<void> refuse(Kept k, Refusal why) => _acts.record(k.key!).update(_db, {'refused': why.code});

  Future<Load?> load() async {
    final j = await _round.record('load').get(_db);
    return j == null ? null : Load.of(j.cast<String, Object?>());
  }

  Future<void> saveLoad(Load l) => _round.record('load').put(_db, l.toJson());

  /// The shop said yes to [k]: its act goes and its result stays, both or neither.
  Future<void> settle(Kept k, Load? after) => _db.transaction((t) async {
    await _acts.record(k.key!).delete(t);
    if (after != null) await _round.record('load').put(t, after.toJson());
  });

  Future<void> close() => _db.close();
}
