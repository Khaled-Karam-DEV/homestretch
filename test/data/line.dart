import 'dart:async';

import 'package:homestretch/data/depot.dart';
import 'package:homestretch/domain/act.dart';
import 'package:homestretch/domain/ledger.dart';
import 'package:homestretch/domain/order.dart';
import 'package:homestretch/domain/refusal.dart';

/// The shop's side, on a line that can be cut before or after the shop hears.
class Line implements DriverDepot {
  Line(this.ledger, this.who);
  final Ledger ledger;
  final String who;
  bool cut = false, loseAnswers = false;
  Completer<void>? hold;
  final heard = <String>[];
  final places = <Place>[];
  final _news = StreamController<void>.broadcast();

  @override
  Stream<void> get news => _news.stream;
  void tell() => _news.add(null);

  @override
  Future<Load> load() async {
    if (cut) throw const Unreachable();
    final l = ledger.load(who);
    await hold?.future;
    return l;
  }

  @override
  Future<Refusal?> act(DriverAct a) async {
    if (cut) throw const Unreachable();
    heard.add(a.id);
    final no = ledger.act(who, a);
    if (loseAnswers) throw const Unreachable('no answer came');
    return no;
  }

  @override
  Future<void> report(Place p, DateTime at) async {
    if (cut) throw const Unreachable();
    places.add(p);
  }
}
