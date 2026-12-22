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
/// The seed is fixed: the same samples always give the same verdict.
Interval bootstrapDelta(
  List<double> base,
  List<double> head, {
  int resamples = 5000,
  int seed = 42,
}) {
  final random = Random(seed);
  List<double> resample(List<double> source) => List.generate(
    source.length,
    (_) => source[random.nextInt(source.length)],
    growable: false,
  );

  final deltas = List.generate(
    resamples,
    (_) => median(resample(head)) / median(resample(base)) - 1,
    growable: false,
  )..sort();
  return (
    low: deltas[(resamples * 0.025).floor()],
    high: deltas[(resamples * 0.975).ceil() - 1],
  );
}
