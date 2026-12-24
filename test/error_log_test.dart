import 'package:flutter_test/flutter_test.dart';
import 'package:youpipe_music/data/error_log.dart';

ErrorEntry _entry(int n, {String? detail}) =>
    ErrorEntry(time: DateTime(2026, 9, 30, 19, 0, n), source: 'player', message: 'Source error $n', detail: detail);

void main() {
  test('prefills a GitHub issue with the version, device and errors', () {
    final url = githubIssueUrl(
      repo: 'owner/repo',
      entries: [_entry(1, detail: 'abc · Song')],
      session: const {'App': '1.0.0 (5)', 'Device': 'motorola edge 20, Android 13 (SDK 33)'},
    );
    expect(url.host, 'github.com');
    expect(url.path, '/owner/repo/issues/new');
    expect(url.queryParameters['title'], 'Error: Source error 1');
    final body = url.queryParameters['body']!;
    expect(body, contains('**App:** 1.0.0 (5)'));
    expect(body, contains('**Device:** motorola edge 20, Android 13 (SDK 33)'));
    expect(body, contains('[player] Source error 1\nabc · Song'));
    expect(body, isNot(contains('more not included')));
  });

  test('leaves out entries that would make the link too long, and says so', () {
    final entries = [for (var i = 0; i < 200; i++) _entry(i, detail: 'x' * 100)];
    final url = githubIssueUrl(repo: 'owner/repo', entries: entries, session: const {'App': '1.0.0'});
    expect(url.toString().length, lessThanOrEqualTo(6000));
    expect(url.queryParameters['title'], 'Error report (200 errors)');
    final body = url.queryParameters['body']!;
    expect(body, contains('Source error 0'));
    expect(RegExp(r'(\d+) more not included').firstMatch(body), isNotNull);
  });

  test('keeps at least the newest message when one entry alone is too long', () {
    final url = githubIssueUrl(
      repo: 'owner/repo',
      entries: [_entry(1, detail: 'y' * 20000)],
      session: const {'App': '1.0.0'},
    );
    final body = url.queryParameters['body']!;
    expect(body, contains('Source error 1'));
    expect(body, isNot(contains('yyyy')));
  });

  group('the log', () {
    setUp(() {
      errorLog.clear();
      errorLog.network = null;
    });
    tearDown(() {
      errorLog.clear();
      errorLog.network = null;
    });

    test('counts an error repeated in a row on one entry', () {
      errorLog.add('player', 'Source error', detail: 'abc · Song');
      for (var i = 0; i < 22; i++) {
        errorLog.add('home', 'A personal row failed');
      }
      expect(errorLog.entries.value, hasLength(2));
      final newest = errorLog.entries.value.first;
      expect(newest.count, 22);
      expect(newest.lastTime!.isBefore(newest.time), isFalse);
      expect('$newest', contains('Happened 22 times in a row, last at '));
      expect('${errorLog.entries.value.last}', isNot(contains('in a row')));
    });

    test('keeps errors about another song, or on another network, apart', () {
      errorLog.add('player', 'Source error', detail: 'abc · Song');
      errorLog.add('player', 'Source error', detail: 'def · Other');
      errorLog.network = 'offline';
      errorLog.add('player', 'Source error', detail: 'def · Other');
      expect(errorLog.entries.value, hasLength(3));
      expect('${errorLog.entries.value.first}', endsWith('def · Other\nNetwork: offline'));
    });

    test('the copied text starts with the session', () {
      errorLog.startedAt = DateTime(2026, 12, 24, 14);
      errorLog.network = 'mobile data';
      final session = const SessionInfo({'App': '1.2.1 (14), release'})
          .withLog(errorLog, now: DateTime(2026, 12, 24, 16));
      final text = errorLogText(session, [_entry(1)]);
      expect(text, startsWith('App: 1.2.1 (14), release\nSession started: 2026-12-24T14:00:00.000 (UTC'));
      expect(text, contains('Log taken: 2026-12-24T16:00:00.000\nNetwork now: mobile data\n\n2026-09-30'));
      expect(text, endsWith('[player] Source error 1'));
    });
  });
}
