import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'look.dart';

/// A button that takes one tap at a time: while the work runs, more taps do nothing.
class WorkButton extends StatefulWidget {
  const WorkButton(this.label, this.work, {this.icon, this.quiet = false, super.key});
  final String label;
  final Future<void> Function()? work;
  final IconData? icon;
  final bool quiet;
  @override
  State<WorkButton> createState() => _WorkButtonState();
}

class _WorkButtonState extends State<WorkButton> {
  bool _busy = false;
  Future<void> _go() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.work!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final press = widget.work == null || _busy ? null : _go;
    final child = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (widget.icon != null) ...[Icon(widget.icon, size: 22), const SizedBox(width: 10)],
        Flexible(child: Text(widget.label, textAlign: TextAlign.center)),
      ],
    );
    return widget.quiet ? OutlinedButton(onPressed: press, child: child) : FilledButton(onPressed: press, child: child);
  }
}

/// One line that says how things stand.
class Notice extends StatelessWidget {
  const Notice(this.text, {this.icon, this.bad = false, this.action, super.key});
  final String text;
  final IconData? icon;
  final bool bad;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
      decoration: BoxDecoration(color: bad ? Tone.red : Tone.tarmacDark, borderRadius: Gap.radius),
      child: Row(
        children: [
          if (icon != null) ...[Icon(icon, size: 20, color: Tone.paint), const SizedBox(width: 10)],
          Expanded(
            child: Text(text, style: face(15, 600, color: Tone.paint)),
          ),
          ?action,
        ],
      ),
    ),
  );
}

/// The credit the map data asks for: always in the corner, readable without a tap.
class Credit extends StatelessWidget {
  const Credit(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () => _about(context),
        child: Container(
          // Small to look at, large enough to tap.
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          alignment: Alignment.bottomLeft,
          child: Container(
            color: Tone.paint.withValues(alpha: .86),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(text, style: face(12, 500, height: 1.2), textScaler: TextScaler.noScaling),
          ),
        ),
      ),
    ),
  );

  static void _about(BuildContext context) => unawaited(
    showSlab<void>(
      context,
      (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('The map', style: Theme.of(context).textTheme.headlineMedium),
          const SizedBox(height: Gap.s),
          const Text(
            'It is drawn from the data of OpenStreetMap and its contributors, which anybody may use under the Open Database Licence.',
          ),
          const SizedBox(height: Gap.s),
          SelectableText('openstreetmap.org/copyright', style: face(17, 700)),
          const SizedBox(height: Gap.m),
          WorkButton('Licences in this app', () async => showLicensePage(context: context), quiet: true),
        ],
      ),
    ),
  );
}

/// The number of a door, the way the road shows it.
class DoorNumber extends StatelessWidget {
  const DoorNumber(this.text, {this.color = Tone.paint, this.ink = Tone.ink, super.key});
  final String text;
  final Color color, ink;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
    padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: color,
      borderRadius: Gap.radius,
      border: Border.all(color: Tone.tarmac, width: 2),
    ),
    child: Text(text, style: face(17, 800, color: ink, height: 1.2)),
  );
}

/// A code in groups of five, to read out or to copy.
class CodeWords extends StatelessWidget {
  const CodeWords(this.code, {super.key});
  final String code;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(spaced(code), style: face(28, 800), textAlign: TextAlign.center),
      Align(
        child: TextButton.icon(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: spaced(code)));
            if (context.mounted) say(context, 'Code copied.');
          },
          icon: const Icon(Icons.copy, size: 18),
          label: const Text('Copy the code'),
        ),
      ),
    ],
  );
}

/// A code in groups of five, easier to read out loud.
String spaced(String code) =>
    [for (var i = 0; i < code.length; i += 5) code.substring(i, i + 5 > code.length ? code.length : i + 5)].join(' ');

class PhotoBox extends StatelessWidget {
  const PhotoBox(this.photo, {this.label = 'Photo of the delivery', super.key});
  final Uint8List photo;
  final String label;
  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: Gap.radius,
    child: Image.memory(
      photo,
      fit: BoxFit.contain,
      gaplessPlayback: true,
      semanticLabel: label,
      errorBuilder: (_, _, _) => Container(
        color: Tone.stone,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(Gap.m),
        child: const Text('This photo could not be opened.'),
      ),
    ),
  );
}

/// A photo that has to be fetched first.
class FetchedPhoto extends StatefulWidget {
  const FetchedPhoto(this.fetch, {super.key});
  final Future<Uint8List?> Function() fetch;
  @override
  State<FetchedPhoto> createState() => _FetchedPhotoState();
}

class _FetchedPhotoState extends State<FetchedPhoto> {
  late Future<Uint8List?> _photo = widget.fetch();
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _photo,
    builder: (context, s) => AnimatedSize(
      duration: calm(context) ? Duration.zero : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: switch (s) {
        AsyncSnapshot(data: final photo?) => PhotoBox(photo),
        AsyncSnapshot(connectionState: ConnectionState.done) => Row(
          children: [
            const Expanded(child: Text('The photo did not come through.')),
            TextButton(
              onPressed: () => setState(() {
                _photo = widget.fetch();
              }),
              child: const Text('Try again'),
            ),
          ],
        ),
        _ => const SizedBox(height: 120, child: Center(child: Text('Fetching the photo'))),
      },
    ),
  );
}

/// True when the person asked their phone for less movement.
bool calm(BuildContext context) => MediaQuery.disableAnimationsOf(context);

/// True when the letters are so large that two things no longer fit side by side.
bool large(BuildContext context) => MediaQuery.textScalerOf(context).scale(16) > 21;

/// A sheet from the bottom of this pane, not taller than most of it.
Future<T?> showSlab<T>(BuildContext context, WidgetBuilder build) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  backgroundColor: Tone.paving,
  barrierColor: Tone.ink.withValues(alpha: .45),
  shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(6))),
  constraints: const BoxConstraints(maxWidth: 560),
  sheetAnimationStyle: calm(context) ? AnimationStyle.noAnimation : null,
  builder: (context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
      child: build(context),
    ),
  ),
);

void say(BuildContext context, String words) => ScaffoldMessenger.of(context)
  ..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(words)));

String plural(int n, String one, [String? many]) => '$n ${n == 1 ? one : many ?? '${one}s'}';

String distance(double metres) => metres >= 950
    ? '${(metres / 1000).toStringAsFixed(1)} km'
    : '${metres >= 100 ? (metres / 50).round() * 50 : (metres / 10).round() * 10} m';
