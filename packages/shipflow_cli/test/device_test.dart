@TestOn('!windows')
library;

import 'dart:io';

import 'package:shipflow_cli/src/device.dart';
import 'package:test/test.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('shipflow_device'));
  tearDown(() => temp.deleteSync(recursive: true));

  /// A stand-in for `adb` that notes its calls and runs [script].
  Device device(String script) {
    final adb = File('${temp.path}/adb')
      ..writeAsStringSync(
        '#!/bin/sh\necho "\$*" >> ${temp.path}/calls\n$script\n',
      );
    Process.runSync('chmod', ['+x', adb.path]);
    return Device(
      adbPath: adb.path,
      timeout: const Duration(seconds: 2),
      answerLimit: const Duration(seconds: 2),
    );
  }

  List<String> calls() => File('${temp.path}/calls').readAsLinesSync();

  /// Hangs the first time that a call matches [pattern].
  String hangOnce(String pattern) =>
      'case "\$*" in $pattern) if [ ! -f ${temp.path}/hung ]; then '
      'touch ${temp.path}/hung; exec sleep 60; fi;; esac';

  test('a call without an answer is made once more', () async {
    final phone = device('${hangOnce('*getprop*')}\necho Pixel');
    expect(await phone.shell(['getprop', 'model']), 'Pixel\n');
    expect(calls(), hasLength(2));
  });

  test('a device that never answers is an error, not a hang', () async {
    final phone = device('exec sleep 60');
    await expectLater(
      phone.shell(['getprop', 'model']),
      throwsA(isA<DeviceTimeout>()),
    );
    expect(calls(), hasLength(2));
  });

  test('a hanging start is repeated as a cold start', () async {
    final phone = device('''
${hangOnce('*am\\ start*')}
case "\$*" in logcat*)
  echo "I/shipflow( 1): shipflow-launch-1-end"
  echo "I/ActivityTaskManager( 5): Fully drawn com.a/.Main: +900ms"
  echo 'I/flutter ( 2): SHIPFLOW {"done":true}';;
esac''');
    final log = await phone.launch('com.a/.Main');
    expect(log.metrics['startup'], 900);
    expect(calls().where((c) => c.contains('force-stop')), hasLength(2));
  });
}
