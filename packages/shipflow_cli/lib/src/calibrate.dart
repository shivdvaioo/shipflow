import 'compare.dart';
import 'result.dart';

/// How far the gate can be trusted on the machine that made some results.
typedef Calibration = ({
  int comparisons,
  int falseAlarms,

  /// Share of startup slowdowns caught, by size (0.15 means 15% slower).
  Map<double, double> caught,
});

/// Learns that from [results] in which base and head were the same build.
///
/// Swapping the labels of base and head within a turn gives further valid
/// comparisons of identical builds, so one run is worth 2^turns of them. They
/// share their samples, so more runs still say more than more swaps.
Calibration calibrate(
  Iterable<BenchResult> results, {
  Limits limits = const Limits(),
  List<double> slowdowns = const [0.1, 0.15, 0.2, 0.3],
}) {
  var comparisons = 0, falseAlarms = 0;
  final caught = {for (final s in slowdowns) s: 0};
  var startups = 0;

  for (final result in results) {
    final base = result.base, turn = result.launchesPerTurn;
    if (base == null || turn == null) {
      throw const FormatException(
        'calibration needs results of `shipflow bench` with --base',
      );
    }
    for (final metric in base.samples.keys) {
      final a = base.samples[metric]!, b = result.head.samples[metric];
      if (b == null || a.length != b.length) continue;
      final turns = a.length ~/ turn;
      for (var swaps = 0; swaps < 1 << turns.clamp(0, 6); swaps++) {
        bool swapped(int i) => swaps >> (i ~/ turn) & 1 == 1;
        final before = [
          for (var i = 0; i < a.length; i++) swapped(i) ? b[i] : a[i],
        ];
        final after = [
          for (var i = 0; i < a.length; i++) swapped(i) ? a[i] : b[i],
        ];
        bool fails(double slowdown) => compare(
          BenchResult(
            base: Variant(apkBytes: 1, samples: {metric: before}),
            head: Variant(
              apkBytes: 1,
              samples: {
                metric: [for (final v in after) v * (1 + slowdown)],
              },
            ),
            launchesPerTurn: turn,
          ),
          limits: limits,
        ).failed;

        comparisons++;
        if (fails(0)) falseAlarms++;
        if (metric != 'startup') continue;
        startups++;
        for (final s in slowdowns) {
          if (fails(s)) caught[s] = caught[s]! + 1;
        }
      }
    }
  }
  return (
    comparisons: comparisons,
    falseAlarms: falseAlarms,
    caught: {
      for (final MapEntry(:key, :value) in caught.entries)
        key: startups == 0 ? 0 : value / startups,
    },
  );
}
