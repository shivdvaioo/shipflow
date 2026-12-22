import 'package:shipflow_bench/shipflow_bench.dart';
import 'package:wonders/main.dart' as app;

/// Benchmarks an app ShipFlow was not written for: gskinner's Wonderous, with
/// asynchronous startup behind a native splash screen, go_router, dependency
/// injection and about 30 packages. The app itself is not changed.
void main() => runShipflowBench(
  start: app.main,
  screens: [
    BenchScreen.link('details', '/home/wonder/colosseum?t=0', home: '/home'),
    BenchScreen.link('gallery', '/home/wonder/colosseum?t=1', home: '/home'),
    BenchScreen.link(
      'timeline',
      '/home/timeline?type=colosseum',
      home: '/home',
    ),
  ],
);
