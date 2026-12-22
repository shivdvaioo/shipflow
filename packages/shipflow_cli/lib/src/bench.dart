import 'dart:io';

import 'device.dart';
import 'result.dart';

/// Measures cold starts of one or two prebuilt APKs on a connected device.
///
/// Builds take turns (base head, head base, ...), so slow drift of the machine
/// hits both of them equally instead of looking like a regression.
class BenchRunner {
  BenchRunner(
    this.device, {
    required this.package,
    required this.rounds,
    required this.launches,
  });

  final Device device;
  final String package;
  final int rounds;
  final int launches;

  Future<BenchResult> run({required String headApk, String? baseApk}) async {
    final head = Variant(apkBytes: File(headApk).lengthSync());
    final base = baseApk == null
        ? null
        : Variant(apkBytes: File(baseApk).lengthSync());

    for (var round = 0; round < rounds; round++) {
      final turns = [
        if (base != null) (name: 'base', apk: baseApk!, variant: base),
        (name: 'head', apk: headApk, variant: head),
      ];
      for (final turn in round.isEven ? turns : turns.reversed) {
        final activity = await device.install(turn.apk, package);
        await _launch(activity); // Warm-up: fills file caches, not recorded.
        for (var i = 1; i <= launches; i++) {
          final metrics = await _launch(activity);
          turn.variant.add(metrics);
          stdout.writeln(
            '${turn.name} ${round + 1}.$i  '
            '${metrics.entries.map((e) => '${e.key}=${e.value.toStringAsFixed(1)}').join('  ')}',
          );
        }
      }
    }
    return BenchResult(
      head: head,
      base: base,
      device: await device.describe(),
      launchesPerTurn: launches,
    );
  }

  Future<Map<String, double>> _launch(String activity) async {
    try {
      return (await device.launch(activity)).metrics;
    } on DeviceException catch (e) {
      stderr.writeln('launch failed, retrying once: $e');
      return (await device.launch(activity)).metrics;
    }
  }
}
