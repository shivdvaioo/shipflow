import 'package:shipflow_cli/src/security.dart';
import 'package:shipflow_cli/src/security_flows.dart';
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

  test('finds weak spots in how data moves', () {
    expect(
      dart(r"""
final u = Uri.parse('https://api.shop.ph/me?access_token=$t');
dio.interceptors.add(LogInterceptor(requestBody: true));
final key = Key.fromUtf8('my 32 length key................');
final iv = IV.fromUtf8('0000000000000000');
db.rawQuery("SELECT * FROM users WHERE name = '$name'");
db.rawQuery("SELECT * FROM $table WHERE id = ?", [id]);
final code = await FlutterWebAuth2.authenticate(url: u, callbackUrlScheme: 'shop');
controller.addJavaScriptChannel('App', onMessageReceived: pay);
"""),
      unorderedEquals([
        'secret_in_url', 'logged_traffic', 'hardcoded_key', 'fixed_iv', //
        'sql_injection', 'login_without_pkce', 'script_bridge',
      ]),
    );
  });

  test('accepts careful handling of data', () {
    expect(
      dart(r"""
final u = Uri.https('api.shop.ph', '/me');
if (kDebugMode) dio.interceptors.add(LogInterceptor());
final key = Key.fromBase64(stored);
final iv = IV.fromSecureRandom(16);
final code = await FlutterWebAuth2.authenticate(url: '$u&code_challenge=$c');
controller.setNavigationDelegate(onlyShop);
controller.addJavaScriptChannel('App', onMessageReceived: check);
"""),
      isEmpty,
    );
  });

  test('reads network settings, links and shared files', () {
    const config = 'android/app/src/main/res/xml/network_security_config.xml';
    expect(
      ids({
        config: """
<network-security-config>
  <base-config><trust-anchors><certificates src="user"/></trust-anchors></base-config>
  <domain-config><domain>shop.ph</domain><pin-set><pin digest="SHA-256">a</pin></pin-set></domain-config>
</network-security-config>""",
        'android/app/src/main/res/xml/paths.xml':
            '<paths><root-path name="all" path="."/></paths>',
        manifestPath: """
<application android:allowBackup="false">
  <activity android:exported="true">
    <intent-filter>
      <category android:name="android.intent.category.BROWSABLE"/>
      <data android:scheme="https" android:host="shop.ph"/>
    </intent-filter>
  </activity>
</application>""",
      }),
      unorderedEquals([
        'user_certificates', 'pins', 'shared_files', 'unverified_link', //
      ]),
    );
    expect(
      ids({
        config:
            '<network-security-config><debug-overrides><trust-anchors>'
            '<certificates src="user"/></trust-anchors></debug-overrides>'
            '</network-security-config>',
      }),
      isEmpty,
    );
  });

  test('finds Firebase rules that let everyone in', () {
    expect(
      ids({
        'firestore.rules': """
match /{document=**} { allow read, write: if true; }
match /orders/{id} { allow read: if request.auth.uid == resource.data.owner; }""",
        'storage.rules':
            'match /{all=**} { allow read, write: if request.auth != null; }',
        'database.rules.json': '{"rules": {".read": true}}',
      }),
      unorderedEquals(['open_database', 'open_database', 'any_user_database']),
    );
  });

  test('says who could attack', () {
    final issues = reviewSecurity({
      'lib/a.dart': "get('http://api.shop.ph/v1');",
    });
    expect(issues.single.attacker, Attacker.network);
    expect(
      securityMarkdown(issues),
      allOf(
        contains('| Someone on the same network | 1 |'),
        contains('| Someone with the phone | none found |'),
      ),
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
