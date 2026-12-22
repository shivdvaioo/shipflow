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

  /// A commit with everything in the user's checkout, uncommitted and new files
  /// included. Neither the checkout, the index nor any branch changes.
  Future<String> snapshot() async {
    final root = await _git(['rev-parse', '--show-toplevel']);
    final index = {'GIT_INDEX_FILE': '${temp.path}/index'};
    await _git(['read-tree', 'HEAD'], environment: index);
    await _git(['-C', root, 'add', '--all'], environment: index);
    final tree = await _git(['write-tree'], environment: index);
    return _git([
      '-c', 'user.name=shipflow', '-c', 'user.email=shipflow@localhost', //
      'commit-tree', tree, '-p', 'HEAD', '-m', 'Uncommitted changes',
    ]);
  }

  /// Removes what an interrupted build left behind.
  void cleanUp() {
    if (_checkout case final path?) {
      Process.runSync('git', [
        'worktree', 'remove', '--force', path, //
      ], workingDirectory: app.path);
    }
    if (temp.existsSync()) temp.deleteSync(recursive: true);
  }

  String? _checkout;

  /// Returns the path of the APK built from [commit].
  Future<String> build(String commit, String label) async {
    final checkout = '${temp.path}/$label';
    _checkout = checkout;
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
      _checkout = null;
    }
  }

  Future<String> _git(
    List<String> args, {
    Map<String, String>? environment,
  }) async {
    final result = await Process.run(
      'git',
      args,
      workingDirectory: app.path,
      environment: environment,
    );
    if (result.exitCode != 0) {
      throw BuildException('git ${args.join(' ')} failed: ${result.stderr}');
    }
    return (result.stdout as String).trim();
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
