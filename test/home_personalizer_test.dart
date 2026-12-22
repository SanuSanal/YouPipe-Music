import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:youpipe_music/data/db/app_database.dart';
import 'package:youpipe_music/data/home_personalizer.dart';
import 'package:youpipe_music/data/library_repository.dart';
import 'package:youpipe_music/data/music_languages.dart';
import 'package:youpipe_music/innertube/innertube.dart';

/// Serves recorded fixtures and keeps the request bodies.
class _Fixtures extends Interceptor {
  final bodies = <Map<String, dynamic>>[];
  bool down = false;
  Duration delay = Duration.zero;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    final body = options.data as Map<String, dynamic>;
    bodies.add(body);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    if (down) return handler.reject(DioException(requestOptions: options, message: 'offline'));
    final name = switch ((options.path, body['browseId'])) {
      ('next', _) => 'next.json',
      ('browse', final String id) when id.startsWith('MPTR') => 'related.json',
      ('browse', final String id) when id.startsWith('VL') => 'playlist.json',
      ('browse', 'FEmusic_charts') => 'charts.json',
      ('search', _) => 'search_all.json',
      _ => throw StateError('No fixture for ${options.path} $body'),
    };
    final data = jsonDecode(File('test/innertube/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;
    handler.resolve(Response(requestOptions: options, statusCode: 200, data: data));
  }
}

SongItem song(String id, {String? artist}) => SongItem(
  videoId: id,
  title: 'Song $id',
  artists: [ArtistRef(name: artist ?? 'Artist $id')],
);

PlaylistItem editorial(String title) => PlaylistItem(id: 'RDCLAK5uy_$title', title: title);

void main() {
  late AppDatabase db;
  late LibraryRepository library;
  late _Fixtures fixtures;
  late InnerTube yt;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    library = LibraryRepository(db);
    fixtures = _Fixtures();
    yt = InnerTube(
      dio: Dio(BaseOptions(baseUrl: 'https://music.youtube.com/youtubei/v1/'))..interceptors.add(fixtures),
      visitorData: 'test',
      hl: 'ml',
      gl: 'IN',
    );
  });
  tearDown(() => db.close());

  HomePersonalizer personalizer({List<String> languages = const [], bool useHistory = true}) => HomePersonalizer(
    yt: yt,
    library: library,
    languages: musicLanguagesFor(languages),
    useHistory: useHistory,
    random: Random(1),
  );

  List<String> names(List<Section> rows) => [for (final s in rows) '${s.strapline ?? ''} ${s.title}'.trim()];

  test('a new user without languages gets no rows and no extra requests', () async {
    final p = personalizer();
    expect(await p.rows(), isEmpty);
    expect(fixtures.bodies, isEmpty);
    final feed = [
      Section(title: 'Take it easy', items: [editorial('a')]),
      Section(title: 'Songs', items: [song('1')]),
    ];
    expect(p.rank(feed), feed);
  });

  test('history gives top songs, because and similar rows', () async {
    for (var i = 0; i < 10; i++) {
      await library.addToHistory(song('$i'));
    }
    for (var i = 0; i < 5; i++) {
      await library.addToHistory(song('fav'));
    }
    final rows = await personalizer().rows();
    expect(rows.first.title, 'Your top songs');
    expect(rows.first.items.first.id, 'fav');
    expect(names(rows), contains(startsWith('Because you listened to')));
    expect(names(rows), contains(startsWith('Similar to')));
    final because = rows.where((r) => r.strapline == 'Because you listened to').expand((r) => r.items).toList();
    expect(because.toSet(), hasLength(because.length), reason: 'no song twice');
  });

  test('with history off only likes count', () async {
    await library.addToHistory(song('played', artist: 'Played'));
    await library.setLiked(song('liked', artist: 'Liked'), true);
    final rows = await personalizer(useHistory: false).rows();
    expect(names(rows), contains('Because you listened to Song liked'));
    expect(names(rows), isNot(contains('Because you listened to Song played')));
  });

  test('each language gets its latest songs, in the order picked', () async {
    final rows = await personalizer(languages: ['ta', 'ml']).rows();
    expect(names(rows).take(2), ['Latest in Tamil', 'Latest in Malayalam']);
    expect(rows.first.moreEndpoint!.browseId, startsWith('VLRDCLAK5uy_'));
    final search = fixtures.bodies.firstWhere((b) => b['query'] == 'Malayalam hits');
    expect(((search['context'] as Map)['client'] as Map)['hl'], 'en', reason: 'titles are matched in English');
  });

  test('offline, rows are left out rather than failing Home', () async {
    await library.addToHistory(song('a'));
    fixtures.down = true;
    expect(await personalizer(languages: ['ml']).rows(), isEmpty);
  });

  test('language rows are reused, kept when loading fails, and refreshed when old', () async {
    var now = DateTime(2026, 12, 22);
    final cache = HomeRowCache();
    Future<List<String>> load() async => names(
      await HomePersonalizer(
        yt: yt,
        library: library,
        languages: musicLanguagesFor(['ml']),
        cache: cache,
        now: () => now,
      ).rows(),
    );
    expect(await load(), ['Latest in Malayalam']);
    final requests = fixtures.bodies.length;
    now = now.add(const Duration(hours: 5));
    expect(await load(), ['Latest in Malayalam']);
    expect(fixtures.bodies.where((b) => b['browseId'] != null), hasLength(1), reason: 'still fresh');
    now = now.add(const Duration(hours: 2));
    fixtures.down = true;
    expect(await load(), ['Latest in Malayalam'], reason: 'the old row stands in');
    expect(fixtures.bodies.length, greaterThan(requests));
  });

  test("a slow row doesn't hold Home back, and is there the next time", () async {
    final cache = HomeRowCache();
    HomePersonalizer slow() => HomePersonalizer(
      yt: yt,
      library: library,
      languages: musicLanguagesFor(['ml']),
      cache: cache,
      timeout: const Duration(milliseconds: 100),
    );
    fixtures.delay = const Duration(milliseconds: 300);
    expect(await slow().rows(), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(names(await slow().rows()), ['Latest in Malayalam']);
  });

  test('rank puts familiar rows first and generic playlists last', () async {
    await library.addToHistory(song('a', artist: 'Sushin Shyam'));
    final p = personalizer(languages: ['ml']);
    await p.rows();
    final ranked = p.rank([
      Section(title: 'Take it easy', items: [editorial('Mellow Pop Classics')]),
      Section(title: 'Other', items: [song('x')]),
      Section(
        title: 'Quick picks',
        items: [song('y', artist: 'sushin shyam')],
      ),
      Section(title: 'Hits', items: [editorial('Pop Gold'), editorial('Mollywood Hitlist')]),
    ]);
    expect(names(ranked), ['Quick picks', 'Hits', 'Other', 'Take it easy']);
  });

  test('English listeners keep the English playlists in place', () {
    final feed = [
      Section(title: 'Take it easy', items: [editorial('a')]),
      Section(title: 'Other', items: [song('x')]),
    ];
    expect(names(personalizer(languages: ['en']).rank(feed)), ['Take it easy', 'Other']);
  });

  test('charts ask for the country in Settings', () async {
    await yt.browseSections(const BrowseEndpoint('FEmusic_charts'));
    expect(fixtures.bodies.single['formData'], {
      'selectedValues': ['IN'],
    });
  });

  test('languages have unique codes and playlists', () {
    expect(musicLanguages.map((l) => l.code).toSet(), hasLength(musicLanguages.length));
    expect(musicLanguages.map((l) => l.latest).toSet(), hasLength(musicLanguages.length));
  });
}
