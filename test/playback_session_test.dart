// just_audio's own fake-platform hook; it comes with just_audio.
// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_platform_interface/just_audio_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youpipe_music/data/stream_resolver.dart';
import 'package:youpipe_music/innertube/models.dart';
import 'package:youpipe_music/player/audio_handler.dart';
import 'package:youpipe_music/player/playback_session.dart';

class _FakeJustAudio extends JustAudioPlatform {
  final players = <_FakePlayer>[];

  @override
  Future<AudioPlayerPlatform> init(InitRequest request) async {
    final player = _FakePlayer(request.id);
    players.add(player);
    return player;
  }

  @override
  Future<DisposePlayerResponse> disposePlayer(DisposePlayerRequest request) async => DisposePlayerResponse();

  @override
  Future<DisposeAllPlayersResponse> disposeAllPlayers(DisposeAllPlayersRequest request) async =>
      DisposeAllPlayersResponse();
}

/// Loads anything at once and records where it was asked to start.
class _FakePlayer extends AudioPlayerPlatform {
  _FakePlayer(super.id);

  final _events = StreamController<PlaybackEventMessage>.broadcast();
  final loads = <LoadRequest>[];
  final playing = Completer<PlayResponse>();
  static const length = Duration(minutes: 4);

  @override
  Stream<PlaybackEventMessage> get playbackEventMessageStream => _events.stream;

  @override
  Future<LoadResponse> load(LoadRequest request) async {
    loads.add(request);
    reach(request.initialPosition ?? Duration.zero, index: request.initialIndex ?? 0);
    return LoadResponse(duration: length);
  }

  void reach(Duration position, {int index = 0}) {
    _events.add(
      PlaybackEventMessage(
        processingState: ProcessingStateMessage.ready,
        updateTime: DateTime.now(),
        updatePosition: position,
        bufferedPosition: length,
        duration: length,
        icyMetadata: null,
        currentIndex: index,
        androidAudioSessionId: null,
      ),
    );
  }

  @override
  Future<PlayResponse> play(PlayRequest request) => playing.future;
  @override
  Future<PauseResponse> pause(PauseRequest request) async => PauseResponse();
  @override
  Future<SeekResponse> seek(SeekRequest request) async => SeekResponse();
  @override
  Future<SetVolumeResponse> setVolume(SetVolumeRequest request) async => SetVolumeResponse();
  @override
  Future<SetSpeedResponse> setSpeed(SetSpeedRequest request) async => SetSpeedResponse();
  @override
  Future<SetPitchResponse> setPitch(SetPitchRequest request) async => SetPitchResponse();
  @override
  Future<SetSkipSilenceResponse> setSkipSilence(SetSkipSilenceRequest request) async => SetSkipSilenceResponse();
  @override
  Future<SetLoopModeResponse> setLoopMode(SetLoopModeRequest request) async => SetLoopModeResponse();
  @override
  Future<SetShuffleModeResponse> setShuffleMode(SetShuffleModeRequest request) async => SetShuffleModeResponse();
  @override
  Future<SetShuffleOrderResponse> setShuffleOrder(SetShuffleOrderRequest request) async => SetShuffleOrderResponse();
  @override
  Future<ConcatenatingInsertAllResponse> concatenatingInsertAll(ConcatenatingInsertAllRequest request) async =>
      ConcatenatingInsertAllResponse();
  @override
  Future<ConcatenatingRemoveRangeResponse> concatenatingRemoveRange(ConcatenatingRemoveRangeRequest request) async =>
      ConcatenatingRemoveRangeResponse();
  @override
  Future<DisposeResponse> dispose(DisposeRequest request) async => DisposeResponse();
}

SongItem song(String id) => SongItem(
  videoId: id,
  title: 'Song $id',
  artists: [ArtistRef(name: 'Artist $id', id: 'UC$id')],
  album: AlbumRef(name: 'Album', id: 'MPREb_$id'),
  duration: const Duration(minutes: 4),
  thumbnails: const [Thumbnail(url: 'https://lh3.googleusercontent.com/x=w60-h60', width: 60, height: 60)],
  explicit: true,
  subtitle: 'Artist $id • Album',
  libraryAddToken: 'account-token',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late File file;
  late SharedPreferences prefs;
  late PlaybackSessionStore store;
  late _FakeJustAudio platform;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('youpipe_session');
    file = File('${dir.path}/${PlaybackSessionStore.fileName}');
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    store = PlaybackSessionStore(file, prefs);
    JustAudioPlatform.instance = platform = _FakeJustAudio();
    for (final name in ['com.ryanheise.audio_session', 'youpipe/effects']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        (_) async => null,
      );
    }
  });

  tearDown(() => dir.delete(recursive: true));

  final queue = QueueState(
    songs: [song('a'), song('b'), song('c')],
    index: 1,
    shuffle: true,
    repeat: QueueRepeatMode.all,
    title: 'Radio',
  );

  group('store', () {
    test('brings back the queue and position', () async {
      await store.saveQueue(queue, endless: true);
      await store.savePosition('c', 2, const Duration(seconds: 83));
      final session = (await store.load())!;
      expect(session.queue.songs, queue.songs);
      expect(session.queue.index, 2, reason: 'the position is written more often than the queue');
      expect(session.queue.shuffle, isTrue);
      expect(session.queue.repeat, QueueRepeatMode.all);
      expect(session.queue.title, 'Radio');
      expect(session.position, const Duration(seconds: 83));
      expect(session.endless, isTrue);
      final s = session.queue.songs.first;
      expect(
        (s.title, s.artists.single.id, s.album!.id, s.duration),
        ('Song a', 'UCa', 'MPREb_a', const Duration(minutes: 4)),
      );
      expect(s.thumbnails.single.url, song('a').thumbnails.single.url);
    });

    test('never writes account tokens', () async {
      await store.saveQueue(queue, endless: false);
      expect(await file.readAsString(), isNot(contains('account-token')));
    });

    test('a position from another queue finds its song, or is ignored', () async {
      await store.saveQueue(queue, endless: false);
      await store.savePosition('a', 7, const Duration(seconds: 5));
      expect((await store.load())!.queue.index, 0);
      await store.savePosition('gone', 0, const Duration(seconds: 5));
      final session = (await store.load())!;
      expect((session.queue.index, session.position), (1, Duration.zero));
    });

    test('nothing saved, or a broken file, is no session', () async {
      expect(await store.load(), isNull);
      await file.writeAsString('{"songs": [');
      expect(await store.load(), isNull);
    });

    test('overlapping writes end with the latest queue', () async {
      unawaited(store.saveQueue(queue, endless: false));
      unawaited(store.saveQueue(QueueState(songs: [song('x')], index: 0), endless: false));
      await store.saveQueue(QueueState(songs: [song('y')], index: 0), endless: false);
      expect((await store.load())!.queue.songs.single.videoId, 'y');
    });
  });

  group('handler', () {
    YouPipeAudioHandler handler() => YouPipeAudioHandler(StreamResolver())..localFile = (id) async => '/music/$id.m4a';

    test('restores paused without loading, then plays from the saved position', () async {
      final h = handler()..restore(queue, position: const Duration(seconds: 83));
      await settle();
      expect(h.queueState.value.current!.videoId, 'b');
      expect(h.mediaItem.value!.id, 'b');
      expect(h.playbackState.value.playing, isFalse);
      expect(h.position, const Duration(seconds: 83));
      expect(await h.positionStream.first, const Duration(seconds: 83));
      expect(h.duration, const Duration(minutes: 4));
      expect(platform.players.expand((p) => p.loads), isEmpty);

      unawaited(h.play());
      await settle();
      final load = platform.players.expand((p) => p.loads).single;
      expect(load.initialPosition, const Duration(seconds: 83));
      expect(h.restored, isFalse);
      expect(h.playbackState.value.playing, isTrue);
    });

    test('seeking before Play moves the starting point', () async {
      final h = handler()..restore(queue, position: const Duration(seconds: 83));
      await h.seek(const Duration(seconds: 20));
      expect(h.position, const Duration(seconds: 20));
      unawaited(h.play());
      await settle();
      expect(platform.players.expand((p) => p.loads).single.initialPosition, const Duration(seconds: 20));
    });

    test('a restored radio keeps growing from its last song', () async {
      final seeds = <String>[];
      final h = handler()
        ..radioFor = (s) {
          seeds.add(s.videoId);
          return () async => [song('c'), song('d')];
        }
        ..restore(queue, endless: true);
      await settle();
      expect(seeds, isEmpty);
      unawaited(h.play());
      await settle();
      expect(seeds, ['c']);
      expect(h.queueState.value.songs.map((s) => s.videoId), ['a', 'b', 'c', 'd']);
    });

    test('the recorder saves a new song at 0:00', () async {
      final h = handler()..restore(queue, position: const Duration(seconds: 83));
      final recorder = PlaybackSessionRecorder(h, store);
      addTearDown(recorder.dispose);
      unawaited(h.playSongs([song('x'), song('y')], title: 'Mix'));
      await settle();
      final session = (await store.load())!;
      expect(session.queue.songs.map((s) => s.videoId), ['x', 'y']);
      expect(session.queue.current!.videoId, 'x');
      expect(session.position, lessThan(const Duration(seconds: 2)));
    });

    test('pausing, and then stopping, keep the position', () async {
      await store.saveQueue(queue, endless: false);
      final h = handler()..restore(queue, position: const Duration(seconds: 83));
      final recorder = PlaybackSessionRecorder(h, store);
      addTearDown(recorder.dispose);
      unawaited(h.play());
      await settle();
      platform.players.last.reach(const Duration(seconds: 120));
      await settle();
      await h.pause();
      await settle();
      expect((await store.load())!.position.inSeconds, 120);
      // Swiping the app away stops the player, which then reports 0:00.
      await h.stop();
      await settle();
      expect((await store.load())!.position.inSeconds, 120);
    });

    test('stopping while playing keeps the exact position', () async {
      await store.saveQueue(queue, endless: false);
      final h = handler()..restore(queue);
      final recorder = PlaybackSessionRecorder(h, store);
      addTearDown(recorder.dispose);
      unawaited(h.play());
      await settle();
      platform.players.last.reach(const Duration(seconds: 120));
      // The player reports its position now and then; this much has played since the last report.
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await h.stop();
      await settle();
      expect((await store.load())!.position, greaterThan(const Duration(milliseconds: 121400)));
      expect(h.resumePosition, greaterThan(const Duration(milliseconds: 121400)));
    });
  });
}
