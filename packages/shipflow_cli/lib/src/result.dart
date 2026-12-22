import 'dart:convert';
import 'dart:io';

/// Raw samples for one build: metric name to measurements in milliseconds.
class Variant {
  Variant({required this.apkBytes, Map<String, List<double>>? samples})
    : samples = samples ?? {};

  factory Variant.fromJson(Map<String, dynamic> json) => Variant(
    apkBytes: json['apk_bytes'] as int,
    samples: {
      for (final MapEntry(:key, :value)
          in (json['samples'] as Map<String, dynamic>).entries)
        key: [for (final v in value as List) (v as num).toDouble()],
    },
  );

  final int apkBytes;
  final Map<String, List<double>> samples;

  void add(Map<String, double> launch) => launch.forEach(
    (metric, value) => samples.putIfAbsent(metric, () => []).add(value),
  );

  Map<String, dynamic> toJson() => {'apk_bytes': apkBytes, 'samples': samples};
}

/// Output of `shipflow bench`. [base] is null when there is nothing to compare
/// against, e.g. the pull request that adds the benchmark.
class BenchResult {
  BenchResult({
    required this.head,
    this.base,
    this.device = 'unknown',
    this.launchesPerTurn,
  });

  factory BenchResult.fromJson(Map<String, dynamic> json) {
    if (json['schema'] != 1) {
      throw FormatException('unsupported result schema: ${json['schema']}');
    }
    final base = json['base'] as Map<String, dynamic>?;
    return BenchResult(
      head: Variant.fromJson(json['head'] as Map<String, dynamic>),
      base: base == null ? null : Variant.fromJson(base),
      device: json['device'] as String,
      launchesPerTurn: json['launches_per_turn'] as int?,
    );
  }

  factory BenchResult.read(String path) => BenchResult.fromJson(
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>,
  );

  final Variant head;
  final Variant? base;
  final String device;

  /// Consecutive samples that were taken without reinstalling the app.
  final int? launchesPerTurn;

  Map<String, dynamic> toJson() => {
    'schema': 1,
    'device': device,
    'launches_per_turn': launchesPerTurn,
    'base': base?.toJson(),
    'head': head.toJson(),
  };

  void write(String path) => File(path)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(const JsonEncoder.withIndent('  ').convert(toJson()));
}
