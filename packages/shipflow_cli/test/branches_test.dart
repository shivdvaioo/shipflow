import 'dart:io';

import 'package:shipflow_cli/src/branches.dart';
import 'package:test/test.dart';

void main() {
  test('builds for the processor of the device', () {
    expect(targetPlatform('arm64-v8a\n'), 'android-arm64');
    expect(targetPlatform('x86_64\n'), 'android-x64');
    expect(() => targetPlatform('mips'), throwsA(isA<BuildException>()));
  });

  test(
    'a snapshot has new and changed files and leaves the checkout alone',
    () async {
      final temp = Directory.systemTemp.createTempSync('shipflow_test');
      addTearDown(() => temp.deleteSync(recursive: true));
      final repo = Directory('${temp.path}/repo')..createSync();
      String git(List<String> args) {
        final result = Process.runSync('git', [
          '-c', 'user.name=t', '-c', 'user.email=t@localhost', ...args, //
        ], workingDirectory: repo.path);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        return (result.stdout as String).trim();
      }

      git(['init', '-q']);
      File('${repo.path}/a.txt').writeAsStringSync('old');
      git(['add', '.']);
      git(['commit', '-qm', 'first']);
      File('${repo.path}/a.txt').writeAsStringSync('changed');
      File('${repo.path}/b.txt').writeAsStringSync('new');
      final before = git(['status', '--porcelain']);

      final commit = await BranchBuilder(
        app: repo,
        folder: '.',
        temp: temp,
        platform: 'android-x64',
      ).snapshot();

      expect(git(['show', '$commit:a.txt']), 'changed');
      expect(git(['show', '$commit:b.txt']), 'new');
      expect(git(['status', '--porcelain']), before);
      expect(git(['rev-list', '--count', 'HEAD']), '1');
    },
  );
}
