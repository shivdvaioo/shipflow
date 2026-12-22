import 'package:shipflow_cli/src/branches.dart';
import 'package:test/test.dart';

void main() {
  test('builds for the processor of the device', () {
    expect(targetPlatform('arm64-v8a\n'), 'android-arm64');
    expect(targetPlatform('x86_64\n'), 'android-x64');
    expect(() => targetPlatform('mips'), throwsA(isA<BuildException>()));
  });
}
