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
    this.ready,
    this.use,
  });

  final String name;

  /// Navigates to the screen.
  final FutureOr<void> Function() open;

  /// Navigates back, leaving the app as it was before [open].
  final FutureOr<void> Function() close;

  /// Completes when the real content is there, for screens that first show a
  /// placeholder. Adds a second metric, `screen.<name>.ready`.
  final Future<void> Function()? ready;

  /// Optional interaction while profiling, e.g. scrolling a list. It is not
  /// part of the gated time to first frame.
  final Future<void> Function()? use;
}

/// Lets route animations and frame reports finish between measurements.
const _settle = Duration(milliseconds: 700);

/// Longest wait for [BenchScreen.ready] and for a frame to be reported.
const _timeout = Duration(seconds: 20);

/// Starts the app with [start], then opens and closes each screen once and
/// prints the time from [BenchScreen.open] to the first rasterized frame.
///
/// [start] does what the app's `main` does, including asynchronous setup, and
/// must end up calling `runApp`.
Future<void> runShipflowBench({
  required FutureOr<void> Function() start,
  required List<BenchScreen> screens,
}) async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  final bench = _Bench(screens);
  binding.addTimingsCallback(bench.frames.addAll);

  try {
    await start();
    await binding.waitUntilFirstFrameRasterized;
    final firstFrameAt = Timeline.now;
    await Future<void>.delayed(_settle);

    for (final phase in await bench.run(interact: false)) {
      _report({
        'metric': 'screen.${phase['name']}',
        'ms': ((phase['shown']! as int) - (phase['from']! as int)) / 1000,
      });
      if (phase['ready'] case final int ready) {
        _report({
          'metric': 'screen.${phase['name']}.ready',
          'ms': (ready - (phase['from']! as int)) / 1000,
        });
      }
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
      // Not awaited: Navigator.push completes only when the route is popped.
      final opening = screen.open();
      if (opening is Future<void>) opening.ignore();

      int? readyAt;
      if (screen.ready != null) {
        await screen.ready!().timeout(_timeout);
        readyAt = Timeline.now;
        // Content that was ready early may already be on screen.
        WidgetsBinding.instance.scheduleFrame();
      }
      final shown = await _firstFrameAfter(from, screen.name);
      final readyShown = readyAt == null
          ? null
          : await _firstFrameAfter(readyAt, screen.name);
      await Future<void>.delayed(_settle);
      if (interact && screen.use != null) {
        await screen.use!();
        await Future<void>.delayed(_settle);
      }
      phases.add({
        'name': screen.name,
        'from': from,
        'shown': shown,
        'ready': ?readyShown,
        'to': Timeline.now,
      });
      await screen.close();
      await Future<void>.delayed(_settle);
    }
    return phases;
  }

  /// When the first frame started after [time] was on screen.
  ///
  /// The engine reports frames in batches and only once they are rasterized,
  /// which can take a while on an emulator.
  Future<int> _firstFrameAfter(int time, String screen) async {
    final waited = Stopwatch()..start();
    while (waited.elapsed < _timeout) {
      for (final frame in frames) {
        if (frame.timestampInMicroseconds(FramePhase.buildStart) >= time) {
          return frame.timestampInMicroseconds(FramePhase.rasterFinish);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    final last = frames.isEmpty
        ? 'none'
        : '${frames.last.timestampInMicroseconds(FramePhase.buildStart)}';
    throw StateError(
      'no frame after opening "$screen" at $time '
      '(${frames.length} frames seen, last at $last)',
    );
  }
}

// `print` is what reaches logcat in profile builds.
void _report(Map<String, Object> event) =>
    // ignore: avoid_print
    print('SHIPFLOW ${jsonEncode(event)}');
