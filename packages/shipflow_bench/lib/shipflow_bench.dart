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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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

  /// A screen reached by its route, like a deep link: `/orders/42`.
  ///
  /// Works with every router that handles links, including named routes and
  /// go_router. Leaving follows the link [home], or goes back if it is null.
  BenchScreen.link(
    this.name,
    String location, {
    String? home,
    this.ready,
    this.use,
  }) : open = (() => _navigate('pushRouteInformation', {
         'location': location,
         'state': null,
       })),
       close = (() => home == null
           ? _navigate('popRoute')
           : _navigate('pushRouteInformation', {
               'location': home,
               'state': null,
             }));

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

/// Sends the message the platform sends for a deep link or the back button.
void _navigate(String method, [Object? arguments]) {
  ServicesBinding.instance.channelBuffers.push(
    SystemChannels.navigation.name,
    SystemChannels.navigation.codec.encodeMethodCall(
      MethodCall(method, arguments),
    ),
    (_) {},
  );
}

/// Lets route animations and frame reports finish between measurements.
const _settle = Duration(milliseconds: 700);

/// Longest wait for [BenchScreen.ready] and for a frame to be reported.
const _timeout = Duration(seconds: 20);

/// Starts the app with [start], then opens and closes each screen once and
/// prints the time from [BenchScreen.open] to the first rasterized frame.
///
/// [start] is usually the app's own `main`. It may be asynchronous and may set
/// up its own binding, zone or splash screen.
///
/// If the app begins with a splash screen drawn by Flutter, let [ready]
/// complete when the home screen has its content. It adds the metric
/// `startup.ready`, and the screens are only opened after that.
Future<void> runShipflowBench({
  required FutureOr<void> Function() start,
  required List<BenchScreen> screens,
  Future<void> Function()? ready,
}) async {
  final mainAt = Timeline.now;
  final bench = _Bench(screens);
  try {
    // Not our binding: apps may bring their own subclass or zone.
    final started = Future.sync(start);
    final binding = await _bindingOf(started);
    binding.addTimingsCallback(bench.frames.addAll);
    await started;
    await binding.waitUntilFirstFrameRasterized;
    final firstFrameAt = Timeline.now;
    _report({'firstFrame': true});
    int? homeAt;
    if (ready != null) {
      await ready().timeout(_timeout);
      final readyAt = Timeline.now;
      WidgetsBinding.instance.scheduleFrame();
      homeAt = await bench._firstFrameAfter(readyAt, 'home');
      _report({
        'metric': 'startup.ready',
        'ms': (homeAt - firstFrameAt) / 1000,
      });
    }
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

    // Reported late, but the visits above waited for frames to arrive.
    final first = bench.frames.firstOrNull;
    final disposables = _Disposables();
    registerExtension('ext.shipflow.run', (_, parameters) async {
      try {
        if (parameters['track'] == 'true') disposables.start();
        bench.frames.clear();
        return ServiceExtensionResponse.result(
          jsonEncode({
            'firstFrameAt': firstFrameAt,
            if (first != null)
              'startup': {
                'main': mainAt,
                'build': first.timestampInMicroseconds(FramePhase.buildStart),
                'shown': first.timestampInMicroseconds(FramePhase.rasterFinish),
                'ready': ?homeAt,
              },
            'refreshRate':
                PlatformDispatcher.instance.displays.first.refreshRate,
            'phases': await bench.run(interact: true),
            'undisposed': disposables.report(),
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

/// Waits until the app has created its binding.
Future<WidgetsBinding> _bindingOf(Future<void> started) async {
  var finished = false;
  unawaited(started.whenComplete(() => finished = true));
  while (true) {
    try {
      return WidgetsBinding.instance;
    } catch (_) {
      if (finished) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }
}

/// Counts controllers and notifiers that were created but not disposed, by the
/// line that created them. Flutter only announces them in debug builds.
class _Disposables {
  final _createdAt = Expando<String>();
  final _alive = <String, int>{};
  bool _started = false;

  void start() {
    if (_started || !kFlutterMemoryAllocationsEnabled) return;
    _started = true;
    FlutterMemoryAllocations.instance.addListener(_onEvent);
  }

  void _onEvent(ObjectEvent event) {
    final object = event.object;
    if (object is! ChangeNotifier && object is! Animation) return;
    if (event is ObjectCreated) {
      final frame = _outsideFlutter.firstMatch('${StackTrace.current}');
      if (frame == null) return;
      final site = '${object.runtimeType} ${frame[1]} ${frame[2]}';
      _createdAt[object] = site;
      _alive[site] = (_alive[site] ?? 0) + 1;
    } else if (event is ObjectDisposed) {
      final site = _createdAt[object];
      if (site == null) return;
      _createdAt[object] = null;
      _alive[site] = _alive[site]! - 1;
    }
  }

  static final _outsideFlutter = RegExp(
    r'\((package:(?!flutter/|shipflow_bench/)[^:)]+):(\d+)',
  );

  List<Map<String, Object>> report() => [
    for (final MapEntry(key: site, value: count) in _alive.entries)
      if (count > 0)
        if (site.split(' ') case [...final type, final url, final line])
          {
            'type': type.join(' '),
            'url': url,
            'line': int.parse(line),
            'count': count,
          },
  ];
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
