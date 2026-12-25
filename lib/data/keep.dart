import 'package:sembast/sembast.dart';

import '../domain/act.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';

/// An act on its way to the shop.
class Kept {
  Kept(this.act, {required this.by, this.refused, this.key});
  final DriverAct act;
  final String by; // the driver who did it
  Refusal? refused;
  int? key; // its place in the line
}

/// Looks at the file itself.
abstract interface class Disk {
  Future<void> mend();
  Future<bool> holds(String id);
}

/// Nothing was written down: the phone is full, or does not let the app write.
class NotKept implements Exception {
  const NotKept();
}

/// The driver's memory on the phone. What is written here survives closing the
/// app, an empty battery and a day without signal.
class Keep {
  Keep._(this._db, this._disk);

  /// The round belongs to [user] and is forgotten when somebody else signs in.
  /// Acts are never forgotten: they wait for the driver who did them.
  static Future<Keep> open(DatabaseFactory files, String path, {Disk? disk, String user = ''}) async {
    await disk?.mend();
    final keep = Keep._(await files.openDatabase(path), disk);
    final who = keep._round.record('who');
    if (user.isNotEmpty && (await who.get(keep._db))?['user'] != user) {
      await keep.forgetLoad();
      await who.put(keep._db, {'user': user});
    }
    return keep;
  }

  final Database _db;
  final Disk? _disk;
  final _acts = intMapStoreFactory.store('acts');
  final _round = stringMapStoreFactory.store('round');

  Future<List<Kept>> acts() async => [
    for (final r in await _acts.find(_db, finder: Finder(sortOrders: [SortOrder(Field.key)])))
      Kept(
        DriverAct.of(r['id']! as String, r['kind']! as String, (r['body']! as Map).cast<String, Object?>()),
        by: r['by']! as String,
        refused: Refusal.of(r['refused']),
        key: r.key,
      ),
  ];

  /// Done only when it is on the disk. Otherwise [NotKept], and nothing is remembered.
  Future<void> add(Kept k) async {
    await _disk?.mend();
    final key = await _acts.add(_db, {'id': k.act.id, 'kind': k.act.kind, 'body': k.act.body, 'by': k.by});
    if (_disk != null && !await _disk.holds(k.act.id)) {
      await _acts.record(key).delete(_db);
      throw const NotKept();
    }
    k.key = key;
  }

  Future<void> refuse(Kept k, Refusal why) => _acts.record(k.key!).update(_db, {'refused': why.code});

  Future<Load?> load() async {
    final j = await _round.record('load').get(_db);
    return j == null ? null : Load.of(j.cast<String, Object?>());
  }

  Future<void> forgetLoad() => _round.record('load').delete(_db);

  Future<void> saveLoad(Load l) => _round.record('load').put(_db, l.toJson());

  /// The shop said yes to [k]: its act goes and its result stays, both or neither.
  Future<void> settle(Kept k, Load? after) => _db.transaction((t) async {
    await _acts.record(k.key!).delete(t);
    if (after != null) await _round.record('load').put(t, after.toJson());
  });

  Future<void> close() => _db.close();
}
