import 'dart:convert';

/// Line prefix printed by `package:shipflow_bench`.
const benchPrefix = 'SHIPFLOW ';

/// Metrics of a single app launch, read from logcat.
class LaunchLog {
  LaunchLog._(this.metrics, this.done, this.error, this.vmService);

  /// Parses everything after the last occurrence of [marker], so lines from
  /// earlier launches are never counted.
  factory LaunchLog.parse(
    String logcat, {
    required String marker,
    required String package,
  }) {
    final start = logcat.lastIndexOf(marker);
    if (start < 0) return LaunchLog._({}, false, null, null);

    final metrics = <String, double>{};
    var done = false;
    String? error;
    Uri? vmService;
    for (final line in const LineSplitter().convert(logcat.substring(start))) {
      final drawn = _fullyDrawn.firstMatch(line);
      if (drawn != null && drawn[1] == package) {
        // Later reports come from the app itself, not from the first frame.
        metrics.putIfAbsent('startup', () => parseAndroidDuration(drawn[2]!));
      }
      final service = _vmService.firstMatch(line);
      if (service != null) vmService = Uri.parse(service[1]!);
      final at = line.indexOf(benchPrefix);
      if (at < 0) continue;
      final Object? event;
      try {
        event = jsonDecode(line.substring(at + benchPrefix.length));
      } on FormatException {
        continue; // The app printed something that merely looks like ours.
      }
      switch (event) {
        case {'metric': final String name, 'ms': final num ms}:
          metrics[name] = ms.toDouble();
        case {'done': true}:
          done = true;
        case {'error': final String message}:
          error = message;
      }
    }
    return LaunchLog._(metrics, done, error, vmService);
  }

  static final _fullyDrawn = RegExp(r'Fully drawn ([\w.]+)/\S+: \+(\w+)');

  static final _vmService = RegExp(
    r'Dart VM service is listening on (http://\S+)',
  );

  final Map<String, double> metrics;
  final bool done;
  final String? error;

  /// On-device address of the VM service; only printed by profile builds.
  final Uri? vmService;

  bool get complete => done && metrics.containsKey('startup');
}

/// Parses Android's `TimeUtils` format, e.g. `812ms` or `1s204ms`.
double parseAndroidDuration(String text) {
  final match = RegExp(
    r'^(?:(\d+)m)?(?:(\d+)s)?(?:(\d+)ms)?$',
  ).firstMatch(text);
  if (match == null || text.isEmpty) {
    throw FormatException('not an Android duration', text);
  }
  int part(int i) => int.parse(match[i] ?? '0');
  return (part(1) * 60000 + part(2) * 1000 + part(3)).toDouble();
}
