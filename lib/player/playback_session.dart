import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/error_log.dart';
import '../innertube/models.dart';
import 'audio_handler.dart';

/// What was playing when the app was last open: the queue, the song and where in it.
@immutable
class PlaybackSession {
  const PlaybackSession({required this.queue, this.position = Duration.zero, this.endless = false});

  final QueueState queue;
  final Duration position;

  /// The queue was a radio: it keeps growing after a restore (see [YouPipeAudioHandler.radioFor]).
  final bool endless;
}

/// Keeps the last [PlaybackSession] on disk (docs/playback.md, "Resuming after a restart").
///
/// The queue is a JSON file in the app's support directory, not its cache, so clearing the cache
/// keeps it. The position changes every few seconds, so it's a small preference of its own.
class PlaybackSessionStore {
  PlaybackSessionStore(this._file, this._prefs);

  static const fileName = 'playback_queue.json';
  static const positionKey = 'playbackPosition';

  final File _file;
  final SharedPreferences _prefs;

  String? _pendingQueue;
  Future<void>? _writing;

  /// Null when nothing was saved or it can't be read: a bad file must never stop the app opening.
  Future<PlaybackSession?> load() async {
    try {
      if (!await _file.exists()) return null;
      final json = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      final songs = [for (final s in json['songs'] as List) songFromJson(s as Map<String, dynamic>)];
      if (songs.isEmpty) return null;

      var index = (json['index'] as int? ?? 0).clamp(0, songs.length - 1);
      var position = Duration.zero;
      if (_prefs.getString(positionKey) case final String saved) {
        final at = jsonDecode(saved) as Map<String, dynamic>;
        final id = at['videoId'] as String?;
        final i = at['index'] as int? ?? -1;
        // The queue may have been written just before or after the position: trust the song's id.
        final found = i >= 0 && i < songs.length && songs[i].videoId == id
            ? i
            : songs.indexWhere((s) => s.videoId == id);
        if (found >= 0) {
          index = found;
          position = Duration(milliseconds: at['ms'] as int? ?? 0);
        }
      }
      return PlaybackSession(
        queue: QueueState(
          songs: songs,
          index: index,
          shuffle: json['shuffle'] as bool? ?? false,
          repeat: QueueRepeatMode.values.asNameMap()[json['repeat']] ?? QueueRepeatMode.off,
          title: json['title'] as String?,
        ),
        position: position,
        endless: json['endless'] as bool? ?? false,
      );
    } catch (e) {
      errorLog.add('resume', "Couldn't read the last queue: $e");
      return null;
    }
  }

  /// Writes the queue. Calls made during a write are merged into one more write of the latest queue.
  Future<void> saveQueue(QueueState queue, {required bool endless}) {
    _pendingQueue = jsonEncode({
      'songs': [for (final s in queue.songs) songToJson(s)],
      'index': queue.index,
      'shuffle': queue.shuffle,
      'repeat': queue.repeat.name,
      'title': ?queue.title,
      'endless': endless,
    });
    return _writing ??= _writeQueue().whenComplete(() => _writing = null);
  }

  Future<void> _writeQueue() async {
    try {
      final temp = File('${_file.path}.tmp');
      while (_pendingQueue != null) {
        final json = _pendingQueue!;
        _pendingQueue = null;
        // Renamed into place, so a killed app never leaves half a file.
        await temp.writeAsString(json, flush: true);
        await temp.rename(_file.path);
      }
    } catch (e) {
      errorLog.add('resume', "Couldn't save the queue: $e");
    }
  }

  Future<void> savePosition(String videoId, int index, Duration position) =>
      _prefs.setString(positionKey, jsonEncode({'videoId': videoId, 'index': index, 'ms': position.inMilliseconds}));
}

/// Saves the handler's session as it changes: the queue when it's edited, the position when the song
/// changes, on pause and seek, and every few seconds while playing (the app can be killed any time).
class PlaybackSessionRecorder {
  PlaybackSessionRecorder(this._handler, this._store) {
    _saved = _handler.queueState.value;
    _handler.queueState.addListener(_onQueue);
    _states = _handler.playbackState.listen((s) {
      if (!s.playing) savePosition();
    });
    _timer = Timer.periodic(interval, (_) {
      if (_handler.playbackState.value.playing) savePosition();
    });
  }

  static const interval = Duration(seconds: 5);

  final YouPipeAudioHandler _handler;
  final PlaybackSessionStore _store;
  late QueueState _saved;
  late final StreamSubscription<Object?> _states;
  late final Timer _timer;
  (String, int, int)? _savedPosition;

  void _onQueue() {
    final s = _handler.queueState.value;
    final last = _saved;
    _saved = s;
    if (s.current == null) return;
    if (!identical(s.songs, last.songs) ||
        s.shuffle != last.shuffle ||
        s.repeat != last.repeat ||
        s.title != last.title) {
      unawaited(_store.saveQueue(s, endless: _handler.endless));
    }
    if (s.current != last.current) {
      // Told before the player has moved: its position is still the old song's.
      savePosition(at: Duration.zero);
    } else if (s.index != last.index) {
      savePosition();
    }
  }

  void savePosition({Duration? at}) {
    final s = _handler.queueState.value;
    final song = s.current;
    if (song == null) return;
    final position = at ?? _handler.resumePosition;
    // Paused players still report state changes; whole seconds are enough to skip those writes.
    final key = (song.videoId, s.index, position.inSeconds);
    if (key == _savedPosition) return;
    _savedPosition = key;
    unawaited(_store.savePosition(song.videoId, s.index, position));
  }

  void dispose() {
    _handler.queueState.removeListener(_onQueue);
    unawaited(_states.cancel());
    _timer.cancel();
  }
}

/// The library feedback tokens are left out: they belong to the signed-in account and expire.
@visibleForTesting
Map<String, dynamic> songToJson(SongItem s) => {
  'videoId': s.videoId,
  'title': s.title,
  'artists': [
    for (final a in s.artists) {'name': a.name, 'id': ?a.id},
  ],
  if (s.album case final album?) 'album': {'name': album.name, 'id': album.id},
  'durationMs': ?s.duration?.inMilliseconds,
  'thumbnails': [
    for (final t in s.thumbnails) {'url': t.url, 'width': ?t.width, 'height': ?t.height},
  ],
  if (s.isVideo) 'isVideo': true,
  if (s.explicit) 'explicit': true,
  if (s.subtitle.isNotEmpty) 'subtitle': s.subtitle,
};

@visibleForTesting
SongItem songFromJson(Map<String, dynamic> json) => SongItem(
  videoId: json['videoId'] as String,
  title: json['title'] as String,
  artists: [
    for (final a in (json['artists'] as List? ?? const []).cast<Map<String, dynamic>>())
      ArtistRef(name: a['name'] as String, id: a['id'] as String?),
  ],
  album: switch (json['album']) {
    {'name': final String name, 'id': final String id} => AlbumRef(name: name, id: id),
    _ => null,
  },
  duration: json['durationMs'] == null ? null : Duration(milliseconds: json['durationMs'] as int),
  thumbnails: [
    for (final t in (json['thumbnails'] as List? ?? const []).cast<Map<String, dynamic>>())
      Thumbnail(url: t['url'] as String, width: t['width'] as int?, height: t['height'] as int?),
  ],
  isVideo: json['isVideo'] as bool? ?? false,
  explicit: json['explicit'] as bool? ?? false,
  subtitle: json['subtitle'] as String? ?? '',
);
