import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/act.dart';
import '../domain/order.dart';
import '../map/town.dart';
import 'look.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'town_map.dart';

/// A new order. The door is a place on the map, so it needs no address service.
class NewOrder extends StatefulWidget {
  const NewOrder({required this.town, required this.paths, required this.home, required this.send, super.key});
  final Town town;
  final TownPaths paths;
  final Offset home;
  final Future<bool> Function(AddOrder) send;
  @override
  State<NewOrder> createState() => _NewOrderState();
}

/// Cents, or null when it is not a sum of money. "12", "12.5" and "12,50" are.
int? centsOf(String s) {
  final t = s.trim().replaceAll('€', '').replaceAll(',', '.').trim();
  if (t.isEmpty) return 0;
  final m = RegExp(r'^(\d{1,5})(?:\.(\d{1,2}))?$').firstMatch(t);
  if (m == null) return null;
  return int.parse(m[1]!) * 100 + int.parse((m[2] ?? '0').padRight(2, '0'));
}

class _NewOrderState extends State<NewOrder> {
  final _form = GlobalKey<FormState>();
  final _who = TextEditingController(), _street = TextEditingController(), _items = TextEditingController();
  final _note = TextEditingController(), _cash = TextEditingController();
  Offset? _place;
  String _suggested = '';
  bool _missing = false, _tapped = false, _pressed = false;
  AddOrder? _tried; // the same act is sent again after a lost answer

  @override
  void dispose() {
    for (final c in [_who, _street, _items, _note, _cash]) {
      c.dispose();
    }
    super.dispose();
  }

  void _pick(Offset p) => setState(() {
    if (!widget.town.contains(p)) return;
    _place = p;
    _tapped = true;
    _missing = false;
    _tried = null;
    final name = widget.town.streetAt(p) ?? '';
    // Fills the street in, but never over something typed by hand.
    if (_street.text.isEmpty || _street.text == _suggested) _street.text = name;
    _suggested = name;
  });

  void _typed(String s) {
    if (_tapped) return;
    setState(() => _place = widget.town.middleOf(s));
  }

  Future<void> _save() async {
    final fine = _form.currentState!.validate();
    setState(() {
      _pressed = true;
      _missing = _place == null;
    });
    if (!fine || _place == null) return;
    final (lat, lng) = widget.town.degrees(_place!);
    final a = _tried ??= AddOrder(
      customer: _who.text.trim(),
      street: _street.text.trim(),
      items: _items.text.trim(),
      note: _note.text.trim(),
      place: Place(lat, lng),
      cash: centsOf(_cash.text)!,
    );
    if (await widget.send(a) && mounted) Navigator.pop(context, a);
  }

  late final _typing = Listenable.merge([_who, _items, _note, _cash]);
  bool get _empty => [_who, _items, _note, _cash].every((c) => c.text.trim().isEmpty);

  Future<void> _leave() async {
    final go = await showSlab<bool>(
      context,
      (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Leave this order?', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: Gap.s),
          const Text('It is not on the shelf yet. What you wrote will be gone.'),
          const SizedBox(height: Gap.m),
          WorkButton('Keep writing', () async => Navigator.pop(context, false)),
          const SizedBox(height: Gap.s),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Leave it')),
        ],
      ),
    );
    if ((go ?? false) && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    String? needed(String? s, String words) => (s ?? '').trim().isEmpty ? words : null;
    final map = Stack(
      children: [
        Positioned.fill(
          child: Semantics(
            label: 'Map. Tap the customer’s door, or type its street below',
            child: TownMap(
              town: widget.town,
              paths: widget.paths,
              show: Rect.fromCenter(center: widget.home, width: 700, height: 500),
              onPick: _pick,
              pins: [if (_place case final p?) Pin(p, PinKind.picked, 'Door'), Pin(widget.home, PinKind.shop, 'Shop')],
            ),
          ),
        ),
        Positioned(left: 0, bottom: 0, child: Credit(widget.town.credit)),
        if (!_tapped)
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: Notice(
              _place == null ? 'Tap the customer’s door on the map' : 'On that street. Tap the map to show the door',
              bad: _missing && _place == null,
              icon: Icons.touch_app_outlined,
            ),
          ),
      ],
    );
    final form = Form(
      key: _form,
      autovalidateMode: _pressed ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
      onChanged: () => _tried = null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextFormField(
            controller: _who,
            maxLength: 60,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Customer', counterText: ''),
            validator: (s) => needed(s, 'Who is it for?'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _street,
            onChanged: _typed,
            maxLength: 60,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Street and house', counterText: ''),
            validator: (s) => needed(s, 'Which street?'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _items,
            maxLength: 200,
            minLines: 1,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'What is in it', counterText: ''),
            validator: (s) => needed(s, 'What does the driver carry?'),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _note,
            maxLength: 140,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Door note, if any',
              hintText: 'Green door, ring twice',
              helperText: 'Short ones are painted on the driver’s road',
              counterText: '',
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _cash,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [LengthLimitingTextInputFormatter(9)],
            decoration: const InputDecoration(labelText: 'Cash to collect, if any', prefixText: '€ '),
            validator: (s) => switch (centsOf(s ?? '')) {
              null => 'Write a sum like 23.40',
              > 500000 => '€5,000 is the most',
              _ => null,
            },
          ),
          const SizedBox(height: Gap.m),
          WorkButton('Put it on the shelf', _save),
        ],
      ),
    );
    return ListenableBuilder(
      listenable: _typing,
      builder: (context, page) => PopScope(
        canPop: _empty,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(_leave());
        },
        child: page!,
      ),
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 16, 4),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.arrow_back),
                      tooltip: 'Back',
                    ),
                    Expanded(child: Text('New order', style: text.headlineMedium)),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => box.maxWidth >= 720
                      ? Row(
                          children: [
                            Expanded(child: map),
                            SizedBox(
                              width: 360,
                              child: SingleChildScrollView(padding: _pad, child: form),
                            ),
                          ],
                        )
                      : Column(
                          children: [
                            // The keyboard needs the room more than the map does.
                            SizedBox(
                              height: MediaQuery.viewInsetsOf(context).bottom > 0
                                  ? 0
                                  : (box.maxHeight * .42).clamp(150, 420),
                              child: map,
                            ),
                            Expanded(
                              child: SingleChildScrollView(padding: _pad, child: form),
                            ),
                          ],
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static const _pad = EdgeInsets.all(16);
}
