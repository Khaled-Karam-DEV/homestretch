import 'dart:async';

import 'package:flutter/foundation.dart';

import '../domain/act.dart';
import '../domain/ahead.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';
import 'depot.dart';
import 'keep.dart';

/// The driver's round. Everything the driver does is written on the phone
/// first, shown at once, and sent when there is a signal, in the same order.
/// An act leaves the phone only after a yes, or after a no with a name; a no
/// stays on the screen, with its photo, until the driver puts it away.
class Van extends ChangeNotifier {
  Van(
    this._depot,
    this._keep, {
    this.now = DateTime.now,
    this.reportEvery = const Duration(seconds: 5),
    this.askEvery = const Duration(seconds: 20),
  });

  final DriverDepot _depot;
  final Keep _keep;
  final DateTime Function() now;
  final Duration reportEvery;

  /// News can get lost, or be blocked for good, so the shop is asked now and then too.
  final Duration askEvery;

  Load? _shop; // what the shop said last, with the acts it has answered since
  final _line = <Kept>[];
  bool _signal = true, _ready = false, _closed = false;
  bool _known = false; // the shop has said who this phone is, since it was opened
  Timer? _again, _late, _clock;
  int _answers = 0, _tries = 0;
  StreamSubscription<void>? _news;
  DateTime? _reported;

  bool get ready => _ready;

  /// The shop does not let this phone in any more. Its round is forgotten; what waits to be sent is not.
  bool shutOut = false;

  /// The sign-in ended. The driver can carry on, and needs a new code before anything is sent.
  bool signedOut = false;

  /// False while nothing gets through. The driver can carry on.
  bool get signal => _signal;
  List<Kept> get waiting => [
    for (final k in _line)
      if (k.refused == null && (_shop == null || k.by == _shop!.me)) k,
  ];

  /// Done on this phone by another driver. It would be refused if this one sent it.
  int get othersWaiting => _line.where((k) => k.refused == null).length - waiting.length;
  List<Kept> get refused => [
    for (final k in _line)
      if (k.refused != null) k,
  ];

  /// The round as the driver should see it.
  Load? get load {
    var l = _shop;
    if (l == null) return null;
    for (final k in waiting) {
      l = ahead(l!, k.act, now());
    }
    return l;
  }

  Future<void> open() async {
    _shop = await _keep.load();
    _line.addAll(await _keep.acts());
    _news = _depot.news.listen((_) => refresh());
    _clock = Timer.periodic(askEvery, (_) {
      if (_signal && !shutOut) unawaited(refresh());
    });
    _ready = _shop != null;
    _tell();
    await refresh();
    await send();
  }

  void _tell() {
    if (!_closed) notifyListeners();
  }

  Future<void>? _asking;
  bool _askAgain = false;
  Future<void> refresh() async {
    if (_asking != null) {
      _askAgain = true;
      return _asking;
    }
    final done = Completer<void>();
    _asking = done.future;
    try {
      do {
        _askAgain = false;
        final before = _answers;
        final fresh = await _depot.load();
        // Something was answered while this was on its way: it may be older than that.
        if (_answers != before) {
          _askAgain = true;
          continue;
        }
        shutOut = signedOut = false;
        _shop = withLeftDoors(fresh, _shop);
        await _keep.saveLoad(_shop!);
        _known = true;
        _heard();
      } while (_askAgain && !_closed);
    } on ShutOut {
      await _out();
    } on Unreachable catch (e) {
      _lost(e);
    } finally {
      _ready = true;
      _asking = null;
      done.complete();
      _tell();
    }
  }

  /// Null when it is safe on the phone. The sending goes on by itself.
  Future<void> act(DriverAct a) async {
    final k = Kept(a, by: _shop!.me);
    await _keep.add(k);
    _line.add(k);
    _tell();
    unawaited(send());
  }

  /// The driver has seen the no.
  Future<void> putAway(Kept k) async {
    await _keep.settle(k, null);
    _line.remove(k);
    _tell();
  }

  /// One at a time. Asked again meanwhile, it goes round once more.
  Future<void>? _sending;
  bool _sendAgain = false;
  Future<void> send() {
    if (_sending != null) _sendAgain = true;
    return _sending ??= _sendAll().whenComplete(() => _sending = null);
  }

  Future<void> _sendAll() async {
    _again?.cancel();
    _sendAgain = false;
    while (!_closed) {
      if (waiting.isEmpty) return;
      if (!_known) {
        await refresh();
        if (!_known) {
          if (!_sendAgain) return;
          _sendAgain = false;
          continue;
        }
      }
      final k = waiting.firstOrNull;
      if (k == null) return;
      final Refusal? no;
      try {
        no = await _depot.act(k.act);
      } on ShutOut {
        return _out();
      } on Unreachable catch (e) {
        _lost(e);
        if (!_sendAgain) return;
        _sendAgain = false;
        continue;
      }
      _answers++;
      if (no == null) {
        final after = _shop == null ? null : ahead(_shop!, k.act, now());
        await _keep.settle(k, after);
        _shop = after;
        _line.remove(k);
      } else {
        await _keep.refuse(k, no);
        k.refused = no;
        unawaited(refresh());
      }
      _heard();
      _tell();
    }
  }

  void _heard() {
    _tries = 0;
    signedOut = false;
    if (_signal) return;
    _signal = true;
    _tell();
    unawaited(send());
  }

  Future<void> _out() async {
    shutOut = true;
    _known = false;
    _shop = null;
    await _keep.forgetLoad();
    _tell();
  }

  void _lost(Unreachable why) {
    signedOut = why is SignedOut;
    _signal = false;
    _tell();
    _again?.cancel();
    if (_closed) return;
    const waits = [2, 4, 8, 15, 20];
    _again = Timer(Duration(seconds: waits[_tries++ < waits.length ? _tries - 1 : waits.length - 1]), () async {
      await send();
      if (waiting.isEmpty) await refresh();
    });
  }

  /// Tells the shop where the van is, now and then. A place that does not get
  /// through is forgotten: only the newest one matters.
  Future<void> seen(Fix f) async {
    final r = load?.round;
    if (r == null || !r.left || r.over || !_signal) return;
    _late?.cancel();
    final since = _reported == null ? reportEvery : f.at.difference(_reported!);
    if (since < reportEvery) {
      // Too soon. But if the van stops here, this is the place that counts.
      _late = Timer(reportEvery - since, () {
        if (!_closed) unawaited(seen(Fix(f.place, f.at.add(reportEvery - since))));
      });
      return;
    }
    _reported = f.at;
    try {
      await _depot.report(f.place);
    } on Unreachable catch (e) {
      _lost(e);
    }
  }

  @override
  void dispose() {
    _closed = true;
    _again?.cancel();
    _late?.cancel();
    _clock?.cancel();
    unawaited(_news?.cancel());
    super.dispose();
  }
}
