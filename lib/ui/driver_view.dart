import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/depot.dart';
import '../data/keep.dart';
import '../data/phone.dart' show NoCamera;
import '../data/van.dart';
import '../domain/act.dart';
import '../domain/order.dart';
import '../map/town.dart';
import 'look.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'street_view.dart';

/// Null when the driver changed their mind.
typedef TakePhoto = Future<Uint8List?> Function(Order o);

/// The driver's screen: the street, what comes next, and one button.
class DriverView extends StatefulWidget {
  const DriverView({
    required this.town,
    required this.paths,
    required this.van,
    required this.fix,
    required this.takePhoto,
    this.now = DateTime.now,
    this.noPlace,
    this.extra,
    this.busy,
    this.atEnd,
    this.onCode,
    super.key,
  });

  final Town town;
  final TownPaths paths;
  final Van van;
  final ValueListenable<Fix?> fix;
  final TakePhoto takePhoto;
  final DateTime Function() now;

  /// Why there is no GPS, in words, or null.
  final ValueListenable<String?>? noPlace;

  /// The demo puts its own switches here.
  final Widget? extra;

  /// Called with true while the driver looks at a photo or a question.
  final ValueChanged<bool>? busy;
  final Widget? atEnd;

  /// Where a new code from the shop is written, when this phone is not let in.
  final VoidCallback? onCode;

  @override
  State<DriverView> createState() => _DriverViewState();
}

class _DriverViewState extends State<DriverView> {
  final _ahead = ValueNotifier<Ahead?>(null);
  final _photos = <String, Uint8List>{};
  bool? _street; // null until the driver chooses: the map before leaving, the street after

  Load? get _load => widget.van.load;

  Future<void> _do(DriverAct a) async {
    try {
      await widget.van.act(a);
    } on Object {
      // The one thing that must never happen quietly: it was not written down.
      if (mounted) say(context, 'This phone could not save that. Free some space, then do it again.');
    }
  }

  Future<T> _hold<T>(Future<T> Function() then) async {
    widget.busy?.call(true);
    try {
      return await then();
    } finally {
      widget.busy?.call(false);
    }
  }

  Future<void> _photograph(Order o) => _hold(() async {
    Uint8List? photo;
    // Where the van was a while ago says nothing about where the photo was taken.
    final fix = widget.fix.value, age = fix == null ? null : widget.now().difference(fix.at);
    final place = age != null && age < const Duration(seconds: 20) ? fix!.place : null;
    try {
      photo = await widget.takePhoto(o);
    } on NoCamera catch (e) {
      if (mounted) say(context, e.words);
      return;
    }
    if (photo == null || !mounted) return;
    final taken = widget.now();
    final yes = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PhotoCheck(order: o, photo: photo!),
      ),
    );
    if (yes == null || !mounted) return;
    if (!yes) return unawaited(Future.microtask(() => _photograph(o)));
    // Meanwhile the shop or the demo may have dealt with it.
    if (!(_load?.orders.any((x) => x.id == o.id && x.state == OrderState.loaded) ?? false)) return;
    setState(() => _photos[o.id] = photo!);
    await _do(Deliver(o.id, photo: photo, takenAt: taken, cash: o.cash, place: place));
  });

  Future<void> _bringBack(Order o) => _hold(() async {
    final why = await showSlab<Reason>(
      context,
      (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Why does it go back?', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: Gap.s),
          Text('${o.customer}’s order stays in the van, and the shop gets it back.'),
          const SizedBox(height: Gap.m),
          for (final r in Reason.values) ...[
            OutlinedButton(onPressed: () => Navigator.pop(context, r), child: Text(r.words)),
            const SizedBox(height: Gap.s),
          ],
        ],
      ),
    );
    if (why != null) await _do(BringBack(o.id, why));
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.van,
    builder: (context, _) {
      final l = _load, r = l?.round;
      if (l == null) return _Empty(widget: widget, ready: widget.van.ready, notices: _refusals(context));
      if (r == null) return _Empty(widget: widget, ready: true, notices: _refusals(context));
      for (final k in widget.van.waiting) {
        if (k.act case final Deliver d) _photos[d.order] = d.photo;
      }
      return LayoutBuilder(
        builder: (context, box) {
          final street = _street ?? r.left;
          final next = l.orders.indexWhere((o) => o.state == OrderState.loaded);
          final panel = _panel(context, l, r, next, street);
          // On a low window the words stand beside the street.
          final low = box.maxHeight < 520 && box.maxWidth > 640;
          final view = Stack(
            children: [
              Positioned.fill(
                child: StreetView(
                  town: widget.town,
                  paths: widget.paths,
                  load: l,
                  fix: widget.fix,
                  straight: street,
                  photos: _photos,
                  ahead: _ahead,
                  padding: EdgeInsets.only(top: r.left && !r.over ? 112 : 24, bottom: 24, left: 12, right: 12),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                top: 12,
                child: SafeArea(
                  bottom: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (r.left && !r.over) ...[Hud(ahead: _ahead, way: l), const SizedBox(height: Gap.s)],
                      ..._notices(context),
                      const SizedBox(height: Gap.s),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _MapSwitch(street: street, onTap: () => setState(() => _street = !street)),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(left: 0, bottom: 0, child: Credit(widget.town.credit)),
            ],
          );
          return low
              ? Row(
                  children: [
                    Expanded(child: view),
                    SizedBox(width: 340, child: SingleChildScrollView(child: panel)),
                  ],
                )
              : Column(
                  children: [
                    Expanded(child: view),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: box.maxHeight * .62),
                      child: SingleChildScrollView(child: panel),
                    ),
                  ],
                );
        },
      );
    },
  );

  List<Widget> _notices(BuildContext context) {
    final van = widget.van, n = van.waiting.length;
    return [
      if (van.signedOut)
        Notice(
          'The sign-in ended${n == 0 ? '' : ', $n saved on this phone'}. Ask the shop for a new code.',
          bad: true,
          icon: Icons.no_accounts,
          action: widget.onCode == null
              ? null
              : TextButton(
                  style: TextButton.styleFrom(foregroundColor: Tone.paint),
                  onPressed: widget.onCode,
                  child: const Text('I have a code'),
                ),
        )
      else if (!van.signal)
        Notice(
          n == 0 ? 'No signal. Carry on, the phone remembers.' : 'No signal. $n saved on this phone.',
          icon: Icons.signal_cellular_off,
        )
      else if (n > 0)
        Notice('Sending $n to the shop', icon: Icons.upload),
      if (widget.noPlace case final why?)
        ValueListenableBuilder(
          valueListenable: why,
          builder: (_, words, _) => words == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.only(top: Gap.s),
                  child: Notice(words, icon: Icons.location_off),
                ),
        ),
      ..._refusals(context),
    ];
  }

  List<Widget> _refusals(BuildContext context) => [
    if (widget.van.othersWaiting case final n when n > 0) ...[
      const SizedBox(height: Gap.s),
      Notice(
        '${plural(n, 'thing')} another driver did on this phone ${n == 1 ? 'waits' : 'wait'} here. With a code for that driver’s new phone it is sent.',
        icon: Icons.person_outline,
      ),
    ],
    for (final k in widget.van.refused) ...[
      const SizedBox(height: Gap.s),
      Notice(
        _refusedWords(k),
        bad: true,
        icon: Icons.error_outline,
        action: TextButton(
          style: TextButton.styleFrom(foregroundColor: Tone.paint),
          onPressed: () => _showRefused(context, k),
          child: const Text('Look'),
        ),
      ),
    ],
  ];

  Order? _orderOf(Kept k) => _load?.orders.where((o) => o.id == k.act.about).firstOrNull;

  String _refusedWords(Kept k) {
    final who = _orderOf(k)?.customer;
    return who == null ? 'The shop said no.' : 'The shop said no: $who.';
  }

  Future<void> _showRefused(BuildContext context, Kept k) => showSlab<void>(context, (context) {
    final o = _orderOf(k);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(o?.customer ?? 'An order from before', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: Gap.s),
        Text(k.refused!.words),
        const SizedBox(height: Gap.m),
        if (k.act case final Deliver d) ...[
          ConstrainedBox(constraints: const BoxConstraints(maxHeight: 320), child: PhotoBox(d.photo)),
          const SizedBox(height: Gap.s),
          Text('Taken at ${clock(d.takenAt.toLocal())}. Show it to the shop before you put it away.'),
          const SizedBox(height: Gap.m),
        ],
        WorkButton('Put it away', () async {
          await widget.van.putAway(k);
          if (context.mounted) Navigator.pop(context);
        }, quiet: true),
      ],
    );
  });

  Widget _panel(BuildContext context, Load l, Round r, int next, bool street) {
    final text = Theme.of(context).textTheme;
    final List<Widget> inside;
    if (!r.left) {
      final cash = l.orders.fold(0, (s, o) => s + o.cash);
      inside = [
        Text(plural(l.orders.length, 'door'), style: text.headlineLarge),
        Text(cash == 0 ? 'Nothing to collect.' : '${euros(cash)} to collect on the way.', style: text.bodyLarge),
        const SizedBox(height: Gap.m),
        WorkButton('Set off', () async {
          await _do(SetOff(r.id));
          if (mounted) setState(() => _street = null);
        }),
      ];
    } else if (next < 0) {
      final done = l.orders.where((o) => o.state == OrderState.delivered).length, back = l.orders.length - done;
      inside = [
        Text('Round done', style: text.headlineLarge),
        const SizedBox(height: 4),
        Text(
          [
            '$done delivered${back == 0 ? '' : ', $back to bring back'}.',
            if (r.takings > 0) '${euros(r.takings)} to hand over at the shop.',
            if (widget.van.waiting.isNotEmpty) 'Keep the app open until everything is sent.',
          ].join(' '),
          style: text.bodyLarge,
        ),
        if (widget.atEnd case final w?) ...[const SizedBox(height: Gap.m), w],
      ];
    } else {
      final o = l.orders[next];
      inside = [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DoorNumber('${next + 1}', color: Tone.yellow),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(o.customer, style: text.headlineMedium),
                  Text(o.street, style: text.bodyLarge),
                ],
              ),
            ),
            if (o.cash > 0 && !large(context)) ...[
              const SizedBox(width: Gap.s),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(euros(o.cash), style: face(22, 800, height: 1.2)),
                  Text('to collect', style: text.bodySmall),
                ],
              ),
            ],
          ],
        ),
        const SizedBox(height: Gap.s),
        if (o.cash > 0 && large(context)) Text('${euros(o.cash)} to collect', style: face(17, 800)),
        if (o.note.isNotEmpty) Text('“${o.note}”', style: face(17, 700)),
        Text(o.items, style: text.bodyMedium),
        const SizedBox(height: Gap.m),
        WorkButton('Photograph the door', () => _photograph(o), icon: Icons.photo_camera_outlined),
        const SizedBox(height: 4),
        Align(
          child: TextButton(onPressed: () => _bringBack(o), child: const Text('It can’t be delivered')),
        ),
      ];
    }
    return Material(
      color: Tone.paving,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Tone.kerb, width: 4)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: SafeArea(
          top: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [...inside, ?widget.extra],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _ahead.dispose();
    super.dispose();
  }
}

class _MapSwitch extends StatelessWidget {
  const _MapSwitch({required this.street, required this.onTap});
  final bool street;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: Tone.paint,
      foregroundColor: Tone.ink,
      textStyle: face(15, 700),
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      side: const BorderSide(color: Tone.tarmac, width: 2),
    ),
    onPressed: onTap,
    icon: Icon(street ? Icons.gesture : Icons.straight, size: 20),
    label: Text(street ? 'Whole round' : 'Straighten'),
  );
}

/// What is coming, at the top of the street. Turns are written here too,
/// because a straight street has none.
class Hud extends StatelessWidget {
  const Hud({required this.ahead, required this.way, super.key});
  final ValueListenable<Ahead?> ahead;
  final Load way;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: ahead,
    builder: (context, a, _) {
      if (a == null || a.door == null || a.door! >= way.orders.length) return const SizedBox.shrink();
      final IconData icon;
      final String big, small;
      if (a.off) {
        (icon, big, small) = (Icons.wrong_location_outlined, 'Off the round', 'The street waits where you left it');
      } else if (a.turn case final t?) {
        icon = t.back
            ? (t.right ? Icons.u_turn_right : Icons.u_turn_left)
            : (t.right ? Icons.turn_right : Icons.turn_left);
        big = t.back ? 'Turn round' : (t.into ?? (t.right ? 'Turn right' : 'Turn left'));
        small = 'in ${distance(a.metres.toDouble())}';
      } else {
        icon = Icons.home_outlined;
        big = a.metres == 0 ? 'You are at door ${a.door! + 1}' : 'Door ${a.door! + 1}';
        small = a.metres == 0 ? way.orders[a.door!].street : 'in ${distance(a.metres.toDouble())}';
      }
      return Container(
        decoration: const BoxDecoration(color: Tone.tarmacDark, borderRadius: Gap.radius),
        padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
        child: Row(
          children: [
            Icon(icon, color: Tone.paint, size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    big,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: face(22, 800, color: Tone.paint, height: 1.15),
                  ),
                  Text(small, style: face(16, 600, color: Tone.kerb, height: 1.25)),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// The photo before it counts. True to deliver, false to take it again.
class PhotoCheck extends StatelessWidget {
  const PhotoCheck({required this.order, required this.photo, super.key});
  final Order order;
  final Uint8List photo;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Tone.tarmacDark,
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          // On a small screen, or with large letters, the page scrolls instead.
          final small = box.maxHeight < 480 || large(context);
          final page = _page(context, small: small);
          return small
              ? SingleChildScrollView(padding: const EdgeInsets.all(Gap.m), child: page)
              : Padding(padding: const EdgeInsets.all(Gap.m), child: page);
        },
      ),
    ),
  );

  Widget _page(BuildContext context, {required bool small}) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close, color: Tone.paint),
            tooltip: 'Not now',
          ),
          const SizedBox(width: Gap.s),
          Expanded(
            child: Text('Can you see the order?', style: face(20, 800, color: Tone.paint)),
          ),
        ],
      ),
      const SizedBox(height: Gap.m),
      if (small)
        SizedBox(height: 240, child: PhotoBox(photo, label: 'The photo you just took'))
      else
        Expanded(
          child: Center(child: PhotoBox(photo, label: 'The photo you just took')),
        ),
      const SizedBox(height: Gap.m),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: Text(order.cash == 0 ? 'Deliver' : 'Deliver, ${euros(order.cash)} taken', textAlign: TextAlign.center),
      ),
      const SizedBox(height: Gap.s),
      TextButton(
        style: TextButton.styleFrom(foregroundColor: Tone.paint),
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Take it again'),
      ),
    ],
  );
}

class _Empty extends StatelessWidget {
  const _Empty({required this.widget, required this.ready, required this.notices});
  final List<Widget> notices;
  final DriverView widget;
  final bool ready;
  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.van.shutOut)
              ..._out(text)
            else if (!ready)
              Text('Looking for your round', style: text.bodyLarge)
            else ...[
              Text('Nothing in the van yet', style: text.headlineMedium, textAlign: TextAlign.center),
              const SizedBox(height: Gap.s),
              Text(
                widget.van.signal
                    ? 'Your round shows up here as soon as the shop hands it to you.'
                    : 'No signal, so the shop could not be asked. It is tried again by itself.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Gap.m),
              WorkButton('Ask again', widget.van.refresh, quiet: true),
            ],
            ...notices,
            ?widget.extra,
          ],
        ),
      ),
    );
  }

  List<Widget> _out(TextTheme text) => [
    Text('This phone is not with the shop any more', style: text.headlineMedium, textAlign: TextAlign.center),
    const SizedBox(height: Gap.s),
    Text(switch (widget.van.waiting.length) {
      0 => 'To drive for a shop again, ask it for a new code.',
      final n => 'Ask the shop for a new code. ${plural(n, 'thing')} you did on the round will be sent then.',
    }, textAlign: TextAlign.center),
    if (widget.onCode case final go?) ...[const SizedBox(height: Gap.m), WorkButton('I have a code', () async => go())],
  ];
}
