import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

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
    // Debug builds are several times slower, most of all on a busy simulator.
    final limit = target.hasRealTimings ? timeout : timeout * 5;
    final deadline = DateTime.now().add(limit);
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
    throw DeviceException(
      'the app did not $goal within ${limit.inSeconds}s. '
      'Pass a longer --timeout if the device is slow.',
    );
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

  /// [track] also records what is created and never disposed.
  Future<_Run> _run({bool track = false}) async => _Run(
    (await _vm.callServiceExtension(
      'ext.shipflow.run',
      isolateId: _isolate,
      args: {if (track) 'track': 'true'},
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
    // First, because looking at objects keeps them alive for a while.
    final sizes = await _collections();
    final before = await _vm.getAllocationProfile(
      _isolate,
      gc: true,
      reset: true,
    );
    late _Run last;
    for (var i = 0; i < leakCycles; i++) {
      last = await _run(track: true);
    }
    return _memoryAfter(
      before,
      cycles: leakCycles,
      sizes: sizes,
      undisposed: [
        for (final u in (last.json['undisposed'] as List? ?? []).cast<Map>())
          if (isAppUrl(u['url'] as String, appPackages) &&
              (u['count'] as int) >= leakCycles)
            (
              type: u['type'] as String,
              url: u['url'] as String,
              line: u['line'] as int,
              count: u['count'] as int,
            ),
      ],
    );
  }

  Future<MemoryProfile> _memoryAfter(
    AllocationProfile before, {
    required int cycles,
    Map<String, int> sizes = const {},
    List<Undisposed> undisposed = const [],
  }) async {
    final usage = await _vm.getMemoryUsage(_isolate);
    final process =
        await target.processBytes() ??
        (await _vm.getProcessMemoryUsage()).root?.size;
    final after = await _vm.getAllocationProfile(_isolate, gc: true);
    final growth = analyzeGrowth(before, after, appPackages: appPackages);
    final holders = cycles == 0
        ? const <String, Holder>{}
        : await _holders(after, growth.where((g) => g.instances >= cycles));
    final sizesAfter = cycles == 0
        ? const <String, int>{}
        : await _collections();
    return MemoryProfile(
      undisposed: undisposed,
      growing: [
        for (final MapEntry(key: name, value: size) in sizesAfter.entries)
          if (sizes[name] case final old? when size - old >= cycles)
            (name: name, before: old, after: size),
      ],
      heapBytes: usage.heapUsage ?? 0,
      externalBytes: usage.externalUsage ?? 0,
      processBytes: process ?? 0,
      cycles: cycles,
      allocations: analyzeAllocations(after, appPackages: appPackages),
      growth: growth,
      holders: holders,
    );
  }

  /// Static and top-level variables of the app, looked up once.
  List<({String name, String id})>? _variables;

  Future<List<({String name, String id})>> _findVariables() async {
    final found = <({String name, String id})>[];
    final isolate = await _vm.getIsolate(_isolate);
    await _each(isolate.libraries ?? <LibraryRef>[], (library) async {
      if (!isAppUrl(library.uri, appPackages)) return;
      final object = await _vm.getObject(_isolate, library.id!);
      for (final v in (object as Library).variables ?? <FieldRef>[]) {
        found.add((name: _plain(v.name), id: v.id!));
      }
    });
    final classes = await _vm.getClassList(_isolate);
    await _each(classes.classes ?? <ClassRef>[], (type) async {
      if (!isAppUrl(type.library?.uri, appPackages)) return;
      final object = await _vm.getObject(_isolate, type.id!);
      for (final f in (object as Class).fields ?? <FieldRef>[]) {
        if (f.isStatic ?? false) {
          found.add((name: '${type.name}.${_plain(f.name)}', id: f.id!));
        }
      }
    });
    return found;
  }

  /// Lengths of the lists, maps and sets that live as long as the app: in
  /// static and top-level variables, and in app objects that exist only a few
  /// times, such as stores and services.
  Future<Map<String, int>> _collections() async {
    final sizes = <String, int>{};
    void note(String name, Object? value) {
      if (value case InstanceRef(
        kind: 'List' || 'Map' || 'Set',
        :final length?,
      )) {
        sizes[name] = max(sizes[name] ?? 0, length);
      }
    }

    await _each(_variables ??= await _findVariables(), (variable) async {
      final field = await _vm.getObject(_isolate, variable.id) as Field;
      note(variable.name, field.staticValue);
    });
    final heap = await _vm.getAllocationProfile(_isolate, gc: true);
    final few = [
      for (final m in heap.members ?? <ClassHeapStats>[])
        if (isAppUrl(m.classRef?.library?.uri, appPackages) &&
            (m.instancesCurrent ?? 0) > 0 &&
            m.instancesCurrent! <= 3)
          m.classRef!,
    ];
    await _each(few, (type) async {
      final found = await _vm.getInstances(_isolate, type.id!, 3);
      for (final ref in found.instances ?? <ObjRef>[]) {
        final object = await _vm.getObject(_isolate, ref.id!);
        if (object is! Instance) continue;
        for (final field in object.fields ?? <BoundField>[]) {
          // Fields inherited from Flutter are not the app's business.
          final owner = field.decl?.owner;
          if (owner is ClassRef && !isAppUrl(owner.library?.uri, appPackages)) {
            continue;
          }
          final name = field.decl?.name ?? '${field.name}';
          note('${type.name}.${_plain(name)}', field.value);
        }
      }
    });
    return sizes;
  }

  /// The VM appends a library key to private names: `_log@123`.
  static String _plain(String? name) => (name ?? '?').split('@').first;

  /// Runs [body] for all [items], many at a time. Objects can disappear while
  /// they are being looked at.
  static Future<void> _each<T>(
    List<T> items,
    Future<void> Function(T) body,
  ) async {
    for (var i = 0; i < items.length; i += 32) {
      await Future.wait([
        for (final item in items.skip(i).take(32))
          () async {
            try {
              await body(item);
            } on SentinelException {
              return;
            } on RPCError {
              return;
            }
          }(),
      ]);
    }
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
          url: r.uri
              .replace(userInfo: '', query: '', fragment: '')
              .toString()
              .replaceFirst(RegExp(r'[?#]+$'), ''),
          exposed: exposedNames(r.uri),
          status: r.response?.statusCode,
          ms: r.endTime!.difference(r.startTime).inMicroseconds / 1000,
        ),
  ];
}
