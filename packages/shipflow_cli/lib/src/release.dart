/// A `v1.2.3` or `v1.2.3-beta.1` release tag.
class ReleaseTag {
  ReleaseTag._(this.name, this.isPrerelease);

  factory ReleaseTag.parse(String tag) {
    final match = _pattern.firstMatch(tag);
    if (match == null) {
      throw FormatException('expected a tag like v1.2.3 or v1.2.3-beta.1', tag);
    }
    // Both stores only accept numeric versions, so the suffix is dropped there.
    return ReleaseTag._(match[1]!, match[2] != null);
  }

  static final _pattern = RegExp(
    r'^v((?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2})(-[0-9A-Za-z][0-9A-Za-z.-]*)?$',
  );

  /// Store version, e.g. `1.2.3`.
  final String name;
  final bool isPrerelease;
}

typedef Commit = ({String hash, String subject, String body});

/// Format for `git log`; the control characters cannot occur in messages.
const gitLogFormat = '%h%x1f%s%x1f%b%x1e';

List<Commit> parseGitLog(String log) => [
  for (final record in log.split('\x1e'))
    if (record.trim().split('\x1f') case [
      final hash,
      final subject,
      final body,
    ])
      (hash: hash, subject: subject, body: body.trim()),
];

/// Groups Conventional Commits into release notes.
String changelog(List<Commit> commits) {
  const titles = {
    'feat': 'Features',
    'fix': 'Fixes',
    'perf': 'Performance',
    'other': 'Other changes',
  };
  const hidden = {'chore', 'ci', 'test', 'style', 'build'};
  final pattern = RegExp(r'^(\w+)(?:\(([^)]+)\))?(!)?: (.+)$');

  final breaking = <String>[];
  final groups = <String, List<String>>{};
  for (final commit in commits) {
    final match = pattern.firstMatch(commit.subject);
    final type = match?[1]?.toLowerCase();
    final scope = match?[2];
    final text = match?[4] ?? commit.subject;
    final line =
        '- ${scope == null ? '' : '**$scope:** '}$text (${commit.hash})';

    if (match?[3] != null || commit.body.contains('BREAKING CHANGE:')) {
      breaking.add(line);
    } else if (!hidden.contains(type)) {
      final group = titles.containsKey(type) ? type! : 'other';
      groups.putIfAbsent(group, () => []).add(line);
    }
  }

  final sections = [
    if (breaking.isNotEmpty) '### ⚠️ Breaking changes\n${breaking.join('\n')}',
    for (final MapEntry(:key, :value) in titles.entries)
      if (groups[key] case final lines?) '### $value\n${lines.join('\n')}',
  ];
  return sections.isEmpty
      ? 'Maintenance release.\n'
      : '${sections.join('\n\n')}\n';
}
