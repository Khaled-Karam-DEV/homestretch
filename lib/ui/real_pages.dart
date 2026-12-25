import 'dart:async';

import 'package:flutter/material.dart';

import '../data/depot.dart';
import '../data/keep.dart';
import '../data/phone.dart';
import '../data/supabase_depot.dart';
import '../data/van.dart';
import '../domain/refusal.dart';
import '../map/town.dart';
import 'customer_view.dart';
import 'driver_view.dart';
import 'look.dart';
import 'parts.dart';
import 'street_painter.dart';
import 'town_map.dart';

/// The driver's phone: the real van, with GPS and the camera.
class DriverPage extends StatefulWidget {
  const DriverPage({required this.town, required this.paths, required this.wire, this.onCode, super.key});
  final Town town;
  final TownPaths paths;
  final Wire wire;
  final VoidCallback? onCode;
  @override
  State<DriverPage> createState() => _DriverPageState();
}

class _DriverPageState extends State<DriverPage> with WidgetsBindingObserver {
  final _place = PhonePlace();
  Van? _van;
  String? _trouble;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_open());
  }

  Future<void> _open() async {
    final Keep keep;
    try {
      keep = await openKeep(widget.wire.client.auth.currentUser?.id ?? '');
    } on Object {
      // Without its memory the app could lose a delivery, so it does not start.
      if (!mounted) return;
      return setState(
        () => _trouble =
            'The app can’t save anything on this phone, so a delivery could be lost. Free some space, then try again.',
      );
    }
    final van = Van(SupabaseDriver(widget.wire), keep);
    if (!mounted) return van.dispose();
    van.addListener(() {
      // Asked for only once there is a round to follow.
      final r = van.load?.round;
      if (r != null && r.left && !r.over) {
        unawaited(_place.start());
      } else {
        _place.stop();
      }
    });
    _place.fix.addListener(() {
      if (_place.fix.value case final f?) unawaited(van.seen(f));
    });
    setState(() => _van = van);
    await van.open();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_van?.send().then((_) => _van?.refresh()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _place.dispose();
    _van?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: _van == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(Gap.l),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_trouble ?? 'Looking for your round', textAlign: TextAlign.center),
                    if (_trouble != null) ...[
                      const SizedBox(height: Gap.m),
                      WorkButton('Try again', _open, quiet: true),
                    ],
                  ],
                ),
              ),
            )
          : DriverView(
              town: widget.town,
              paths: widget.paths,
              van: _van!,
              fix: _place.fix,
              noPlace: _place.trouble,
              takePhoto: takePhoto,
              onCode: widget.onCode,
            ),
    ),
  );
}

/// What a customer's link opens.
class LinkPage extends StatefulWidget {
  const LinkPage({required this.town, required this.paths, required this.wire, required this.token, super.key});
  final Town town;
  final TownPaths paths;
  final Wire wire;
  final String token;
  @override
  State<LinkPage> createState() => _LinkPageState();
}

class _LinkPageState extends State<LinkPage> {
  late final _order = SupabaseCustomer(widget.wire, widget.token);
  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: CustomerView(town: widget.town, paths: widget.paths, depot: _order),
    ),
  );
}

/// A code from the shop: makes this the phone of a driver, or of the shop.
class CodePage extends StatefulWidget {
  const CodePage({required this.wire, required this.onIn, super.key});
  final Wire wire;
  final ValueChanged<String> onIn;
  @override
  State<CodePage> createState() => _CodePageState();
}

class _CodePageState extends State<CodePage> {
  final _code = TextEditingController();
  String? _wrong;
  bool _alone = false;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _use() async {
    if (_code.text.trim().isEmpty) return setState(() => _wrong = 'Write the code the shop gave you.');
    try {
      await widget.wire.signIn();
      final j = await widget.wire.map('use_code', {'code': _code.text});
      final no = Wire.answer(j);
      // The last try may have worked, and only its answer got lost.
      final role = no == Refusal.alreadyIn ? await widget.wire.role() : j['role'] as String?;
      if (!mounted) return;
      if (role == null) return setState(() => _wrong = no?.words ?? Refusal.badCode.words);
      if (j['alone'] == true) return setState(() => _alone = true);
      widget.onIn(role);
    } on Unreachable {
      if (mounted) setState(() => _wrong = 'No answer. Check your signal, then try again.');
    }
  }

  @override
  Widget build(BuildContext context) => _FormPage(
    title: _alone ? 'The shop is yours' : 'I have a code',
    back: !_alone,
    children: _alone
        ? [
            const Text(
              'Every other phone that had the shop open is out now. Look through your drivers, and remove any you do not know.',
            ),
            const SizedBox(height: Gap.l),
            WorkButton('Go to the shop', () async => widget.onIn('owner')),
          ]
        : [
            const Text('The shop makes it for you under “Drivers and codes”.'),
            const SizedBox(height: Gap.m),
            TextField(
              controller: _code,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 30,
              textCapitalization: TextCapitalization.characters,
              style: face(24, 800),
              decoration: InputDecoration(labelText: 'Code', counterText: '', errorText: _wrong, errorMaxLines: 3),
              onSubmitted: (_) => _use(),
            ),
            const SizedBox(height: Gap.m),
            WorkButton('Go in', _use),
          ],
  );
}

class OpenShopPage extends StatefulWidget {
  const OpenShopPage({required this.town, required this.paths, required this.wire, required this.onIn, super.key});
  final Town town;
  final TownPaths paths;
  final Wire wire;
  final ValueChanged<String> onIn;
  @override
  State<OpenShopPage> createState() => _OpenShopPageState();
}

class _OpenShopPageState extends State<OpenShopPage> {
  final _shop = TextEditingController(), _you = TextEditingController(), _street = TextEditingController();
  Offset? _place;
  String? _wrong, _key;

  @override
  void dispose() {
    _shop.dispose();
    _you.dispose();
    _street.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    if (_shop.text.trim().isEmpty || _you.text.trim().isEmpty || _place == null) {
      return setState(() => _wrong = 'A shop needs its name, yours, and its place on the map.');
    }
    final (lat, lng) = widget.town.degrees(_place!);
    try {
      await widget.wire.signIn();
      final j = await widget.wire.map('open_shop', {
        'shop_name': _shop.text,
        'owner_name': _you.text,
        'at_lat': lat,
        'at_lng': lng,
      });
      if (Wire.answer(j) == Refusal.alreadyIn) {
        final role = await widget.wire.role();
        if (role != null && mounted) return widget.onIn(role);
      }
      final no = Wire.answer(j);
      if (!mounted) return;
      setState(() {
        _wrong = no?.words;
        _key = j['code'] as String?;
      });
    } on Unreachable {
      if (mounted) setState(() => _wrong = 'No answer. Check your signal, then try again.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_key case final k?) {
      return _FormPage(
        title: 'Your shop is open',
        back: false,
        children: [
          const Text(
            'Write this code on paper and keep it like a key. It is not shown again. If this phone is lost or stolen, it opens your shop on another one and puts every other phone out.',
          ),
          const SizedBox(height: Gap.l),
          CodeWords(k),
          const SizedBox(height: Gap.l),
          WorkButton('I wrote it down', () async {
            try {
              await widget.wire.map('first_code', {'kept': true});
            } on Unreachable {
              // The shop's page asks again.
            }
            if (mounted) widget.onIn('owner');
          }),
        ],
      );
    }
    return _FormPage(
      title: 'Open your shop',
      children: [
        TextField(
          controller: _shop,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Name of the shop', counterText: ''),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _you,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Your name', counterText: ''),
        ),
        const SizedBox(height: Gap.m),
        Text(
          'Tap where the shop stands, or type its street. The map in this version of the app is ${widget.town.name}.',
        ),
        const SizedBox(height: Gap.s),
        TextField(
          controller: _street,
          maxLength: 60,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Street of the shop', counterText: ''),
          onChanged: (s) => setState(() => _place = widget.town.middleOf(s) ?? _place),
        ),
        const SizedBox(height: Gap.s),
        SizedBox(
          height: 260,
          child: Stack(
            children: [
              Positioned.fill(
                child: TownMap(
                  town: widget.town,
                  paths: widget.paths,
                  onPick: (p) => setState(() => _place = widget.town.contains(p) ? p : _place),
                  pins: [if (_place case final p?) Pin(p, PinKind.mine, 'Shop')],
                ),
              ),
              Positioned(left: 0, bottom: 0, child: Credit(widget.town.credit)),
            ],
          ),
        ),
        if (_wrong case final w?) ...[const SizedBox(height: Gap.s), Text(w, style: face(16, 600, color: Tone.red))],
        const SizedBox(height: Gap.m),
        WorkButton('Open the shop', _open),
      ],
    );
  }
}

class _FormPage extends StatelessWidget {
  const _FormPage({required this.title, required this.children, this.back = true});
  final String title;
  final bool back;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: back,
    child: Scaffold(
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (back)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back),
                        tooltip: 'Back',
                      ),
                    ),
                  Text(title, style: Theme.of(context).textTheme.headlineLarge),
                  const SizedBox(height: Gap.s),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
