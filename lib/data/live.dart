import 'dart:async';

import 'package:flutter/foundation.dart';

import 'depot.dart';

/// The last answer to one question, asked again whenever something changed and
/// every quarter of a minute, because news can get lost.
class Live<T> extends ChangeNotifier {
  Live(this._ask, Stream<void> news, {Duration every = const Duration(seconds: 15)}) {
    _news = news.listen((_) => ask());
    _clock = Timer.periodic(every, (_) => ask());
    unawaited(ask());
  }

  final Future<T> Function() _ask;
  late final StreamSubscription<void> _news;
  late final Timer _clock;
  bool _asking = false, _again = false, _closed = false;

  T? value;

  /// An answer came, even if it was "nothing here".
  bool known = false;

  /// The last try got no answer, so [value] may be old.
  bool lost = false;

  /// The shop does not let this phone in any more.
  bool out = false;

  Future<void> ask() async {
    if (_asking) {
      _again = true;
      return;
    }
    _asking = true;
    try {
      do {
        _again = false;
        value = await _ask();
        known = true;
        lost = out = false;
      } while (_again && !_closed);
    } on ShutOut {
      out = true;
    } on Unreachable {
      lost = true;
    } finally {
      _asking = false;
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _clock.cancel();
    unawaited(_news.cancel());
    super.dispose();
  }
}
