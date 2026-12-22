import 'package:shipflow_cli/src/coverage.dart';
import 'package:shipflow_cli/src/history.dart';
import 'package:shipflow_cli/src/release.dart';
import 'package:shipflow_cli/src/result.dart';
import 'package:test/test.dart';

Commit commit(String subject, [String body = '']) =>
    (hash: 'abc1234', subject: subject, body: body);

void main() {
  group('ReleaseTag', () {
    test('accepts releases and prereleases', () {
      expect(ReleaseTag.parse('v1.2.3').name, '1.2.3');
      expect(ReleaseTag.parse('v1.2.3').isPrerelease, isFalse);
      final beta = ReleaseTag.parse('v2.0.0-beta.1');
      expect(beta.name, '2.0.0');
      expect(beta.isPrerelease, isTrue);
    });

    test('rejects anything else', () {
      for (final tag in ['1.2.3', 'v1.2', 'v01.2.3', 'v1.2.3-', 'v1.2.3;ls']) {
        expect(() => ReleaseTag.parse(tag), throwsFormatException, reason: tag);
      }
    });
  });

  group('changelog', () {
    test('groups by type, puts breaking first and hides chores', () {
      final notes = changelog([
        commit('fix: crash'),
        commit('feat(cart): coupons'),
        commit('chore: deps'),
        commit('refactor!: drop v1'),
        commit('Tidy up'),
      ]);
      expect(notes, contains('- **cart:** coupons (abc1234)'));
      expect(notes, contains('### Other changes\n- Tidy up'));
      expect(notes, isNot(contains('deps')));
      expect(notes.indexOf('drop v1'), lessThan(notes.indexOf('coupons')));
      expect(notes.indexOf('coupons'), lessThan(notes.indexOf('crash')));
    });

    test('finds breaking changes in the body', () {
      final notes = changelog([commit('feat: x', 'BREAKING CHANGE: y')]);
      expect(notes, startsWith('### ⚠️ Breaking changes'));
    });

    test('parses git log records with multi-line bodies', () {
      final commits = parseGitLog(
        'a\x1ffix: b\x1fl1\nl2\n\x1e\nc\x1fd\x1f\x1e\n',
      );
      expect(commits, [
        (hash: 'a', subject: 'fix: b', body: 'l1\nl2'),
        (hash: 'c', subject: 'd', body: ''),
      ]);
    });
  });

  test('coverage sums all files', () {
    expect(lineCoverage('LF:10\nLH:5\nend_of_record\nLF:10\nLH:10\n'), 0.75);
    expect(() => lineCoverage(''), throwsFormatException);
  });

  test('history chart draws every metric', () {
    final entry = historyEntry(
      BenchResult(
        head: Variant(
          apkBytes: 1,
          samples: {
            'startup': [800],
            'cart': [40],
          },
        ),
      ),
      commit: 'abc',
    );
    final svg = historyChart('$entry\n$entry\n');
    expect('<polyline'.allMatches(svg), hasLength(2));
    expect(svg, contains('startup 800'));
  });
}
