import 'package:shipflow_cli/src/logcat.dart';
import 'package:test/test.dart';

const log = '''
I/shipflow( 100): launch-1-end
I/flutter ( 200): SHIPFLOW {"metric":"screen.cart","ms":999}
I/flutter ( 200): SHIPFLOW {"done":true}
I/shipflow( 101): launch-2-end
I/ActivityTaskManager( 500): Displayed com.example.app/.MainActivity: +640ms
I/ActivityTaskManager( 500): Fully drawn com.other/.MainActivity: +5s
I/ActivityTaskManager( 500): Fully drawn com.example.app/.MainActivity: +1s204ms
I/flutter ( 201): The Dart VM service is listening on http://127.0.0.1:4567/aB_c=/
I/flutter ( 201): SHIPFLOW {"metric":"screen.cart","ms":41.5}
''';

LaunchLog parse(String text, [String marker = 'launch-2-end']) =>
    LaunchLog.parse(text, marker: marker, package: 'com.example.app');

void main() {
  test('reads only this app and this launch', () {
    final launch = parse(log);
    expect(launch.metrics, {'startup': 1204, 'screen.cart': 41.5});
    expect(launch.vmService, Uri.parse('http://127.0.0.1:4567/aB_c=/'));
    expect(launch.complete, isFalse);
  });

  test('is complete once the app says it is done', () {
    final launch = parse('${log}I/flutter ( 201): SHIPFLOW {"done":true}');
    expect(launch.complete, isTrue);
  });

  test('ignores later reports and lookalike output', () {
    final launch = parse(
      '${log}I/ActivityTaskManager( 5): '
      'Fully drawn com.example.app/.MainActivity: +9s\n'
      'I/flutter ( 201): SHIPFLOW is great',
    );
    expect(launch.metrics['startup'], 1204);
  });

  test('surfaces app errors', () {
    final launch = parse('${log}I/flutter ( 1): SHIPFLOW {"error":"boom"}');
    expect(launch.error, 'boom');
  });

  test('is empty until the marker shows up', () {
    expect(parse(log, 'launch-3-end').metrics, isEmpty);
  });

  test('parses Android durations', () {
    expect(parseAndroidDuration('812ms'), 812);
    expect(parseAndroidDuration('1s4ms'), 1004);
    expect(parseAndroidDuration('1m2s3ms'), 62003);
    expect(() => parseAndroidDuration('fast'), throwsFormatException);
  });
}
