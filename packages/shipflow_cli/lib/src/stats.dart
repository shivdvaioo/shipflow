import 'dart:math';

/// Median of [values]. Throws if empty.
double median(List<double> values) {
  if (values.isEmpty) throw ArgumentError('median of an empty list');
  final sorted = [...values]..sort();
  final mid = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[mid]
      : (sorted[mid - 1] + sorted[mid]) / 2;
}

/// A two-sided interval around a relative change (0.12 means +12%).
typedef Interval = ({double low, double high});

/// 95% percentile-bootstrap interval for `median(head) / median(base) - 1`.
///
/// Benchmark samples are skewed (a slow launch is much slower, a fast one is
/// only slightly faster), so this avoids assuming a normal distribution.
/// Launches of one turn share the machine's state and are not independent, so
/// whole [turn]s are resampled first and launches within them second. Turns of
/// base and head that ran next to each other are drawn together. Without equal,
/// complete turns every launch counts for itself.
/// The seed is fixed: the same samples always give the same verdict.
Interval bootstrapDelta(
  List<double> base,
  List<double> head, {
  int? turn,
  int resamples = 5000,
  int seed = 42,
}) {
  final random = Random(seed);
  double delta() {
    List<double> pick(List<double> from, int start, int count) => [
      for (var i = 0; i < count; i++) from[start + random.nextInt(count)],
    ];
    if (turn == null ||
        base.length != head.length ||
        base.length < 2 * turn ||
        base.length % turn != 0) {
      return median(pick(head, 0, head.length)) /
              median(pick(base, 0, base.length)) -
          1;
    }
    final turns = base.length ~/ turn;
    final starts = [
      for (var i = 0; i < turns; i++) random.nextInt(turns) * turn,
    ];
    return median([for (final s in starts) ...pick(head, s, turn)]) /
            median([for (final s in starts) ...pick(base, s, turn)]) -
        1;
  }

  final deltas = List.generate(resamples, (_) => delta(), growable: false)
    ..sort();
  return (
    low: deltas[(resamples * 0.025).floor()],
    high: deltas[(resamples * 0.975).ceil() - 1],
  );
}
