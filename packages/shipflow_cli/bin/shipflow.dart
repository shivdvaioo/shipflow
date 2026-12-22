import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:shipflow_cli/src/bench.dart';
import 'package:shipflow_cli/src/compare.dart';
import 'package:shipflow_cli/src/coverage.dart';
import 'package:shipflow_cli/src/device.dart';
import 'package:shipflow_cli/src/history.dart';
import 'package:shipflow_cli/src/profile/collector.dart';
import 'package:shipflow_cli/src/profile/findings.dart';
import 'package:shipflow_cli/src/profile/report.dart';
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
        ..addCommand(ProfileCommand())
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
  );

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
    final result = await BenchRunner(
      _device(options),
      package: options.option('package')!,
      rounds: int.parse(options.option('rounds')!),
      launches: int.parse(options.option('launches')!),
    ).run(headApk: options.option('head')!, baseApk: options.option('base'));
    result.write(options.option('out')!);
    return 0;
  }
}

class CompareCommand extends Command<int> {
  CompareCommand() {
    argParser
      ..addOption('threshold', defaultsTo: '12', help: 'Allowed slowdown in %.')
      ..addOption('min-ms', defaultsTo: '10', help: 'Ignore smaller changes.')
      ..addOption(
        'size-threshold',
        defaultsTo: '5',
        help: 'Allowed growth in %.',
      )
      ..addOption('markdown', help: 'Also write the report to this file.');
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
    double number(String name) => double.parse(options.option(name)!);
    final report = compare(
      BenchResult.read(options.rest.single),
      limits: Limits(
        time: number('threshold') / 100,
        minMs: number('min-ms'),
        size: number('size-threshold') / 100,
      ),
    );
    final markdown = report.toMarkdown();
    stdout.write(markdown);
    if (options.option('markdown') case final path?) {
      File(path).writeAsStringSync(markdown);
    }
    return report.failed ? 1 : 0;
  }
}

class ProfileCommand extends Command<int> {
  ProfileCommand() {
    _addDeviceOptions(argParser);
    argParser
      ..addOption('apk', mandatory: true, help: 'Profile APK to inspect.')
      ..addOption('package', mandatory: true, help: 'Android application id.')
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
    final out = Directory(options.option('out')!)..createSync(recursive: true);
    final appPackages = options.multiOption('app-package').toSet();
    final profile = await ProfileCollector(
      _device(options),
      package: options.option('package')!,
      appPackages: appPackages.isEmpty ? {_pubspecName()} : appPackages,
    ).collect(options.option('apk')!, tracePath: '${out.path}/trace.pftrace');

    final findings = withoutIgnored(
      findProblems(profile),
      options.multiOption('ignore'),
    );
    final json = {
      ...profile.toJson(),
      'findings': [for (final f in findings) f.toJson()],
    };
    final markdown = findingsMarkdown(findings);
    File('${out.path}/profile.json').writeAsStringSync(jsonEncode(json));
    File('${out.path}/report.html').writeAsStringSync(reportHtml(json));
    File('${out.path}/summary.md').writeAsStringSync(markdown);
    stdout
      ..writeln('\n$markdown')
      ..writeln('Report: ${File('${out.path}/report.html').absolute.path}')
      ..writeln('Trace:  open ${out.path}/trace.pftrace in ui.perfetto.dev');

    final found = {for (final f in findings) f.kind};
    final missing = options.multiOption('expect').toSet().difference(found);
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

  String _pubspecName() {
    final file = File('pubspec.yaml');
    final match = file.existsSync()
        ? RegExp(
            r'^name:\s*(\w+)',
            multiLine: true,
          ).firstMatch(file.readAsStringSync())
        : null;
    return match?[1] ??
        usageException('Run this next to pubspec.yaml or pass --app-package.');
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
