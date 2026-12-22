import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart' show AudioProcessingState;
import 'package:flutter/foundation.dart';

import '../data/error_log.dart';
import '../innertube/innertube.dart';
import 'audio_handler.dart';

/// Tells the signed-in YouTube account what was listened to, as YouTube Music's own player does: one
/// "started" report per play, then the parts of the song that were heard
/// (docs/personalization.md, "Reporting plays to YouTube"). Only exists while the setting is on.
class PlayReporter {
  PlayReporter(this._handler, this._yt) {
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  /// A song skipped sooner than this isn't reported.
  static const minimum = Duration(seconds: 10);
  static const interval = Duration(seconds: 30);

  final YouPipeAudioHandler _handler;
  final InnerTube _yt;
  late final Timer _timer;
  final _sinceTick = Stopwatch()..start();
  _Play? _play;

  @visibleForTesting
  void tick() {
    final elapsed = _sinceTick.elapsed;
    _sinceTick.reset();

    final song = _handler.queueState.value.current;
    if (_play != null && _play!.videoId != song?.videoId) _finish();
    if (song == null) return;

    final state = _handler.playbackState.value;
    if (!state.playing || state.processingState != AudioProcessingState.ready) {
      _play?.flush();
      return;
    }
    if (!_yt.signedIn) {
      _play = null;
      return;
    }
    final position = _handler.position;
    if (_play?.startedOver(position, _handler.duration) ?? false) _finish();
    // The timer can run late with the screen off, so allow for the time that really passed.
    (_play ??= _Play(_yt, song.videoId)).heard(position, atMost: elapsed * state.speed + const Duration(seconds: 4));
  }

  void _finish() {
    _play?.flush();
    _play = null;
  }

  /// Turned off: what hasn't been sent yet stays unsent.
  void dispose() {
    _timer.cancel();
    _play?.cancelled = true;
    _play = null;
  }
}

/// One playback of one song.
class _Play {
  _Play(this._yt, this.videoId);

  final InnerTube _yt;
  final String videoId;
  final _cpn = _newCpn();
  final _clock = Stopwatch()..start();
  bool cancelled = false;

  /// The part being heard now, not reported yet.
  Duration? _from;
  Duration _to = Duration.zero;

  /// Heard in earlier parts, before a seek or a pause.
  Duration _earlier = Duration.zero;
  bool _started = false;

  PlaybackTracking? _tracking;
  bool _unavailable = false;

  /// Reports go out one at a time and in order.
  Future<void> _queue = Future.value();

  /// The song reached its end and is playing from the top again (repeat one): that's another play.
  bool startedOver(Duration position, Duration? length) =>
      length != null && position < const Duration(seconds: 5) && _to > length - const Duration(seconds: 5);

  /// The player is at [position]. Moving further than [atMost] since the last call is a seek.
  void heard(Duration position, {required Duration atMost}) {
    final from = _from;
    if (from == null) {
      _from = _to = position;
      return;
    }
    final step = position - _to;
    if (step.isNegative || step > atMost) {
      flush();
      _from = _to = position;
      return;
    }
    _to = position;
    if (!_started && _earlier + _to - from >= PlayReporter.minimum) {
      _started = true;
      _send((_) async {});
    }
    if (_started && _to - from >= PlayReporter.interval) {
      flush();
      _from = _to = position;
    }
  }

  /// Reports the part heard since the last report.
  void flush() {
    final from = _from, to = _to;
    _from = null;
    if (from == null || to <= from) return;
    _earlier += to - from;
    if (!_started) return;
    final elapsed = _clock.elapsed;
    _send((tracking) async {
      // In video mode the music video can be longer than the song.
      final length = tracking.length;
      final end = length != null && to > length ? length : to;
      if (end <= from) return;
      await _yt.reportWatchTime(tracking, _cpn, from: from, to: end, elapsed: elapsed);
      if (kDebugMode) debugPrint('YouPipe: play report $videoId ${from.inSeconds}-${end.inSeconds} s');
    });
  }

  /// Sends a report, after the "started" one if that hasn't gone out yet (no network at the time).
  void _send(Future<void> Function(PlaybackTracking tracking) report) {
    _queue = _queue.then((_) async {
      if (cancelled || _unavailable || !_yt.signedIn) return;
      try {
        var tracking = _tracking;
        if (tracking == null) {
          tracking = await _yt.playbackTracking(videoId);
          if (tracking == null) {
            _unavailable = true;
            return;
          }
          if (cancelled) return;
          await _yt.reportPlayback(tracking, _cpn);
          _tracking = tracking;
          if (kDebugMode) debugPrint('YouPipe: play report $videoId started');
        }
        await report(tracking);
      } on InnerTubeException catch (e) {
        // Being offline is normal (downloads play on); only a refusal is worth logging.
        if (e.statusCode == null) return;
        _unavailable = true; // Asking again every 30 s wouldn't change the answer.
        errorLog.add('play report', '$videoId: $e');
      } catch (e) {
        _unavailable = true;
        errorLog.add('play report', '$videoId: $e');
      }
    });
  }

  /// The id of one playback, as YouTube's player makes it.
  static String _newCpn() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    final random = Random.secure();
    return [for (var i = 0; i < 16; i++) chars[random.nextInt(64)]].join();
  }
}
