import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart' hide Frame;
import 'package:vm_service/vm_service_io.dart';

import '../device.dart';
import 'analyze.dart';
import 'model.dart';
import 'target.dart';

/// One run of the app's `ext.shipflow.run` extension.
class _Run {
  _Run(this.json);

  final Map<String, dynamic> json;

  int get firstFrameAt => json['firstFrameAt'] as int;
  double get refreshRate => (json['refreshRate'] as num).toDouble();
  late final phases = (json['phases'] as List).cast<Map<String, dynamic>>();
  late final frames = (json['frames'] as List).cast<Map<String, dynamic>>();

  Window window(int phase) =>
      (from: phases[phase]['from'] as int, to: phases[phase]['to'] as int);

  Iterable<Frame> framesIn(Window w) => frames
      .where((f) => (f['at'] as int) >= w.from && (f['at'] as int) <= w.to)
      .map(
        (f) => (
          buildMs: (f['build'] as int) / 1000,
          rasterMs: (f['raster'] as int) / 1000,
        ),
      );
}

/// Profiles a build through the Dart VM service.
///
/// Each kind of data gets its own pass over the screens. Widget tracing slows
/// builds down and heap snapshots force garbage collections, so mixing them
/// would falsify the CPU and frame numbers.
class ProfileCollector {
  ProfileCollector(
    this.target, {
    required this.appPackages,
    this.visits = 3,
    this.leakCycles = 5,
    this.timeout = const Duration(seconds: 60),
    this.slowdown,
  });

  final ProfileTarget target;

  /// How long to wait for the app to finish its first run.
  final Duration timeout;

  /// Dart packages that count as "your code".
  final Set<String> appPackages;
  final int visits;
  final int leakCycles;

  /// See [Profile.slowdown].
  final double? slowdown;

  late VmService _vm;
  late String _isolate;

  /// Collects a profile; the raw trace is written to [tracePath] for
  /// https://ui.perfetto.dev.
  Future<Profile> collect({required String tracePath}) async {
    _vm = await vmServiceConnectUri('${target.vmService}');
    try {
      _isolate = await _findIsolate(
        (rpcs) => rpcs.contains('ext.shipflow.run'),
        'finish runShipflowBench()',
      );
      await _listen();
      return await _collect(tracePath);
    } finally {
      await _vm.dispose();
    }
  }

  /// Profiles whatever happens until [stop] completes. Works with any profile
  /// build; the app needs no ShipFlow code.
  ///
  /// [trackBuilds] adds widget rebuilds at the price of slower frames.
  Future<Profile> record({
    required String tracePath,
    required Future<void> Function() stop,
    bool trackBuilds = false,
  }) async {
    _vm = await vmServiceConnectUri('${target.vmService}');
    try {
      _isolate = await _findIsolate(
        (rpcs) => rpcs.any((name) => name.startsWith('ext.flutter.')),
        'start a Flutter isolate',
      );
      await _listen();
      final http = await _vm.isHttpProfilingAvailable(_isolate);
      if (http) {
        await _vm.httpEnableTimelineLogging(_isolate, true);
        await _vm.clearHttpProfile(_isolate);
      }
      final before = await _vm.getAllocationProfile(
        _isolate,
        gc: true,
        reset: true,
      );

      await _startTrace(trackBuilds: trackBuilds);
      final from = (await _vm.getVMTimelineMicros()).timestamp!;
      var done = false;
      final stopped = stop().whenComplete(() => done = true);
      // Fetched in slices, because the VM only keeps the latest samples.
      final cpu = <CpuSamples>[];
      var sliceStart = from;
      while (true) {
        await Future.any([stopped, Future<void>.delayed(_slice)]);
        final now = (await _vm.getVMTimelineMicros()).timestamp!;
        cpu.add(await _cpu((from: sliceStart, to: now - 1)));
        sliceStart = now;
        if (done) break;
      }
      await stopped;
      final window = (from: from, to: sliceStart);
      final events = await _stopTrace(tracePath, trackBuilds: trackBuilds);

      final memory = await _memoryAfter(before, cycles: 0);
      final frames = [
        for (final f in _frames)
          if (f['startTime'] case final int at
              when at >= window.from && at <= window.to)
            f,
      ];
      final refresh = await _refreshRate();
      final (appClasses, libraries) = await _appCode();
      return Profile(
        device: target.device,
        isEmulator: target.isEmulator,
        hasRealTimings: target.hasRealTimings,
        slowdown: slowdown,
        frameBudgetMs: 1000 / refresh,
        memory: memory,
        size: target.size(),
        requests: http ? await _requests() : const [],
        images: analyzeImages(_images),
        screens: [
          _screen(
            name: 'recording',
            firstFrameMs: null,
            frames: [
              for (final f in frames)
                (
                  buildMs: (f['build'] as int) / 1000,
                  rasterMs: (f['raster'] as int) / 1000,
                ),
            ],
            cpu: analyzeCpu(
              cpu,
              appPackages: appPackages,
              libraries: libraries,
              visits: 1,
            ),
            events: events,
            window: window,
            frameStarts: [for (final f in frames) f['startTime'] as int],
            appClasses: appClasses,
          ),
        ],
      );
    } finally {
      await _vm.dispose();
    }
  }

  static const _slice = Duration(seconds: 2);

  /// Slightly below the 32768 events a ring buffer holds.
  static const _ringCapacity = 30000;

  Future<Profile> _collect(String trace) async {
    final http = await _vm.isHttpProfilingAvailable(_isolate);
    if (http) await _vm.httpEnableTimelineLogging(_isolate, true);
    // Only the first moments of the trace buffer hold the engine start.
    final engineStart = await _engineStart();

    stdout.writeln('pass 1/3  CPU and frames');
    final runs = <_Run>[];
    final cpu = <List<CpuSamples>>[];
    for (var i = 0; i < visits; i++) {
      final run = await _run();
      runs.add(run);
      // Read after every visit, before the VM's sample buffer wraps around.
      cpu.add([
        for (var p = 0; p < run.phases.length; p++) await _cpu(run.window(p)),
      ]);
      if (i == 0) {
        cpu.first.add(await _cpu((from: 0, to: run.firstFrameAt)));
      }
    }
    final startupCpu = cpu.first.removeLast();

    stdout.writeln('pass 2/3  widget rebuilds');
    final (tracedRun, events) = await _trace(trace);
    final (appClasses, libraries) = await _appCode();

    stdout.writeln('pass 3/3  memory');
    final memory = await _memory();

    final first = runs.first;
    return Profile(
      device: target.device,
      isEmulator: target.isEmulator,
      hasRealTimings: target.hasRealTimings,
      slowdown: slowdown,
      startup: startupPhases(
        marks: first.json['startup'] as Map<String, dynamic>?,
        engineStart: engineStart,
        platformMs: target.startupMs,
      ),
      frameBudgetMs: 1000 / first.refreshRate,
      memory: memory,
      size: target.size(),
      requests: http ? await _requests() : const [],
      images: analyzeImages(_images),
      screens: [
        ScreenProfile(
          name: 'startup',
          firstFrameMs:
              target.startupMs ??
              (engineStart == null
                  ? null
                  : (first.firstFrameAt - engineStart) / 1000),
          frames: const [],
          cpu: analyzeCpu(
            [startupCpu],
            appPackages: appPackages,
            libraries: libraries,
          ),
          rebuilds: const [],
          tracedFrames: 0,
        ),
        for (final (p, phase) in first.phases.indexed)
          () {
            final shown = [
              for (final r in runs)
                ((r.phases[p]['shown'] as int) - (r.phases[p]['from'] as int)) /
                    1000,
            ]..sort();
            return _screen(
              name: phase['name'] as String,
              firstFrameMs: shown[shown.length ~/ 2],
              frames: [for (final r in runs) ...r.framesIn(r.window(p))],
              cpu: analyzeCpu(
                [for (final visit in cpu) visit[p]],
                appPackages: appPackages,
                libraries: libraries,
              ),
              events: events,
              window: tracedRun.window(p),
              frameStarts: [for (final f in tracedRun.frames) f['at'] as int],
              appClasses: appClasses,
            );
          }(),
      ],
    );
  }

  final _frames = <Map<String, dynamic>>[];
  final _images = <Map<String, dynamic>>[];

  /// Collects what Flutter posts about frames and images in profile builds.
  Future<void> _listen() async {
    _vm.onExtensionEvent.listen((event) {
      final data = event.extensionData?.data;
      if (data == null) return;
      switch (event.extensionKind) {
        case 'Flutter.Frame':
          _frames.add(data);
        case 'Flutter.ImageSizesForFrame':
          _images.add(data);
      }
    });
    await _vm.streamListen(EventStreams.kExtension);
  }

  ScreenProfile _screen({
    required String name,
    required double? firstFrameMs,
    required List<Frame> frames,
    required CpuProfile cpu,
    required List<Map<String, dynamic>> events,
    required Window window,
    required List<int> frameStarts,
    required Set<String> appClasses,
  }) {
    final traced = analyzeRebuilds(
      events,
      window,
      frameStarts: frameStarts,
      appClasses: appClasses,
    );
    return ScreenProfile(
      name: name,
      firstFrameMs: firstFrameMs,
      frames: frames,
      cpu: cpu,
      rebuilds: traced.rebuilds,
      tracedFrames: traced.frames,
      gcMs: analyzeGc(events, window),
      saveLayers:
          countSpans(events, window, saveLayerSpan).firstOrNull?.count ?? 0,
      intrinsics: countSpans(events, window, intrinsicsSpan),
      channels: countSpans(events, window, channelSpan),
    );
  }

  /// Names of the classes, and addresses of the libraries, that are "yours".
  Future<(Set<String>, Set<String>)> _appCode() async {
    final classes = <String>{}, libraries = <String>{};
    final list = await _vm.getClassList(_isolate);
    for (final c in list.classes ?? <ClassRef>[]) {
      final library = c.library?.uri;
      if (library == null || !isAppUrl(library, appPackages)) continue;
      classes.add(c.name ?? '');
      libraries.add(library);
    }
    final isolate = await _vm.getIsolate(_isolate);
    for (final l in isolate.libraries ?? <LibraryRef>[]) {
      if (isAppUrl(l.uri, appPackages)) libraries.add(l.uri!);
    }
    return (classes, libraries);
  }

  Future<double> _refreshRate() async {
    final views = await _vm.callMethod('_flutter.listViews');
    final view = (views.json?['views'] as List?)?.firstOrNull as Map?;
    if (view == null) return 60;
    final response = await _vm.callMethod(
      '_flutter.getDisplayRefreshRate',
      args: {'viewId': view['id']},
    );
    final rate = (response.json?['fps'] as num?)?.toDouble() ?? 60;
    return rate > 0 ? rate : 60;
  }

  /// Waits until an isolate offers the service extensions [ready] looks for.
  Future<String> _findIsolate(
    bool Function(List<String> rpcs) ready,
    String goal,
  ) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final vm = await _vm.getVM();
      for (final ref in vm.isolates ?? <IsolateRef>[]) {
        final isolate = await _vm.getIsolate(ref.id!);
        if (ready(isolate.extensionRPCs ?? const [])) {
          return ref.id!;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw DeviceException('the app did not $goal within ${timeout.inSeconds}s');
  }

  Future<int?> _engineStart() async {
    final timeline = await _vm.getVMTimeline();
    for (final event in timeline.traceEvents ?? <TimelineEvent>[]) {
      if (event.json?['name'] == 'FlutterEngineMainEnter') {
        return event.json!['ts'] as int?;
      }
    }
    return null;
  }

  Future<_Run> _run() async => _Run(
    (await _vm.callServiceExtension(
      'ext.shipflow.run',
      isolateId: _isolate,
    )).json!,
  );

  Future<CpuSamples> _cpu(Window w) =>
      _vm.getCpuSamples(_isolate, w.from, w.to - w.from);

  Future<(_Run, List<Map<String, dynamic>>)> _trace(String path) async {
    await _startTrace(trackBuilds: true);
    final run = await _run();
    return (run, await _stopTrace(path, trackBuilds: true));
  }

  Future<void> _toggle(String extension, bool on) => _vm.callServiceExtension(
    'ext.flutter.$extension',
    isolateId: _isolate,
    args: {'enabled': '$on'},
  );

  Future<void> _startTrace({required bool trackBuilds}) async {
    await _vm.setVMTimelineFlags(['Dart', 'Embedder', 'GC']);
    await _vm.clearVMTimeline();
    await _toggle('profilePlatformChannels', true);
    if (trackBuilds) await _toggle('profileWidgetBuilds', true);
  }

  Future<List<Map<String, dynamic>>> _stopTrace(
    String path, {
    required bool trackBuilds,
  }) async {
    if (trackBuilds) await _toggle('profileWidgetBuilds', false);
    await _toggle('profilePlatformChannels', false);
    final timeline = await _vm.getVMTimeline();
    final recorder = (await _vm.getVMTimelineFlags()).recorderName;
    if (recorder?.toLowerCase() == 'ring' &&
        (timeline.traceEvents?.length ?? 0) >= _ringCapacity) {
      stderr.writeln(
        'Warning: the trace buffer overflowed, so rebuilds, layers and channel '
        'messages are incomplete. Start the app with --endless-trace-buffer '
        'or record for a shorter time.',
      );
    }
    final perfetto = await _vm.getPerfettoVMTimeline();
    await _vm.setVMTimelineFlags([]);
    File(path).writeAsBytesSync(base64Decode(perfetto.trace!));
    return [for (final e in timeline.traceEvents ?? <TimelineEvent>[]) e.json!];
  }

  Future<MemoryProfile> _memory() async {
    await _run(); // Lets caches that fill once settle before the baseline.
    final before = await _vm.getAllocationProfile(
      _isolate,
      gc: true,
      reset: true,
    );
    for (var i = 0; i < leakCycles; i++) {
      await _run();
    }
    return _memoryAfter(before, cycles: leakCycles);
  }

  Future<MemoryProfile> _memoryAfter(
    AllocationProfile before, {
    required int cycles,
  }) async {
    final usage = await _vm.getMemoryUsage(_isolate);
    final process =
        await target.processBytes() ??
        (await _vm.getProcessMemoryUsage()).root?.size;
    final after = await _vm.getAllocationProfile(_isolate, gc: true);
    final growth = analyzeGrowth(before, after, appPackages: appPackages);
    return MemoryProfile(
      heapBytes: usage.heapUsage ?? 0,
      externalBytes: usage.externalUsage ?? 0,
      processBytes: process ?? 0,
      cycles: cycles,
      allocations: analyzeAllocations(after, appPackages: appPackages),
      growth: growth,
      holders: cycles == 0
          ? const {}
          : await _holders(after, growth.where((g) => g.instances >= cycles)),
    );
  }

  Future<Map<String, Holder>> _holders(
    AllocationProfile heap,
    Iterable<Growth> leaks,
  ) async {
    final holders = <String, Holder>{};
    for (final leak in leaks.where((g) => g.isApp).take(10)) {
      final type = heap.members!
          .map((m) => m.classRef!)
          .firstWhere(
            (c) => c.name == leak.type && isAppUrl(c.library?.uri, appPackages),
          );
      try {
        final found = await _vm.getInstances(_isolate, type.id!, 1);
        final object = found.instances?.firstOrNull;
        if (object == null) continue;
        final path = await _vm.getRetainingPath(_isolate, object.id!, 100);
        holders[leak.type] = describeHolder(path);
      } on RPCError catch (e) {
        stderr.writeln('Could not look up what holds ${leak.type}: $e');
      } on SentinelException {
        continue; // Collected in the meantime, so it did not leak.
      }
    }
    return holders;
  }

  Future<List<HttpCall>> _requests() async => [
    for (final r in (await _vm.getHttpProfile(_isolate)).requests)
      if (r.endTime != null)
        (
          method: r.method,
          // Queries often carry tokens, and reports get shared.
          url: '${r.uri.scheme}://${r.uri.authority}${r.uri.path}',
          status: r.response?.statusCode,
          ms: r.endTime!.difference(r.startTime).inMicroseconds / 1000,
        ),
  ];
}
