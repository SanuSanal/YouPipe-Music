import 'package:flutter/foundation.dart';

@immutable
class ErrorEntry {
  const ErrorEntry({
    required this.time,
    required this.source,
    required this.message,
    this.detail,
    this.network,
    this.count = 1,
    this.lastTime,
  });

  /// The first time, when it was [repeated].
  final DateTime time;

  /// Where it happened, e.g. "player", "stream", "download".
  final String source;
  final String message;

  /// Extra context: the song, a stack trace.
  final String? detail;

  /// The connection at the time ("mobile data", "offline"), if known.
  final String? network;

  /// How often it happened in a row, and when last (null for once).
  final int count;
  final DateTime? lastTime;

  bool _sameAs(ErrorEntry other) =>
      source == other.source && message == other.message && detail == other.detail && network == other.network;

  ErrorEntry repeated(DateTime at) => ErrorEntry(
    time: time,
    source: source,
    message: message,
    detail: detail,
    network: network,
    count: count + 1,
    lastTime: at,
  );

  @override
  String toString() => [
    '${time.toIso8601String()} [$source] $message',
    ?detail,
    if (network != null) 'Network: $network',
    if (lastTime != null) 'Happened $count times in a row, last at ${lastTime!.toIso8601String()}',
  ].join('\n');
}

/// Facts about this run of the app that go with its errors: version, device, settings.
@immutable
class SessionInfo {
  const SessionInfo(this.facts);

  /// Label → value, in the order shown.
  final Map<String, String> facts;

  /// [facts] plus what the log itself knows: when the app started and its connection now.
  Map<String, String> withLog(ErrorLog log, {DateTime? now}) {
    final at = now ?? DateTime.now();
    final offset = at.timeZoneOffset;
    final minutes = offset.inMinutes.abs();
    final zone =
        'UTC${offset.isNegative ? '-' : '+'}${'${minutes ~/ 60}'.padLeft(2, '0')}:${'${minutes % 60}'.padLeft(2, '0')}';
    return {
      ...facts,
      'Session started': '${log.startedAt.toIso8601String()} ($zone)',
      'Log taken': at.toIso8601String(),
      'Network now': log.network ?? 'unknown',
    };
  }
}

/// [entries] as text, under what's known about the session.
String errorLogText(Map<String, String> session, List<ErrorEntry> entries) =>
    [session.entries.map((f) => '${f.key}: ${f.value}').join('\n'), ...entries.map((e) => e.toString())].join('\n\n');

/// The last errors of this app session, kept in memory only (nothing is saved or sent anywhere).
/// Shown on the hidden Error log page: tap the version in Settings → About three times.
class ErrorLog {
  ErrorLog._();

  static final instance = ErrorLog._();

  static const _max = 200;

  /// When this run of the app started (set by main).
  DateTime startedAt = DateTime.now();

  /// The current connection, kept up to date by NetworkMonitor.
  String? network;

  /// Newest first.
  final entries = ValueNotifier<List<ErrorEntry>>(const []);

  /// The same error again right after itself (one outage, retried) is counted on its entry, so it
  /// can't push the others out.
  void add(String source, Object error, {String? detail, StackTrace? stack}) {
    final extra = [?detail, if (stack != null) _trim(stack)].join('\n');
    final entry = ErrorEntry(
      time: DateTime.now(),
      source: source,
      message: '$error',
      detail: extra.isEmpty ? null : extra,
      network: network,
    );
    debugPrint('YouPipe: [$source] $error${detail == null ? '' : ' ($detail)'}');
    final newest = entries.value.firstOrNull;
    if (newest != null && newest._sameAs(entry)) {
      entries.value = [newest.repeated(entry.time), ...entries.value.skip(1)];
      return;
    }
    final list = [entry, ...entries.value];
    entries.value = list.length > _max ? list.sublist(0, _max) : list;
  }

  void clear() => entries.value = const [];

  static String _trim(StackTrace stack) => stack.toString().split('\n').take(12).join('\n');
}

/// A GitHub "new issue" link prefilled with [entries] (newest first) and the [session]'s facts.
/// The user reviews and submits it on GitHub. Entries that don't fit are left out, because GitHub
/// rejects very long URLs; the body says how many and points to "Copy all".
Uri githubIssueUrl({
  required String repo,
  required List<ErrorEntry> entries,
  required Map<String, String> session,
  int maxEncodedLength = 6000,
}) {
  final first = entries.isEmpty ? 'Error report' : entries.first.message.split('\n').first;
  final title = entries.length == 1
      ? 'Error: ${first.length > 80 ? '${first.substring(0, 80)}…' : first}'
      : 'Error report (${entries.length} errors)';
  String body(List<ErrorEntry> shown) {
    final left = entries.length - shown.length;
    return [
      '**What happened**',
      '<!-- What were you doing when this happened? -->',
      '',
      for (final f in session.entries) '**${f.key}:** ${f.value}  ',
      '',
      '**Errors** (newest first, from the in-app Error log)',
      '```',
      ...shown.map((e) => e.toString()),
      '```',
      if (left > 0) '$left more not included here; use "Copy all" on the Error log page to add them.',
    ].join('\n');
  }

  Uri build(List<ErrorEntry> shown) =>
      Uri.https('github.com', '/$repo/issues/new', {'title': title, 'body': body(shown)});

  // Add entries while the link stays short enough.
  var shown = <ErrorEntry>[];
  for (final e in entries) {
    final next = [...shown, e];
    if (build(next).toString().length > maxEncodedLength) break;
    shown = next;
  }
  // The newest entry alone is too long (a big stack trace): send its message only.
  if (shown.isEmpty && entries.isNotEmpty) {
    final e = entries.first;
    final message = e.message.length > 500 ? '${e.message.substring(0, 500)}…' : e.message;
    shown = [ErrorEntry(time: e.time, source: e.source, message: message, network: e.network)];
  }
  return build(shown);
}

/// Shorthand for [ErrorLog.instance].
final errorLog = ErrorLog.instance;
