import 'security.dart';

/// Who could use a weakness. Security researchers start from this question,
/// because it says what an attacker needs before they can do any harm.
enum Attacker {
  internet(
    'Anyone on the internet',
    'Needs nothing but the app from the store',
  ),
  network(
    'Someone on the same network',
    'Public Wi-Fi, a hotel, a fake hotspot',
  ),
  link('Someone who sends a link', 'The user has to tap it'),
  app('Another app on the phone', 'The user has installed it'),
  device('Someone with the phone', 'Lost, stolen, shared, or rooted');

  const Attacker(this.title, this.needs);

  final String title;
  final String needs;
}

/// The attacker each kind of issue is open to.
const attackers = {
  'hardcoded_secret': Attacker.internet,
  'committed_secret': Attacker.internet,
  'bundled_env': Attacker.internet,
  'google_key': Attacker.internet,
  'open_database': Attacker.internet,
  'any_user_database': Attacker.internet,
  'debug_signing': Attacker.internet,
  'not_obfuscated': Attacker.internet,
  'vulnerable_package': Attacker.internet,
  'unpinned_dependency': Attacker.internet,
  'hardcoded_key': Attacker.internet,
  'fixed_iv': Attacker.internet,
  'weak_random': Attacker.internet,
  'zip_slip': Attacker.internet,
  'accepts_any_certificate': Attacker.network,
  'cleartext_traffic': Attacker.network,
  'cleartext_url': Attacker.network,
  'user_certificates': Attacker.network,
  'pins': Attacker.network,
  'secret_in_url': Attacker.network,
  'open_webview': Attacker.link,
  'script_bridge': Attacker.link,
  'webview_files': Attacker.link,
  'sql_injection': Attacker.link,
  'login_without_pkce': Attacker.app,
  'unverified_link': Attacker.app,
  'exported_component': Attacker.app,
  'shared_files': Attacker.app,
  'task_reparenting': Attacker.app,
  'copied_secret': Attacker.app,
  'insecure_storage': Attacker.device,
  'readable_keychain': Attacker.device,
  'backup': Attacker.device,
  'debuggable': Attacker.device,
  'logged_secret': Attacker.device,
  'logged_traffic': Attacker.device,
  'weak_crypto': Attacker.device,
  'yes_no_biometrics': Attacker.device,
};

const _m1 = 'M1 Improper Credential Usage';
const _m3 = 'M3 Insecure Authentication/Authorization';
const _m4 = 'M4 Insufficient Input/Output Validation';
const _m5 = 'M5 Insecure Communication';
const _m6 = 'M6 Inadequate Privacy Controls';
const _m8 = 'M8 Security Misconfiguration';
const _m9 = 'M9 Insecure Data Storage';
const _m10 = 'M10 Insufficient Cryptography';

typedef _Rule = ({
  String id,
  Risk risk,
  String title,
  String owasp,
  RegExp pattern,

  /// The file is fine if it contains this.
  RegExp? unless,
  String why,
  String fix,
});

final _dartRules = <_Rule>[
  (
    id: 'accepts_any_certificate',
    risk: Risk.high,
    title: 'Any server certificate is accepted',
    owasp: _m5,
    pattern: RegExp(
      r'onBadCertificate:\s*\([^)]*\)\s*(?:=>\s*true|\{\s*return true)|'
      r'ServerTrustAuthResponseAction\.PROCEED',
    ),
    unless: null,
    why: 'Someone on the same network can read and change all traffic.',
    fix:
        'Remove it. For a private test server, trust its certificate in debug '
        'builds only.',
  ),
  (
    id: 'secret_in_url',
    risk: Risk.medium,
    title: 'Confidential data is part of an address',
    owasp: _m5,
    pattern: RegExp(
      r'''[?&](?:access_?token|refresh_?token|auth_?token|token|jwt|password|secret|session_?id)=\$''',
      caseSensitive: false,
    ),
    // The address in the QR code of an authenticator has to hold the secret.
    unless: RegExp('otpauth:'),
    why:
        'Addresses end up in the logs of servers, proxies and crash reporters, '
        'even over https.',
    fix: 'Send it in the Authorization header or in the body.',
  ),
  (
    id: 'logged_traffic',
    risk: Risk.medium,
    title: 'Requests may be written to the log in release builds',
    owasp: _m6,
    pattern: RegExp(r'\b(?:LogInterceptor|PrettyDioLogger|CurlLogger\w*)\('),
    unless: RegExp(r'\bk(?:Debug|Release|Profile)Mode\b|\bassert\('),
    why: 'They contain tokens, passwords and personal data.',
    fix: 'Add the logger only `if (kDebugMode)`.',
  ),
  (
    id: 'hardcoded_key',
    risk: Risk.high,
    title: 'An encryption key is part of the code',
    owasp: _m10,
    pattern: RegExp(
      r'''\bKey\.from(?:Utf8|Base64|Base16)\(\s*['"][^'"$]+['"]|HiveAesCipher\(\s*(?:const\s*)?\[\s*\d''',
    ),
    unless: null,
    why:
        'Anyone can unpack the app and read it, so the encryption protects '
        'nothing.',
    fix:
        'Create a random key on first start and keep it in '
        'flutter_secure_storage.',
  ),
  (
    id: 'fixed_iv',
    risk: Risk.medium,
    title: 'Encryption starts from the same value every time',
    owasp: _m10,
    pattern: RegExp(
      r'''\bIV\.(?:allZerosOfLength\(|from(?:Utf8|Base64|Base16)\(\s*['"][^'"$]+['"])''',
    ),
    unless: null,
    why:
        'Equal texts give equal results, and with AES-GCM a repeated value '
        'breaks the encryption.',
    fix:
        'Use IV.fromSecureRandom() for each message and store it next to the '
        'result.',
  ),
  (
    id: 'script_bridge',
    risk: Risk.medium,
    title: 'Any page in the web view can call the app',
    owasp: _m4,
    pattern: RegExp(r'\.?addJavaScript(?:Channel|Handler)\('),
    unless: RegExp(
      'navigationDelegate|onNavigationRequest|shouldOverrideUrlLoading|'
      'originAllowList|allowedOriginRules',
      caseSensitive: false,
    ),
    why:
        'A foreign page, or an ad inside your own page, can send messages to '
        'your code.',
    fix:
        'Only allow your own hosts in the navigation delegate, and check every '
        'message like input from a stranger.',
  ),
  (
    id: 'webview_files',
    risk: Risk.high,
    title: 'Pages in the web view can read files of the app',
    owasp: _m4,
    pattern: RegExp(
      r'allow(?:Universal|File)AccessFromFileURLs\s*[:=(]\s*true',
    ),
    unless: null,
    why: 'A script in one local page can send your files to its own server.',
    fix: 'Set it to false and load local pages with loadFlutterAsset.',
  ),
  (
    id: 'sql_injection',
    risk: Risk.medium,
    title: 'A database query is put together from text',
    owasp: _m4,
    pattern: RegExp(
      r'''\.raw(?:Query|Insert|Update|Delete)\([^;]*?(?:[=<>]|\blike)\s*["'%]*\$''',
      caseSensitive: false,
    ),
    unless: null,
    why: 'Text from a user or a link can change what the query does.',
    fix: 'Use ? in the query and pass the values as arguments.',
  ),
  (
    id: 'zip_slip',
    risk: Risk.medium,
    title: 'An archive may write outside its folder',
    owasp: _m4,
    pattern: RegExp(
      r'''(?:File|join)\([^;]*?(?:\b(?:file|entry|archiveFile|f)\.name\b)''',
    ),
    unless: RegExp(
      r"""isWithin|canonicalize|basename|normalize|contains\(\s*['"]\.\.""",
    ),
    why: 'A file named ../../x inside it can replace other files of the app.',
    fix:
        'Check p.isWithin(folder, target) before writing, or use '
        'extractFileToDisk of a current package:archive.',
  ),
  (
    id: 'copied_secret',
    risk: Risk.low,
    title: 'Confidential data is copied to the clipboard',
    owasp: _m9,
    pattern: RegExp(
      r'Clipboard\.setData\([^;]*?(?:password|token|secret|private_?key|seed_?phrase|mnemonic)',
      caseSensitive: false,
    ),
    unless: null,
    why: 'Keyboards and the app opened next can read it.',
    fix: 'Clear the clipboard after a minute, or do not offer to copy it.',
  ),
];

/// Weaknesses in how data moves: to servers, between apps and through links.
Iterable<SecurityIssue> reviewFlows(Map<String, String> files) sync* {
  final dart = {
    for (final MapEntry(key: path, value: text) in files.entries)
      if (path.endsWith('.dart')) path: withoutComments(text),
  };
  for (final MapEntry(key: path, value: text) in dart.entries) {
    for (final rule in _dartRules) {
      if (rule.id == 'zip_slip' && !text.contains('ZipDecoder')) continue;
      if (rule.unless?.hasMatch(text) ?? false) continue;
      for (final m in rule.pattern.allMatches(text)) {
        yield SecurityIssue(
          rule.id,
          rule.risk,
          rule.title,
          owasp: rule.owasp,
          file: path,
          line: lineAt(text, m.start),
          why: rule.why,
          fix: rule.fix,
        );
      }
    }
    // Made by the Firebase tools. It is public, and rules protect the data.
    if (!path.endsWith('firebase_options.dart')) {
      for (final m in RegExp(r'\bAIza[\w-]{35}').allMatches(text)) {
        yield SecurityIssue(
          'google_key',
          Risk.low,
          'A Google key is part of the code',
          owasp: _m1,
          file: path,
          line: lineAt(text, m.start),
          why: 'Others can use it on your bill unless it is restricted.',
          fix:
              'Restrict it to your app and to single APIs in the Google Cloud '
              'console. Call paid APIs such as Gemini from your server.',
        );
      }
    }
  }
  yield* _login(dart);
  yield* _biometrics(dart);
  yield* _native(files);
  yield* _androidXml(files);
  yield* _links(files);
  yield* _firebase(files);
}

/// Sign-in through a browser, where another app may catch the answer.
Iterable<SecurityIssue> _login(Map<String, String> dart) sync* {
  final proof = RegExp(
    r'code_?challenge|code_?verifier|\bpkce\b|flutter_appauth',
    caseSensitive: false,
  );
  if (dart.values.any(proof.hasMatch)) return;
  for (final MapEntry(key: path, value: text) in dart.entries) {
    final m = RegExp(r'\bFlutterWebAuth2?\.authenticate\(').firstMatch(text);
    if (m == null) continue;
    yield SecurityIssue(
      'login_without_pkce',
      Risk.medium,
      'Sign-in through the browser without PKCE',
      owasp: _m3,
      file: path,
      line: lineAt(text, m.start),
      why:
          'Another app can register the same address scheme, catch the answer '
          'and sign in as the user.',
      fix:
          'Send a code_challenge and redeem the code with its code_verifier '
          '(RFC 8252), for example with flutter_appauth. If your server makes '
          'the address, check that it does this.',
    );
  }
}

Iterable<SecurityIssue> _biometrics(Map<String, String> dart) sync* {
  final bound = RegExp(
    r'AndroidOptions\.biometric|enforceBiometrics|BiometricStorage|biometric_storage',
  );
  if (dart.values.any(bound.hasMatch)) return;
  for (final MapEntry(key: path, value: text) in dart.entries) {
    if (!text.contains('package:local_auth/')) continue;
    final m = RegExp(r'\.authenticate\(').firstMatch(text);
    if (m == null) continue;
    yield SecurityIssue(
      'yes_no_biometrics',
      Risk.low,
      'The fingerprint check only answers yes or no',
      owasp: _m3,
      file: path,
      line: lineAt(text, m.start),
      why:
          'On a rooted phone that answer can be changed, because no key depends '
          'on it. That is fine for a privacy screen, not for payments.',
      fix:
          'Protect the token itself: AndroidOptions.biometric() of '
          'flutter_secure_storage, and confirm payments on the server.',
    );
    return;
  }
}

Iterable<SecurityIssue> _native(Map<String, String> files) sync* {
  final certificate = RegExp(
    r'checkServerTrusted\([^)]*\)\s*(?::\s*Unit\s*)?(?:throws\s+[\w., ]+)?\{\s*\}|'
    r'HostnameVerifier\s*\{[^}]*->\s*true\s*\}|'
    r'boolean\s+verify\([^)]*\)\s*\{\s*return true;|'
    r'onReceivedSslError\([^)]*\)\s*\{[^}]*\.proceed\(\)',
  );
  for (final MapEntry(key: path, value: raw) in files.entries) {
    if (!RegExp(r'\.(?:kt|java|swift|m)$').hasMatch(path)) continue;
    final text = withoutComments(raw);
    for (final m in certificate.allMatches(text)) {
      yield SecurityIssue(
        'accepts_any_certificate',
        Risk.high,
        'Any server certificate is accepted',
        owasp: _m5,
        file: path,
        line: lineAt(text, m.start),
        why: 'Someone on the same network can read and change all traffic.',
        fix:
            'Remove it. Trust a private test certificate under '
            '<debug-overrides> in the network security config.',
      );
    }
    for (final m in RegExp(r'kSecAttrAccessibleAlways\w*').allMatches(text)) {
      yield SecurityIssue(
        'readable_keychain',
        Risk.medium,
        'A Keychain value can be read while the phone is locked',
        owasp: _m9,
        file: path,
        line: lineAt(text, m.start),
        why: 'Apple has deprecated this setting for that reason.',
        fix: 'Use kSecAttrAccessibleWhenUnlockedThisDeviceOnly.',
      );
    }
  }
}

Iterable<SecurityIssue> _androidXml(Map<String, String> files) sync* {
  for (final MapEntry(key: path, value: raw) in files.entries) {
    if (!path.startsWith('android/app/src/main/res/xml/')) continue;
    // Debug builds may trust what they like.
    final text = withoutXmlComments(raw).replaceAllMapped(
      RegExp('<debug-overrides>.*?</debug-overrides>', dotAll: true),
      (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '),
    );
    for (final m in RegExp(
      r'''<certificates[^>]*src=["']user["']''',
    ).allMatches(text)) {
      yield SecurityIssue(
        'user_certificates',
        Risk.medium,
        'Certificates added by the user are trusted',
        owasp: _m5,
        file: path,
        line: lineAt(text, m.start),
        why:
            'Someone who talks a user into installing one can read the traffic '
            'of web views and native code. Android stopped trusting them by '
            'default in version 7.',
        fix:
            'Move it into <debug-overrides>. Keep it only if users run their '
            'own servers with your app.',
      );
    }
    for (final m in RegExp(
      '<pin-set([^>]*)>(.*?)</pin-set>',
      dotAll: true,
    ).allMatches(text)) {
      if ('<pin '.allMatches(m[2]!).length > 1) continue;
      yield SecurityIssue(
        'pins',
        Risk.medium,
        'Only one certificate is pinned',
        owasp: _m5,
        file: path,
        line: lineAt(text, m.start),
        why:
            'When the server gets a new key, every installed app stops '
            'working until it is updated.',
        fix: 'Add a second <pin> for a backup key that you keep offline.',
      );
    }
    for (final m in RegExp(r'<root-path\b').allMatches(text)) {
      yield SecurityIssue(
        'shared_files',
        Risk.medium,
        'File sharing covers the whole storage',
        owasp: _m8,
        file: path,
        line: lineAt(text, m.start),
        why:
            'An app that receives one address may be able to reach private '
            'files as well.',
        fix: 'Replace <root-path> with <cache-path> for a single folder.',
      );
    }
  }
}

/// Addresses that open the app.
Iterable<SecurityIssue> _links(Map<String, String> files) sync* {
  final raw = files[androidManifest];
  if (raw == null) return;
  final text = withoutXmlComments(raw);
  final filters = RegExp(
    r'<intent-filter\b([^>]*)>(.*?)</intent-filter>',
    dotAll: true,
  );
  for (final m in filters.allMatches(text)) {
    final body = m[2]!;
    if (!body.contains('android.intent.category.BROWSABLE') ||
        !body.contains(RegExp('android:scheme="https?"')) ||
        !body.contains('android:host=') ||
        m[1]!.contains('android:autoVerify="true"')) {
      continue;
    }
    yield SecurityIssue(
      'unverified_link',
      Risk.low,
      'Links can be opened by another app instead',
      owasp: _m8,
      file: androidManifest,
      line: lineAt(text, m.start),
      why:
          'Without a check that the site is yours, another app can offer to '
          'open them, with any code or token inside.',
      fix:
          'Add android:autoVerify="true" and publish '
          '/.well-known/assetlinks.json on that site. Not possible for a site '
          'of someone else: then never put a code or token in such a link.',
    );
  }
  final moved = text.indexOf('android:allowTaskReparenting="true"');
  if (moved < 0) return;
  yield SecurityIssue(
    'task_reparenting',
    Risk.medium,
    'A screen can move into the task of another app',
    owasp: _m8,
    file: androidManifest,
    line: lineAt(text, moved),
    why:
        'Older Android versions let a malicious app use this to show its own '
        'sign-in page in place of yours (StrandHogg).',
    fix: 'Remove android:allowTaskReparenting.',
  );
}

/// Firebase answers every app, so its rules are the only protection.
Iterable<SecurityIssue> _firebase(Map<String, String> files) sync* {
  final everyone = RegExp(
    r'allow\s+[\w,\s]+?(?::\s*if\s+true\s*;|;)|'
    r'''["']\.(?:read|write)["']\s*:\s*["']?true\b''',
  );
  final anyUser = RegExp(
    r'match\s+/\{\w+=\*\*\}\s*\{\s*allow\s+[\w,\s]+:\s*if\s+'
    r'request\.auth\s*!=\s*null\s*;|'
    r'''["']\.(?:read|write)["']\s*:\s*["']auth\s*!=\s*null["']''',
  );
  for (final MapEntry(key: path, value: raw) in files.entries) {
    if (!RegExp(r'(?:\.rules|rules\.json)$').hasMatch(path)) continue;
    final text = withoutComments(raw);
    for (final m in everyone.allMatches(text)) {
      final writes = m[0]!.contains(RegExp('write|create|update|delete'));
      yield SecurityIssue(
        'open_database',
        writes ? Risk.high : Risk.medium,
        writes
            ? 'Anyone can change data in Firebase'
            : 'Anyone can read data in Firebase',
        owasp: _m3,
        file: path,
        line: lineAt(text, m.start),
        why:
            'The address of the database is in the app, and no account is '
            'needed. Researchers and criminals search for exactly this.',
        fix:
            'Allow only the owner, for example '
            '`if request.auth.uid == userId`. Leave reading open only for data '
            'that is meant to be public.',
      );
    }
    for (final m in anyUser.allMatches(text)) {
      yield SecurityIssue(
        'any_user_database',
        Risk.medium,
        "Every user can reach every other user's data in Firebase",
        owasp: _m3,
        file: path,
        line: lineAt(text, m.start),
        why: 'The rule only asks for an account, and anyone can create one.',
        fix: 'Compare request.auth.uid with the owner of the document.',
      );
    }
  }
}
