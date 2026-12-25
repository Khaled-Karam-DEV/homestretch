import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../data/demo_day.dart';
import '../domain/order.dart';
import '../map/town.dart';
import 'customer_view.dart';
import 'door_picture.dart';
import 'driver_view.dart';
import 'look.dart';
import 'parts.dart';
import 'shop_view.dart';
import 'street_painter.dart';

/// The whole shop on one screen: the three views of the same day. On a wide
/// window side by side, on a phone one at a time.
class DemoPage extends StatefulWidget {
  const DemoPage({required this.town, required this.paths, this.draw = doorPhoto, super.key});
  final Town town;
  final TownPaths paths;
  final DrawDoor draw;
  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> with SingleTickerProviderStateMixin {
  DemoDay? _day;
  Order? _followed;
  int _tab = 1;
  int _days = 0;
  late final Ticker _ticker; // made at once: made late, it would be made while closing
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    unawaited(_begin());
    unawaited(_ticker.start());
  }

  Future<void> _begin() async {
    final old = _day;
    if (old != null) setState(() => _day = null);
    final day = await DemoDay.open(widget.town, widget.draw);
    old?.close();
    if (!mounted) return day.close();
    setState(() {
      _day = day;
      _followed = day.followed;
      _days++;
    });
  }

  void _tick(Duration t) {
    _day?.tick(t - _last);
    _last = t;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _day?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final day = _day;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: day == null
            ? const Center(child: Text('Opening the shop'))
            : LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 1100;
                  final shop = ShopView(
                    key: ValueKey('shop$_days'),
                    town: widget.town,
                    paths: widget.paths,
                    depot: day.shop,
                    demo: true,
                    onFollow: (o) => setState(() {
                      _followed = o;
                      _tab = 2;
                    }),
                  );
                  final driver = DriverView(
                    key: ValueKey('driver$_days'),
                    town: widget.town,
                    paths: widget.paths,
                    van: day.ife.van,
                    fix: day.ife.fix,
                    now: day.now,
                    takePhoto: (o) => day.draw(o.number),
                    busy: (yes) => day.holds += yes ? 1 : -1,
                    extra: _DriverExtras(day),
                    atEnd: WorkButton('Start the day again', _begin),
                  );
                  final customer = CustomerView(
                    key: ValueKey('customer$_days${_followed!.id}'),
                    town: widget.town,
                    paths: widget.paths,
                    depot: day.customer(_followed!),
                  );
                  final views = [shop, driver, customer];
                  return Column(
                    children: [
                      _Strip(day: day, tab: wide ? null : _tab, onTab: (i) => setState(() => _tab = i), again: _begin),
                      Expanded(
                        child: wide
                            ? Row(
                                children: [
                                  Expanded(
                                    child: _Pane(title: 'Shop', key: const ValueKey(0), child: shop),
                                  ),
                                  const VerticalDivider(width: 4, thickness: 4, color: Tone.tarmac),
                                  SizedBox(
                                    width: min(430, box.maxWidth * .3),
                                    child: _Pane(title: 'Driver', key: const ValueKey(1), child: driver),
                                  ),
                                  const VerticalDivider(width: 4, thickness: 4, color: Tone.tarmac),
                                  SizedBox(
                                    width: min(390, box.maxWidth * .26),
                                    child: _Pane(title: 'Customer', key: const ValueKey(2), child: customer),
                                  ),
                                ],
                              )
                            : IndexedStack(
                                index: _tab,
                                children: [
                                  for (final (i, v) in views.indexed)
                                    TickerMode(
                                      enabled: i == _tab,
                                      child: _Pane(key: ValueKey(i), front: i == _tab, child: v),
                                    ),
                                ],
                              ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}

/// A view with its own way back and its own messages, so that a sheet opened in
/// one of them stays there.
class _Pane extends StatefulWidget {
  const _Pane({required this.child, this.title, this.front = true, super.key});
  final Widget child;
  final String? title;
  final bool front;
  @override
  State<_Pane> createState() => _PaneState();
}

class _PaneState extends State<_Pane> {
  final _nav = GlobalKey<NavigatorState>();
  final _child = ValueNotifier<Widget>(const SizedBox());

  @override
  void didUpdateWidget(_Pane oldWidget) {
    super.didUpdateWidget(oldWidget);
    scheduleMicrotask(() {
      if (mounted) _child.value = widget.child;
    });
  }

  @override
  void initState() {
    super.initState();
    _child.value = widget.child;
  }

  @override
  void dispose() {
    _child.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => MediaQuery(
      data: MediaQuery.of(context).copyWith(size: box.biggest),
      child: ScaffoldMessenger(
        child: NavigatorPopHandler(
          enabled: widget.front,
          // Android's Back reaches the hidden views too.
          onPopWithResult: (_) {
            if (widget.front) unawaited(_nav.currentState?.maybePop());
          },
          child: Navigator(
            key: _nav,
            // Or Tab would never come out of this view.
            routeTraversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                resizeToAvoidBottomInset: false,
                body: ValueListenableBuilder(valueListenable: _child, builder: (_, child, _) => child),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The demo's own strip: which view, stop, begin again.
class _Strip extends StatelessWidget {
  const _Strip({required this.day, required this.tab, required this.onTab, required this.again});
  final DemoDay day;
  final int? tab;
  final ValueChanged<int> onTab;
  final Future<void> Function() again;

  @override
  Widget build(BuildContext context) => Material(
    color: Tone.tarmac,
    child: SizedBox(
      height: 54,
      child: Row(
        children: [
          IconButton(
            style: onDark,
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back, color: Tone.paint),
            tooltip: 'Leave the demo',
          ),
          if (tab == null)
            Expanded(
              child: Text(
                'Three people, one round: the shop, the driver, the customer',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: face(17, 700, color: Tone.paint),
              ),
            )
          else
            for (final (i, name) in const ['Shop', 'Driver', 'Customer'].indexed)
              Expanded(
                flex: name.length + 3,
                child: Semantics(
                  button: true,
                  selected: i == tab,
                  child: InkWell(
                    focusColor: Tone.paint.withValues(alpha: .35),
                    onTap: () => onTab(i),
                    child: Column(
                      children: [
                        Expanded(
                          child: Center(
                            child: FittedBox(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 4),
                                child: Text(name, style: face(16, i == tab ? 800 : 600, color: Tone.paint)),
                              ),
                            ),
                          ),
                        ),
                        // The line painted under the one you are in.
                        Container(height: 5, color: i == tab ? Tone.yellow : Colors.transparent),
                      ],
                    ),
                  ),
                ),
              ),
          ValueListenableBuilder(
            valueListenable: day.paused,
            builder: (_, still, _) => IconButton(
              style: onDark,
              onPressed: () => day.paused.value = !still,
              icon: Icon(still ? Icons.play_arrow : Icons.pause, color: Tone.paint),
              tooltip: still ? 'Let the vans drive' : 'Stop the vans',
            ),
          ),
          if (tab == null)
            IconButton(
              style: onDark,
              onPressed: again,
              icon: const Icon(Icons.replay, color: Tone.paint),
              tooltip: 'Start the day again',
            ),
        ],
      ),
    ),
  );
}

/// Ife's signal, for the visitor to cut, and what Ife does alone.
class _DriverExtras extends StatelessWidget {
  const _DriverExtras(this.day);
  final DemoDay day;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Flex(
      direction: large(context) ? Axis.vertical : Axis.horizontal,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          flex: large(context) ? 0 : 1,
          fit: large(context) ? FlexFit.loose : FlexFit.tight,
          child: ValueListenableBuilder(
            valueListenable: day.ife.standing,
            builder: (_, s, _) => Text(
              s == null ? 'Demo: the van drives itself' : 'Demo: Ife does it in $s s, unless you do',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ),
        ValueListenableBuilder(
          valueListenable: day.ife.signal,
          builder: (_, on, _) => TextButton.icon(
            onPressed: () => day.ife.setSignal(on: !on),
            icon: Icon(on ? Icons.signal_cellular_off : Icons.signal_cellular_alt, size: 18),
            label: Text(on ? 'Cut the signal' : 'Signal back'),
          ),
        ),
      ],
    ),
  );
}
