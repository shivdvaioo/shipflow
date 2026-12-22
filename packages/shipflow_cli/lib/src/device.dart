import 'dart:io';

import 'logcat.dart';

class DeviceException implements Exception {
  DeviceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The connected Android device, driven through `adb`.
class Device {
  Device({
    this.adbPath = 'adb',
    this.timeout = const Duration(seconds: 60),
    this.replaceApp = false,
  });

  final String adbPath;

  /// How long an app may take to finish its benchmark run.
  final Duration timeout;

  /// Allows wiping an installed copy of the app from a physical device.
  final bool replaceApp;
  int _launchId = 0;
  bool _prepared = false;

  Future<String> adb(List<String> args, {bool allowFailure = false}) async {
    final result = await Process.run(adbPath, args);
    if (result.exitCode != 0 && !allowFailure) {
      throw DeviceException(
        'adb ${args.join(' ')} failed: ${result.stderr}${result.stdout}',
      );
    }
    return result.stdout as String;
  }

  Future<String> shell(List<String> args) => adb(['shell', ...args]);

  /// Replaces [package] with [apk]; returns its launcher activity.
  Future<String> install(String apk, String package) async {
    if (!_prepared) await _prepare(package);
    // Builds may be signed with different debug keys, so replace fully.
    await adb(['uninstall', package], allowFailure: true);
    await adb(['install', '-g', apk]);
    // Compile ahead of time, otherwise ART's JIT adds noise to every launch.
    await shell(['cmd', 'package', 'compile', '-m', 'speed', '-f', package]);

    final activity = (await shell([
      'cmd', 'package', 'resolve-activity', '--brief', package, //
    ])).trim().split('\n').last.trim();
    if (!activity.contains('/')) {
      throw DeviceException('no launcher activity found for $package');
    }
    return activity;
  }

  Future<void> _prepare(String package) async {
    final path = await adb([
      'shell',
      'pm',
      'path',
      package,
    ], allowFailure: true);
    if (path.contains('package:') && !replaceApp && !await isEmulator()) {
      throw DeviceException(
        '$package is installed on this device. Measuring removes it together '
        'with its data; pass --replace-app if that is fine.',
      );
    }
    // Chatty apps would push our own lines out of a default-sized buffer.
    await adb(['logcat', '-G', '16M'], allowFailure: true);
    _prepared = true;
  }

  /// Cold-starts [activity] and waits until its benchmark run is complete.
  Future<LaunchLog> launch(
    String activity, {
    List<String> extras = const [],
  }) async {
    final package = activity.split('/').first;
    // Lets the parser skip output of earlier launches.
    final marker = 'shipflow-launch-${_launchId++}-end';
    await shell(['am', 'force-stop', package]);
    await shell(['log', '-t', 'shipflow', marker]);
    await shell(['am', 'start', '-W', '-n', activity, ...extras]);

    final deadline = DateTime.now().add(timeout);
    LaunchLog? log;
    while (DateTime.now().isBefore(deadline)) {
      log = LaunchLog.parse(
        await adb([
          'logcat', '-d', '-v', 'epoch', //
          'shipflow:I', 'flutter:I', 'ActivityTaskManager:I',
          'ActivityManager:I', '*:S', // Its name up to Android 9.
        ]),
        marker: marker,
        package: package,
      );
      if (log.error != null) throw DeviceException('app error: ${log.error}');
      if (log.complete) return log;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw DeviceException(
      log == null || log.isEmpty
          ? 'the app reported nothing within ${timeout.inSeconds}s. '
                'Is the APK a profile build of a shipflow_bench target?'
          : 'the app did not finish within ${timeout.inSeconds}s. Got '
                '${[...log.metrics.keys, if (log.done) 'done'].join(', ')}. '
                'Pass a longer --timeout if the device is slow.',
    );
  }

  static const _fixedSpeed = [
    'shell', 'cmd', 'power', 'set-fixed-performance-mode-enabled', //
  ];
  bool _speedIsFixed = false;

  /// Asks the phone to keep its processors at one sustainable speed, so that
  /// heat and power saving do not blur measurements. Not all phones can.
  Future<void> fixSpeed() async {
    final result = await Process.run(adbPath, [..._fixedSpeed, 'true']);
    final output = '${result.stdout}${result.stderr}'.trim();
    // Old versions and unsupported phones answer with a message.
    _speedIsFixed = result.exitCode == 0 && output.isEmpty;
    if (!_speedIsFixed) {
      stderr.writeln(
        'This device cannot fix its speed; measuring without it.'
        '${output.isEmpty ? '' : ' (${output.split('\n').first})'}',
      );
    }
  }

  /// Undoes [fixSpeed]. Synchronous, so that it also works on Ctrl+C.
  void releaseSpeed() {
    if (!_speedIsFixed) return;
    _speedIsFixed = false;
    Process.runSync(adbPath, [..._fixedSpeed, 'false']);
  }

  Future<String> describe() async {
    final model = await shell(['getprop', 'ro.product.model']);
    final api = await shell(['getprop', 'ro.build.version.sdk']);
    return '${model.trim()} (API ${api.trim()})';
  }

  Future<bool> isEmulator() async =>
      (await shell(['getprop', 'ro.boot.qemu'])).trim() == '1' ||
      (await shell(['getprop', 'ro.kernel.qemu'])).trim() == '1';
}
