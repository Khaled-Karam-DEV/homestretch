import 'package:flutter/material.dart';

import '../data/depot.dart';
import '../map/town.dart';
import 'look.dart';

class StartPage extends StatelessWidget {
  const StartPage({required this.town, required this.depot, super.key});
  final Town town;
  final Depot depot;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(Gap.l),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Homestretch', style: text.headlineLarge),
                  const SizedBox(height: Gap.s),
                  Text('Your whole round, on one straight street.', style: text.bodyLarge),
                  const SizedBox(height: Gap.l),
                  FutureBuilder(
                    future: depot.shopName(),
                    builder: (context, shop) => Text('${shop.data ?? ''}, ${town.name}', style: text.bodyMedium),
                  ),
                  Text(town.credit, style: text.bodySmall),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
