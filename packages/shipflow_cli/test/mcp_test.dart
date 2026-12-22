import 'dart:convert';

import 'package:shipflow_cli/src/mcp.dart';
import 'package:test/test.dart';

/// Sends [requests] to a server and returns its answers and the commands run.
Future<(List<Map<String, dynamic>>, List<List<String>>)> talk(
  List<Object> requests, {
  int exitCode = 0,
}) async {
  final commands = <List<String>>[];
  final out = StringBuffer();
  await McpServer((args) async {
    commands.add(args);
    return (exitCode: exitCode, output: 'report');
  }, setup: 'make').serve(
    Stream.value(
      utf8.encode(
        requests.map((r) => r is String ? r : jsonEncode(r)).join('\n'),
      ),
    ),
    out,
  );
  return (
    [
      for (final line in const LineSplitter().convert('$out'))
        jsonDecode(line) as Map<String, dynamic>,
    ],
    commands,
  );
}

Map<String, dynamic> call(String tool, Map<String, dynamic> arguments) => {
  'jsonrpc': '2.0',
  'id': 1,
  'method': 'tools/call',
  'params': {'name': tool, 'arguments': arguments},
};

void main() {
  test('introduces itself and lists its tools', () async {
    final (answers, _) = await talk([
      {
        'id': 1,
        'method': 'initialize',
        'params': {'protocolVersion': '2025-03-26'},
      },
      {'method': 'notifications/initialized'},
      {'id': 2, 'method': 'tools/list'},
    ]);
    expect(answers, hasLength(2));
    expect(answers[0]['result']['protocolVersion'], '2025-03-26');
    expect(
      [for (final t in answers[1]['result']['tools'] as List) t['name']],
      [
        'scan_code',
        'check_security',
        'profile_app',
        'record_app',
        'compare_branches',
      ],
    );
  });

  test('runs a comparison; a regression is an answer, not an error', () async {
    final (answers, commands) = await talk([
      call('compare_branches', {'base': 'main'}),
    ], exitCode: 1);
    expect(commands.single, ['compare-branches', '--setup=make', 'main']);
    expect(answers.single['result']['isError'], isFalse);
    expect(answers.single['result']['content'][0]['text'], 'report');
  });

  test('arguments cannot smuggle in options', () async {
    final (answers, commands) = await talk([
      call('compare_branches', {'base': '--setup=rm'}),
      call('profile_app', {'device': '--apk=x'}),
    ]);
    expect(answers.first['error']['code'], -32602);
    expect(commands.single, ['profile', '--device=--apk=x']);
  });

  test('survives broken input', () async {
    final (answers, _) = await talk([
      '{broken',
      {'id': 3, 'method': 'nope'},
      {'id': 4, 'method': 'ping'},
    ]);
    expect(
      [for (final a in answers) a['error']?['code']],
      [-32700, -32601, null],
    );
  });
}
