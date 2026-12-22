@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:youpipe_music/data/music_languages.dart';
import 'package:youpipe_music/innertube/innertube.dart';

/// Smoke test against the real InnerTube API. Run when YouTube changes something:
///   flutter test --tags live --run-skipped
void main() {
  final yt = InnerTube();

  setUpAll(() => yt.ensureVisitorData());

  test('home + chip + continuation', () async {
    final home = await yt.home();
    expect(home.sections, isNotEmpty);
    expect(home.chips, isNotEmpty);
    final filtered = await yt.home(chip: home.chips.firstWhere((c) => c.title != 'Podcasts').endpoint);
    expect(filtered.sections, isNotEmpty);
    final more = await yt.sectionsContinuation(home.continuation!);
    expect(more.sections, isNotEmpty);
  });

  test('search + filter + continuation + suggestions', () async {
    final all = await yt.search('coldplay');
    expect(all.topResult, isNotNull);
    final songs = await yt.search('coldplay', filter: SearchFilter.songs);
    expect(songs.items.whereType<SongItem>(), isNotEmpty);
    final more = await yt.searchContinuation(songs.continuation!);
    expect(more.items.whereType<SongItem>(), isNotEmpty);
    final albums = await yt.search('coldplay', filter: SearchFilter.albums);
    expect(albums.items.whereType<AlbumItem>(), isNotEmpty);
    final suggestions = await yt.searchSuggestions('cold');
    expect(suggestions.queries, isNotEmpty);
  });

  test('album, artist, playlist, more-page', () async {
    final album = await yt.album('MPREb_78js9pEDBUZ');
    expect(album.songs, isNotEmpty);
    final artist = await yt.artist('UCIaFw5VBEK8qaW6nRpx_qnw');
    final albums = artist.sections.firstWhere((s) => s.title == 'Albums');
    final allAlbums = await yt.browseSections(albums.moreEndpoint!);
    expect(allAlbums.sections.expand((s) => s.items).whereType<AlbumItem>(), isNotEmpty);
    final playlist = await yt.playlist(album.album.playlistId!);
    expect(playlist.songs, isNotEmpty);
  });

  test('radio queue + continuation + lyrics + related', () async {
    final next = await yt.next(const WatchEndpoint(videoId: 'FXovf5dsRTw', playlistId: 'RDAMVMFXovf5dsRTw'));
    expect(next.items.length, greaterThan(10));
    final more = await yt.nextContinuation(next.continuation!, playlistId: next.playlistId);
    expect(more.items, isNotEmpty);
    expect(await yt.lyrics(next.lyricsEndpoint!), isNotNull);
    expect(await yt.related(next.relatedEndpoint!), isNotEmpty);
  });

  test('explore, charts, moods', () async {
    final explore = await yt.explore();
    expect(explore.shortcuts, isNotEmpty);
    for (final shortcut in explore.shortcuts) {
      final page = await yt.browseSections(shortcut.endpoint);
      expect(page.sections, isNotEmpty, reason: shortcut.title);
    }
  });

  test('music video for a song (video mode)', () async {
    final songs = await yt.search('despacito luis fonsi', filter: SearchFilter.songs);
    final song = songs.items.whereType<SongItem>().firstWhere((s) => !s.isVideo);
    final video = await yt.musicVideoFor(song);
    expect(video, isNotNull);
    expect(video, isNot(song.videoId));
  });

  test('charts follow the chosen country', () async {
    final india = InnerTube(gl: 'IN', visitorData: await yt.ensureVisitorData());
    final page = await india.browseSections(const BrowseEndpoint('FEmusic_charts'));
    expect(page.sections.expand((s) => s.items).map((i) => i.title), contains(contains('India')));
  });

  // Home's "Latest in …" rows and "Playlists in your languages" (data/music_languages.dart).
  test('every music language has songs, and playlists when it searches for them', () async {
    final problems = <String>[];
    await Future.wait([
      for (var lane = 0; lane < 4; lane++)
        () async {
          for (var i = lane; i < musicLanguages.length; i += 4) {
            final l = musicLanguages[i];
            try {
              final page = await yt.playlist(l.latest);
              if (page.songs.length < 10) problems.add('${l.name}: ${page.songs.length} songs');
              if (l.query case final query?) {
                final found = await yt.search(query, filter: SearchFilter.featuredPlaylists, hl: 'en');
                final titles = found.items.whereType<PlaylistItem>().map((p) => p.title);
                if (!titles.any(l.matches)) problems.add('${l.name}: no playlists in $titles');
              }
            } catch (e) {
              problems.add('${l.name}: $e');
            }
          }
        }(),
    ]);
    expect(problems, isEmpty);
  });
}
