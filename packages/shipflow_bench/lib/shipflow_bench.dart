/// In-app half of ShipFlow.
///
/// Call [runShipflowBench] from a separate entry point, never from the one you
/// ship. `shipflow bench` reads the printed results; `shipflow profile` drives
/// further runs through the `ext.shipflow.run` service extension.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:ui';

import 'package:flutter/widgets.dart';

/// A screen to measure.
class BenchScreen {
  const BenchScreen(
    this.name, {
    required this.open,
    required this.close,
    this.use,
  });

  final String name;

  /// Navigates to the screen.
  final VoidCallback open;

  /// Navigates back, leaving the app as it was before [open].
  final VoidCallback close;

  /// Optional interaction while profiling, e.g. scrolling a list. It is not
  /// part of the gated time to first frame.
  final Future<void> Function()? use;
}

/// Lets route animations and frame reports finish between measurements.
const _settle = Duration(milliseconds: 700);

/// Starts the app with [start], then opens and closes each screen once and
/// prints the time from [BenchScreen.open] to the first rasterized frame.
Future<void> runShipflowBench({
  required VoidCallback start,
  required List<BenchScreen> screens,
}) async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final bench = _Bench(screens);
  binding.addTimingsCallback(bench.frames.addAll);
  start();

  try {
    await binding.waitUntilFirstFrameRasterized;
    final firstFrameAt = Timeline.now;
    await Future<void>.delayed(_settle);

    for (final phase in await bench.run(interact: false)) {
      _report({
        'metric': 'screen.${phase['name']}',
        'ms': ((phase['shown']! as int) - (phase['from']! as int)) / 1000,
      });
    }

    registerExtension('ext.shipflow.run', (_, _) async {
      try {
        bench.frames.clear();
        return ServiceExtensionResponse.result(
          jsonEncode({
            'firstFrameAt': firstFrameAt,
            'refreshRate':
                PlatformDispatcher.instance.displays.first.refreshRate,
            'phases': await bench.run(interact: true),
            'frames': [
              for (final frame in bench.frames)
                {
                  'at': frame.timestampInMicroseconds(FramePhase.buildStart),
                  'build': frame.buildDuration.inMicroseconds,
                  'raster': frame.rasterDuration.inMicroseconds,
                },
            ],
          }),
        );
      } catch (error) {
        return ServiceExtensionResponse.error(
          ServiceExtensionResponse.extensionError,
          '$error',
        );
      }
    });
    _report({'done': true});
  } catch (error) {
    _report({'error': '$error'.split('\n').first});
  }
}

class _Bench {
  _Bench(this.screens);

  final List<BenchScreen> screens;
  final frames = <FrameTiming>[];

  /// Visits every screen. Times are microseconds on the timeline clock, which
  /// frame timings, CPU samples and trace events share.
  Future<List<Map<String, Object>>> run({required bool interact}) async {
    final phases = <Map<String, Object>>[];
    for (final screen in screens) {
      final from = Timeline.now;
      screen.open();
      await Future<void>.delayed(_settle);
      final first = frames.where(
        (f) => f.timestampInMicroseconds(FramePhase.buildStart) >= from,
      );
      if (first.isEmpty) {
        throw StateError('opening "${screen.name}" did not render a frame');
      }
      final shown = first.first.timestampInMicroseconds(
        FramePhase.rasterFinish,
      );
      if (interact && screen.use != null) {
        await screen.use!();
        await Future<void>.delayed(_settle);
      }
      phases.add({
        'name': screen.name,
        'from': from,
        'shown': shown,
        'to': Timeline.now,
      });
      screen.close();
      await Future<void>.delayed(_settle);
    }
    return phases;
  }
}

// `print` is what reaches logcat in profile builds.
void _report(Map<String, Object> event) =>
    // ignore: avoid_print
    print('SHIPFLOW ${jsonEncode(event)}');
