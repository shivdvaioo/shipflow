import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../device.dart';
import 'analyze.dart';
import 'app_size.dart';
import 'model.dart';

/// A running benchmark app whose Dart VM service can be reached.
abstract class ProfileTarget {
  Uri get vmService;
  String get device;
  bool get isEmulator;

  /// False for debug builds, whose timings say nothing about the real app.
  bool get hasRealTimings;

  /// Time to the first frame as the platform saw it, if it measures that.
  double? get startupMs => null;

  /// Memory of the whole process, if the platform reports more than the VM.
  Future<int?> processBytes() async => null;

  /// Files of the installed app.
  List<SizeEntry> size();

  Future<void> close();
}

/// A prebuilt APK, installed and started through adb.
class ApkTarget extends ProfileTarget {
  ApkTarget._(
    this._device,
    this._package,
    this._apk, {
    required this.vmService,
    required this.device,
    required this.isEmulator,
    required this.startupMs,
  });

  static Future<ApkTarget> start(
    Device device, {
    required String apk,
    required String package,
  }) async {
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
    return ApkTarget._(
      device,
      package,
      apk,
      vmService: Uri.parse('ws://127.0.0.1:$port${onDevice.path}ws'),
      device: await device.describe(),
      isEmulator: await device.isEmulator(),
      startupMs: launch.metrics['startup'],
    );
  }

  final Device _device;
  final String _package;
  final String _apk;
  @override
  final Uri vmService;
  @override
  final String device;
  @override
  final bool isEmulator;
  @override
  final double? startupMs;
  @override
  bool get hasRealTimings => true;

  @override
  Future<int?> processBytes() async =>
      parsePss(await _device.shell(['dumpsys', 'meminfo', _package]));

  @override
  List<SizeEntry> size() => analyzeApk(_apk);

  @override
  Future<void> close() => _device.adb([
    'forward', '--remove', 'tcp:${vmService.port}', //
  ], allowFailure: true);
}

/// An app somebody else started, reachable at a VM service address.
class AttachedTarget extends ProfileTarget {
  AttachedTarget(Uri uri)
    : vmService = uri.scheme.startsWith('http')
          ? uri.replace(
              scheme: 'ws',
              path: '${uri.path}${uri.path.endsWith('/') ? '' : '/'}ws',
            )
          : uri;

  @override
  final Uri vmService;
  @override
  String get device => 'attached app';
  @override
  bool get isEmulator => false;
  @override
  bool get hasRealTimings => true;
  @override
  List<SizeEntry> size() => const [];
  @override
  Future<void> close() async {}
}

/// Any device Flutter knows, built and started with `flutter run`.
///
/// This is how iPhones are profiled: the Flutter tool already handles signing,
/// installing and the connection to the device.
class FlutterRunTarget extends ProfileTarget {
  FlutterRunTarget._(
    this._process,
    this._appId, {
    required this.vmService,
    required this.device,
    required this.isEmulator,
    required this.hasRealTimings,
    required bool isIos,
  }) : _isIos = isIos;

  static Future<FlutterRunTarget> start({
    required String deviceId,
    required String target,
    List<String> buildArgs = const [],
    bool debug = false,
    Duration timeout = const Duration(minutes: 15),
  }) async {
    final info = await _describe(deviceId);
    final isEmulator = info['emulator'] as bool? ?? false;
    final isIos = '${info['targetPlatform']}'.startsWith('ios');
    // Apple's simulators cannot run ahead-of-time compiled Dart.
    final isDebug = debug || isIos && isEmulator;
    if (isDebug) {
      stdout.writeln(
        '${debug ? 'This is a debug build.' : 'The iOS simulator only runs debug builds.'} Timings are left out; '
        'leaks, rebuilds and requests are still measured.',
      );
    }

    final process = await Process.start('flutter', [
      'run', '--machine', isDebug ? '--debug' : '--profile', //
      // The default buffer keeps only the last second or two of a busy app.
      '--endless-trace-buffer', '-d', deviceId, '-t', target, ...buildArgs,
    ]);
    final started = Completer<({String appId, Uri uri})>();
    final log = <String>[];
    void fail(String message) {
      if (started.isCompleted) return;
      final tail = log.skip(log.length > 30 ? log.length - 30 : 0).join('\n');
      started.completeError(DeviceException('$message\n$tail'));
    }

    process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(log.add);
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final event = parseDaemonEvent(line);
          if (event == null) {
            log.add(line);
            return;
          }
          final params = event['params'] as Map<String, dynamic>? ?? {};
          switch (event['event']) {
            case 'app.debugPort' when !started.isCompleted:
              started.complete((
                appId: params['appId'] as String,
                uri: Uri.parse(params['wsUri'] as String),
              ));
            case 'app.progress' when params['message'] != null:
              stdout.writeln(params['message']);
            case 'app.log' || 'daemon.logMessage':
              log.add('${params['log'] ?? params['message']}');
            case 'app.stop':
              fail('the app stopped: ${params['error'] ?? 'unknown reason'}');
          }
        });
    unawaited(process.exitCode.then((c) => fail('flutter run exited with $c')));

    try {
      final app = await started.future.timeout(
        timeout,
        onTimeout: () => throw DeviceException(
          'the app did not start within ${timeout.inMinutes} minutes',
        ),
      );
      return FlutterRunTarget._(
        process,
        app.appId,
        vmService: app.uri,
        device: '${info['name']} (${info['sdk']})',
        isEmulator: isEmulator,
        hasRealTimings: !isDebug,
        isIos: isIos,
      );
    } on DeviceException {
      process.kill();
      rethrow;
    }
  }

  static Future<Map<String, dynamic>> _describe(String id) async {
    final result = await Process.run('flutter', ['devices', '--machine']);
    final output = result.stdout as String;
    final start = output.indexOf('[');
    if (start < 0) throw DeviceException('flutter devices failed: $output');
    final devices = (jsonDecode(output.substring(start)) as List)
        .cast<Map<String, dynamic>>();
    return devices.firstWhere(
      (d) => d['id'] == id || d['name'] == id,
      orElse: () => throw DeviceException(
        'no device "$id". Connected: '
        '${devices.map((d) => '${d['name']} (${d['id']})').join(', ')}',
      ),
    );
  }

  final Process _process;
  final String _appId;
  final bool _isIos;
  @override
  final Uri vmService;
  @override
  final String device;
  @override
  final bool isEmulator;
  @override
  final bool hasRealTimings;

  @override
  List<SizeEntry> size() {
    // Debug builds carry a VM and unoptimized code, so their size is noise.
    if (!hasRealTimings || !_isIos) return const [];
    final products = Directory('build/ios/iphoneos');
    if (!products.existsSync()) return const [];
    final app = products.listSync().whereType<Directory>().where(
      (d) => d.path.endsWith('.app'),
    );
    return app.isEmpty ? const [] : analyzeIosApp(app.first);
  }

  @override
  Future<void> close() async {
    _process.stdin.writeln(
      jsonEncode([
        {
          'id': 1,
          'method': 'app.stop',
          'params': {'appId': _appId},
        },
      ]),
    );
    await _process.exitCode.timeout(
      const Duration(seconds: 20),
      onTimeout: () {
        _process.kill();
        return -1;
      },
    );
  }
}

/// Decodes a `flutter run --machine` line such as `[{"event": ...}]`.
Map<String, dynamic>? parseDaemonEvent(String line) {
  if (!line.startsWith('[{')) return null;
  try {
    final decoded = jsonDecode(line);
    if (decoded case [final Map<String, dynamic> event]) return event;
  } on FormatException {
    // Ordinary output that happens to look similar.
  }
  return null;
}
