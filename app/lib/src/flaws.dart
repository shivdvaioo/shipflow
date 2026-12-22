import 'dart:async';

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

  // Flaw: gets longer with every visit.
  static final visits = <DateTime>[];

  @override
  void initState() {
    super.initState();
    visits.add(DateTime.now());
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
        const FlawedClock(),
        const FlawedFeed(),
        const FlawedNote(),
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
          // Flaw: overlapping content in Opacity needs an offscreen buffer.
          trailing: Opacity(
            opacity: 0.5,
            child: Stack(children: [const Icon(Icons.sell), Text('$seed')]),
          ),
        ),
      );
}

class FlawedClock extends StatefulWidget {
  const FlawedClock({super.key});

  @override
  State<FlawedClock> createState() => _FlawedClockState();
}

class _FlawedClockState extends State<FlawedClock> {
  // ignore: unused_field
  late final Timer _tick;
  int seconds = 0;

  @override
  void initState() {
    super.initState();
    // Flaw: never cancelled.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => seconds++);
  }

  @override
  Widget build(BuildContext context) => const Text('Clock');
}

final _orders = StreamController<int>.broadcast();

class FlawedFeed extends StatefulWidget {
  const FlawedFeed({super.key});

  @override
  State<FlawedFeed> createState() => _FlawedFeedState();
}

class _FlawedFeedState extends State<FlawedFeed> {
  // ignore: unused_field, cancel_subscriptions
  late final StreamSubscription<int> _newOrders;
  int count = 0;

  @override
  void initState() {
    super.initState();
    // Flaw: never cancelled.
    _newOrders = _orders.stream.listen((order) => count += order);
  }

  @override
  Widget build(BuildContext context) => const Text('Feed');
}

class FlawedNote extends StatefulWidget {
  const FlawedNote({super.key});

  @override
  State<FlawedNote> createState() => _FlawedNoteState();
}

class _FlawedNoteState extends State<FlawedNote> {
  // Flaw: never disposed.
  final _note = TextEditingController(text: 'Note');

  @override
  Widget build(BuildContext context) => Text(_note.text);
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
