import 'package:flutter/material.dart';

import '../map/town.dart';
import '../map/unroll.dart';
import 'look.dart';
import 'parts.dart';
import 'street_painter.dart';

/// The first page. The road leads to the one thing to do.
class StartPage extends StatelessWidget {
  const StartPage({
    required this.town,
    required this.paths,
    required this.onDemo,
    this.onShop,
    this.onCode,
    this.trouble,
    super.key,
  });
  final Town town;
  final TownPaths paths;
  final VoidCallback onDemo;
  final VoidCallback? onShop, onCode;
  final String? trouble;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          final low = box.maxHeight < 480 && box.maxWidth > 600, wide = low || box.maxWidth > 860;
          final words = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Homestretch', style: face(wide && !low ? 64 : 44, 800, height: 1)),
              const SizedBox(height: Gap.s),
              Text(
                'For shops that deliver with their own drivers. The whole round is one straight street, '
                'and every door is proven with a photo.',
                style: text.bodyLarge,
              ),
              const SizedBox(height: Gap.l),
              SizedBox(width: double.infinity, child: WorkButton('See a shop’s morning', () async => onDemo())),
              const SizedBox(height: Gap.s),
              Text('An invented shop, no sign-up.', style: text.bodySmall),
              if (onShop != null) ...[
                const SizedBox(height: Gap.m),
                Wrap(
                  spacing: Gap.s,
                  runSpacing: Gap.s,
                  children: [
                    OutlinedButton(onPressed: onShop, child: const Text('Open your shop')),
                    OutlinedButton(onPressed: onCode, child: const Text('I have a code')),
                  ],
                ),
              ],
              if (trouble case final t?) ...[
                const SizedBox(height: Gap.m),
                Notice(t, bad: true, icon: Icons.error_outline),
              ],
            ],
          );
          final road = _Road(town, paths);
          return wide
              ? Row(
                  children: [
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          padding: EdgeInsets.all(low ? 24 : 48),
                          child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 460), child: words),
                        ),
                      ),
                    ),
                    Expanded(child: road),
                  ],
                )
              : Column(
                  children: [
                    Expanded(child: road),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: box.maxHeight * .74),
                      child: SafeArea(
                        top: false,
                        child: SingleChildScrollView(padding: const EdgeInsets.all(20), child: words),
                      ),
                    ),
                  ],
                );
        },
      ),
    );
  }
}

/// One stretch of the real town, with the note of a door on it.
class _Road extends StatelessWidget {
  _Road(this.town, this.paths);
  final Town town;
  final TownPaths paths;
  late final _unroll = Unroll(town, town.streets.drive(const [Offset(-324, -131), Offset(-247, 13), Offset(101, 370)]));

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: ExcludeSemantics(
          child: CustomPaint(
            painter: StreetPainter(
              town: paths,
              unroll: _unroll,
              turns: const [],
              doors: [
                Door(number: 1, at: _unroll.stops[1], right: true, words: const ['RING', 'TWICE']),
              ],
              van: _unroll.metresAt(1) - 34,
              straight: 1,
              padding: const EdgeInsets.only(top: 8, bottom: 10),
            ),
          ),
        ),
      ),
      Positioned(left: 0, bottom: 0, child: Credit(town.credit)),
    ],
  );
}
