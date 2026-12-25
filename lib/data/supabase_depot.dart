import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/act.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';
import 'depot.dart';

/// Calls to the database's functions, and its news.
class Wire {
  Wire(this.client);
  final SupabaseClient client;

  /// Any answer that is not one of the database's own is "later".
  Future<Object?> ask(String name, [Map<String, Object?>? params, Duration limit = const Duration(seconds: 15)]) async {
    final had = client.auth.currentSession != null;
    try {
      try {
        return await client.rpc<Object?>(name, params: params).timeout(limit);
      } on PostgrestException catch (e) {
        // The app judges its sign-in by the phone's clock, which can be wrong. The server knows.
        if (!had || !_expired.contains(e.code)) rethrow;
        await client.auth.refreshSession().timeout(limit);
        return await client.rpc<Object?>(name, params: params).timeout(limit);
      }
    } on Object catch (e) {
      if (had && client.auth.currentSession == null) throw const SignedOut();
      throw Unreachable('$name: ${e.runtimeType}');
    }
  }

  static const _expired = {'PGRST301', 'PGRST303', '401'};

  /// For what only somebody signed in can ask.
  void mustBeIn() {
    if (client.auth.currentSession == null) throw const SignedOut();
  }

  /// Who this phone is to the server: 'owner', 'driver' or null.
  Future<String?> role() async => (await map('whoami'))['role'] as String?;

  Future<Json> map(String name, [Map<String, Object?>? params, Duration limit = const Duration(seconds: 15)]) async {
    final v = await ask(name, params, limit);
    if (v is! Map) throw Unreachable('$name: not an answer');
    return v.cast<String, Object?>();
  }

  /// The same, where the only no is "this is not for you".
  Future<Json> read(String name, [Map<String, Object?>? params]) async {
    final j = await map(name, params);
    if (j['no'] != null) throw const ShutOut();
    return j;
  }

  static Refusal? answer(Json j) {
    if (j['ok'] == true) return null;
    // A newer database may know a no that this app does not. It is still a no.
    if (j['no'] is String) return Refusal.of(j['no']) ?? Refusal.badInput;
    throw const Unreachable('not an answer');
  }

  /// Delivering carries a photo, and may crawl over a weak signal.
  Future<Refusal?> act(Act a) async => answer(
    await map('act', {
      'act_id': a.id,
      'kind': a.kind,
      // What this phone's clock shows, so that the server can put a wrong one right.
      'body': {...a.body, 'sent': DateTime.now().toUtc().toIso8601String()},
    }, a is Deliver ? const Duration(seconds: 75) : const Duration(seconds: 15)),
  );

  Future<Uint8List?> photo(String name, Map<String, Object?> params) async {
    final v = await ask(name, params, const Duration(seconds: 40));
    return v is String ? base64Decode(v) : null;
  }

  /// An account without a name, a password or an address. It is this phone.
  Future<void> signIn() async {
    if (client.auth.currentSession != null) return;
    try {
      await client.auth.signInAnonymously().timeout(const Duration(seconds: 15));
    } on Object catch (e) {
      throw Unreachable('sign in: ${e.runtimeType}');
    }
  }
}

/// Listens to one topic. It carries no data, only "something changed".
class _News {
  _News(this._wire);
  final Wire _wire;
  RealtimeChannel? _channel;
  late final _out = StreamController<void>.broadcast(onCancel: _stop);
  Stream<void> get stream => _out.stream;

  String? _topic;
  void listen(String topic) {
    if (_topic == topic && _channel != null) return;
    _stop(); // the shop has a new topic when somebody left
    _topic = topic;
    _channel = _wire.client.channel(topic)
      ..onBroadcast(event: 'changed', callback: (_) => _out.add(null))
      ..subscribe((status, _) {
        // Whatever happened before this moment was missed.
        if (status == RealtimeSubscribeStatus.subscribed && !_out.isClosed) _out.add(null);
      });
  }

  void _stop() {
    final c = _channel;
    _channel = null;
    if (c != null) unawaited(_wire.client.removeChannel(c));
  }
}

class SupabaseShop implements ShopDepot {
  SupabaseShop(this._wire, this._page);
  final Wire _wire;

  /// Where the web version lives, for the customers' links.
  final String _page;
  late final _news = _News(_wire);
  @override
  Stream<void> get news => _news.stream;

  @override
  Future<Board> board() async {
    // Nothing waits on the shop's phone, so there is only one way on: its code.
    if (_wire.client.auth.currentSession == null) throw const ShutOut();
    final b = Board.of(await _wire.read('board'));
    _news.listen('shop:${b.shop.feed}');
    return b;
  }

  @override
  Future<Refusal?> act(Act a) => _wire.act(a);
  @override
  Future<Uint8List?> photo(String order) => _wire.photo('photo', {'order_id': order});
  @override
  Future<Board> earlier([DateTime? before]) async =>
      Board.of(await _wire.read('earlier', {'before': before?.toUtc().toIso8601String()}));
  Future<(String?, Refusal?)> _code(String name, [Map<String, Object?>? params]) async {
    final j = await _wire.map(name, params);
    return (j['code'] as String?, Wire.answer(j));
  }

  @override
  Future<(String?, Refusal?)> invite(String name, {String? driver}) =>
      _code('invite_driver', {'driver_name': name, 'driver': driver});
  @override
  Future<(String?, Refusal?)> newCode() => _code('new_owner_code');
  @override
  Future<(String?, Refusal?)> firstCode({String? paper}) => _code('first_code', {'paper': paper});
  @override
  String? link(Order o) => _page.isEmpty ? null : '$_page#/t/${o.token}';
}

class SupabaseDriver implements DriverDepot {
  SupabaseDriver(this._wire);
  final Wire _wire;
  late final _news = _News(_wire);
  @override
  Stream<void> get news => _news.stream;

  @override
  Future<Load> load() async {
    _wire.mustBeIn();
    final l = Load.of(await _wire.read('my_round'));
    _news.listen('shop:${l.shop.feed}');
    return l;
  }

  @override
  Future<Refusal?> act(DriverAct a) async {
    _wire.mustBeIn();
    final no = await _wire.act(a);
    // It is the phone that is not let in, not the delivery. The delivery waits for a new code.
    if (no == Refusal.notAllowed) throw const ShutOut();
    return no;
  }

  @override
  Future<void> report(Place p) => _wire.map('report_place', {'at_lat': p.lat, 'at_lng': p.lng});
}

class SupabaseCustomer implements CustomerDepot {
  SupabaseCustomer(this._wire, this._token) {
    _news.listen('order:${sha256.convert(utf8.encode(_token))}');
  }
  final Wire _wire;
  final String _token;
  late final _news = _News(_wire);
  @override
  Stream<void> get news => _news.stream;

  @override
  Future<Tracking?> track() async {
    final j = await _wire.map('track', {'link': _token});
    return j['no'] == null ? Tracking.of(j) : null;
  }

  @override
  Future<Uint8List?> photo() => _wire.photo('track_photo', {'link': _token});
}
