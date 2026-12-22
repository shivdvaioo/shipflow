import 'dart:io';

/// A line in the app's code, `lib/cart.dart:26`.
typedef SourceLine = ({String file, int line, String code});

/// A line that registers something and is never undone in the same class.
typedef LeakCause = ({SourceLine at, String fix, String? callback});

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
    final (file, offset) = declared;
    final body = _classBody(files[file]!, offset);
    bool has(String code) => body.contains(RegExp(code));

    final causes = <LeakCause>[];
    void add(int at, String fix, {String? callback}) => causes.add((
      at: _line(file, offset + at),
      fix: fix,
      callback: callback,
    ));

    final listener = RegExp(
      r'([\w.!?]+?)[?!]?\.(add(?:Status)?Listener)\(\s*([\w.]+(?=\s*\))|)',
    );
    for (final m in listener.allMatches(body)) {
      final owner = m[1]!, callback = m[3]!;
      final remove = m[2]!.replaceFirst('add', 'remove');
      // Disposing a controller also drops its listeners.
      if (has('\\b${RegExp.escape(owner)}[?!]?\\.dispose\\(')) continue;
      if (callback.isEmpty) {
        add(
          m.start,
          'Move the callback into a method, so that dispose() can call '
          '$owner.$remove() with it.',
        );
      } else if (!has(
        '${RegExp.escape(owner)}[?!]?\\.$remove\\(\\s*${RegExp.escape(callback)}\\b',
      )) {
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
      r'(?:(\w+)\s*(?:\?\?)?=\s*)?(?:(?:await\s+)?[\w.!?()]+\.listen\(|\bTimer(?:\.periodic)?\((?!\)))',
    );
    for (final m in cancellable.allMatches(body)) {
      final variable = m[1];
      if (variable == null) {
        add(
          m.start,
          'Keep the result in a field and call cancel() on it in dispose().',
        );
      } else if (!has('\\b$variable[?!]?\\.cancel\\(')) {
        add(m.start, 'Add `$variable.cancel();` to dispose().');
      }
    }

    // Controllers that hold on to tickers, listeners or native resources.
    final controller = RegExp(
      r'(\w+)\s*(?:\?\?)?=\s*(\w*Controller|FocusNode|ValueNotifier)(?:<[^;(]*>)?(?:\.\w+)?\(',
    );
    for (final m in controller.allMatches(body)) {
      final method = m[2] == 'StreamController' ? 'close' : 'dispose';
      if (has('\\b${m[1]}[?!]?\\.+$method\\(')) continue;
      add(m.start, 'Add `${m[1]}.$method();` to dispose().');
    }
    return causes..sort((a, b) => a.at.line.compareTo(b.at.line));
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
    final code = text
        .substring(start)
        .replaceAllMapped(
          // Strings first, so that `'http://x'` is not taken for a comment.
          RegExp(r"""'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*"|//[^\n]*"""),
          (m) => m[0]!.startsWith('//') ? ' ' * m[0]!.length : m[0]!,
        );
    var depth = 0;
    for (var i = code.indexOf('{'); i >= 0 && i < code.length; i++) {
      if (code[i] == '{') depth++;
      if (code[i] == '}' && --depth == 0) return code.substring(0, i + 1);
    }
    return code;
  }
}
