import 'package:flutter/material.dart';

import 'shop.dart';

/// Deliberately bad code: the profiler's self-test expects to find an
/// expensive build, needless rebuilds and a leak here. The shop never links to
/// this screen, so release builds do not contain it.
class FlawedScreen extends StatefulWidget {
  const FlawedScreen({required this.cart, super.key});

  final Cart cart;

  @override
  State<FlawedScreen> createState() => _FlawedScreenState();
}

class _FlawedScreenState extends State<FlawedScreen>
    with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();

  @override
  void initState() {
    super.initState();
    // Flaw: never removed, so the cart keeps every visited screen alive.
    widget.cart.addListener(_onCartChanged);
    // Flaw: rebuilds the whole screen for one small animation.
    _spin.addListener(() => setState(() {}));
  }

  void _onCartChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: RotationTransition(turns: _spin, child: const Icon(Icons.sync)),
    ),
    body: ListView(
      children: [
        for (var i = 0; i < 8; i++)
          FlawedPrice(seed: i, indent: 16 * _spin.value),
      ],
    ),
  );
}

class FlawedPrice extends StatelessWidget {
  const FlawedPrice({required this.seed, required this.indent, super.key});

  final int seed;
  final double indent;

  @override
  Widget build(BuildContext context) =>
      // Flaw: measures every row twice whenever its size changes.
      IntrinsicHeight(
        child: ListTile(
          contentPadding: EdgeInsets.only(left: indent),
          title: Text('Cheapest: ${cheapestOf(seed)}'),
        ),
      );
}

/// Flaw: sorts the catalogue many times over, on every build.
@pragma('vm:never-inline')
String cheapestOf(int seed) {
  var best = '';
  for (var i = 0; i < 8; i++) {
    final sorted = [...catalogue]
      ..sort((a, b) => (a.cents ^ (seed + i)).compareTo(b.cents ^ (seed + i)));
    best = formatPrice(sorted.first.cents);
  }
  return best;
}
