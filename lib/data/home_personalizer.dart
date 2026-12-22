import 'dart:async';
import 'dart:math';

import '../innertube/innertube.dart';
import 'error_log.dart';
import 'library_repository.dart';
import 'music_languages.dart';

/// Language rows already loaded. They change about daily, so refreshing Home doesn't fetch them again.
class HomeRowCache {
  static const maxAge = Duration(hours: 6);

  final _rows = <String, (DateTime, Object)>{};
}

/// Home's own rows, built on the phone from the local history, likes and music languages, plus the
/// ordering of YouTube's rows (docs/personalization.md). YouTube never hears about plays made in this
/// app, so its rows alone stay generic.
class HomePersonalizer {
  HomePersonalizer({
    required this.yt,
    required this.library,
    required this.languages,
    this.useHistory = true,
    this.timeout = const Duration(seconds: 3),
    HomeRowCache? cache,
    Random? random,
    DateTime Function()? now,
  }) : _cache = cache ?? HomeRowCache(),
       _random = random ?? Random(),
       _now = now ?? DateTime.now;

  final InnerTube yt;
  final LibraryRepository library;
  final List<MusicLanguage> languages;

  /// Off while "Save listening history" is off: then only likes are used.
  final bool useHistory;

  /// Home waits for these rows (normally under a second), so one that takes longer is left out. YouTube
  /// has been seen to hold a search for 7 s and then refuse it (403).
  final Duration timeout;
  final HomeRowCache _cache;
  final Random _random;
  final DateTime Function() _now;

  static const _rowSongs = 24;
  static const _minTopSongs = 8;
  static const _minRowSongs = 4;

  /// Lower-case names and ids of the artists the user plays or likes.
  final _artists = <String>{};

  /// The rows to show above YouTube's. A row that fails or has too little is left out; this never throws.
  Future<List<Section>> rows() async {
    var taste = const <SongItem>[];
    try {
      taste = await _taste();
    } catch (e) {
      errorLog.add('home', "Couldn't read the listening history: $e");
    }
    for (final song in taste) {
      for (final a in song.artists) {
        _artists.add(a.name.toLowerCase());
        if (a.id case final id?) _artists.add(id);
      }
    }

    final seeds = _pickSeeds(taste);
    final known = {for (final s in taste) s.videoId};
    final (because, latest, playlists) = await (
      Future.wait([for (final seed in seeds) _guard(() => _because(seed, known))]),
      Future.wait([for (final l in languages) _guard(() => _cached('latest/${yt.hl}/${l.code}', () => _latest(l)))]),
      Future.wait([for (final l in languages) _guard(() => _cached('playlists/${l.code}', () => _playlists(l)))]),
    ).wait;

    final top = taste.take(_rowSongs).toList();
    final shown = <String>{for (final s in top) s.videoId};
    // Two seeds often lead to the same songs: each song appears in one "Because…" row only.
    Section? unique(Section? s) {
      if (s == null) return null;
      final items = [
        for (final i in s.items)
          if (shown.add(i.id)) i,
      ];
      return items.length < _minRowSongs ? null : _withItems(s, items);
    }

    return [
      if (top.length >= _minTopSongs) Section(title: 'Your top songs', items: top, itemsPerColumn: 4),
      ?unique(because.firstOrNull?.songs),
      for (final s in latest) ?s,
      ?because.firstOrNull?.artists,
      ?unique(because.elementAtOrNull(1)?.songs),
      ?_mergePlaylists(playlists),
    ];
  }

  /// YouTube's rows with the generic ones last. Rows keep YouTube's order otherwise, and nothing
  /// moves until there are languages or listening to go by.
  List<Section> rank(List<Section> sections) {
    if (languages.isEmpty && _artists.isEmpty) return sections;
    final ranked = [for (final s in sections) (_rankOf(s), s)];
    return [
      for (var r = 0; r <= 2; r++)
        for (final (rank, s) in ranked)
          if (rank == r) s,
    ];
  }

  /// 0: has artists or languages the user listens to. 2: only YouTube's editorial playlists
  /// (`RDCLAK5uy_…`: "Take it easy", "Hits by decade"), none in the user's languages. 1: the rest.
  /// Goes by the content, not the titles, which are translated and change.
  int _rankOf(Section s) {
    if (s.items.any(_isFamiliar)) return 0;
    final editorial =
        s.items.isNotEmpty && s.items.every((i) => i is PlaylistItem && i.id.startsWith('RDCLAK5uy_') && !i.isRadio);
    // English listeners do want those playlists.
    return editorial && !languages.any((l) => l.code == 'en') ? 2 : 1;
  }

  bool _isFamiliar(YTItem item) {
    bool artist(ArtistRef a) => _artists.contains(a.id) || _artists.contains(a.name.toLowerCase());
    return switch (item) {
      SongItem() => item.artists.any(artist),
      AlbumItem() => item.artists.any(artist),
      ArtistItem() => _artists.contains(item.browseId) || _artists.contains(item.title.toLowerCase()),
      PlaylistItem() =>
        languages.any((l) => l.matches(item.title)) ||
            item.subtitle.toLowerCase().split(RegExp('[,•&]')).any((part) => _artists.contains(part.trim())),
    };
  }

  /// Songs the user likes best first: often and recently played, then liked ones.
  Future<List<SongItem>> _taste() async {
    final plays = useHistory ? await library.playCounts() : const <PlayedSong>[];
    final now = _now();
    double score(PlayedSong p) => p.plays * exp(-now.difference(p.lastPlayed).inHours / (24 * 14));
    final ranked = [...plays]..sort((a, b) => score(b).compareTo(score(a)));
    final songs = [for (final p in ranked) p.song];
    final ids = {for (final s in songs) s.videoId};
    final liked = await library.recentLikes();
    return [...songs, ...liked.where((s) => ids.add(s.videoId))];
  }

  /// Two songs by different artists, from the favourites: random, so a refresh brings new rows.
  List<SongItem> _pickSeeds(List<SongItem> taste) {
    final pool = taste.take(15).toList()..shuffle(_random);
    final seeds = <SongItem>[];
    for (final song in pool) {
      if (song.artists.isEmpty) continue;
      if (seeds.any((s) => s.artists.first.name == song.artists.first.name)) continue;
      seeds.add(song);
      if (seeds.length == 2) break;
    }
    return seeds;
  }

  /// "Because you listened to…" and "Similar to…", from the song's Related page, or its radio when it
  /// has none (music videos often don't).
  Future<({Section? songs, Section? artists})> _because(SongItem seed, Set<String> known) async {
    final next = await yt.next(WatchEndpoint(videoId: seed.videoId, playlistId: 'RDAMVM${seed.videoId}'));
    var related = const <Section>[];
    if (next.relatedEndpoint case final ep?) {
      try {
        related = await yt.related(ep);
      } on InnerTubeException {
        // The radio below still gives songs.
      }
    }
    // Related's titles are translated, so its shelves are told apart by what they hold.
    final suggested = related.where((s) => s.items.isNotEmpty && s.items.every((i) => i is SongItem)).firstOrNull;
    final songs = [
      ...?suggested?.items.cast<SongItem>(),
      ...next.items,
    ].where((s) => !known.contains(s.videoId)).toSet().take(_rowSongs).toList();
    final artists = related
        .where((s) => s.items.isNotEmpty && s.items.every((i) => i is ArtistItem))
        .firstOrNull
        ?.items;
    return (
      songs: songs.length < _minRowSongs
          ? null
          : Section(
              title: seed.title,
              strapline: 'Because you listened to',
              thumbnails: seed.thumbnails,
              items: songs,
              itemsPerColumn: 4,
            ),
      artists: artists == null
          ? null
          : Section(title: seed.artists.first.name, strapline: 'Similar to', items: artists),
    );
  }

  Future<Section?> _latest(MusicLanguage language) async {
    final page = await yt.playlist(language.latest);
    if (page.songs.length < _minRowSongs) return null;
    return Section(
      title: 'Latest in ${language.name}',
      items: page.songs.take(_rowSongs).toList(),
      itemsPerColumn: 4,
      moreEndpoint: BrowseEndpoint('VL${language.latest}'),
    );
  }

  Future<List<PlaylistItem>?> _playlists(MusicLanguage language) async {
    final query = language.query;
    if (query == null) return null;
    // In English, so the titles have the keywords whatever the app language is.
    final page = await yt.search(query, filter: SearchFilter.featuredPlaylists, hl: 'en');
    return page.items
        .whereType<PlaylistItem>()
        .where((p) => p.id != language.latest && language.matches(p.title))
        .toList();
  }

  /// One row for all languages, taking turns, so the second language isn't off screen.
  Section? _mergePlaylists(List<List<PlaylistItem>?> lists) {
    final items = <PlaylistItem>{};
    for (var i = 0; i < 8; i++) {
      for (final list in lists) {
        if (list?.elementAtOrNull(i) case final item?) items.add(item);
      }
    }
    return items.isEmpty ? null : Section(title: 'Playlists in your languages', items: items.toList());
  }

  /// The cached row, else a new one. An old row stands in when loading fails, and one that arrives after
  /// [timeout] is still kept for the next time.
  Future<T?> _cached<T extends Object>(String key, Future<T?> Function() load) async {
    final (at, row) = _cache._rows[key] ?? (DateTime(0), null);
    if (row != null && _now().difference(at) < HomeRowCache.maxAge) return row as T;
    final loading = load().then((fresh) {
      if (fresh != null) _cache._rows[key] = (_now(), fresh);
      return fresh;
    });
    if (row == null) return loading;
    return loading.timeout(timeout).catchError((Object _) => row as T);
  }

  Future<T?> _guard<T>(Future<T?> Function() build) async {
    try {
      return await build().timeout(timeout);
    } catch (e) {
      errorLog.add('home', 'A personal row failed: $e');
      return null;
    }
  }

  static Section _withItems(Section s, List<YTItem> items) => Section(
    title: s.title,
    strapline: s.strapline,
    thumbnails: s.thumbnails,
    items: items,
    moreEndpoint: s.moreEndpoint,
    itemsPerColumn: s.itemsPerColumn,
  );
}
