import 'package:shipflow_cli/src/security.dart';
import 'package:test/test.dart';

const manifestPath = 'android/app/src/main/AndroidManifest.xml';

List<String> ids(Map<String, String> files, {Set<String> tracked = const {}}) =>
    [for (final i in reviewSecurity(files, tracked: tracked)) i.id];

List<String> dart(String code) => ids({'lib/a.dart': code});

void main() {
  test('finds secrets without repeating them', () {
    // Put together here, so that this file holds no key itself.
    final key = 'AKIA${'ABCDEFGH12345678'}';
    final issues = reviewSecurity({
      'lib/a.dart': "const a = '$key';\nconst dbPassword = 'hunter2hunter2';",
    });
    expect([for (final i in issues) i.line], [1, 2]);
    expect(securityMarkdown(issues), isNot(contains(key)));
    expect(securityHtml(issues, app: 'x'), isNot(contains('hunter2')));

    expect(dart("const passwordLabel = 'Enter your password';"), isEmpty);
    expect(dart("const passwordRoute = '/account/password2';"), isEmpty);
  });

  test('finds confidential data in plain storage and logs', () {
    expect(
      dart("""
final prefs = await SharedPreferences.getInstance();
prefs.setString('access_token', token);
prefs.setString('theme', 'dark');
print('signed in with \$userToken');
print('tokenizer ready');
if (kDebugMode) { print(authToken); }
"""),
      ['insecure_storage', 'logged_secret'],
    );
  });

  test('knows encrypted stores and harmless facts', () {
    expect(
      dart("""
final prefs = await SharedPreferences.getInstance();
await _secureStorage.write(key: 'token', value: token);
await prefs.setString(kFcmPushToken, fcmToken);
print('password set: \${user.hasPassword}');
const hint = 'http://local-ip:2283';
"""),
      isEmpty,
    );
  });

  test('finds insecure connections', () {
    expect(
      dart("""
client.badCertificateCallback = (cert, host, port) => true;
get('http://api.shop.ph/v1');
get('http://10.0.2.2:3000');
// get('http://old.shop.ph');
"""),
      ['accepts_any_certificate', 'cleartext_url'],
    );
  });

  test('finds weak random numbers and web views', () {
    expect(dart('final token = make(Random());'), ['weak_random']);
    expect(dart('final token = make(Random.secure());'), isEmpty);
    expect(dart('c.setJavaScriptMode(JavaScriptMode.unrestricted);'), [
      'open_webview',
    ]);
  });

  test('reads the Android and iOS settings', () {
    final issues = reviewSecurity({
      manifestPath: """
<manifest>
  <application android:label="x" android:usesCleartextTraffic="true">
    <activity android:name=".MainActivity" android:exported="true">
      <intent-filter><category android:name="android.intent.category.LAUNCHER"/></intent-filter>
    </activity>
    <receiver android:name=".PushReceiver" android:exported="true" />
  </application>
</manifest>""",
      'ios/Runner/Info.plist': '<key>NSAllowsArbitraryLoads</key>\n<true/>',
      'android/app/build.gradle.kts': """
buildTypes {
    release {
        signingConfig = signingConfigs.getByName("debug")
    }
}""",
    });
    expect(
      [for (final i in issues) (i.id, i.line)],
      unorderedEquals([
        ('cleartext_traffic', 2),
        ('cleartext_traffic', 1),
        ('debug_signing', 3),
        ('backup', 2),
        ('exported_component', 6),
      ]),
    );
    final edit = issues.firstWhere((i) => i.id == 'backup').edit!;
    expect(edit.after, contains('android:allowBackup="false"'));
    expect(issues.first.risk, Risk.high);
  });

  test('accepts a careful setup', () {
    expect(
      ids(
        {
          manifestPath:
              '<application android:allowBackup="false"></application>',
          'pubspec.yaml':
              'dependencies:\n  a:\n    git:\n      url: x\n      ref: v1\n',
          'Makefile':
              'release:\n\tflutter build apk --obfuscate '
              '--split-debug-info=symbols\n',
        },
        tracked: {'.env.example', 'android/app/debug.keystore'},
      ),
      isEmpty,
    );
  });

  test('finds shipped and committed secrets, and loose builds', () {
    expect(
      ids(
        {
          'pubspec.yaml':
              'dependencies:\n  a:\n    git:\n      url: x\n'
              'flutter:\n  assets:\n    - .env\n',
          'scripts/release.sh': 'flutter build appbundle --release\n',
        },
        tracked: {'android/key.properties'},
      ),
      [
        'bundled_env',
        'committed_secret',
        'unpinned_dependency',
        'not_obfuscated',
      ],
    );
  });

  test('can be told to ignore a line', () {
    expect(
      dart("// shipflow:ignore\nfinal u = 'http://api.shop.ph';"),
      isEmpty,
    );
  });

  test('looks up only packages from pub.dev', () {
    expect(
      publicPackages("""
packages:
  http:
    dependency: "direct main"
    description:
      name: http
      url: "https://pub.dev"
    source: hosted
    version: "1.2.0"
  company_kit:
    dependency: "direct main"
    description:
      name: company_kit
      url: "https://dart.example.com"
    source: hosted
    version: "3.0.0"
"""),
      {'http': '1.2.0'},
    );
  });
}
