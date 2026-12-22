import 'dart:io';

/// A line in the app's code, `lib/cart.dart:26`.
typedef SourceLine = ({String file, int line, String code});

/// A line that registers something and is never undone in the same class.
typedef LeakCause = ({SourceLine at, String fix, String? callback});

/// Something `shipflow scan` found by reading the code.
typedef ScanIssue = ({String kind, SourceLine at, String fix});

/// The app's own Dart files, by path relative to the app folder.
///
/// Works on text instead of a resolved syntax tree: it needs no `pub get` and
/// is fast, but it only sees what is written inside one class.
class AppSource {
  const AppSource(this.files);

  factory AppSource.read(Directory app) {
    final lib = Directory('${app.path}/lib');
    return AppSource({
      if (lib.existsSync())
        for (final file in lib.listSync(recursive: true).whereType<File>())
          if (file.path.endsWith('.dart'))
            file.path.substring(app.path.length + 1).replaceAll(r'\', '/'): file
                .readAsStringSync(),
    });
  }

  final Map<String, String> files;

  /// Where class [name] is declared, if exactly one file declares it.
  SourceLine? classNamed(String name) => switch (_declaration(name)) {
    (final file, final offset) => _line(file, offset),
    null => null,
  };

  /// Where function `Class.method` or `function` is declared.
  SourceLine? functionNamed(String name, String packageUrl) {
    final file = 'lib/${packageUrl.split('/').skip(1).join('/')}';
    final text = files[file];
    if (text == null) return null;
    final method = RegExp.escape(name.split('.').last);
    // A declaration: the name, parameters, then a body.
    final match = RegExp(
      '\\b$method\\s*(?:<[^>]*>)?\\([^;{}]*?\\)\\s*(?:async\\*?|sync\\*)?\\s*(?:=>|\\{)',
    ).firstMatch(text);
    return match == null ? null : _line(file, match.start);
  }

  /// Registrations in class [name] without a matching clean-up.
  List<LeakCause> leakCauses(String name) {
    final declared = _declaration(name);
    if (declared == null) return const [];
    return _causes(declared.$1, declared.$2);
  }

  List<LeakCause> _causes(String file, int offset) {
    final body = _classBody(files[file]!, offset);
    bool has(String code) => body.contains(RegExp(code));

    final causes = <LeakCause>[];
    void add(int at, String fix, {String? callback}) => causes.add((
      at: _line(file, offset + at),
      fix: fix,
      callback: callback,
    ));

    final released = _Releases(body);

    final listener = RegExp(r'([\w.!?]+?)[?!]?\.(add(?:Status)?Listener)\(');
    for (final m in listener.allMatches(body)) {
      final owner = m[1]!;
      final remove = m[2]!.replaceFirst('add', 'remove');
      // `X()..addListener()` listens to its own object, which ends with it.
      if (owner.endsWith('.')) continue;
      // The state behind a GlobalKey belongs to this screen as well.
      if (owner.contains('currentState')) continue;
      // Disposing a controller also drops its listeners.
      final root = RegExp(r'^\w+').firstMatch(owner)?[0];
      if (released.has(owner, 'dispose') ||
          (root != null && released.has(root, 'dispose'))) {
        continue;
      }
      final callback = _callback(_bracketed(body, m.end - 1));
      if (callback == null) {
        final object = owner.contains(RegExp(r'\w')) ? owner : 'that object';
        add(
          m.start,
          'Move the callback into a method, so that dispose() can call '
          '$object.$remove() with it.',
        );
      } else if (!_isRemoved(body, owner, remove, callback)) {
        add(
          m.start,
          'Add `$owner.$remove($callback);` to dispose().',
          callback: callback,
        );
      }
    }

    for (final m in RegExp(r'\.addObserver\(\s*this').allMatches(body)) {
      if (has(r'\.removeObserver\(\s*this')) continue;
      add(
        m.start,
        'Add `WidgetsBinding.instance.removeObserver(this);` to dispose().',
      );
    }

    // `x = something.listen(` and `x = Timer.periodic(` need x.cancel().
    final cancellable = RegExp(
      r'(?:(?<![\w.])ref)?(?:\.listen\(|\bTimer(?:\.periodic)?\((?!\)))',
    );
    for (final m in cancellable.allMatches(body)) {
      if (m[0]!.startsWith('ref')) continue; // Riverpod cancels these itself.
      final before = body.substring(0, m.start);
      final statement = before.substring(
        before.lastIndexOf(RegExp('[;{}]')) + 1,
      );
      // Returned or handed to something else, which then has to cancel it.
      if (RegExp(r'\breturn\b|=>\s*$|\.add\(|\(\s*$').hasMatch(statement)) {
        continue;
      }
      // Listening to an object that this class disposes itself.
      final source = RegExp(r'([\w]+)[\w.!?]*$').firstMatch(statement)?[1];
      if (m[0] == '.listen(' &&
          source != null &&
          (released.has(source, 'dispose') || released.has(source, 'close'))) {
        continue;
      }
      final variable = RegExp(
        r'(\w+)\s*(?:\?\?)?=(?![=>])',
      ).firstMatch(statement)?[1];
      // A timer that fires once lets go by itself.
      if (variable == null && m[0] == 'Timer(') continue;
      if (variable == null) {
        add(
          m.start,
          'Keep the result in a field and call cancel() on it in dispose().',
        );
      } else if (!released.has(variable, 'cancel')) {
        add(m.start, 'Add `$variable.cancel();` to dispose().');
      }
    }

    // Controllers that hold on to tickers, listeners or native resources.
    final controller = RegExp(
      r'(\w+)\s*(?:\?\?)?=\s*(\w*Controller|FocusNode|FocusScopeNode|ValueNotifier)(?:<[^;(]*>)?(?:\.\w+)?\(',
    );
    for (final m in controller.allMatches(body)) {
      if (!_needsDispose(m[2]!)) continue;
      final method = m[2] == 'StreamController' ? 'close' : 'dispose';
      final name = m[1]!;
      if (released.has(name, method)) continue;
      // Kept for the whole life of the app, or handed to someone else.
      if (has('\\bstatic\\b[^;={}()]*\\b$name\\s*=')) continue;
      if (has('\\breturn\\s+$name\\s*;')) continue;
      if (has('\\bcreate:\\s*\\([^)]*\\)\\s*=>\\s*$name\\b')) continue;
      final before = body.substring(0, m.start);
      final local =
          '{'.allMatches(before).length - '}'.allMatches(before).length > 1 &&
          RegExp(r'(?:final|var|\w+(?:<[^;(]*>)?)\s+$').hasMatch(before);
      add(
        m.start,
        local
            ? 'Call `$name.$method();` when it is no longer needed.'
            : 'Add `$name.$method();` to dispose().',
      );
    }
    return causes..sort((a, b) => a.at.line.compareTo(b.at.line));
  }

  /// Many packages name something a controller that has nothing to dispose,
  /// so only known ones and the app's own count.
  bool _needsDispose(String type) {
    if (_disposable.contains(type)) return true;
    if (_declaration(type) case (final file, final offset)) {
      final body = _classBody(files[file]!, offset);
      return body.contains(RegExp(r'\bChangeNotifier\b|\bvoid dispose\('));
    }
    return false;
  }

  static const _disposable = {
    'AnimationController',
    'CameraController',
    'DraggableScrollableController',
    'FixedExtentScrollController',
    'FocusNode',
    'FocusScopeNode',
    'PageController',
    'ScrollController',
    'SearchController',
    'StreamController',
    'TabController',
    'TextEditingController',
    'TransformationController',
    'UndoHistoryController',
    'ValueNotifier',
    'VideoPlayerController',
    'WidgetStatesController',
  };

  /// The listener in the arguments of `addListener`, null for a closure.
  static String? _callback(String arguments) {
    final named = RegExp(r'\blistener:\s*([\w.]+)!?\s*[,)]');
    final only = RegExp(r'^\(\s*([\w.]+)!?\s*(?:\(\s*\))?\s*,?\s*\)$');
    return (named.firstMatch(arguments) ?? only.firstMatch(arguments))?[1];
  }

  /// Whether [callback] is taken off again, also when the class calls the
  /// object by another name there: `stream.addListener(_changed)` and
  /// `_stream?.removeListener(_changed)`.
  static bool _isRemoved(
    String body,
    String owner,
    String remove,
    String callback,
  ) {
    String plain(String name) =>
        name.replaceAll(RegExp('[_!?]'), '').toLowerCase();
    bool isLocal(String name) =>
        RegExp(r'^(?!widget\b|this\b)[a-z]\w*$').hasMatch(name);

    for (final m in RegExp('([\\w.!?]+?)[?!]?\\.$remove\\(').allMatches(body)) {
      final other = m[1]!;
      final same = plain(other) == plain(owner);
      var taken = _callback(_bracketed(body, m.end - 1));
      if (taken == null) continue;
      // `final listener = _listener;`
      taken =
          RegExp(
            '\\bfinal\\s+${RegExp.escape(taken)}\\s*=\\s*([\\w.]+)!?\\s*;',
          ).firstMatch(body)?[1] ??
          taken;
      // `addListener(_createListener())` keeps the result somewhere.
      final made = body.contains(
        RegExp('${RegExp.escape(callback)}\\(\\s*\\)\\s*,?\\s*\\)'),
      );
      if (plain(taken) != plain(callback)) {
        if (same && made) return true;
        continue;
      }
      if (same ||
          plain(other).split('.').last == plain(owner).split('.').last ||
          isLocal(owner.split('.').first) ||
          isLocal(other.split('.').first)) {
        return true;
      }
    }
    return false;
  }

  /// The text from the bracket at [open] to the one that closes it.
  static String _bracketed(String code, int open) {
    var depth = 0;
    for (var i = open; i < code.length; i++) {
      if ('([{'.contains(code[i])) depth++;
      if (')]}'.contains(code[i]) && --depth == 0) {
        return code.substring(open, i + 1);
      }
    }
    return code.substring(open);
  }

  /// Likely leaks and slow lists, found without running the app. A comment
  /// `// shipflow:ignore` on the line or the one above silences a line.
  List<ScanIssue> scan() {
    final issues = <ScanIssue>[];
    for (final MapEntry(key: file, value: text) in files.entries) {
      final code = _blankComments(text);
      final owners = RegExp(
        r'^(?:abstract |base |final )?class\s+\w+[^{]*?'
        r'(?:\bState<|\bConsumerState<|\bChangeNotifier\b)[^{]*\{',
        multiLine: true,
      );
      for (final m in owners.allMatches(code)) {
        // A model with a private constructor is shared and lives as long as
        // the app.
        final name = RegExp(r'class\s+(\w+)').firstMatch(m[0]!)![1]!;
        if (!m[0]!.contains('State<') && code.contains(' $name._')) continue;
        for (final cause in _causes(file, m.start)) {
          final forgotten = cause.fix.contains('.dispose();`');
          issues.add((
            kind: forgotten ? 'not_disposed' : 'leak',
            at: cause.at,
            fix: cause.fix,
          ));
        }
      }
      for (final m in RegExp(r'\bshrinkWrap:\s*true').allMatches(code)) {
        final list = _enclosingCall(code, m.start);
        if (list == null) continue;
        final (name, arguments) = list;
        final lazy = RegExp(r'^(?:List|Grid)View\.(?!new)').hasMatch(name);
        final nested =
            RegExp(r'^(?:List|Grid)View\b').hasMatch(name) &&
            arguments.contains('NeverScrollableScrollPhysics');
        if (!lazy && !nested) continue;
        issues.add((
          kind: 'shrink_wrap',
          at: _line(file, m.start),
          fix:
              'shrinkWrap builds every row at once. Use slivers in a '
              'CustomScrollView if the list can get long.',
        ));
      }
      final shared = RegExp(
        r'^(?:final|var|  static (?:final|var)|  static late final)\s+'
        r'(?:[\w<>, ?]+\s+)?(\w+)\s*=\s*(?:<[\w<>, ?]+>)?(?:\[\]|\{\});',
        multiLine: true,
      );
      for (final m in shared.allMatches(code)) {
        final name = RegExp.escape(m[1]!);
        final grows = RegExp(
          '\\b$name(?:\\.add(?:All)?\\(|\\[[^\\]]+\\]\\s*(?:\\?\\?)?=(?!=))',
        );
        final shrinks = RegExp(
          '\\b$name\\.(?:remove\\w*|clear|retainWhere)\\(',
        );
        // Others may shrink a public one; reading this file cannot tell.
        final everywhere = files.values.any(shrinks.hasMatch);
        if (!grows.hasMatch(code) || everywhere) continue;
        issues.add((
          kind: 'growing',
          at: _line(file, m.start),
          fix:
              '`${m[1]}` lives as long as the app and only grows. Limit its '
              'size, or keep it in an object that goes away.',
        ));
      }
    }
    return [
      for (final issue in issues)
        if (!_isIgnored(issue.at)) issue,
    ];
  }

  bool _isIgnored(SourceLine at) {
    final lines = files[at.file]!.split('\n');
    return [
      lines[at.line - 1],
      if (at.line > 1) lines[at.line - 2],
    ].any((l) => l.contains('shipflow:ignore'));
  }

  /// Name and arguments of the call that has [offset] in its parentheses.
  static (String, String)? _enclosingCall(String code, int offset) {
    var depth = 0;
    for (var i = offset; i >= 0; i--) {
      if (')]}'.contains(code[i])) depth++;
      if (!'([{'.contains(code[i])) continue;
      if (depth-- > 0) continue;
      final name = RegExp(
        r'([\w.]+)(?:<[^()]*>)?\s*$',
      ).firstMatch(code.substring(i < 80 ? 0 : i - 80, i))?[1];
      if (name == null) return null;
      var end = i, open = 0;
      for (; end < code.length; end++) {
        if (code[end] == '(') open++;
        if (code[end] == ')' && --open == 0) break;
      }
      return (name, code.substring(i, end));
    }
    return null;
  }

  /// The first line matching [pattern] in the widgets named [widgets], or the
  /// only one in the app.
  SourceLine? usedIn(Iterable<String> widgets, RegExp pattern) {
    for (final widget in widgets) {
      final state = RegExp('class\\s+(\\w+)\\s+extends\\s+State<$widget\\b');
      final names = [
        widget,
        for (final text in files.values) ?state.firstMatch(text)?[1],
      ];
      for (final name in names) {
        if (_declaration(name) case (final file, final offset)) {
          final at = pattern.firstMatch(_classBody(files[file]!, offset));
          if (at != null) return _line(file, offset + at.start);
        }
      }
    }
    final all = [
      for (final MapEntry(key: file, value: text) in files.entries)
        for (final m in pattern.allMatches(_blankComments(text)))
          (file, m.start),
    ];
    return all.length == 1 ? _line(all.single.$1, all.single.$2) : null;
  }

  /// Where `Class.field` or a top-level `variable` is declared.
  SourceLine? fieldNamed(String name) {
    final parts = name.split('.');
    final field = RegExp(
      '^.*\\b${RegExp.escape(parts.last)}\\s*(?:=(?!=)|;)',
      multiLine: true,
    );
    if (parts.length > 1) {
      final declared = _declaration(parts.first);
      if (declared == null) return null;
      final (file, offset) = declared;
      final at = field.firstMatch(_classBody(files[file]!, offset));
      return at == null ? null : _line(file, offset + at.start);
    }
    for (final MapEntry(key: file, value: text) in files.entries) {
      final at = field.firstMatch(_blankComments(text));
      if (at != null && !text.startsWith(' ', at.start)) {
        return _line(file, at.start);
      }
    }
    return null;
  }

  /// The line [number] of the file behind a `package:` address.
  SourceLine? at(String packageUrl, int number) {
    final file = 'lib/${packageUrl.split('/').skip(1).join('/')}';
    final lines = files[file]?.split('\n');
    if (lines == null || number < 1 || number > lines.length) return null;
    return (file: file, line: number, code: lines[number - 1].trim());
  }

  (String, int)? _declaration(String name) {
    final pattern = RegExp('\\bclass\\s+${RegExp.escape(name)}\\b');
    final found = [
      for (final MapEntry(key: file, value: text) in files.entries)
        for (final match in pattern.allMatches(text)) (file, match.start),
    ];
    return found.length == 1 ? found.single : null;
  }

  SourceLine _line(String file, int offset) {
    final text = files[file]!;
    final start = text.lastIndexOf('\n', offset) + 1;
    final end = text.indexOf('\n', offset);
    return (
      file: file,
      line: '\n'.allMatches(text.substring(0, start)).length + 1,
      code: text.substring(start, end < 0 ? text.length : end).trim(),
    );
  }

  /// The class text up to its closing brace, with comments blanked out so that
  /// offsets stay valid.
  static String _classBody(String text, int start) {
    final code = _blankComments(text.substring(start));
    var depth = 0;
    for (var i = code.indexOf('{'); i >= 0 && i < code.length; i++) {
      if (code[i] == '{') depth++;
      if (code[i] == '}' && --depth == 0) return code.substring(0, i + 1);
    }
    return code;
  }

  static String _blankComments(String text) => text.replaceAllMapped(
    // Strings first, so that `'http://x'` is not taken for a comment.
    RegExp(r"""'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*"|//[^\n]*"""),
    (m) => m[0]!.startsWith('//') ? ' ' * m[0]!.length : m[0]!,
  );
}

/// What a class lets go of, one by one or all together:
/// `for (final c in _controllers) c.dispose();`
class _Releases {
  _Releases(this.body);

  final String body;
  final _together = <String, String>{};

  bool has(String name, String method) {
    final word = RegExp('(?<!\\w)${RegExp.escape(name)}(?!\\w)');
    return RegExp(
          '(?<!\\w)${RegExp.escape(name)}[?!]?(?:\\s*\\.\\.[^;]*?)?\\s*\\.+$method\\(',
        ).hasMatch(body) ||
        word.hasMatch(_together[method] ??= _collect(method));
  }

  /// Everything released through a list or a helper, as text.
  String _collect(String method) {
    final lists = StringBuffer();
    for (final m in RegExp(
      r'\bfor\s*\(\s*(?:final|var|[\w<>?]+)\s+(\w+)\s+in\s',
    ).allMatches(body)) {
      final head = AppSource._bracketed(body, body.indexOf('(', m.start));
      final start = body.indexOf('(', m.start) + head.length;
      final block = body.substring(start).trimLeft();
      final loop = block.startsWith('{')
          ? AppSource._bracketed(block, 0)
          : block.split(';').first;
      if (loop.contains(RegExp('\\b${m[1]}[?!]?\\.+$method\\('))) {
        lists.writeln(head.substring(head.indexOf(' in ') + 4));
      }
    }
    for (final m in RegExp(r'\.forEach\(').allMatches(body)) {
      final call = AppSource._bracketed(body, m.end - 1);
      if (!call.contains(RegExp('\\.+$method\\b'))) continue;
      final before = body.substring(0, m.start);
      lists.writeln(before.substring(before.lastIndexOf(RegExp('[;{}]')) + 1));
    }
    // `_disposeAll([_name, _email])`
    for (final m in RegExp(
      '\\w*${method.substring(1)}\\w+\\(',
    ).allMatches(body)) {
      lists.writeln(AppSource._bracketed(body, m.end - 1));
    }
    // What was put into those lists.
    final names = {
      for (final m in RegExp(r'[A-Za-z_]\w*').allMatches('$lists')) m[0]!,
    };
    for (final name in names) {
      for (final m in RegExp(
        '\\b$name\\s*(?:(?:\\?\\?)?=|=>)\\s*(?:<[^\\[{(;]*>)?\\s*[\\[{]|'
        '\\b$name[?!]?\\.+(?:add|addAll)\\(',
      ).allMatches(body)) {
        lists.writeln(AppSource._bracketed(body, m.end - 1));
      }
    }
    return '$lists';
  }
}
