import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:shipflow_cli/src/bench.dart';
import 'package:shipflow_cli/src/branches.dart';
import 'package:shipflow_cli/src/calibrate.dart';
import 'package:shipflow_cli/src/compare.dart';
import 'package:shipflow_cli/src/coverage.dart';
import 'package:shipflow_cli/src/device.dart';
import 'package:shipflow_cli/src/history.dart';
import 'package:shipflow_cli/src/init.dart';
import 'package:shipflow_cli/src/mcp.dart';
import 'package:shipflow_cli/src/profile/collector.dart';
import 'package:shipflow_cli/src/profile/findings.dart';
import 'package:shipflow_cli/src/profile/model.dart';
import 'package:shipflow_cli/src/profile/report.dart';
import 'package:shipflow_cli/src/profile/source.dart';
import 'package:shipflow_cli/src/profile/target.dart';
import 'package:shipflow_cli/src/release.dart';
import 'package:shipflow_cli/src/result.dart';

/// Exit codes: 0 passed, 1 a gate failed, 2 the tool could not do its job.
Future<void> main(List<String> args) async {
  final runner =
      CommandRunner<int>(
          'shipflow',
          'Performance gates and releases for Flutter.',
        )
        ..addCommand(BenchCommand())
        ..addCommand(CompareCommand())
        ..addCommand(CompareBranchesCommand())
        ..addCommand(CalibrateCommand())
        ..addCommand(McpCommand())
        ..addCommand(ProfileCommand())
        ..addCommand(RecordCommand())
        ..addCommand(InitCommand())
        ..addCommand(CoverageCommand())
        ..addCommand(HistoryCommand())
        ..addCommand(VersionCommand())
        ..addCommand(ChangelogCommand());
  try {
    exitCode = await runner.run(args) ?? 0;
  } on UsageException catch (e) {
    stderr.writeln(e);
    exitCode = 2;
  } on Exception catch (e) {
    stderr.writeln('shipflow: $e');
    exitCode = 2;
  }
}

void _addDeviceOptions(ArgParser parser) => parser
  ..addOption(
    'timeout',
    defaultsTo: '60',
    help: 'Seconds one launch may take, including all screens.',
  )
  ..addFlag(
    'replace-app',
    negatable: false,
    help: 'Allow removing the installed app and its data from a real device.',
  )
  ..addFlag(
    'fixed-speed',
    negatable: false,
    help:
        'Keep the processors of an Android phone at one speed while measuring, '
        'if it can.\nTurned off again at the end; a restart also resets it.',
  );

/// Runs [body] with the speed fixed if asked for, and always releases it.
Future<T> _withSpeed<T>(
  ArgResults options,
  Device device,
  Future<T> Function() body,
) async {
  if (!options.flag('fixed-speed')) return body();
  final interrupt = ProcessSignal.sigint.watch().listen((_) {
    device.releaseSpeed();
    exit(130);
  });
  try {
    await device.fixSpeed();
    return await body();
  } finally {
    device.releaseSpeed();
    await interrupt.cancel();
  }
}

void _addLowEndOptions(ArgParser parser) => parser
  ..addFlag(
    'low-end',
    negatable: false,
    help: 'Also estimate what would stutter on a slower phone.',
  )
  ..addOption(
    'slowdown',
    defaultsTo: '4',
    help: 'How much slower that phone is than the connected device.',
  );

double? _slowdown(ArgResults options) =>
    options.flag('low-end') ? double.parse(options.option('slowdown')!) : null;

Device _device(ArgResults options) => Device(
  timeout: Duration(seconds: int.parse(options.option('timeout')!)),
  replaceApp: options.flag('replace-app'),
);

class BenchCommand extends Command<int> {
  BenchCommand() {
    _addDeviceOptions(argParser);
    argParser
      ..addOption('head', mandatory: true, help: 'Profile APK under test.')
      ..addOption('base', help: 'Profile APK to compare with.')
      ..addOption('package', mandatory: true, help: 'Android application id.')
      ..addOption('rounds', defaultsTo: '4', help: 'Turns per build.')
      ..addOption('launches', defaultsTo: '5', help: 'Cold starts per turn.')
      ..addOption('out', defaultsTo: 'result.json');
  }

  @override
  final name = 'bench';
  @override
  final description = 'Measure cold starts and screens on a connected device.';

  @override
  Future<int> run() async {
    final options = argResults!;
    final device = _device(options);
    final runner = BenchRunner(
      device,
      package: options.option('package')!,
      rounds: int.parse(options.option('rounds')!),
      launches: int.parse(options.option('launches')!),
    );
    final result = await _withSpeed(
      options,
      device,
      () => runner.run(
        headApk: options.option('head')!,
        baseApk: options.option('base'),
      ),
    );
    result.write(options.option('out')!);
    return 0;
  }
}

void _addLimitOptions(ArgParser parser) => parser
  ..addOption('threshold', defaultsTo: '12', help: 'Allowed slowdown in %.')
  ..addOption('min-ms', defaultsTo: '10', help: 'Ignore smaller changes.')
  ..addOption('max-ms', defaultsTo: '200', help: 'Never allow more.')
  ..addOption('size-threshold', defaultsTo: '5', help: 'Allowed growth in %.');

Limits _limits(ArgResults options) {
  double number(String name) => double.parse(options.option(name)!);
  return Limits(
    time: number('threshold') / 100,
    minMs: number('min-ms'),
    maxMs: number('max-ms'),
    size: number('size-threshold') / 100,
  );
}

class CompareCommand extends Command<int> {
  CompareCommand() {
    _addLimitOptions(argParser);
    argParser.addOption(
      'markdown',
      help: 'Also write the report to this file.',
    );
  }

  @override
  final name = 'compare';
  @override
  final description = 'Gate on a result file; exits 1 on a regression.';
  @override
  String get invocation => 'shipflow compare [options] <result.json>';

  @override
  int run() {
    final options = argResults!;
    if (options.rest.length != 1) usageException('Pass one result file.');
    final report = compare(
      BenchResult.read(options.rest.single),
      limits: _limits(options),
    );
    final markdown = report.toMarkdown();
    stdout.write(markdown);
    if (options.option('markdown') case final path?) {
      File(path).writeAsStringSync(markdown);
    }
    return report.failed ? 1 : 0;
  }
}

class CompareBranchesCommand extends Command<int> {
  CompareBranchesCommand() {
    _addDeviceOptions(argParser);
    _addLimitOptions(argParser);
    argParser
      ..addOption(
        'package',
        help:
            'Android application id, with the suffix of the flavor.\n'
            '(defaults to the one in android/app/build.gradle)',
      )
      ..addOption(
        'setup',
        help:
            'Shell script to run in each checkout before building, e.g.\n'
            r"""'cp "$SHIPFLOW_APP/.env" .'. SHIPFLOW_APP is your own app folder.""",
      )
      ..addOption(
        'target',
        abbr: 't',
        defaultsTo: 'benchmark/main.dart',
        help: 'Entry point that calls runShipflowBench().',
      )
      ..addOption('rounds', defaultsTo: '4', help: 'Turns per build.')
      ..addOption('launches', defaultsTo: '5', help: 'Cold starts per turn.')
      ..addOption('out', defaultsTo: 'result.json');
  }

  @override
  final name = 'compare-branches';
  @override
  final description =
      'Build two branches and compare their speed on a connected Android '
      'device.\nWithout <head> it measures your uncommitted changes. Your checkout '
      'is not touched.';
  @override
  String get invocation =>
      'shipflow compare-branches [options] <base> [<head>] '
      '[-- flutter build arguments]';

  @override
  Future<int> run() async {
    final options = argResults!;
    final names = options.rest.takeWhile((a) => !a.startsWith('-')).toList();
    if (names.isEmpty || names.length > 2) {
      usageException('Pass one or two branches.');
    }
    final buildArgs = options.rest.skip(names.length).toList();
    final base = names.first, head = names.elementAtOrNull(1);
    final app = AppInfo.read(Directory.current, _pubspecName());
    final package = options.option('package') ?? app.applicationId;
    if (package == null) usageException('Pass --package.');

    final device = _device(options);
    final builder = BranchBuilder(
      app: Directory.current,
      folder: app.folder,
      // Also fails early if no device is connected.
      platform: targetPlatform(
        await device.shell(['getprop', 'ro.product.cpu.abi']),
      ),
      temp: Directory.systemTemp.createTempSync('shipflow'),
      target: options.option('target')!,
      setup: options.option('setup'),
      buildArgs: buildArgs,
    );
    final interrupt = ProcessSignal.sigint.watch().listen((_) {
      device.releaseSpeed();
      builder.cleanUp();
      exit(130);
    });
    try {
      final baseCommit = await builder.resolve(base);
      final headCommit = head == null
          ? await builder.snapshot()
          : await builder.resolve(head);
      final headName = head ?? 'your uncommitted changes';
      stdout.writeln('Building $base (${baseCommit.substring(0, 8)})');
      final baseApk = await builder.build(baseCommit, 'base');
      stdout.writeln('Building $headName (${headCommit.substring(0, 8)})');
      final headApk = await builder.build(headCommit, 'head');

      if (options.flag('fixed-speed')) await device.fixSpeed();
      final result = await BenchRunner(
        device,
        package: package,
        rounds: int.parse(options.option('rounds')!),
        launches: int.parse(options.option('launches')!),
      ).run(headApk: headApk, baseApk: baseApk);
      result.write(options.option('out')!);
      final report = compare(result, limits: _limits(options));
      stdout.write('\nBase: $base, head: $headName\n\n${report.toMarkdown()}');
      return report.failed ? 1 : 0;
    } finally {
      await interrupt.cancel();
      device.releaseSpeed();
      builder.cleanUp();
    }
  }
}

class CalibrateCommand extends Command<int> {
  CalibrateCommand() {
    _addLimitOptions(argParser);
  }

  @override
  final name = 'calibrate';
  @override
  final description =
      'Check how reliable the gate is on your machine.\nTakes results of '
      '`shipflow bench` where --base and --head are the same APK.';
  @override
  String get invocation => 'shipflow calibrate [options] <result.json>...';

  @override
  int run() {
    final options = argResults!;
    if (options.rest.isEmpty) usageException('Pass at least one result file.');
    final c = calibrate(
      options.rest.map(BenchResult.read),
      limits: _limits(options),
    );
    String percent(double v) => '${(v * 100).toStringAsFixed(0)}%';
    stdout.writeln(
      '${c.falseAlarms} false alarms in ${c.comparisons} comparisons of '
      'identical builds.',
    );
    for (final MapEntry(key: size, value: share) in c.caught.entries) {
      stdout.writeln(
        'A startup that is ${percent(size)} slower is caught '
        '${percent(share)} of the time.',
      );
    }
    return 0;
  }
}

class McpCommand extends Command<int> {
  McpCommand() {
    argParser
      ..addOption('package', help: 'See `compare-branches`.')
      ..addOption('setup', help: 'See `compare-branches`.');
  }

  @override
  final name = 'mcp';
  @override
  final description =
      'Let an AI coding tool profile this app and prove that its fixes work.\n'
      'Speaks the Model Context Protocol on stdin and stdout. Arguments after '
      '-- go to every build.';

  @override
  Future<int> run() async {
    await McpServer(
      _runSelf,
      setup: argResults!.option('setup'),
      package: argResults!.option('package'),
      buildArgs: argResults!.rest,
    ).serve(stdin, stdout);
    return 0;
  }

  /// A separate process, because commands print and stdout is the protocol.
  static Future<({int exitCode, String output})> _runSelf(
    List<String> args,
  ) async {
    final result = await Process.run(Platform.resolvedExecutable, [
      ...Platform.executableArguments,
      Platform.script.toFilePath(),
      ...args,
    ]);
    final output = '${result.stdout}${result.stderr}'.trim();
    const limit = 20000; // The report is at the end, build logs before it.
    return (
      exitCode: result.exitCode,
      output: output.length > limit
          ? output.substring(output.length - limit)
          : output,
    );
  }
}

class ProfileCommand extends Command<int> {
  ProfileCommand() {
    _addDeviceOptions(argParser);
    _addLowEndOptions(argParser);
    argParser
      ..addSeparator('Either a prebuilt Android app:')
      ..addOption('apk', help: 'Profile APK to inspect.')
      ..addOption('package', help: 'Android application id.')
      ..addSeparator('or any device from `flutter devices`, such as an iPhone:')
      ..addOption('device', abbr: 'd', help: 'Device id or name.')
      ..addOption(
        'target',
        abbr: 't',
        defaultsTo: 'benchmark/main.dart',
        help: 'Entry point to build. Arguments after -- go to `flutter run`.',
      )
      ..addSeparator('Options:')
      ..addMultiOption(
        'app-package',
        help:
            'Dart packages that are your code.\n'
            '(defaults to the name in ./pubspec.yaml)',
      )
      ..addMultiOption(
        'fail-on',
        help: 'Exit with 1 if these kinds are found, e.g. leak,jank.',
      )
      ..addMultiOption(
        'ignore',
        splitCommas: false,
        help: 'Hide known findings: "kind" or "kind:part of the title".',
      )
      ..addMultiOption(
        'expect',
        help: 'Fail unless these kinds of findings are present.',
        hide: true, // For testing the profiler itself.
      )
      ..addOption('out', defaultsTo: 'profile', help: 'Output directory.');
  }

  @override
  final name = 'profile';
  @override
  final description =
      'Find what makes the app slow, large or leaky on a connected device.';

  @override
  Future<int> run() async {
    final options = argResults!;
    // `flutter run` has its own device handling, so only adb can do this.
    if (options.option('device') != null && options.flag('fixed-speed')) {
      usageException('--fixed-speed needs --apk.');
    }
    final device = _device(options);
    return _withSpeed(options, device, () => _profile(options, device));
  }

  Future<int> _profile(ArgResults options, Device adb) async {
    final out = Directory(options.option('out')!)..createSync(recursive: true);
    final appPackages = options.multiOption('app-package').toSet();
    final target = await _start(options, adb);
    final Profile profile;
    try {
      profile = await ProfileCollector(
        target,
        appPackages: appPackages.isEmpty ? {_pubspecName()} : appPackages,
        timeout: Duration(seconds: int.parse(options.option('timeout')!)),
        slowdown: _slowdown(options),
      ).collect(tracePath: '${out.path}/trace.pftrace');
    } finally {
      await target.close();
    }

    final findings = _writeReport(out, profile, options.multiOption('ignore'));
    final found = {for (final f in findings) f.kind};
    final missing = options
        .multiOption('expect')
        .where((rule) => !findings.any((f) => matches(f, rule)));
    if (missing.isNotEmpty) {
      stderr.writeln('Expected findings are missing: ${missing.join(', ')}');
      return 1;
    }
    final forbidden = options
        .multiOption('fail-on')
        .toSet()
        .intersection(found);
    if (forbidden.isNotEmpty) {
      stderr.writeln('Failing because of: ${forbidden.join(', ')}');
      return 1;
    }
    return 0;
  }

  Future<ProfileTarget> _start(ArgResults options, Device adb) async {
    final apk = options.option('apk'), package = options.option('package');
    if (options.option('device') case final device?) {
      if (apk != null) usageException('Pass either --apk or --device.');
      return FlutterRunTarget.start(
        deviceId: device,
        target: options.option('target')!,
        buildArgs: options.rest,
      );
    }
    if (apk == null || package == null) {
      usageException('Pass --apk and --package, or --device.');
    }
    return ApkTarget.start(adb, apk: apk, package: package);
  }
}

/// Name of the app in the current directory, i.e. the package to call "yours".
String _pubspecName() {
  final file = File('pubspec.yaml');
  final match = file.existsSync()
      ? RegExp(
          r'^name:\s*(\w+)',
          multiLine: true,
        ).firstMatch(file.readAsStringSync())
      : null;
  if (match == null) {
    throw const FormatException(
      'run this next to pubspec.yaml or pass --app-package',
    );
  }
  return match[1]!;
}

List<Finding> _writeReport(
  Directory out,
  Profile profile,
  List<String> ignore,
) {
  final app = Directory.current;
  final findings = withoutIgnored(
    findProblems(profile, source: AppSource.read(app)),
    ignore,
  );
  final json = {
    ...profile.toJson(),
    'findings': [for (final f in findings) f.toJson()],
  };
  final previous = File('${out.path}/profile.json');
  final markdown = [
    findingsMarkdown(findings),
    if (previous.existsSync())
      ?changesSince(
        jsonDecode(previous.readAsStringSync()) as Map<String, dynamic>,
        json,
      ),
  ].join('\n');
  File('${out.path}/profile.json').writeAsStringSync(jsonEncode(json));
  File('${out.path}/report.html').writeAsStringSync(reportHtml(json));
  File('${out.path}/summary.md').writeAsStringSync(markdown);
  stdout
    ..writeln('\n$markdown')
    ..writeln('Report: ${File('${out.path}/report.html').absolute.path}')
    ..writeln('Trace:  open ${out.path}/trace.pftrace in ui.perfetto.dev');
  if (Platform.environment['GITHUB_ACTIONS'] == 'true') {
    _annotate(findings, AppInfo.folderInRepository(app));
  }
  return findings;
}

/// Shows findings next to the code in a pull request.
void _annotate(List<Finding> findings, String folder) {
  String escape(String text) => text
      .replaceAll('%', '%25')
      .replaceAll('\r', '%0D')
      .replaceAll('\n', '%0A');
  String property(String text) =>
      escape(text).replaceAll(':', '%3A').replaceAll(',', '%2C');
  final prefix = folder == '.' ? '' : '$folder/';
  for (final f in findings) {
    if (f.source case final at?) {
      stdout.writeln(
        '::warning file=${property('$prefix${at.file}')},line=${at.line},'
        'title=${property(f.title)}::${escape('${f.evidence} ${f.advice}')}',
      );
    }
  }
}

class RecordCommand extends Command<int> {
  RecordCommand() {
    _addLowEndOptions(argParser);
    argParser
      ..addOption('device', abbr: 'd', help: 'Device id or name.')
      ..addOption(
        'target',
        abbr: 't',
        defaultsTo: 'lib/main.dart',
        help: 'Entry point to build. Arguments after -- go to `flutter run`.',
      )
      ..addOption(
        'uri',
        help: 'VM service address of an app that is already running.',
      )
      ..addOption(
        'seconds',
        help: 'Record for a fixed time instead of waiting for Enter.',
      )
      ..addFlag(
        'track-builds',
        negatable: false,
        help: 'Also count widget rebuilds. Makes frames slower.',
      )
      ..addMultiOption('app-package', help: 'Dart packages that are your code.')
      ..addMultiOption('ignore', splitCommas: false, help: 'See `profile`.')
      ..addOption('out', defaultsTo: 'profile', help: 'Output directory.');
  }

  @override
  final name = 'record';
  @override
  final description =
      'Profile any app while you use it. Needs no changes to the app.';

  @override
  Future<int> run() async {
    final options = argResults!;
    final uri = options.option('uri'), device = options.option('device');
    if ((uri == null) == (device == null)) {
      usageException('Pass either --device or --uri.');
    }
    final packages = options.multiOption('app-package').toSet();
    final seconds = options.option('seconds');
    final out = Directory(options.option('out')!)..createSync(recursive: true);
    final target = uri != null
        ? AttachedTarget(Uri.parse(uri))
        : await FlutterRunTarget.start(
            deviceId: device!,
            target: options.option('target')!,
            buildArgs: options.rest,
          );
    final Profile profile;
    try {
      final input = stdin.asBroadcastStream();
      if (seconds == null) {
        stdout.writeln('Go to the screen to profile, then press Enter.');
        await input.first;
      }
      profile =
          await ProfileCollector(
            target,
            appPackages: packages.isEmpty ? {_pubspecName()} : packages,
            slowdown: _slowdown(options),
          ).record(
            tracePath: '${out.path}/trace.pftrace',
            trackBuilds: options.flag('track-builds'),
            stop: () {
              if (seconds != null) {
                stdout.writeln('Recording for $seconds seconds.');
                return Future<void>.delayed(
                  Duration(seconds: int.parse(seconds)),
                );
              }
              stdout.writeln(
                'Recording. Use the app, then press Enter to stop.',
              );
              return input.first;
            },
          );
    } finally {
      await target.close();
    }
    _writeReport(out, profile, options.multiOption('ignore'));
    if (profile.screens.first.frames.isEmpty) {
      stderr.writeln(
        'Warning: the app drew nothing while recording. Scroll, tap or open a '
        'screen to measure frames.',
      );
    }
    return 0;
  }
}

class InitCommand extends Command<int> {
  InitCommand() {
    argParser.addOption(
      'ref',
      defaultsTo: 'main',
      help: 'ShipFlow tag or commit to pin.',
    );
  }

  @override
  final name = 'init';
  @override
  final description =
      'Set up ShipFlow in the app in this folder, without changing its code.';

  @override
  Future<int> run() async {
    final app = AppInfo.read(Directory.current, _pubspecName());
    final files = scaffold(app, ref: argResults!.option('ref')!);
    for (final MapEntry(key: path, value: content) in files.entries) {
      final file = File(path);
      if (file.existsSync()) {
        stdout.writeln('kept     $path (already exists)');
        continue;
      }
      file
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
      stdout.writeln('created  $path');
    }
    if (!File('pubspec.yaml').readAsStringSync().contains('shipflow_bench')) {
      final result = await Process.run('flutter', [
        'pub', 'add', //
        'dev:shipflow_bench:${jsonEncode({
          'git': {'url': shipflowUrl, 'path': 'packages/shipflow_bench', 'ref': argResults!.option('ref')},
        })}',
      ]);
      if (result.exitCode != 0) {
        stderr.writeln('${result.stdout}${result.stderr}');
        return 2;
      }
      stdout.writeln('added    shipflow_bench to dev_dependencies');
    }
    stdout.writeln(
      '\nNext: list the screens to measure in benchmark/main.dart, then run\n'
      '  shipflow profile --device <id from `flutter devices`>',
    );
    return 0;
  }
}

class CoverageCommand extends Command<int> {
  CoverageCommand() {
    argParser.addOption(
      'min',
      defaultsTo: '0',
      help: 'Required coverage in %.',
    );
  }

  @override
  final name = 'coverage';
  @override
  final description = 'Gate on line coverage from an lcov file.';
  @override
  String get invocation => 'shipflow coverage [options] <lcov.info>';

  @override
  int run() {
    if (argResults!.rest.length != 1) usageException('Pass one lcov file.');
    final percent =
        lineCoverage(File(argResults!.rest.single).readAsStringSync()) * 100;
    final required = double.parse(argResults!.option('min')!);
    stdout.writeln(
      'Line coverage ${percent.toStringAsFixed(1)}% '
      '(required ${required.toStringAsFixed(0)}%)',
    );
    return percent < required ? 1 : 0;
  }
}

class HistoryCommand extends Command<int> {
  HistoryCommand() {
    argParser
      ..addOption('result', mandatory: true)
      ..addOption('commit', mandatory: true)
      ..addOption(
        'dir',
        mandatory: true,
        help: 'Holds history.jsonl, trend.svg.',
      );
  }

  @override
  final name = 'history';
  @override
  final description = 'Append a result to the history and redraw the chart.';

  @override
  int run() {
    final dir = argResults!.option('dir')!;
    final entry = historyEntry(
      BenchResult.read(argResults!.option('result')!),
      commit: argResults!.option('commit')!,
    );
    final file = File('$dir/history.jsonl')
      ..createSync(recursive: true)
      ..writeAsStringSync('$entry\n', mode: FileMode.append);
    File(
      '$dir/trend.svg',
    ).writeAsStringSync(historyChart(file.readAsStringSync()));
    return 0;
  }
}

class VersionCommand extends Command<int> {
  @override
  final name = 'version';
  @override
  final description = 'Print store version fields for a release tag.';
  @override
  String get invocation => 'shipflow version <tag>';

  @override
  int run() {
    if (argResults!.rest.length != 1) usageException('Pass one tag.');
    final tag = ReleaseTag.parse(argResults!.rest.single);
    stdout
      ..writeln('name=${tag.name}')
      ..writeln('prerelease=${tag.isPrerelease}');
    return 0;
  }
}

class ChangelogCommand extends Command<int> {
  @override
  final name = 'changelog';
  @override
  final description = 'Release notes from the previous version tag to <tag>.';
  @override
  String get invocation => 'shipflow changelog <tag>';

  @override
  int run() {
    if (argResults!.rest.length != 1) usageException('Pass one tag.');
    final tag = argResults!.rest.single;
    final previous = Process.runSync('git', [
      'describe', '--tags', '--abbrev=0', '--match', 'v[0-9]*', '$tag^', //
    ]);
    // No earlier tag: the first release lists everything.
    final range = previous.exitCode == 0
        ? '${(previous.stdout as String).trim()}..$tag'
        : tag;
    final log = Process.runSync('git', [
      'log', '--no-merges', '--format=$gitLogFormat', range, //
    ]);
    if (log.exitCode != 0) {
      throw ProcessException('git', ['log'], '${log.stderr}');
    }
    stdout.write(changelog(parseGitLog(log.stdout as String)));
    return 0;
  }
}
