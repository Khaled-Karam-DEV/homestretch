import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/depot.dart';
import '../data/live.dart';
import '../domain/act.dart';
import '../domain/order.dart';
import '../domain/refusal.dart';
import '../map/town.dart';
import 'look.dart';
import 'new_order.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'town_map.dart';

/// The shop's day: every van on the map, what is on the shelf, who has what.
class ShopView extends StatefulWidget {
  const ShopView({
    required this.town,
    required this.paths,
    required this.depot,
    this.demo = false,
    this.onFollow,
    this.onCode,
    super.key,
  });
  final Town town;
  final TownPaths paths;
  final ShopDepot depot;
  final bool demo;

  /// The demo shows what a customer sees instead of sending a link.
  final ValueChanged<Order>? onFollow;

  /// Where the shop's code is written, when this phone is not let in any more.
  final VoidCallback? onCode;
  @override
  State<ShopView> createState() => _ShopViewState();
}

class _ShopViewState extends State<ShopView> {
  late final _live = Live<Board>(widget.depot.board, widget.depot.news);

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  /// True when it was done. Otherwise the reason is on the screen.
  Future<bool> _do(Act a) async {
    try {
      final no = await widget.depot.act(a);
      if (no != null && mounted) say(context, no.words);
      return no == null;
    } on Unreachable {
      if (mounted) say(context, 'No answer. It may have worked: look before you try again.');
      return false;
    } finally {
      unawaited(_live.ask());
    }
  }

  Offset _at(Place p) => widget.town.metres(p.lat, p.lng);

  Future<void> _sort(Round r, Board b) async {
    final stops = b.stopsOf(r);
    final order = widget.town.streets.order(_at(b.shop.home), [for (final o in stops) _at(o.place)]);
    if (await _do(Arrange(r.id, [for (final i in order) stops[i].id])) && mounted) {
      say(context, '${r.name.split(' ').first}’s doors are in a quick order now.');
    }
  }

  Future<void> _add(Board b) async {
    final a = await Navigator.of(context).push<AddOrder>(
      MaterialPageRoute(
        builder: (_) => NewOrder(town: widget.town, paths: widget.paths, home: _at(b.shop.home), send: _do),
      ),
    );
    if (a != null && mounted) say(context, 'On the shelf: ${a.customer}.');
  }

  /// [from] is a board that does not change any more.
  Future<void> _open(Order o, [Board? from]) => showSlab<void>(
    context,
    (context) => ListenableBuilder(
      listenable: _live,
      builder: (context, _) {
        final b = from ?? _live.value!, now = b.orders.where((x) => x.id == o.id).firstOrNull ?? o;
        return _OrderSheet(
          order: now,
          board: b,
          photo: () => widget.depot.photo(o.id),
          act: _do,
          onLink:
              (widget.onFollow == null && widget.depot.link(now) == null) ||
                  // The link does not open any more.
                  (now.doneAt != null && b.shop.now.difference(now.doneAt!) > const Duration(days: 30))
              ? null
              : () async {
                  if (widget.onFollow case final follow?) {
                    Navigator.pop(context);
                    return follow(now);
                  }
                  await Clipboard.setData(ClipboardData(text: widget.depot.link(now)!));
                  if (context.mounted) Navigator.pop(context);
                  if (mounted) say(this.context, 'Link copied. Send it to ${now.customer}.');
                },
          linkWords: widget.onFollow == null ? 'Copy the customer’s link' : 'See what ${now.customer} sees',
        );
      },
    ),
  );

  Future<void> _people(Board b) => showSlab<void>(
    context,
    (context) => _People(board: b, depot: widget.depot, act: _do, demo: widget.demo, onCode: widget.onCode),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _live,
    builder: (context, _) {
      final b = _live.value, text = Theme.of(context).textTheme;
      if (b == null || _live.out) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(Gap.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _live.out
                      ? 'This phone does not belong to the shop'
                      : _live.lost
                      ? 'No answer from the server'
                      : 'Opening the shop',
                  style: text.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                if (_live.lost) ...[const SizedBox(height: Gap.m), WorkButton('Try again', _live.ask, quiet: true)],
                if (_live.out && widget.onCode != null) ...[
                  const SizedBox(height: Gap.m),
                  WorkButton('I have a code', () async => widget.onCode!()),
                ],
              ],
            ),
          ),
        );
      }
      return LayoutBuilder(
        builder: (context, box) => box.maxWidth >= 720
            ? Row(
                children: [
                  Expanded(child: _map(b)),
                  SizedBox(
                    width: box.maxWidth >= 900 ? 400 : 340,
                    child: ListView(padding: _pad, children: _list(b)),
                  ),
                ],
              )
            : Column(
                children: [
                  SizedBox(height: (box.maxHeight * .4).clamp(140, 420), child: _map(b)),
                  Expanded(
                    child: ListView(padding: _pad, children: _list(b)),
                  ),
                ],
              ),
      );
    },
  );

  static const _pad = EdgeInsets.fromLTRB(16, 14, 16, 28);

  Widget _map(Board b) {
    final places = [_at(b.shop.home), for (final o in b.orders) _at(o.place)];
    var all = Rect.fromCircle(center: places.first, radius: 1);
    for (final p in places) {
      all = all.expandToInclude(Rect.fromCircle(center: p, radius: 1));
    }
    return Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            label: 'Map with ${plural(b.rounds.where((r) => r.van != null).length, 'van')} on the road',
            child: TownMap(
              town: widget.town,
              paths: widget.paths,
              show: all,
              pins: [
                for (final o in b.orders)
                  if (o.state != OrderState.cancelled)
                    Pin(_at(o.place), switch (o.state) {
                      OrderState.delivered => PinKind.done,
                      OrderState.shelf => PinKind.picked,
                      _ => PinKind.waiting,
                    }, '${o.number}'),
                Pin(places.first, PinKind.shop, b.shop.name),
              ],
              vans: [
                for (final r in b.rounds)
                  if (r.van case final v?) MapVan(_at(v.place), name: r.name.split(' ').first),
              ],
              onPick: (p) {
                final hit = b.orders.where((o) => (_at(o.place) - p).distance < 40).toList()
                  ..sort((x, y) => (_at(x.place) - p).distance.compareTo((_at(y.place) - p).distance));
                if (hit.isNotEmpty) unawaited(_open(hit.first));
              },
            ),
          ),
        ),
        Positioned(left: 0, bottom: 0, child: Credit(widget.town.credit)),
        if (_live.lost)
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: Notice(
              'No answer from the server. This is from ${clock(b.shop.now)}.',
              icon: Icons.signal_cellular_off,
            ),
          ),
      ],
    );
  }

  Future<void> _firstCode() async {
    await showSlab<void>(context, (_) => _FirstCode(widget.depot));
    await _live.ask();
  }

  Future<void> _before() => Navigator.of(context).push<void>(
    MaterialPageRoute(
      builder: (_) => _Before(depot: widget.depot, open: _open),
    ),
  );

  List<Widget> _list(Board b) {
    final text = Theme.of(context).textTheme;
    final shelf = [
      for (final o in b.orders)
        if (o.state == OrderState.shelf) o,
    ];
    final open = [
          for (final r in b.rounds)
            if (!r.over) r,
        ],
        over = [
          for (final r in b.rounds)
            if (r.over) r,
        ];
    return [
      Row(
        children: [
          Expanded(child: Text(b.shop.name, style: text.headlineMedium)),
          IconButton(onPressed: () => _people(b), icon: const Icon(Icons.badge_outlined), tooltip: 'Drivers and codes'),
        ],
      ),
      const SizedBox(height: Gap.s),
      if (!b.codeKept) ...[
        Notice(
          'Your shop’s first code is not on paper yet. Without it a stolen phone keeps the shop.',
          bad: true,
          icon: Icons.key,
          action: TextButton(style: onDark, onPressed: _firstCode, child: const Text('Sort it out')),
        ),
        const SizedBox(height: Gap.s),
      ],
      WorkButton('Add an order', () => _add(b), icon: Icons.add),
      const SizedBox(height: Gap.l),
      Text('On the shelf', style: text.titleMedium),
      const SizedBox(height: Gap.s),
      if (shelf.isEmpty)
        Text(b.orders.isEmpty ? 'Nothing to deliver yet.' : 'Empty. Everything has a driver.')
      else
        for (final o in shelf) _OrderRow(o, onTap: () => _open(o)),
      for (final r in open) ...[
        const SizedBox(height: Gap.l),
        _RoundHead(r, b.stopsOf(r), b.shop.now),
        if (!r.left && b.stopsOf(r).length > 2) ...[
          const SizedBox(height: Gap.s),
          WorkButton('Put the doors in a quick order', () => _sort(r, b), quiet: true),
        ],
        const SizedBox(height: Gap.s),
        for (final (i, o) in b.stopsOf(r).indexed) _OrderRow(o, door: i + 1, onTap: () => _open(o)),
      ],
      for (final r in over) ...[
        const SizedBox(height: Gap.l),
        _RoundHead(r, b.stopsOf(r), b.shop.now),
        const SizedBox(height: Gap.s),
        for (final (i, o) in b.stopsOf(r).indexed) _OrderRow(o, door: i + 1, onTap: () => _open(o)),
      ],
      if (!widget.demo) ...[const SizedBox(height: Gap.l), WorkButton('Earlier rounds', _before, quiet: true)],
    ];
  }
}

/// The key to the shop, until it is on paper. A new one ends the older one, so it
/// is made only when somebody asks for it.
class _FirstCode extends StatefulWidget {
  const _FirstCode(this.depot);
  final ShopDepot depot;
  @override
  State<_FirstCode> createState() => _FirstCodeState();
}

class _FirstCodeState extends State<_FirstCode> {
  final _paper = TextEditingController();
  String? _code, _wrong;

  @override
  void dispose() {
    _paper.dispose();
    super.dispose();
  }

  Future<void> _ask([String? paper]) async {
    if (paper != null && paper.trim().isEmpty) return setState(() => _wrong = 'Type the code from your paper first.');
    try {
      final (code, no) = await widget.depot.firstCode(paper: paper);
      if (!mounted) return;
      if (no == Refusal.badCode) {
        return setState(() => _wrong = 'That is not the code that works now. Look again, or get a new one.');
      }
      // Without a code it is on paper by now, or this phone may not know it.
      if (code == null) return Navigator.pop(context);
      setState(() {
        _code = code;
        _wrong = null;
      });
    } on Unreachable {
      if (mounted) setState(() => _wrong = 'No answer. Check your signal, then try again.');
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text('The key to your shop', style: Theme.of(context).textTheme.headlineMedium),
      const SizedBox(height: Gap.s),
      Text(
        _code == null
            ? 'If this phone is lost or stolen, the shop’s first code opens your shop on another one and puts every other phone out. Type the code from your paper, so that you know it is the right one. Or get a new one: an older one stops working then.'
            : 'Write this code on paper and keep it like a key. It is the only one that works: cross out any older one.',
      ),
      const SizedBox(height: Gap.m),
      if (_code case final c?)
        CodeWords(c)
      else
        TextField(
          controller: _paper,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 30,
          textCapitalization: TextCapitalization.characters,
          style: face(20, 800),
          decoration: const InputDecoration(labelText: 'The code on your paper', counterText: ''),
        ),
      const SizedBox(height: Gap.m),
      if (_wrong case final w?) ...[
        Semantics(
          liveRegion: true,
          child: Text(w, style: face(16, 600, color: Tone.red)),
        ),
        const SizedBox(height: Gap.s),
      ],
      WorkButton(_code == null ? 'Check my paper' : 'I wrote it down', () => _ask(_code ?? _paper.text)),
      if (_code == null) ...[const SizedBox(height: Gap.s), WorkButton('Show me a new one', _ask, quiet: true)],
    ],
  );
}

/// The rounds that the shop's day does not show any more, with their photos.
class _Before extends StatefulWidget {
  const _Before({required this.depot, required this.open});
  final ShopDepot depot;
  final Future<void> Function(Order, Board) open;
  @override
  State<_Before> createState() => _BeforeState();
}

class _BeforeState extends State<_Before> {
  final _parts = <Board>[];
  bool _more = true, _lost = false;

  @override
  void initState() {
    super.initState();
    unawaited(_ask());
  }

  Future<void> _ask() async {
    try {
      final b = await widget.depot.earlier(_parts.lastOrNull?.rounds.last.finishedAt);
      if (!mounted) return;
      setState(() {
        _lost = false;
        _more = b.rounds.length == 20;
        if (b.rounds.isNotEmpty) _parts.add(b);
      });
    } on Unreachable {
      if (mounted) setState(() => _lost = true);
    } on ShutOut {
      if (mounted) Navigator.pop(context); // the shop's page says it
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    String? day;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back),
                tooltip: 'Back',
              ),
            ),
            Text('Earlier rounds', style: text.headlineMedium),
            const Text('Orders and their photos are kept for 90 days.'),
            for (final b in _parts)
              for (final r in b.rounds) ...[
                const SizedBox(height: Gap.l),
                if (dayOf(r.finishedAt!) != day) ...[
                  Text(day = dayOf(r.finishedAt!), style: text.titleMedium),
                  const SizedBox(height: Gap.s),
                ],
                _RoundHead(r, b.stopsOf(r), b.shop.now),
                const SizedBox(height: Gap.s),
                for (final (i, o) in b.stopsOf(r).indexed)
                  _OrderRow(o, door: i + 1, onTap: () => unawaited(widget.open(o, b))),
              ],
            const SizedBox(height: Gap.l),
            if (_lost) ...[
              const Text('No answer from the server.'),
              const SizedBox(height: Gap.s),
              WorkButton('Try again', _ask, quiet: true),
            ] else if (_more)
              _parts.isEmpty ? const Text('Looking') : WorkButton('Show older ones', _ask, quiet: true)
            else if (_parts.isEmpty)
              const Text('None yet. A round moves here when it is a day old.'),
          ],
        ),
      ),
    );
  }
}

class _RoundHead extends StatelessWidget {
  const _RoundHead(this.round, this.stops, this.now);
  final Round round;
  final List<Order> stops;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final done = stops.where((o) => o.state == OrderState.delivered).length, seen = round.van?.at;
    final quiet = seen != null && now.difference(seen) > const Duration(seconds: 40);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Expanded(child: Text(round.name, style: Theme.of(context).textTheme.titleMedium)),
            if (round.takings > 0) Text('${euros(round.takings)} in cash', style: face(15, 600)),
          ],
        ),
        const SizedBox(height: 6),
        // The round as a road: one stretch for each door.
        SizedBox(
          height: 10,
          child: Row(
            children: [
              for (final (i, o) in stops.indexed)
                Expanded(
                  child: Container(
                    margin: EdgeInsets.only(left: i == 0 ? 0 : 3),
                    color: o.state == OrderState.delivered ? Tone.van : Tone.tarmac,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          round.over
              ? 'Last door at ${clock(round.finishedAt!)}, $done delivered'
              : !round.left
              ? '${plural(stops.length, 'door')}, not left yet'
              : quiet
              ? '$done of ${stops.length} done. No word since ${clock(seen)}'
              : '$done of ${stops.length} done',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _OrderRow extends StatelessWidget {
  const _OrderRow(this.order, {required this.onTap, this.door});
  final Order order;
  final int? door;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final o = order, done = o.state == OrderState.delivered;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Tone.stone,
        borderRadius: Gap.radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: Gap.radius,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 12, 9),
            child: Row(
              children: [
                DoorNumber(
                  '${o.number}',
                  color: done
                      ? Tone.van
                      : door == null
                      ? Tone.yellow
                      : Tone.paint,
                  ink: done ? Tone.paint : Tone.ink,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(o.customer, style: face(16, 700, height: 1.25)),
                      Text(
                        o.returned != null && o.state == OrderState.shelf
                            ? 'Not delivered: ${o.returned!.words.toLowerCase()}'
                            : o.street,
                        style: face(14, 500, color: o.returned != null && !done ? Tone.red : Tone.quiet),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Gap.s),
                Text(
                  done ? clock(o.takenAt ?? o.doneAt!) : (o.cash > 0 ? euros(o.cash) : ''),
                  style: face(15, 700, color: done ? Tone.done : Tone.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _OrderSheet extends StatelessWidget {
  const _OrderSheet({
    required this.order,
    required this.board,
    required this.photo,
    required this.act,
    required this.onLink,
    required this.linkWords,
  });
  final Order order;
  final Board board;
  final Future<Uint8List?> Function() photo;
  final Future<bool> Function(Act) act;
  final Future<void> Function()? onLink;
  final String linkWords;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme, o = order;
    final round = board.rounds.where((r) => r.id == o.round).firstOrNull;
    Future<void> then(Act a) async {
      if (await act(a) && context.mounted) Navigator.pop(context);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: Text(o.customer, style: text.headlineMedium)),
            if (o.cash > 0) Text(euros(o.cash), style: face(22, 800)),
          ],
        ),
        Text('Order ${o.number}, ${o.street}', style: text.bodyLarge),
        if (o.note.isNotEmpty) Text('“${o.note}”', style: face(17, 700)),
        const SizedBox(height: Gap.s),
        Text(o.items),
        const SizedBox(height: Gap.m),
        if (o.state == OrderState.shelf) ...[
          if (o.returned case final why?) ...[
            Text(
              'Not delivered: ${why.words.toLowerCase()}. If the van is still out, the parcel is in it.',
              style: face(16, 600, color: Tone.red),
            ),
            const SizedBox(height: Gap.m),
          ],
          if (board.drivers.isEmpty) const Text('Add a driver first, then hand it out.'),
          for (final d in board.drivers) ...[
            Builder(
              builder: (context) {
                final r = board.openRound(d.id), first = d.name.split(' ').first;
                final away = r != null && r.left;
                return WorkButton(
                  away ? '$first is on the road' : 'Give it to $first',
                  away ? null : () => then(HandOut(o.id, d.id)),
                );
              },
            ),
            const SizedBox(height: Gap.s),
          ],
        ] else if (o.state == OrderState.loaded) ...[
          Text(
            round == null
                ? 'In a van.'
                : round.left
                ? 'In ${round.name.split(' ').first}’s van, on the road.'
                : 'In ${round.name.split(' ').first}’s van, not left yet.',
          ),
          const SizedBox(height: Gap.m),
          if (round != null && !round.left) ...[
            WorkButton('Take it back to the shelf', () => then(TakeBack(o.id)), quiet: true),
            const SizedBox(height: Gap.s),
          ],
        ] else if (o.state == OrderState.delivered) ...[
          Text(
            [
              'Delivered at ${clock(o.takenAt!)}',
              if (o.away case final m?) 'photo taken ${distance(m.toDouble())} from the door',
            ].join(', '),
            style: face(16, 700, color: Tone.done),
          ),
          const SizedBox(height: Gap.s),
          ConstrainedBox(constraints: const BoxConstraints(maxHeight: 420), child: FetchedPhoto(photo)),
          const SizedBox(height: Gap.m),
        ],
        if (onLink != null) WorkButton(linkWords, onLink, quiet: true),
        if (o.state == OrderState.shelf) ...[
          const SizedBox(height: Gap.s),
          Align(
            child: TextButton(
              style: TextButton.styleFrom(foregroundColor: Tone.red),
              onPressed: () async {
                final sure = await showDialog<bool>(
                  context: context,
                  useRootNavigator: false,
                  builder: (context) => AlertDialog(
                    backgroundColor: Tone.paving,
                    shape: const RoundedRectangleBorder(borderRadius: Gap.radius),
                    title: Text('Cancel ${o.customer}’s order?'),
                    content: const Text('This can’t be undone.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it')),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: Tone.red),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Cancel the order'),
                      ),
                    ],
                  ),
                );
                if (sure ?? false) await then(CancelOrder(o.id));
              },
              child: const Text('Cancel the order'),
            ),
          ),
        ],
      ],
    );
  }
}

/// Who drives for the shop, and the codes that let a phone in.
class _People extends StatefulWidget {
  const _People({required this.board, required this.depot, required this.act, required this.demo, this.onCode});
  final VoidCallback? onCode;
  final Board board;
  final ShopDepot depot;
  final Future<bool> Function(Act) act;
  final bool demo;
  @override
  State<_People> createState() => _PeopleState();
}

class _PeopleState extends State<_People> {
  final _name = TextEditingController();
  late var _drivers = widget.board.drivers;
  String? _code, _what, _wrong;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _get(Future<(String?, Refusal?)> Function() ask, String what) async {
    try {
      final (code, no) = await ask();
      if (!mounted) return;
      setState(() {
        _code = code;
        _what = what;
        _wrong = no?.words;
      });
    } on Unreachable {
      if (mounted) setState(() => _wrong = 'No answer from the server. Try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Drivers', style: text.headlineMedium),
        const SizedBox(height: Gap.s),
        if (_drivers.isEmpty) const Text('Nobody drives for you yet.'),
        for (final d in _drivers)
          Row(
            children: [
              Expanded(child: Text(d.name, style: text.titleMedium)),
              if (!widget.demo) ...[
                TextButton(
                  onPressed: () => _get(
                    () => widget.depot.invite(d.name, driver: d.id),
                    'For ${d.name}’s new phone. The round goes on there, and the old phone is out.',
                  ),
                  child: const Text('New phone'),
                ),
                TextButton(
                  onPressed: () async {
                    if (await widget.act(LetGo(d.id)) && mounted) {
                      setState(() => _drivers = [..._drivers]..remove(d));
                    }
                  },
                  child: const Text('Remove'),
                ),
              ],
            ],
          ),
        const SizedBox(height: Gap.m),
        if (widget.demo)
          const Text(
            'In your own shop you add a driver here and get a code for their phone. The demo has only these two.',
          )
        else ...[
          TextField(
            controller: _name,
            maxLength: 60,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'New driver’s name', counterText: ''),
          ),
          const SizedBox(height: Gap.s),
          WorkButton('Get a code for this driver', () async {
            if (_name.text.trim().isEmpty) return setState(() => _wrong = 'Write the driver’s name first.');
            final name = _name.text.trim();
            await _get(() => widget.depot.invite(name), 'For $name. It works once, for two days.');
          }),
          const SizedBox(height: Gap.s),
          WorkButton(
            'Open this shop on another phone',
            () => _get(
              widget.depot.newCode,
              'Opens the whole shop. The older code, drivers’ codes that nobody used, and other phones that had the shop open are out. Remove any driver above that you do not know. Keep this code like a key.',
            ),
            quiet: true,
          ),
          if (_wrong case final w?) ...[const SizedBox(height: Gap.s), Text(w, style: face(16, 600, color: Tone.red))],
          if (_wrong == Refusal.notFirst.words && widget.onCode != null) ...[
            const SizedBox(height: Gap.s),
            WorkButton('I have the first code', () async {
              Navigator.pop(context);
              widget.onCode!();
            }, quiet: true),
          ],
          if (_code case final c?) ...[
            const SizedBox(height: Gap.m),
            CodeWords(c),
            Text(_what!, textAlign: TextAlign.center),
          ],
        ],
      ],
    );
  }
}
