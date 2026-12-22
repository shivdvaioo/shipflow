import 'dart:io';

const shipflowUrl = 'https://github.com/shivdvaioo/shipflow';

/// What `shipflow init` can find out about an app by reading its files.
class AppInfo {
  AppInfo({
    required this.package,
    required this.folder,
    this.applicationId,
    this.flavors = const [],
    this.flutterVersion,
    this.routes = const [],
    this.defaultBranch = 'main',
  });

  factory AppInfo.read(Directory app, String package) {
    String? text(String path) {
      final file = File('${app.path}/$path');
      return file.existsSync() ? file.readAsStringSync() : null;
    }

    final gradle =
        text('android/app/build.gradle.kts') ??
        text('android/app/build.gradle') ??
        '';
    final lib = Directory('${app.path}/lib');
    final sources = [
      if (lib.existsSync())
        for (final file in lib.listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.dart')) file.readAsStringSync(),
    ];
    return AppInfo(
      package: package,
      folder: folderInRepository(app),
      applicationId: RegExp(
        r'''applicationId\s*=?\s*["']([\w.]+)["']''',
      ).firstMatch(gradle)?[1],
      flavors: findFlavors(gradle),
      flutterVersion: RegExp(
        r'"flutter"\s*:\s*"(\d+\.\d+\.\d+)"',
      ).firstMatch(text('.fvmrc') ?? '')?[1],
      routes: findRoutes(sources),
      defaultBranch: _defaultBranch(app),
    );
  }

  final String package;

  /// Path from the repository root, `.` if the app is the repository.
  final String folder;
  final String? applicationId;
  final List<String> flavors;
  final String? flutterVersion;
  final List<String> routes;
  final String defaultBranch;

  static String _defaultBranch(Directory app) {
    final git = Process.runSync('git', [
      'symbolic-ref', '--short', 'refs/remotes/origin/HEAD', //
    ], workingDirectory: app.path);
    final name = git.exitCode == 0 ? (git.stdout as String).trim() : '';
    return name.isEmpty ? 'main' : name.replaceFirst('origin/', '');
  }

  static String folderInRepository(Directory app) {
    final git = Process.runSync('git', [
      'rev-parse', '--show-prefix', //
    ], workingDirectory: app.path);
    final prefix = git.exitCode == 0 ? (git.stdout as String).trim() : '';
    return prefix.isEmpty ? '.' : prefix.substring(0, prefix.length - 1);
  }
}

/// Names declared in a Gradle `productFlavors` block.
List<String> findFlavors(String gradle) {
  final start = gradle.indexOf(RegExp(r'productFlavors\s*\{'));
  if (start < 0) return const [];
  final flavors = <String>[];
  var depth = 0;
  for (final line in gradle.substring(start).split('\n')) {
    if (depth == 1) {
      final match = RegExp(
        r'''^\s*(?:(?:create|register|maybeCreate)\(\s*["'](\w+)["']\s*\)|(\w+))\s*\{''',
      ).firstMatch(line);
      if (match != null) flavors.add(match[1] ?? match[2]!);
    }
    depth += '{'.allMatches(line).length - '}'.allMatches(line).length;
    if (depth <= 0) break;
  }
  return flavors;
}

/// Absolute routes without parameters that appear in route tables.
List<String> findRoutes(Iterable<String> sources) {
  final pattern = RegExp(
    r'''(?:path\s*:\s*|routeName\s*=\s*)["'](/[\w\-/]+)["']|["'](/[\w\-/]+)["']\s*:\s*\(''',
  );
  return {
    for (final source in sources)
      for (final match in pattern.allMatches(source)) match[1] ?? match[2]!,
  }.toList()..sort();
}

/// Files to create, relative to the app folder.
Map<String, String> scaffold(AppInfo app, {required String ref}) {
  final up = app.folder == '.' ? '' : '../' * app.folder.split('/').length;
  return {
    'benchmark/main.dart': _benchmark(app),
    '$up.github/workflows/shipflow.yml': _workflow(app, ref),
  };
}

String _benchmark(AppInfo app) {
  final routes = app.routes.take(12).map((r) => '///   $r').join('\n');
  return '''
import 'package:${app.package}/main.dart' as app;
import 'package:shipflow_bench/shipflow_bench.dart';

/// Screens that ShipFlow measures. This file is a separate entry point, so
/// nothing here ends up in the app you ship.
${routes.isEmpty ? '' : '///\n/// Routes found in lib/:\n$routes\n'}void main() => runShipflowBench(
  start: app.main,
  screens: [
    // Opened like deep links. `home` is where to return to; leave it out to go
    // back instead. For screens without a route, use BenchScreen(open:, close:).
    //
    // BenchScreen.link('settings', '/settings', home: '/'),
  ],
);
''';
}

String _workflow(AppInfo app, String ref) {
  final flavor = app.flavors.firstOrNull;
  final options = [
    if (app.folder != '.') 'working-directory: ${app.folder}',
    'application-id: ${app.applicationId ?? 'TODO'}'
        '${flavor == null ? '' : ' # plus the suffix of the flavor, if any'}',
    if (flavor != null)
      'flavor: $flavor${app.flavors.length > 1 ? ' # or ${app.flavors.skip(1).join(', ')}' : ''}',
    if (app.flutterVersion != null) 'flutter-version: ${app.flutterVersion}',
    r"base-ref: ${{ github.event_name == 'schedule' && '30 days ago' || inputs.base || github.event.pull_request.base.sha }}",
    'shipflow-ref: $ref',
    '# Turn these on once the numbers look right:',
    'check-format: false',
    'integration-tests: false',
  ];
  return '''
name: ShipFlow

on:
  pull_request:
  # Actions > ShipFlow > Run workflow: choose any branch to test.
  workflow_dispatch:
    inputs:
      base:
        description: Branch, tag or commit to compare with
        default: ${app.defaultBranch}
  # Many small slowdowns pass one by one. Once a week, compare with the code
  # from 30 days ago.
  schedule:
    - cron: "0 4 * * 1"

permissions:
  contents: read
  pull-requests: write

jobs:
  quality:
    uses: shivdvaioo/shipflow/.github/workflows/flutter-quality.yml@$ref
    with:
      ${options.join('\n      ')}
    # Code generation, config files and secrets:
    # https://github.com/shivdvaioo/shipflow/blob/main/docs/ADOPTING.md#larger-apps
''';
}
