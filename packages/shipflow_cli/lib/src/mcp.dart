import 'dart:async';
import 'dart:convert';

/// Runs a `shipflow` command: arguments in, exit code and output out.
typedef RunCommand =
    Future<({int exitCode, String output})> Function(List<String> args);

/// Offers the profiler to AI coding tools over the Model Context Protocol:
/// JSON-RPC messages, one per line, on stdin and stdout.
///
/// The person starting the server fixes [setup], [package] and [buildArgs].
/// The connected tool cannot change them, because a setup script can do
/// anything on this machine.
class McpServer {
  McpServer(this._run, {this.setup, this.package, this.buildArgs = const []});

  final RunCommand _run;
  final String? setup;
  final String? package;
  final List<String> buildArgs;

  /// Commands share one device, so they wait for each other.
  Future<void> _queue = Future.value();

  static const _versions = [
    '2025-06-18',
    '2025-03-26',
    '2024-11-05', //
  ];

  static const _device = {
    'type': 'string',
    'description': 'Id from `flutter devices`.',
  };

  static const _tools = [
    {
      'name': 'scan_code',
      'description':
          'Reads the Dart code for likely memory leaks and slow lists, with '
          'line and fix. Takes seconds and needs no device.',
      'inputSchema': {'type': 'object', 'properties': <String, dynamic>{}},
    },
    {
      'name': 'check_security',
      'description':
          'Reviews code and Android and iOS settings against the OWASP Mobile '
          'Top 10: secrets in the code, unencrypted storage and traffic, '
          'signing and exported components. Takes seconds, needs no device.',
      'inputSchema': {'type': 'object', 'properties': <String, dynamic>{}},
    },
    {
      'name': 'profile_app',
      'description':
          'Opens every screen listed in benchmark/main.dart in a profile build '
          'and reports slow functions, dropped frames, needless rebuilds and '
          'memory leaks, with the line of code and a suggested fix. Run it '
          'again after a change: it lists what is fixed and what is new. '
          'Takes several minutes.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'device': _device,
          'low_end': {
            'type': 'boolean',
            'description': 'Also estimate what would stutter on a slow phone.',
          },
        },
        'required': ['device'],
      },
    },
    {
      'name': 'record_app',
      'description':
          'Profiles the normal app for some seconds while a person or a script '
          'uses it. Needs no benchmark, but does not find memory leaks.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'device': _device,
          'seconds': {'type': 'integer', 'minimum': 5, 'maximum': 300},
        },
        'required': ['device', 'seconds'],
      },
    },
    {
      'name': 'compare_branches',
      'description':
          'Proves whether a change made the app faster or slower: builds two '
          'versions and measures them in turns on the connected Android '
          'device. Leave out head to measure the uncommitted changes. '
          'Takes 10 minutes or more.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'base': {
            'type': 'string',
            'description': 'Branch, tag or commit to compare with.',
          },
          'head': {'type': 'string', 'description': 'Version under test.'},
        },
        'required': ['base'],
      },
    },
  ];

  Future<void> serve(Stream<List<int>> input, StringSink output) async {
    final pending = <Future<void>>[];
    void send(Map<String, dynamic> message) =>
        output.writeln(jsonEncode({'jsonrpc': '2.0', ...message}));

    final lines = input.transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      if (line.trim().isEmpty) continue;
      final Object? request;
      try {
        request = jsonDecode(line);
      } on FormatException {
        send({'id': null, 'error': _error(-32700, 'invalid JSON')});
        continue;
      }
      if (request is! Map<String, dynamic>) {
        send({'id': null, 'error': _error(-32600, 'not a request')});
        continue;
      }
      final id = request['id'];
      if (id == null) continue; // Notifications need no answer.
      // Not awaited, so that pings are answered while a command runs.
      pending.add(
        _handle(request).then(
          (result) => send({'id': id, 'result': result}),
          onError: (Object e) => send({
            'id': id,
            'error': e is ArgumentError
                ? _error(-32602, '${e.message}')
                : e is UnsupportedError
                ? _error(-32601, '${e.message}')
                : _error(-32603, '$e'),
          }),
        ),
      );
    }
    await Future.wait(pending);
  }

  static Map<String, dynamic> _error(int code, String message) => {
    'code': code,
    'message': message,
  };

  Future<Map<String, dynamic>> _handle(Map<String, dynamic> request) async {
    final params = request['params'] as Map<String, dynamic>? ?? const {};
    switch (request['method']) {
      case 'initialize':
        final wanted = params['protocolVersion'];
        return {
          'protocolVersion': _versions.contains(wanted)
              ? wanted
              : _versions.first,
          'capabilities': {'tools': <String, dynamic>{}},
          'serverInfo': {'name': 'shipflow', 'version': '0.1.0'},
        };
      case 'ping':
        return {};
      case 'tools/list':
        return {'tools': _tools};
      case 'tools/call':
        final args = _command(
          params['name'],
          params['arguments'] as Map<String, dynamic>? ?? const {},
        );
        final done = _queue.then((_) => _run(args));
        _queue = done.then((_) {}, onError: (_) {});
        final (:exitCode, :output) = await done;
        return {
          'content': [
            {'type': 'text', 'text': output},
          ],
          // 1 means that a gate failed, which is an answer and not an error.
          'isError': exitCode > 1,
        };
      default:
        throw UnsupportedError('unknown method ${request['method']}');
    }
  }

  List<String> _command(Object? tool, Map<String, dynamic> input) {
    String text(String name) {
      final value = input[name];
      if (value is! String || value.isEmpty) {
        throw ArgumentError('$name is missing');
      }
      return value;
    }

    // Branches are positional, so one must not be able to pose as an option.
    String branch(String name) {
      final value = text(name);
      if (value.startsWith('-')) throw ArgumentError('$name is not a branch');
      return value;
    }

    final build = buildArgs.isEmpty ? const <String>[] : ['--', ...buildArgs];
    switch (tool) {
      case 'scan_code':
        return ['scan'];
      case 'check_security':
        return ['security'];
      case 'profile_app':
        return [
          'profile', '--device=${text('device')}', //
          if (input['low_end'] == true) '--low-end', ...build,
        ];
      case 'record_app':
        final seconds = input['seconds'];
        if (seconds is! int || seconds < 5 || seconds > 300) {
          throw ArgumentError('seconds must be between 5 and 300');
        }
        return [
          'record', '--device=${text('device')}', '--seconds=$seconds', //
          '--out=profile-recording', ...build,
        ];
      case 'compare_branches':
        return [
          'compare-branches',
          if (package != null) '--package=$package',
          if (setup != null) '--setup=$setup',
          branch('base'),
          if (input['head'] != null) branch('head'),
          ...build,
        ];
      default:
        throw ArgumentError('unknown tool $tool');
    }
  }
}
