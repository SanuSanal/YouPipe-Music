import 'package:audio_service/audio_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// Comes with audio_service.
// ignore: depend_on_referenced_packages
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:youpipe_music/data/account.dart';
import 'package:youpipe_music/data/error_log.dart';
import 'package:youpipe_music/data/stream_resolver.dart';
import 'package:youpipe_music/innertube/innertube.dart';
import 'package:youpipe_music/player/audio_handler.dart';
import 'package:youpipe_music/player/play_reporter.dart';
import 'package:youpipe_music/providers.dart';

class _FakeHandler extends Fake implements YouPipeAudioHandler {
  @override
  final queueState = ValueNotifier(const QueueState());
  @override
  final playbackState = BehaviorSubject.seeded(PlaybackState());
  @override
  Duration position = Duration.zero;
  @override
  Duration? duration = const Duration(seconds: 200);
  @override
  SegmentLoader? segmentLoader;

  void start(String id) {
    queueState.value = QueueState(
      songs: [SongItem(videoId: id, title: id, artists: const [], thumbnails: const [])],
      index: 0,
    );
    position = Duration.zero;
    playing = true;
  }

  set playing(bool on) => playbackState.add(PlaybackState(playing: on, processingState: AudioProcessingState.ready));
}

void main() {
  late _FakeHandler handler;
  late List<RequestOptions> sent;
  late InnerTube yt;
  late PlayReporter reporter;
  var online = true;
  int? refuse;
  var statsHost = 's.youtube.com';

  setUp(() {
    online = true;
    refuse = null;
    statsHost = 's.youtube.com';
    sent = [];
    handler = _FakeHandler();
    final dio = Dio(BaseOptions(baseUrl: 'https://music.youtube.com/youtubei/v1/'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (o, h) {
            if (!online) {
              return h.reject(DioException.connectionError(requestOptions: o, reason: 'offline'));
            }
            sent.add(o);
            if (refuse case final code?) {
              return h.reject(
                DioException.badResponse(
                  statusCode: code,
                  requestOptions: o,
                  response: Response(requestOptions: o, statusCode: code),
                ),
              );
            }
            final player = o.path == 'player';
            h.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: o,
                statusCode: player ? 200 : 204,
                data: !player
                    ? null
                    : {
                        'videoDetails': {'lengthSeconds': '200'},
                        'playbackTracking': {
                          for (final (key, path) in [
                            ('videostatsPlaybackUrl', 'playback'),
                            ('videostatsWatchtimeUrl', 'watchtime'),
                          ])
                            key: {'baseUrl': 'https://$statsHost/api/stats/$path?docid=x&ei=y'},
                        },
                      },
              ),
            );
          },
        ),
      );
    yt = InnerTube(dio: dio)..cookie = 'SAPISID=abc';
    reporter = PlayReporter(handler, yt);
  });
  tearDown(() => reporter.dispose());

  /// Plays [seconds] of the current song.
  Future<void> listen(int seconds) async {
    for (var i = 0; i < seconds; i++) {
      reporter.tick();
      handler.position += const Duration(seconds: 1);
    }
    await pumpEventQueue();
  }

  List<RequestOptions> of(String path) => [...sent.where((o) => o.uri.path.endsWith(path))];

  test('one start report, then the parts that were heard, under one playback id', () async {
    handler.start('a');
    await listen(45);
    handler.playing = false;
    await listen(1);

    expect(of('player'), hasLength(1));
    final start = of('playback').single;
    expect(start.uri.host, 'music.youtube.com');
    expect(start.uri.queryParameters, containsPair('docid', 'x'));
    expect(start.uri.queryParameters, containsPair('len', '200.000'));
    expect(start.headers['Authorization'], startsWith('SAPISIDHASH'));

    final parts = [for (final o in of('watchtime')) o.uri.queryParameters];
    expect([for (final p in parts) (p['st'], p['et'])], [('0.000', '30.000'), ('30.000', '44.000')]);
    expect({start.uri.queryParameters['cpn'], for (final p in parts) p['cpn']}, hasLength(1));
  });

  test('a skipped song is not reported', () async {
    handler.start('a');
    await listen(8);
    handler.start('b');
    await listen(8);
    expect(sent, isEmpty);
  });

  test('a seek leaves out what was skipped', () async {
    handler.start('a');
    await listen(15);
    handler.position = const Duration(seconds: 100);
    await listen(6);
    handler.playing = false;
    await listen(1);
    expect(
      [for (final o in of('watchtime')) (o.uri.queryParameters['st'], o.uri.queryParameters['et'])],
      [('0.000', '14.000'), ('100.000', '105.000')],
    );
  });

  test('repeating a song is a new play', () async {
    handler.duration = const Duration(seconds: 40);
    handler.start('a');
    await listen(40);
    handler.position = Duration.zero;
    await listen(15);
    expect(of('playback'), hasLength(2));
    expect({for (final o in of('playback')) o.uri.queryParameters['cpn']}, hasLength(2));
  });

  test('a play that starts offline is reported once the network is back', () async {
    online = false;
    handler.start('a');
    await listen(35);
    online = true;
    await listen(30);
    expect(of('playback'), hasLength(1));
    expect(of('watchtime'), hasLength(1));
  });

  test('a refusal is logged once and not repeated for that play', () async {
    refuse = 401;
    final before = errorLog.entries.value.length;
    handler.start('a');
    await listen(150);
    expect(sent, hasLength(1));
    expect(errorLog.entries.value.length - before, 1);
  });

  test('a music video longer than the song is only reported up to the song\'s length', () async {
    handler.duration = const Duration(seconds: 300);
    handler.start('a');
    handler.position = const Duration(seconds: 180);
    await listen(70);
    handler.playing = false;
    await listen(1);
    expect(
      [for (final o in of('watchtime')) (o.uri.queryParameters['st'], o.uri.queryParameters['et'])],
      [('180.000', '200.000')],
    );
  });

  test('nothing is sent signed out', () async {
    yt.cookie = null;
    handler.start('a');
    await listen(40);
    expect(sent, isEmpty);
  });

  test('turning it off stops at once', () async {
    handler.start('a');
    await listen(20);
    final before = sent.length;
    reporter.dispose();
    await pumpEventQueue();
    expect(sent, hasLength(before));
  });

  group('setting', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      for (final name in ['plugins.it_nomads.com/flutter_secure_storage', 'youpipe/cookies']) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
          MethodChannel(name),
          (_) async => null,
        );
      }
      container = ProviderContainer(
        overrides: [
          prefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
          innerTubeProvider.overrideWithValue(yt),
          streamResolverProvider.overrideWithValue(StreamResolver()),
          audioHandlerProvider.overrideWithValue(handler),
        ],
      );
      addTearDown(container.dispose);
      container.listen(playReporterProvider, (_, _) {});
    });

    Future<void> set({bool? report, bool? history}) => container
        .read(settingsProvider.notifier)
        .update(container.read(settingsProvider).copyWith(reportPlays: report, saveHistory: history));

    test('off by default, on when turned on, and off without listening history', () async {
      expect(container.read(playReporterProvider), isNull);
      await set(report: true);
      expect(container.read(playReporterProvider), isNotNull);
      expect(container.read(prefsProvider).getBool('reportPlays'), isTrue);
      await set(history: false);
      expect(container.read(playReporterProvider), isNull);
    });

    test('signing out turns it off', () async {
      await container.read(authProvider.future);
      await set(report: true);
      await container.read(authProvider.notifier).signOut();
      expect(container.read(settingsProvider).reportPlays, isFalse);
      expect(container.read(playReporterProvider), isNull);
    });
  });

  test("the account's cookie never goes to another site", () async {
    statsHost = 'example.com';
    handler.start('a');
    await listen(40);
    expect(of('player'), hasLength(1));
    expect(sent, hasLength(1));
  });
}
