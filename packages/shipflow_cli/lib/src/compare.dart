import 'result.dart';
import 'stats.dart';

enum Verdict {
  ok('✅ ok'),
  improvement('🚀 faster'),
  regression('❌ regression'),

  /// Over the threshold, but the samples are too noisy to be sure.
  inconclusive('⚠️ noisy'),
  added('🆕 new'),
  removed('➖ removed');

  const Verdict(this.label);
  final String label;
}

class Row {
  Row(this.metric, this.verdict, {this.base, this.head, this.interval});

  final String metric;
  final Verdict verdict;
  final double? base;
  final double? head;
  final Interval? interval;

  double? get delta =>
      base == null || head == null || base == 0 ? null : head! / base! - 1;
}

class Limits {
  const Limits({
    this.time = 0.12,
    this.minMs = 10,
    this.maxMs = 200,
    this.size = 0.05,
  });

  /// Largest allowed relative slowdown.
  final double time;

  /// Changes smaller than this are ignored. 12% of a 20 ms screen is 2.4 ms,
  /// well below what an emulator can resolve.
  final double minMs;

  /// Largest allowed slowdown in absolute terms. On a slow machine a relative
  /// limit alone would let a third of a second through.
  final double maxMs;

  /// Largest allowed relative APK growth.
  final double size;
}

class Report {
  Report(this.rows, this.limits, {required this.device, required this.samples});

  final List<Row> rows;
  final Limits limits;
  final String device;
  final int samples;

  bool get failed => rows.any((r) => r.verdict == Verdict.regression);
  bool get hasBase => rows.any((r) => r.base != null);

  String toMarkdown() {
    final title = !hasBase
        ? 'ℹ️ No base build to compare with, so nothing is gated'
        : failed
        ? '❌ Performance regression'
        : '✅ No performance regression';
    final out = StringBuffer()
      ..writeln('### $title')
      ..writeln()
      ..writeln('| Metric | Base | Head | Change | 95% interval | |')
      ..writeln('|---|--:|--:|--:|:-:|---|');
    for (final row in rows) {
      final interval = row.interval;
      out.writeln(
        '| `${row.metric}` | ${_value(row.metric, row.base)} '
        '| ${_value(row.metric, row.head)} '
        '| ${row.delta == null ? '–' : _percent(row.delta!)} '
        '| ${interval == null ? '–' : '${_percent(interval.low)} … ${_percent(interval.high)}'} '
        '| ${row.verdict.label} |',
      );
    }
    out
      ..writeln()
      ..writeln(
        '<sub>Medians of $samples cold starts per build, base and head '
        'interleaved on one $device. Fails when a metric is more than '
        '${_plain(limits.time)} (at least ${limits.minMs.toStringAsFixed(0)} ms) '
        'or ${limits.maxMs.toStringAsFixed(0)} ms slower and the interval excludes zero, or the APK grows more than '
        '${_plain(limits.size)}.</sub>',
      );
    return out.toString();
  }
}

const apkMetric = 'apk_size';

Report compare(BenchResult result, {Limits limits = const Limits()}) {
  final base = result.base;
  final head = result.head;
  final rows = <Row>[];

  final metrics = {...?base?.samples.keys, ...head.samples.keys};
  for (final metric in metrics) {
    final before = base?.samples[metric];
    final after = head.samples[metric];
    if (before == null) {
      rows.add(Row(metric, Verdict.added, head: median(after!)));
    } else if (after == null) {
      rows.add(Row(metric, Verdict.removed, base: median(before)));
    } else {
      rows.add(
        _compareTimes(metric, before, after, limits, result.launchesPerTurn),
      );
    }
  }

  final size = head.apkBytes.toDouble();
  if (base == null) {
    rows.add(Row(apkMetric, Verdict.added, head: size));
  } else {
    // Size is deterministic, so no statistics are needed.
    final grew = size / base.apkBytes - 1 > limits.size;
    rows.add(
      Row(
        apkMetric,
        grew ? Verdict.regression : Verdict.ok,
        base: base.apkBytes.toDouble(),
        head: size,
      ),
    );
  }

  return Report(
    rows,
    limits,
    device: result.device,
    samples: head.samples.values.fold(0, (n, s) => s.length > n ? s.length : n),
  );
}

Row _compareTimes(
  String metric,
  List<double> before,
  List<double> after,
  Limits limits,
  int? turn,
) {
  final base = median(before);
  final head = median(after);
  final interval = bootstrapDelta(before, after, turn: turn);
  final change = head - base;
  // Within the limits, or too small for the device to resolve.
  final small =
      change.abs() < limits.minMs ||
      change.abs() <= limits.time * base && change.abs() < limits.maxMs;

  final verdict = switch (change) {
    _ when small => Verdict.ok,
    > 0 => interval.low > 0 ? Verdict.regression : Verdict.inconclusive,
    _ => interval.high < 0 ? Verdict.improvement : Verdict.ok,
  };
  return Row(metric, verdict, base: base, head: head, interval: interval);
}

String _percent(double v) =>
    '${v >= 0 ? '+' : '−'}${(v.abs() * 100).toStringAsFixed(1)}%';

String _plain(double v) => '${(v * 100).toStringAsFixed(0)}%';

String _value(String metric, double? v) {
  if (v == null) return '–';
  return metric == apkMetric
      ? '${(v / 1024 / 1024).toStringAsFixed(2)} MB'
      : '${v.toStringAsFixed(v < 100 ? 1 : 0)} ms';
}
