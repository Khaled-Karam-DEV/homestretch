import 'package:flutter/material.dart';

import '../data/depot.dart';
import '../data/live.dart';
import '../domain/order.dart';
import '../map/town.dart';
import 'look.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'town_map.dart';

/// What a customer's link opens: how many doors before theirs, the van on the
/// map, and at the end the photo. No account, no other names, no other doors.
class CustomerView extends StatefulWidget {
  const CustomerView({required this.town, required this.paths, required this.depot, super.key});
  final Town town;
  final TownPaths paths;
  final CustomerDepot depot;
  @override
  State<CustomerView> createState() => _CustomerViewState();
}

class _CustomerViewState extends State<CustomerView> {
  late final _live = Live<Tracking?>(widget.depot.track, widget.depot.news);

  @override
  void dispose() {
    _live.dispose();
    super.dispose();
  }

  (String, String) _words(Tracking t) => switch (t) {
    Tracking(state: OrderState.delivered, :final takenAt) => (
      'It’s at your door',
      '${t.driver ?? 'The driver'} left it${takenAt == null ? '' : ' at ${clock(takenAt)}'}.',
    ),
    Tracking(state: OrderState.cancelled) => ('Cancelled', '${t.shop.name} cancelled this order.'),
    Tracking(state: OrderState.shelf, returned: final why?) => (
      'Not delivered',
      '${why.toCustomer} ${t.shop.name} will be in touch.',
    ),
    Tracking(state: OrderState.shelf) => ('At the shop', '${t.shop.name} is getting it ready.'),
    Tracking(before: null) => ('In the van', '${t.driver} leaves soon.'),
    Tracking(before: 0) => ('You’re next', '${t.driver} is on the way to you.'),
    Tracking(:final before!) => (plural(before, 'door'), 'before yours. ${t.driver} is bringing it.'),
  };

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _live,
    builder: (context, _) {
      final text = Theme.of(context).textTheme, t = _live.value;
      if (t == null) {
        final (big, small) = _live.known
            ? (
                'This link does not open an order',
                'It may be old, or a letter is missing. Ask the shop to send it again.',
              )
            : _live.lost
            ? ('No answer yet', 'Your phone could not reach the shop. It is tried again by itself.')
            : ('Looking for your order', '');
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(Gap.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(big, style: text.headlineMedium, textAlign: TextAlign.center),
                const SizedBox(height: Gap.s),
                Text(small, textAlign: TextAlign.center),
                if (_live.lost) ...[const SizedBox(height: Gap.m), WorkButton('Try again', _live.ask, quiet: true)],
              ],
            ),
          ),
        );
      }
      Offset at(Place p) => widget.town.metres(p.lat, p.lng);
      final door = at(t.door), shop = at(t.shop.home), van = t.van;
      final (big, small) = _words(t);
      var all = Rect.fromPoints(door, shop);
      if (van != null) {
        // In big steps, so that the map does not follow every metre.
        final p = at(van.place), x = (p.dx / 200).floor() * 200.0, y = (p.dy / 200).floor() * 200.0;
        all = Rect.fromPoints(door, door).expandToInclude(Rect.fromLTWH(x, y, 200, 200));
      }
      final map = Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label: van == null ? 'Map with your door' : 'Map with your door and the van',
              child: TownMap(
                town: widget.town,
                paths: widget.paths,
                show: all,
                padding: const EdgeInsets.fromLTRB(50, 60, 50, 50),
                pins: [Pin(door, PinKind.mine, 'You'), Pin(shop, PinKind.shop, t.shop.name)],
                vans: [if (van != null) MapVan(at(van.place), name: t.driver ?? '', roughly: van.exact ? 0 : 70)],
              ),
            ),
          ),
          // Also the only thing here to reach with Tab. Without one, the demo's three views become a trap for the keyboard.
          Positioned(left: 0, bottom: 0, child: Credit(widget.town.credit)),
          if (_live.lost)
            Positioned(
              left: 12,
              right: 12,
              top: 12,
              child: Notice('No answer right now. This is from ${clock(t.shop.now)}.', icon: Icons.signal_cellular_off),
            ),
        ],
      );
      final words = Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(liveRegion: true, child: Text(big, style: face(44, 800, height: 1.05))),
            const SizedBox(height: 4),
            Text(small, style: text.bodyLarge),
            if (t.state == OrderState.delivered) ...[
              const SizedBox(height: Gap.m),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 380),
                child: FetchedPhoto(widget.depot.photo),
              ),
            ],
            if (t.cash > 0 && (t.state == OrderState.loaded || t.state == OrderState.shelf)) ...[
              const SizedBox(height: Gap.m),
              Text('Have ${euros(t.cash)} ready, please.', style: text.titleMedium),
            ],
            if (van != null && !van.exact) ...[
              const SizedBox(height: Gap.s),
              Text(
                'The van is somewhere in the green ring. You see it exactly once it is on its way to you.',
                style: text.bodySmall,
              ),
            ],
            const SizedBox(height: Gap.m),
            const Divider(color: Tone.kerb, height: 1),
            const SizedBox(height: Gap.m),
            Text('Order ${t.number} for ${t.customer}, ${t.street}', style: text.titleMedium),
            Text(t.items),
          ],
        ),
      );
      return LayoutBuilder(
        builder: (context, box) => box.maxHeight < 520 && box.maxWidth > 640
            ? Row(
                children: [
                  Expanded(child: map),
                  SizedBox(width: 340, child: SingleChildScrollView(child: words)),
                ],
              )
            : Column(
                children: [
                  Expanded(child: map),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: box.maxHeight * .64),
                    child: SingleChildScrollView(child: words),
                  ),
                ],
              ),
      );
    },
  );
}
