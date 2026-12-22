import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'security_flows.dart';

enum Risk { high, medium, low }

/// A weakness found by reading the project.
class SecurityIssue {
  const SecurityIssue(
    this.id,
    this.risk,
    this.title, {
    required this.owasp,
    required this.why,
    required this.fix,
    this.file,
    this.line,
    this.edit,
  });

  /// Stable name to ignore or look up: `insecure_storage`.
  final String id;
  final Risk risk;
  final String title;

  /// Category of the OWASP Mobile Top 10 of 2024.
  final String owasp;
  final String why;
  final String fix;
  final String? file;
  final int? line;

  /// A safe, small change that fixes it.
  final Edit? edit;

  String get place =>
      file == null ? '' : '$file${line == null ? '' : ':$line'}';

  Attacker? get attacker => attackers[id];

  Map<String, dynamic> toJson() => {
    'id': id,
    'attacker': attacker?.title,
    'risk': risk.name,
    'title': title,
    'owasp': owasp,
    'why': why,
    'fix': fix,
    'file': file,
    'line': line,
  };
}

/// Replaces [before], which occurs in [file], with [after].
typedef Edit = ({String file, String before, String after, String note});

const _m1 = 'M1 Improper Credential Usage';
const _m2 = 'M2 Inadequate Supply Chain Security';
const _m5 = 'M5 Insecure Communication';
const _m6 = 'M6 Inadequate Privacy Controls';
const _m7 = 'M7 Insufficient Binary Protections';
const _m8 = 'M8 Security Misconfiguration';
const _m9 = 'M9 Insecure Data Storage';
const _m10 = 'M10 Insufficient Cryptography';

const androidManifest = 'android/app/src/main/AndroidManifest.xml';
const _plist = 'ios/Runner/Info.plist';

/// Words that mark a value as confidential. Whole words only, so that
/// `tokenizer` or `pinned` do not count.
const _sensitive =
    r'(?:access|refresh|auth|id|bearer|session)[_-]?tokens?|tokens?|jwt|'
    r'passwords?|passwd|passcode|pin[_-]?code|secrets?|private[_-]?key|'
    r'api[_-]?key|credentials?|card[_-]?number|cvv|ssn';

/// Reviews a Flutter project for common weaknesses without running it.
///
/// [files] maps paths relative to the project to their text. [tracked] lists
/// the files under version control, if known.
List<SecurityIssue> reviewSecurity(
  Map<String, String> files, {
  Set<String> tracked = const {},
}) {
  final issues = <SecurityIssue>[];
  for (final MapEntry(key: path, value: text) in files.entries) {
    final code = path.endsWith('.dart') ? withoutComments(text) : text;
    issues.addAll(_secrets(path, code));
    if (path.endsWith('.dart')) issues.addAll(_dart(path, code));
  }
  if (files[androidManifest] case final text?) {
    issues.addAll(_androidManifest(withoutXmlComments(text), files));
  }
  if (files[_plist] case final text?) {
    issues.addAll(_infoPlist(withoutXmlComments(text)));
  }
  issues
    ..addAll(_gradle(files))
    ..addAll(_pubspec(files['pubspec.yaml'] ?? ''))
    ..addAll(_builds(files))
    ..addAll(_tracked(tracked))
    ..addAll(reviewFlows(files));

  return [
    for (final issue in issues)
      if (!_isIgnored(issue, files)) issue,
  ]..sort((a, b) => a.risk.index.compareTo(b.risk.index));
}

/// Reads the files that [reviewSecurity] looks at.
Map<String, String> readProject(Directory app) {
  final root = app.path;
  final files = <String, String>{};
  void add(FileSystemEntity entity) {
    if (entity is! File || !entity.existsSync()) return;
    if (entity.lengthSync() > 1024 * 1024) return;
    final path = entity.path.substring(root.length + 1).replaceAll(r'\', '/');
    try {
      files[path] = entity.readAsStringSync();
    } on FileSystemException {
      return; // Not text.
    }
  }

  for (final path in [
    'pubspec.yaml', 'pubspec.lock', 'Makefile', androidManifest, _plist, //
    'android/app/build.gradle', 'android/app/build.gradle.kts',
    'firestore.rules', 'storage.rules', 'database.rules.json',
    'firebase/firestore.rules', 'firebase/storage.rules',
    'firebase/database.rules.json',
  ]) {
    add(File('$root/$path'));
  }
  void addAll(String folder, List<String> extensions) {
    final directory = Directory('$root/$folder');
    if (!directory.existsSync()) return;
    for (final file in directory.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (extensions.any(file.path.endsWith)) add(file);
    }
  }

  addAll('lib', ['.dart']);
  addAll('assets', ['.json', '.env', '.yaml', '.txt', '.pem']);
  addAll('android/app/src/main/res/xml', ['.xml']);
  addAll('android/app/src/main/kotlin', ['.kt']);
  addAll('android/app/src/main/java', ['.java']);
  addAll('ios/Runner', ['.swift', '.m']);
  addAll('.github/workflows', ['.yml', '.yaml']);
  addAll('scripts', ['.sh']);
  addAll('android/fastlane', ['Fastfile']);
  addAll('ios/fastlane', ['Fastfile']);
  return files;
}

/// Keys with an unmistakable shape. Values are never shown.
final _knownKeys = {
  'private key': RegExp(r'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----'),
  'AWS access key': RegExp(r'\b(?:AKIA|ASIA)[0-9A-Z]{16}\b'),
  'Stripe secret key': RegExp(r'\b[sr]k_live_[0-9A-Za-z]{16,}'),
  'GitHub token': RegExp(r'\b(?:gh[pousr]_[0-9A-Za-z]{36}|github_pat_\w{40,})'),
  'Slack token': RegExp(r'\bxox[abprs]-[0-9A-Za-z-]{10,}'),
  'Google OAuth secret': RegExp(r'\bGOCSPX-[\w-]{20,}'),
  'Mapbox secret token': RegExp(r'\bsk\.eyJ[\w-]{20,}'),
  'SendGrid key': RegExp(r'\bSG\.[\w-]{16,}\.[\w-]{16,}'),
  'OpenAI or Anthropic key': RegExp(r'\bsk-(?:ant-|proj-)[\w-]{20,}'),
};

Iterable<SecurityIssue> _secrets(String path, String text) sync* {
  for (final MapEntry(key: name, value: pattern) in _knownKeys.entries) {
    for (final m in pattern.allMatches(text)) {
      yield SecurityIssue(
        'hardcoded_secret',
        Risk.high,
        'A $name is part of the code',
        owasp: _m1,
        file: path,
        line: lineAt(text, m.start),
        why:
            'Anyone can unpack the app and read it. Obfuscation does not hide '
            'text.',
        fix:
            'Revoke the key now, then let your server make the calls that need '
            'it. It also stays in the git history.',
      );
    }
  }
  if (!path.endsWith('.dart')) return;
  final assigned = RegExp(
    '\\b(\\w*(?:secret|password|passwd|private_?key)\\w*)'
    r'''\s*[:=]\s*(?:const\s+)?['"]([^'"\s$]{12,})['"]''',
    caseSensitive: false,
  );
  for (final m in assigned.allMatches(text)) {
    // Labels, routes and storage keys look like words, secrets do not.
    final value = m[2]!;
    final random =
        RegExp(r'\d').hasMatch(value) && RegExp('[A-Za-z]').hasMatch(value);
    if (!random || value.contains('://') || value.contains('/')) continue;
    if (_knownKeys.values.any((k) => k.hasMatch(value))) continue;
    yield SecurityIssue(
      'hardcoded_secret',
      Risk.high,
      '`${m[1]}` looks like a secret in the code',
      owasp: _m1,
      file: path,
      line: lineAt(text, m.start),
      why: 'Anyone can unpack the app and read it.',
      fix:
          'Keep secrets on your server and give the app short-lived tokens. '
          '--dart-define does not help: its values end up in the app too.',
    );
  }
}

Iterable<SecurityIssue> _dart(String path, String text) sync* {
  Iterable<(RegExpMatch, int)> find(String pattern) sync* {
    for (final m in RegExp(pattern, caseSensitive: false).allMatches(text)) {
      yield (m, lineAt(text, m.start));
    }
  }

  // A variable that holds it: `userToken`, but not `tokenizer`.
  const value = '(?:$_sensitive)(?!\\w)';
  // `user.hasPassword` only says whether there is one.
  const fact = '(?![\\w.!?]*\\b(?:has|is|needs|should|can)[A-Z])';
  const word = '(?<![A-Za-z])(?:$_sensitive)';
  if (text.contains('SharedPreferences') || text.contains('GetStorage')) {
    // `write` belongs to GetStorage, but encrypted stores have one as well.
    final write = text.contains('GetStorage') ? '|write' : '';
    for (final (m, line) in find(
      '([\\w.!?]*)\\.(?:setString|setStringList$write)'
      '\\(\\s*([^,;]*?(?:$_sensitive)[^,;]*),',
    )) {
      if (m[1]!.toLowerCase().contains('secure')) continue;
      // The address for notifications does not give access to anything.
      if (RegExp('push|fcm|apns', caseSensitive: false).hasMatch(m[2]!)) {
        continue;
      }
      yield SecurityIssue(
        'insecure_storage',
        Risk.high,
        'Confidential data is saved without encryption',
        owasp: _m9,
        file: path,
        line: line,
        why:
            'SharedPreferences is a plain file. Backups, rooted phones and '
            'malware can read it.',
        fix:
            'Store it with flutter_secure_storage, which uses the Android '
            'Keystore and the iOS Keychain. Delete the old value as well.',
      );
    }
  }
  for (final (_, line) in find(
    r'badCertificateCallback\s*=\s*\([^)]*\)\s*(?:=>\s*true|\{\s*return true)',
  )) {
    yield SecurityIssue(
      'accepts_any_certificate',
      Risk.high,
      'Any server certificate is accepted',
      owasp: _m5,
      file: path,
      line: line,
      why: 'Someone on the same network can read and change all traffic.',
      fix:
          'Remove the callback. For a private test server, trust its '
          'certificate in debug builds only.',
    );
  }
  for (final (m, line) in find(r'''['"]http://([^/'"\s$:]+)''')) {
    final host = m[1]!;
    if (RegExp(
          r'^(?:localhost|127\.|10\.|192\.168\.|0\.0\.0\.0|172\.(?:1[6-9]|2\d|3[01])\.)|'
          r'(?:^|\.)(?:w3\.org|xmlsoap\.org|example\.com|apple\.com|android\.com|adobe\.com)$|\.local$',
        ).hasMatch(host) ||
        !host.contains('.')) {
      continue; // Development servers and names of XML formats.
    }
    yield SecurityIssue(
      'cleartext_url',
      Risk.medium,
      'Unencrypted address: http://$host',
      owasp: _m5,
      file: path,
      line: line,
      why: 'Others on the network can read and change what is sent.',
      fix: 'Use https://.',
    );
  }
  for (final (m, line) in find(
    '(?<![\\w.])(?:print|debugPrint|log|logger\\.\\w+)\\([^;]*?'
    '(?:\\\$\\{?$fact[\\w.!?]*$value|,\\s*$fact[\\w.]*$value|'
    '\\(\\s*$fact[\\w.]*$value\\s*\\))[^;]*;',
  )) {
    // Removed from release builds by the compiler.
    final before = text.substring(max(0, m.start - 120), m.start);
    if (RegExp(r'kDebugMode\)\s*\{?[^}]*$').hasMatch(before)) continue;
    yield SecurityIssue(
      'logged_secret',
      Risk.medium,
      'Confidential data may be written to the log',
      owasp: _m6,
      file: path,
      line: line,
      why:
          'print and debugPrint also work in release builds, and crash '
          'reporters often collect logs.',
      fix: 'Remove it, or log only that the value exists.',
    );
  }
  for (final (_, line) in find('$word\\w*\\s*=[^;]*(?<![\\w.])Random\\(\\)')) {
    yield SecurityIssue(
      'weak_random',
      Risk.medium,
      'Predictable random numbers for a secret',
      owasp: _m10,
      file: path,
      line: line,
      why: 'The values of Random() can be guessed.',
      fix: 'Use Random.secure().',
    );
  }
  for (final (_, line) in find(
    '(?<![\\w.])(?:md5|sha1)\\.convert\\([^;]*(?:password|passcode|pin)|AESMode\\.ecb',
  )) {
    yield SecurityIssue(
      'weak_crypto',
      Risk.medium,
      'Weak cryptography',
      owasp: _m10,
      file: path,
      line: line,
      why:
          'MD5 and SHA-1 of a password are quick to reverse, and ECB mode '
          'shows patterns of the content.',
      fix:
          'Let the server check passwords. Encrypt with AES-GCM and a key '
          'from the Keystore or Keychain.',
    );
  }
  final script = RegExp(
    r'JavaScriptMode\.unrestricted',
    caseSensitive: false,
  ).firstMatch(text);
  if (script != null &&
      !RegExp(
        'navigationDelegate|onNavigationRequest|shouldOverrideUrlLoading',
        caseSensitive: false,
      ).hasMatch(text)) {
    yield SecurityIssue(
      'open_webview',
      Risk.medium,
      'A web view runs scripts and can go to any site',
      owasp: 'M4 Insufficient Input/Output Validation',
      file: path,
      line: lineAt(text, script.start),
      why: 'A link can lead users to a foreign page inside your app.',
      fix:
          'Set a navigation delegate that only allows your own hosts, and open '
          'other links in the browser.',
    );
  }
}

Iterable<SecurityIssue> _androidManifest(
  String text,
  Map<String, String> files,
) sync* {
  final application = RegExp(r'<application\b[^>]*>').firstMatch(text);
  if (application == null) return;
  final tag = application[0]!;
  final line = lineAt(text, application.start);
  final attributeLine = {
    for (final name in ['allowBackup', 'usesCleartextTraffic', 'debuggable'])
      name: switch (text.indexOf('android:$name')) {
        < 0 => line,
        final at => lineAt(text, at),
      },
  };

  if (!tag.contains('android:allowBackup="false"') &&
      !tag.contains('android:dataExtractionRules') &&
      !tag.contains('android:fullBackupContent')) {
    final explicit = tag.contains('android:allowBackup="true"');
    yield SecurityIssue(
      'backup',
      Risk.medium,
      "Android copies the app's data into backups",
      owasp: _m9,
      file: androidManifest,
      line: attributeLine['allowBackup'],
      why:
          'That is the default. Saved sessions can move to other devices, and '
          'flutter_secure_storage cannot read its restored data.',
      fix:
          'Set android:allowBackup="false", or exclude files with '
          'android:dataExtractionRules.',
      edit: (
        file: androidManifest,
        before: explicit ? 'android:allowBackup="true"' : '<application',
        after: explicit
            ? 'android:allowBackup="false"'
            : '<application\n        android:allowBackup="false"',
        note: 'Users start fresh on a new phone.',
      ),
    );
  }
  if (tag.contains('android:usesCleartextTraffic="true"')) {
    yield SecurityIssue(
      'cleartext_traffic',
      Risk.high,
      'Android may use unencrypted connections to any server',
      owasp: _m5,
      file: androidManifest,
      line: attributeLine['usesCleartextTraffic'],
      why: 'Others on the network can read and change what is sent.',
      fix:
          'Set it to false. Allow single hosts in a network security config if '
          'you must.',
      edit: (
        file: androidManifest,
        before: 'android:usesCleartextTraffic="true"',
        after: 'android:usesCleartextTraffic="false"',
        note: 'Native http:// connections stop working, such as web views.',
      ),
    );
  }
  if (tag.contains('android:debuggable="true"')) {
    yield SecurityIssue(
      'debuggable',
      Risk.high,
      'The released app can be debugged',
      owasp: _m8,
      file: androidManifest,
      line: attributeLine['debuggable'],
      why: 'Anyone with the phone can read the data of the app.',
      fix: 'Remove android:debuggable. Gradle sets it for debug builds.',
      edit: (
        file: androidManifest,
        before: 'android:debuggable="true"',
        after: '',
        note: 'Debug builds stay debuggable.',
      ),
    );
  }
  for (final MapEntry(key: path, value: raw) in files.entries) {
    if (!path.startsWith('android/app/src/main/res/xml/')) continue;
    final config = withoutXmlComments(raw);
    final base = RegExp(
      r'<base-config[^>]*cleartextTrafficPermitted="true"',
    ).firstMatch(config);
    if (base == null) continue;
    yield SecurityIssue(
      'cleartext_traffic',
      Risk.high,
      'Android may use unencrypted connections to any server',
      owasp: _m5,
      file: path,
      line: lineAt(config, base.start),
      why: 'Others on the network can read and change what is sent.',
      fix: 'Allow it only in a <domain-config> for the hosts that need it.',
    );
  }

  final components = RegExp(
    r'<(activity|activity-alias|service|receiver|provider)\b([^>]*?)(/>|>(.*?)</\1>)',
    dotAll: true,
  );
  for (final m in components.allMatches(text)) {
    final attributes = m[2]!, body = m[4] ?? '';
    if (!attributes.contains('android:exported="true"') ||
        attributes.contains('android:permission') ||
        body.contains('android.intent.category.LAUNCHER') ||
        body.contains('android.intent.category.BROWSABLE')) {
      continue;
    }
    final name = RegExp('android:name="([^"]+)"').firstMatch(attributes)?[1];
    yield SecurityIssue(
      'exported_component',
      Risk.low,
      'Other apps can start ${name ?? 'a ${m[1]}'}',
      owasp: _m8,
      file: androidManifest,
      line: lineAt(text, m.start),
      why: 'An exported ${m[1]} without a permission is open to every app.',
      fix:
          'Set android:exported="false" unless other apps need it, and check '
          'what it receives.',
    );
  }
}

Iterable<SecurityIssue> _infoPlist(String text) sync* {
  final any = RegExp(
    r'<key>NSAllowsArbitraryLoads</key>\s*<true\s*/>',
  ).firstMatch(text);
  if (any == null) return;
  yield SecurityIssue(
    'cleartext_traffic',
    Risk.high,
    'iOS may use unencrypted connections to any server',
    owasp: _m5,
    file: _plist,
    line: lineAt(text, any.start),
    why:
        'It turns off App Transport Security. Apple asks for a justification '
        'at review.',
    fix:
        'Remove it. Use NSExceptionDomains for single hosts, or '
        'NSAllowsLocalNetworking for development.',
    edit: (
      file: _plist,
      before: any[0]!,
      after: any[0]!.replaceFirst(RegExp(r'<true\s*/>'), '<false/>'),
      note: 'Native http:// connections stop working, such as web views.',
    ),
  );
}

Iterable<SecurityIssue> _gradle(Map<String, String> files) sync* {
  for (final path in [
    'android/app/build.gradle',
    'android/app/build.gradle.kts',
  ]) {
    final text = files[path];
    if (text == null) continue;
    final debugKey = RegExp(
      r'^[^/\n]*signingConfig\s*=?\s*signingConfigs\.(?:debug\b|getByName\("debug"\))',
      multiLine: true,
    );
    final release = RegExp(
      r'\brelease\s*\{|getByName\("release"\)\s*\{',
    ).allMatches(text).lastOrNull;
    if (release == null) continue;
    final m = debugKey.allMatches(text, release.start).firstOrNull;
    if (m == null) continue;
    yield SecurityIssue(
      'debug_signing',
      Risk.high,
      'Release builds are signed with the debug key',
      owasp: _m8,
      file: path,
      line: lineAt(text, m.end),
      why:
          'The password of that key is public. Flutter puts this line into '
          'new projects.',
      fix:
          'Create an upload key and a release signing config: '
          'https://docs.flutter.dev/deployment/android#sign-the-app',
    );
  }
}

Iterable<SecurityIssue> _pubspec(String text) sync* {
  final lines = text.split('\n');
  for (final (i, line) in lines.indexed) {
    if (RegExp(r'^\s+-\s+\S*\.env\b').hasMatch(line)) {
      yield SecurityIssue(
        'bundled_env',
        Risk.high,
        'An .env file is shipped inside the app',
        owasp: _m1,
        file: 'pubspec.yaml',
        line: i + 1,
        why: 'Assets can be read by unzipping the app.',
        fix:
            'Keep only public settings in it, and move every secret to your '
            'server.',
      );
    }
    if (RegExp(r'^\s+git:').hasMatch(line)) {
      final indent = line.indexOf('git:');
      final block = lines
          .skip(i + 1)
          .takeWhile((l) => l.length - l.trimLeft().length > indent);
      if (block.any((l) => l.trimLeft().startsWith('ref:'))) continue;
      yield SecurityIssue(
        'unpinned_dependency',
        Risk.low,
        'A git dependency follows a moving branch',
        owasp: _m2,
        file: 'pubspec.yaml',
        line: i + 1,
        why: 'An update can bring in any code its owner has pushed.',
        fix: 'Add ref: with a commit or tag.',
      );
    }
  }
}

Iterable<SecurityIssue> _builds(Map<String, String> files) sync* {
  final build = RegExp(
    r'^(?!\s*#).*flutter build (?:apk|appbundle|ipa|ios)\b.*(?:\\\n.*)*',
    multiLine: true,
  );
  for (final MapEntry(key: path, value: text) in files.entries) {
    if (path.endsWith('.dart')) continue;
    for (final m in build.allMatches(text)) {
      final command = m[0]!;
      if (command.contains('--obfuscate') ||
          RegExp('--(?:debug|profile|simulator)').hasMatch(command)) {
        continue;
      }
      yield SecurityIssue(
        'not_obfuscated',
        Risk.low,
        'Release builds keep the names of classes and functions',
        owasp: _m7,
        file: path,
        line: lineAt(text, m.start),
        why: 'They make it easier to understand the app after unpacking it.',
        fix:
            'Add --obfuscate --split-debug-info=<folder> and keep the folder '
            'to read crash reports. It does not hide secrets.',
      );
    }
  }
}

Iterable<SecurityIssue> _tracked(Set<String> tracked) sync* {
  final secret = RegExp(
    r'(?:^|/)(?:key\.properties|\.env(?:\.(?!example|sample|template)\w+)?|'
    r'[^/]*(?:service[-_]?account|firebase-adminsdk)[^/]*\.json|'
    r'[^/]+\.(?:jks|keystore|p12|p8|mobileprovision))$',
  );
  for (final path in tracked) {
    if (!secret.hasMatch(path) || path.endsWith('debug.keystore')) continue;
    yield SecurityIssue(
      'committed_secret',
      Risk.high,
      'A file with keys or passwords is in git',
      owasp: _m1,
      file: path,
      why:
          'Everyone with access to the repository has it, also in old commits.',
      fix:
          'Replace the keys in it, run git rm --cached on it and add it to '
          '.gitignore. CI can get it from its secret store.',
    );
  }
}

bool _isIgnored(SecurityIssue issue, Map<String, String> files) {
  final line = issue.line, text = files[issue.file];
  if (line == null || text == null) return false;
  final lines = text.split('\n');
  return [
    for (final i in [line - 2, line - 1])
      if (i >= 0 && i < lines.length) lines[i],
  ].any((l) => l.contains('shipflow:ignore'));
}

int lineAt(String text, int offset) =>
    '\n'.allMatches(text.substring(0, offset)).length + 1;

/// Blanks comments but keeps every offset.
String withoutComments(String text) => text.replaceAllMapped(
  RegExp(r"""'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*"|//[^\n]*"""),
  (m) => m[0]!.startsWith('//') ? ' ' * m[0]!.length : m[0]!,
);

String withoutXmlComments(String text) => text.replaceAllMapped(
  RegExp('<!--.*?-->', dotAll: true),
  (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '),
);

/// Packages from pub.dev with their versions, out of a `pubspec.lock`.
Map<String, String> publicPackages(String lock) => {
  for (final m in RegExp(
    r'^  (\w+):\n((?:    .*\n?)+)',
    multiLine: true,
  ).allMatches(lock))
    if (m[2]!.contains('source: hosted') &&
        RegExp(r'url: "https://pub\.(?:dev|dartlang\.org)"').hasMatch(m[2]!))
      m[1]!: RegExp('version: "([^"]+)"').firstMatch(m[2]!)![1]!,
};

/// Asks osv.dev for known vulnerabilities in [packages].
Future<List<SecurityIssue>> knownVulnerabilities(
  Map<String, String> packages, {
  Uri? service,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final names = packages.keys.toList();
    final request = await client.postUrl(
      service ?? Uri.https('api.osv.dev', '/v1/querybatch'),
    );
    request.headers.contentType = ContentType.json;
    request.write(
      jsonEncode({
        'queries': [
          for (final name in names)
            {
              'package': {'name': name, 'ecosystem': 'Pub'},
              'version': packages[name],
            },
        ],
      }),
    );
    final response = await request.close();
    final body = await response.transform(utf8.decoder).join();
    if (response.statusCode != 200) {
      throw HttpException('osv.dev answered ${response.statusCode}');
    }
    final results = (jsonDecode(body) as Map)['results'] as List;
    return [
      for (final (i, result) in results.indexed)
        for (final vulnerability in (result as Map)['vulns'] as List? ?? [])
          SecurityIssue(
            'vulnerable_package',
            Risk.high,
            '${names[i]} ${packages[names[i]]} has a known vulnerability',
            owasp: _m2,
            file: 'pubspec.lock',
            why:
                'https://osv.dev/vulnerability/${(vulnerability as Map)['id']}',
            fix: 'Run flutter pub upgrade ${names[i]}, or replace the package.',
          ),
    ];
  } finally {
    client.close(force: true);
  }
}

String securityMarkdown(List<SecurityIssue> issues) {
  if (issues.isEmpty) return '### 🔒 Security: nothing found\n';
  const icons = {Risk.high: '🔴', Risk.medium: '🟠', Risk.low: '🟡'};
  return [
    '### 🔒 Security: ${issues.length} to look at\n',
    '| Who could attack | Open doors |\n|---|---|',
    for (final a in Attacker.values) '| ${a.title} | ${_doors(issues, a)} |',
    '',
    for (final i in issues)
      '- ${icons[i.risk]} **${i.title}**'
          '${i.place.isEmpty ? '' : ' · `${i.place}`'}  \n'
          '  ${i.why}  \n  _${i.fix}_ (${i.owasp})',
    '',
  ].join('\n');
}

String _doors(List<SecurityIssue> issues, Attacker attacker) {
  final open = issues.where((i) => i.attacker == attacker);
  if (open.isEmpty) return 'none found';
  final high = open.where((i) => i.risk == Risk.high).length;
  return '${open.length}${high == 0 ? '' : ' ($high high)'}';
}

/// A page that needs no network and can be sent around.
String securityHtml(List<SecurityIssue> issues, {required String app}) {
  final escape = const HtmlEscape().convert;
  int count(Risk risk) => issues.where((i) => i.risk == risk).length;
  return '''
<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Security of ${escape(app)}</title>
<style>
:root{color-scheme:light dark;--line:#8884;--high:#c62828;--medium:#b26a00;--low:#5f6b7a}
@media(prefers-color-scheme:dark){:root{--high:#ff8a80;--medium:#ffb74d;--low:#a9b4c2}}
body{font:16px/1.5 system-ui,sans-serif;max-width:820px;margin:40px auto;padding:0 20px}
article{border-top:1px solid var(--line);padding:18px 0}h2{font-size:18px;margin:4px 0}
p{margin:6px 0}code{overflow-wrap:anywhere}table{border-collapse:collapse;width:100%;margin-bottom:28px}
td{border-top:1px solid var(--line);padding:8px 0}td+td{text-align:right}.risk{font-weight:600}
.high{color:var(--high)}.medium{color:var(--medium)}.low{color:var(--low)}small{opacity:.75}
</style>
<h1>Security of ${escape(app)}</h1>
<p><b class="high">${count(Risk.high)} high</b>, <b class="medium">${count(Risk.medium)} medium</b>, <b class="low">${count(Risk.low)} low</b></p>
<p><small>Found by reading the code and settings. It does not replace a penetration test, and it cannot see your server.</small></p>
<h2>Who could attack</h2>
<table>${[for (final a in Attacker.values) '<tr><td>${escape(a.title)}<br><small>${escape(a.needs)}</small></td><td>${_doors(issues, a)}</td></tr>'].join()}</table>
${issues.isEmpty ? '<p>Nothing found.</p>' : ''}
${[for (final i in issues) '<article><span class="risk ${i.risk.name}">${i.risk.name}</span>'
        '<h2>${escape(i.title)}</h2>'
        '${i.place.isEmpty ? '' : '<p><code>${escape(i.place)}</code></p>'}'
        '<p>${escape(i.why)}</p><p><b>Fix:</b> ${escape(i.fix)}</p>'
        '<small>${i.attacker == null ? '' : '${escape(i.attacker!.title)} · '}OWASP Mobile ${escape(i.owasp)}</small></article>'].join('\n')}
</html>
''';
}

/// Ready-made encrypted storage, offered when secrets are saved in plain text.
const secureStoreCode = '''
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Keeps tokens and other confidential values in the Android Keystore and the
/// iOS Keychain. Use it instead of SharedPreferences for anything secret.
class SecureStore {
  const SecureStore();

  // Readable in the background after the first unlock, and never copied to
  // another device through a backup.
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  Future<String?> read(String key) => _storage.read(key: key);

  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  Future<void> delete(String key) => _storage.delete(key: key);

  /// Call this when the user signs out.
  Future<void> clear() => _storage.deleteAll();
}
''';
