import 'dart:math';

import 'package:shipflow_cli/src/calibrate.dart';
import 'package:shipflow_cli/src/compare.dart';
import 'package:shipflow_cli/src/result.dart';
import 'package:shipflow_cli/src/stats.dart';
import 'package:test/test.dart';

/// Launch-like samples: a floor plus an occasional slow outlier.
List<double> launches(double floor, {required int seed, int count = 20}) {
  final random = Random(seed);
  return List.generate(
    count,
    (i) => floor + random.nextDouble() * 60 + (i % 9 == 0 ? 400 : 0),
  );
}

BenchResult result(
  List<double> base,
  List<double> head, {
  int baseApk = 1000,
  int headApk = 1000,
}) => BenchResult(
  base: Variant(apkBytes: baseApk, samples: {'startup': base}),
  head: Variant(apkBytes: headApk, samples: {'startup': head}),
);

Verdict startup(BenchResult r) =>
    compare(r).rows.firstWhere((r) => r.metric == 'startup').verdict;

void main() {
  test('median handles odd and even lengths', () {
    expect(median([3, 1, 2]), 2);
    expect(median([4, 1, 2, 3]), 2.5);
    expect(() => median([]), throwsArgumentError);
  });

  test('bootstrap interval is repeatable and contains the true change', () {
    final base = launches(800, seed: 1), head = launches(1000, seed: 2);
    final interval = bootstrapDelta(base, head);
    expect(interval, bootstrapDelta(base, head));
    expect(interval.low, lessThan(0.25));
    expect(interval.high, greaterThan(0.20));
  });

  test('one bad turn does not count as many independent samples', () {
    // The machine was slow during one of head's four turns.
    final base = [for (var i = 0; i < 20; i++) 800.0 + i % 5];
    final head = [
      for (var i = 0; i < 20; i++) (i < 5 ? 1000.0 : 800.0) + i % 5,
    ];
    final flat = bootstrapDelta(base, head);
    final byTurn = bootstrapDelta(base, head, turn: 5);
    expect(byTurn.high, greaterThan(flat.high));
  });

  test('calibration counts false alarms and caught slowdowns', () {
    final c = calibrate([
      BenchResult(
        base: Variant(
          apkBytes: 1,
          samples: {'startup': launches(800, seed: 1)},
        ),
        head: Variant(
          apkBytes: 1,
          samples: {'startup': launches(800, seed: 2)},
        ),
        launchesPerTurn: 5,
      ),
    ]);
    expect(c.comparisons, 16);
    expect(c.falseAlarms, 0);
    expect(c.caught[0.1], 0); // Below the limit of 12%.
    expect(c.caught[0.3], 1);
  });

  test('identical builds never fail, whatever the noise', () {
    for (var seed = 0; seed < 50; seed++) {
      final r = result(
        launches(800, seed: seed),
        launches(800, seed: seed + 1000),
      );
      expect(compare(r).failed, isFalse, reason: 'seed $seed');
    }
  });

  test('a 300 ms slower startup is a regression', () {
    final r = result(launches(800, seed: 1), launches(1100, seed: 2));
    expect(startup(r), Verdict.regression);
    expect(compare(r).failed, isTrue);
  });

  test('a faster startup is reported as an improvement', () {
    final r = result(launches(1100, seed: 1), launches(800, seed: 2));
    expect(startup(r), Verdict.improvement);
  });

  test('a large change with overlapping noise is inconclusive', () {
    final r = result([500, 900, 1500], [450, 1100, 1600]);
    expect(startup(r), Verdict.inconclusive);
    expect(compare(r).failed, isFalse);
  });

  test('200 ms is too much even when it is a small percentage', () {
    expect(startup(result([3000, 3000], [3150, 3150])), Verdict.ok);
    expect(startup(result([3000, 3000], [3250, 3250])), Verdict.regression);
  });

  test('changes below the absolute floor are ignored', () {
    expect(startup(result([20, 20, 20], [28, 28, 28])), Verdict.ok);
  });

  test('APK growth is gated', () {
    final samples = [800.0, 800.0];
    expect(compare(result(samples, samples, headApk: 1040)).failed, isFalse);
    expect(compare(result(samples, samples, headApk: 1060)).failed, isTrue);
  });

  test('metrics without a counterpart are listed, not gated', () {
    final report = compare(
      BenchResult(
        base: Variant(
          apkBytes: 1,
          samples: {
            'old': [1],
          },
        ),
        head: Variant(
          apkBytes: 1,
          samples: {
            'new': [1],
          },
        ),
      ),
    );
    expect(report.failed, isFalse);
    expect(
      report.rows.map((r) => r.verdict),
      containsAll([Verdict.added, Verdict.removed]),
    );
  });

  test('a missing base passes and says so', () {
    final report = compare(
      BenchResult(
        head: Variant(
          apkBytes: 1,
          samples: {
            'startup': [800],
          },
        ),
      ),
    );
    expect(report.failed, isFalse);
    expect(report.toMarkdown(), contains('No base build'));
  });

  test('results survive a JSON round trip', () {
    final r = result([1.5, 2], [3, 4]);
    expect(BenchResult.fromJson(r.toJson()).toJson(), r.toJson());
  });
}
