import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart' hide Frame;
import 'package:vm_service/vm_service_io.dart';

import '../device.dart';
import 'analyze.dart';
import 'app_size.dart';
import 'model.dart';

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
    this.device, {
    required this.package,
    required this.appPackages,
    this.visits = 3,
    this.leakCycles = 5,
  });

  final Device device;

  /// Android application id.
  final String package;

  /// Dart packages that count as "your code".
  final Set<String> appPackages;
  final int visits;
  final int leakCycles;

  late VmService _vm;
  late String _isolate;

  /// Collects a profile; the raw trace is written to [tracePath] for
  /// https://ui.perfetto.dev.
  Future<Profile> collect(String apk, {required String tracePath}) async {
    final activity = await device.install(apk, package);
    await device.launch(activity); // Warm-up.
    final launch = await device.launch(
      activity,
      extras: [
        '--ez', 'enable-dart-profiling', 'true', //
        '--ez', 'endless-trace-buffer', 'true',
      ],
    );
    final onDevice = launch.vmService;
    if (onDevice == null) {
      throw DeviceException('no Dart VM service; use a profile build');
    }

    final port = (await device.adb([
      'forward', 'tcp:0', 'tcp:${onDevice.port}', //
    ])).trim();
    try {
      _vm = await vmServiceConnectUri('ws://127.0.0.1:$port${onDevice.path}ws');
      try {
        _isolate = await _findIsolate();
        return await _collect(apk, launch.metrics['startup']!, tracePath);
      } finally {
        await _vm.dispose();
      }
    } finally {
      await device.adb([
        'forward',
        '--remove',
        'tcp:$port',
      ], allowFailure: true);
    }
  }

  Future<Profile> _collect(String apk, double startupMs, String trace) async {
    final http = await _vm.isHttpProfilingAvailable(_isolate);
    if (http) await _vm.httpEnableTimelineLogging(_isolate, true);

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
    final appClasses = {
      for (final c
          in (await _vm.getClassList(_isolate)).classes ?? <ClassRef>[])
        if (isAppUrl(c.library?.uri, appPackages)) c.name ?? '',
    };

    stdout.writeln('pass 3/3  memory');
    final memory = await _memory();

    final first = runs.first;
    return Profile(
      device: await device.describe(),
      isEmulator: await device.isEmulator(),
      frameBudgetMs: 1000 / first.refreshRate,
      memory: memory,
      size: analyzeApk(apk),
      requests: http ? await _requests() : const [],
      screens: [
        ScreenProfile(
          name: 'startup',
          firstFrameMs: startupMs,
          frames: const [],
          cpu: analyzeCpu([startupCpu], appPackages: appPackages),
          rebuilds: const [],
          tracedFrames: 0,
        ),
        for (final (p, phase) in first.phases.indexed)
          () {
            final traced = analyzeRebuilds(
              events,
              tracedRun.window(p),
              frameStarts: [for (final f in tracedRun.frames) f['at'] as int],
              appClasses: appClasses,
            );
            final shown = [
              for (final r in runs)
                ((r.phases[p]['shown'] as int) - (r.phases[p]['from'] as int)) /
                    1000,
            ]..sort();
            return ScreenProfile(
              name: phase['name'] as String,
              firstFrameMs: shown[shown.length ~/ 2],
              frames: [for (final r in runs) ...r.framesIn(r.window(p))],
              cpu: analyzeCpu([
                for (final visit in cpu) visit[p],
              ], appPackages: appPackages),
              rebuilds: traced.rebuilds,
              tracedFrames: traced.frames,
              gcMs: analyzeGc(events, tracedRun.window(p)),
            );
          }(),
      ],
    );
  }

  Future<String> _findIsolate() async {
    final vm = await _vm.getVM();
    for (final ref in vm.isolates ?? <IsolateRef>[]) {
      final isolate = await _vm.getIsolate(ref.id!);
      if (isolate.extensionRPCs?.contains('ext.shipflow.run') ?? false) {
        return ref.id!;
      }
    }
    throw DeviceException('the app does not call runShipflowBench()');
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
    Future<void> trackBuilds(bool on) => _vm.callServiceExtension(
      'ext.flutter.profileWidgetBuilds',
      isolateId: _isolate,
      args: {'enabled': '$on'},
    );
    await _vm.setVMTimelineFlags(['Dart', 'Embedder', 'GC']);
    await _vm.clearVMTimeline();
    await trackBuilds(true);
    final run = await _run();
    await trackBuilds(false);

    final timeline = await _vm.getVMTimeline();
    final perfetto = await _vm.getPerfettoVMTimeline();
    await _vm.setVMTimelineFlags([]);
    File(path).writeAsBytesSync(base64Decode(perfetto.trace!));
    return (
      run,
      [for (final e in timeline.traceEvents ?? <TimelineEvent>[]) e.json!],
    );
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
    final usage = await _vm.getMemoryUsage(_isolate);
    final pss = parsePss(await device.shell(['dumpsys', 'meminfo', package]));
    final after = await _vm.getAllocationProfile(_isolate, gc: true);
    return MemoryProfile(
      heapBytes: usage.heapUsage ?? 0,
      externalBytes: usage.externalUsage ?? 0,
      pssBytes: pss,
      cycles: leakCycles,
      allocations: analyzeAllocations(after, appPackages: appPackages),
      growth: analyzeGrowth(before, after, appPackages: appPackages),
    );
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
