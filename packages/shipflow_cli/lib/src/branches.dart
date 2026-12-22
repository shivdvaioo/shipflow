import 'dart:io';

class BuildException implements Exception {
  BuildException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Builds benchmark APKs of any commit in temporary checkouts, so the user's
/// own checkout, with whatever is uncommitted in it, stays as it is.
class BranchBuilder {
  BranchBuilder({
    required this.app,
    required this.folder,
    required this.temp,
    required this.platform,
    this.target = 'benchmark/main.dart',
    this.setup,
    this.buildArgs = const [],
  });

  /// The app in the user's checkout.
  final Directory app;

  /// Path of [app] inside its repository.
  final String folder;

  /// Where checkouts and APKs go. The caller deletes it.
  final Directory temp;

  /// Flutter's name for the device's processor, e.g. `android-arm64`.
  final String platform;
  final String target;

  /// Shell script to run in the app folder before building.
  final String? setup;
  final List<String> buildArgs;

  /// Finds [name] as a branch, tag or commit, or as a branch on `origin`.
  Future<String> resolve(String name) async {
    for (final candidate in [name, 'origin/$name']) {
      final result = await Process.run('git', [
        'rev-parse', '--verify', '--quiet', '--end-of-options', //
        '$candidate^{commit}',
      ], workingDirectory: app.path);
      if (result.exitCode == 0) return (result.stdout as String).trim();
    }
    throw BuildException(
      'there is no branch, tag or commit "$name". '
      'If it is new on the server, run `git fetch` first.',
    );
  }

  /// Returns the path of the APK built from [commit].
  Future<String> build(String commit, String label) async {
    final checkout = '${temp.path}/$label';
    await _git(['worktree', 'add', '--detach', checkout, commit]);
    try {
      final path = folder == '.' ? checkout : '$checkout/$folder';
      if (!File('$path/$target').existsSync()) {
        throw BuildException(
          '$label has no $target, so there is nothing to measure. '
          'Merge or cherry-pick the ShipFlow setup into it.',
        );
      }
      if (setup case final script?) {
        await _run('bash', ['-euo', 'pipefail', '-c', script], path);
      }
      await _run('flutter', [
        'build', 'apk', '--profile', '--target-platform', platform, //
        '-t', target, ...buildArgs,
      ], path);
      final apk = Directory('$path/build/app/outputs/flutter-apk')
          .listSync()
          .whereType<File>()
          .firstWhere((f) => f.path.endsWith('-profile.apk'));
      return apk.copySync('${temp.path}/$label.apk').path;
    } finally {
      await _git(['worktree', 'remove', '--force', checkout]);
    }
  }

  Future<void> _git(List<String> args) async {
    final result = await Process.run('git', args, workingDirectory: app.path);
    if (result.exitCode != 0) {
      throw BuildException('git ${args.join(' ')} failed: ${result.stderr}');
    }
  }

  Future<void> _run(String command, List<String> args, String path) async {
    final process = await Process.start(
      command,
      args,
      workingDirectory: path,
      mode: ProcessStartMode.inheritStdio,
      environment: {
        'SHIPFLOW_APP': app.absolute.path,
        // A Gradle left running would compete with the measurements.
        'GRADLE_OPTS':
            '${Platform.environment['GRADLE_OPTS'] ?? ''} '
            '-Dorg.gradle.daemon=false',
      },
    );
    final code = await process.exitCode;
    if (code != 0) throw BuildException('$command failed with exit code $code');
  }
}

/// Flutter's target platform for the output of `getprop ro.product.cpu.abi`.
String targetPlatform(String abi) => switch (abi.trim()) {
  'arm64-v8a' => 'android-arm64',
  'x86_64' => 'android-x64',
  'armeabi-v7a' => 'android-arm',
  final other => throw BuildException('unsupported processor: $other'),
};
