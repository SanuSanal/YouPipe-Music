import 'package:dio/dio.dart';

import 'auth.dart';
import 'clients.dart';
import 'json_nav.dart';
import 'models.dart';
import 'music_video.dart';
import 'parsers/pages.dart';

export 'models.dart';

class InnerTubeException implements Exception {
  InnerTubeException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'InnerTubeException($statusCode): $message';
}

/// Search filters, as the `params` protobuf blobs YouTube Music web sends.
enum SearchFilter {
  songs('Songs', 'EgWKAQIIAWoSEAUQCRADEAQQChAOEBAQFRAR'),
  videos('Videos', 'EgWKAQIQAWoSEAUQCRADEAQQChAOEBAQFRAR'),
  albums('Albums', 'EgWKAQIYAWoSEAUQCRADEAQQChAOEBAQFRAR'),
  artists('Artists', 'EgWKAQIgAWoSEAUQCRADEAQQChAOEBAQFRAR'),
  communityPlaylists('Community playlists', 'EgeKAQQoAEABahIQBRAJEAMQBBAKEA4QEBAVEBE%3D'),
  featuredPlaylists('Featured playlists', 'EgeKAQQoADgBahIQBRAJEAMQBBAKEA4QEBAVEBE%3D');

  const SearchFilter(this.label, this.params);
  final String label;
  final String params;
}

/// Where to report one song's playback. Belongs to the account that asked for it.
class PlaybackTracking {
  const PlaybackTracking({required this.playbackUrl, required this.watchTimeUrl, this.length});

  final Uri playbackUrl;
  final Uri watchTimeUrl;
  final Duration? length;
}

/// YouTube Music InnerTube client (browse/search/next). Pure Dart, no Flutter imports.
class InnerTube {
  InnerTube({Dio? dio, this.hl = 'en', this.gl = 'US', this.visitorData})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://music.youtube.com/youtubei/v1/',
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
              contentType: Headers.jsonContentType,
              responseType: ResponseType.json,
            ),
          );

  final Dio _dio;
  String hl;
  String gl;

  /// Anonymous session id. Without it YouTube serves degraded/generic responses.
  String? visitorData;

  /// Google session cookie (from the sign-in WebView). When set, requests are authenticated.
  String? cookie;

  bool get signedIn => isSignedInCookie(cookie);

  Map<String, String> _headers() {
    final headers = _client.headers(visitorData: visitorData);
    final c = cookie;
    if (c != null && isSignedInCookie(c)) {
      headers['Cookie'] = c;
      headers['Authorization'] = sapisidHashHeader(c)!;
      headers['X-Goog-AuthUser'] = '0';
      headers['X-Origin'] = 'https://music.youtube.com';
    }
    return headers;
  }

  static const _client = YouTubeClient.webRemix;

  Future<Json> _post(String endpoint, Json body, {String? hl}) async {
    try {
      final res = await _dio.post<Json>(
        endpoint,
        queryParameters: {'prettyPrint': 'false'},
        data: {
          'context': _client.context(hl: hl ?? this.hl, gl: gl, visitorData: visitorData),
          ...body,
        },
        options: Options(headers: _headers()),
      );
      final data = res.data ?? const {};
      visitorData ??= nav<String>(data, ['responseContext', 'visitorData']);
      return data;
    } on DioException catch (e) {
      throw InnerTubeException(e.message ?? e.type.name, statusCode: e.response?.statusCode);
    }
  }

  Future<Json> _browse(BrowseEndpoint endpoint) =>
      _post('browse', {'browseId': endpoint.browseId, 'params': ?endpoint.params});

  Future<Json> _continuation(String endpoint, String token) => _post(endpoint, {'continuation': token});

  /// Fetches a fresh anonymous visitorData if we don't have one yet.
  Future<String?> ensureVisitorData() async {
    if (visitorData != null) return visitorData;
    final data = await _post('visitor_id', const {});
    return visitorData = nav<String>(data, ['responseContext', 'visitorData']);
  }

  // Listening reports (docs/personalization.md) ------------------------------------------------

  /// Null when YouTube won't play the song for this account.
  Future<PlaybackTracking?> playbackTracking(String videoId) async {
    // The web player's version is a day count since 1970. Without it, or months behind, the answer is
    // UNPLAYABLE; today's is accepted.
    final today = DateTime.now().millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
    final data = await _post('player', {
      'videoId': videoId,
      'playbackContext': {
        'contentPlaybackContext': {'signatureTimestamp': today},
      },
    });
    final playback = _reportUrl(data, 'videostatsPlaybackUrl');
    final watchTime = _reportUrl(data, 'videostatsWatchtimeUrl');
    if (playback == null || watchTime == null) return null;
    final seconds = int.tryParse(nav<String>(data, ['videoDetails', 'lengthSeconds']) ?? '');
    return PlaybackTracking(
      playbackUrl: playback,
      watchTimeUrl: watchTime,
      length: seconds == null ? null : Duration(seconds: seconds),
    );
  }

  /// The report goes out with the account's cookie, so only ever to YouTube Music itself.
  static Uri? _reportUrl(Json data, String key) {
    final url = Uri.tryParse(nav<String>(data, ['playbackTracking', key, 'baseUrl']) ?? '');
    if (url == null || !url.host.endsWith('.youtube.com')) return null;
    return url.replace(scheme: 'https', host: 'music.youtube.com');
  }

  /// Reports that a song started. [cpn] identifies this one playback in all its reports.
  Future<int?> reportPlayback(PlaybackTracking tracking, String cpn) =>
      _report(tracking.playbackUrl, tracking, cpn, {'cmt': '0'});

  /// Reports that the part [from]–[to] was heard, [elapsed] after the playback started.
  Future<int?> reportWatchTime(
    PlaybackTracking tracking,
    String cpn, {
    required Duration from,
    required Duration to,
    required Duration elapsed,
  }) => _report(tracking.watchTimeUrl, tracking, cpn, {
    'cmt': _seconds(to),
    'st': _seconds(from),
    'et': _seconds(to),
    'rt': _seconds(elapsed),
    'state': 'playing',
  });

  static String _seconds(Duration d) => (d.inMilliseconds / 1000).toStringAsFixed(3);

  Future<int?> _report(Uri url, PlaybackTracking tracking, String cpn, Map<String, String> values) async {
    try {
      final res = await _dio.getUri<Object?>(
        url.replace(
          queryParameters: {
            ...url.queryParametersAll,
            'ver': '2',
            'c': _client.clientName,
            'cver': _client.clientVersion,
            'cpn': cpn,
            if (tracking.length case final length?) 'len': _seconds(length),
            ...values,
          },
        ),
        options: Options(headers: _headers(), responseType: ResponseType.plain, followRedirects: false),
      );
      return res.statusCode;
    } on DioException catch (e) {
      throw InnerTubeException(e.message ?? e.type.name, statusCode: e.response?.statusCode);
    }
  }

  // Home & explore -----------------------------------------------------------------------------

  /// Home feed; pass a chip's endpoint to filter it by mood.
  Future<HomePage> home({BrowseEndpoint? chip}) async =>
      parseHome(await _browse(chip ?? const BrowseEndpoint('FEmusic_home')));

  Future<SectionsPage> sectionsContinuation(String token) async =>
      parseSectionListContinuation(await _continuation('browse', token));

  Future<ExplorePage> explore() async => parseExplore(await _browse(const BrowseEndpoint('FEmusic_explore')));

  /// Charts, new releases, moods & genres, mood categories and every "More" button.
  ///
  /// Charts ignore `gl` and follow the IP's country unless one is picked, as the page's own country
  /// menu does.
  Future<SectionsPage> browseSections(BrowseEndpoint endpoint) async => parseSectionsPage(
    endpoint.browseId == 'FEmusic_charts'
        ? await _post('browse', {
            'browseId': endpoint.browseId,
            'params': ?endpoint.params,
            'formData': {
              'selectedValues': [gl],
            },
          })
        : await _browse(endpoint),
  );

  // Search -------------------------------------------------------------------------------------

  /// [hl] overrides the app language, for a search whose titles are matched in code.
  Future<SearchPage> search(String query, {SearchFilter? filter, String? hl}) async =>
      parseSearch(await _post('search', {'query': query, 'params': ?filter?.params}, hl: hl));

  /// Video mode: the music video to show for [song]. A song that already is a video plays itself;
  /// otherwise the best match from a Videos search. Anonymous `next` responses no longer carry the
  /// song ↔ video counterpart, so this is a search (docs/innertube.md).
  Future<String?> musicVideoFor(SongItem song) async {
    if (song.isVideo) return song.videoId;
    final page = await search('${song.title} ${song.artists.firstOrNull?.name ?? ''}', filter: SearchFilter.videos);
    return pickMusicVideo(song, [...page.items.whereType<SongItem>()])?.videoId;
  }

  Future<SearchPage> searchContinuation(String token) async =>
      parseSearchContinuation(await _continuation('search', token));

  Future<SearchSuggestions> searchSuggestions(String input) async =>
      parseSearchSuggestions(await _post('music/get_search_suggestions', {'input': input}));

  // Pages --------------------------------------------------------------------------------------

  Future<AlbumPage> album(String browseId) async => parseAlbum(await _browse(BrowseEndpoint(browseId)), browseId);

  Future<ArtistPage> artist(String browseId) async => parseArtist(await _browse(BrowseEndpoint(browseId)), browseId);

  Future<PlaylistPage> playlist(String playlistId) async {
    final browseId = playlistId.startsWith('VL') ? playlistId : 'VL$playlistId';
    return parsePlaylist(await _browse(BrowseEndpoint(browseId)), browseId);
  }

  Future<PlaylistContinuation> playlistContinuation(String token) async =>
      parsePlaylistContinuation(await _continuation('browse', token));

  // Watch next ---------------------------------------------------------------------------------

  /// Up-next queue for a song or playlist. For radio, pass `playlistId: 'RDAMVM$videoId'`.
  Future<NextPage> next(WatchEndpoint endpoint) async => parseNext(
    await _post('next', {
      'videoId': ?endpoint.videoId,
      'playlistId': ?endpoint.playlistId,
      'params': ?endpoint.params,
      'index': ?endpoint.index,
      'isAudioOnly': true,
      'enablePersistentPlaylistPanel': true,
      'tunerSettingValue': 'AUTOMIX_SETTING_NORMAL',
    }),
  );

  Future<NextPage> nextContinuation(String token, {String? playlistId}) async => parseNextContinuation(
    await _post('next', {
      'continuation': token,
      'playlistId': ?playlistId,
      'isAudioOnly': true,
      'enablePersistentPlaylistPanel': true,
    }),
  );

  Future<Lyrics?> lyrics(BrowseEndpoint endpoint) async => parseLyrics(await _browse(endpoint));

  // Account (signed in) ------------------------------------------------------------------------

  Future<AccountInfo?> accountInfo() async => parseAccountMenu(await _post('account/account_menu', const {}));

  /// Library pages: playlists, albums, artists, liked songs.
  Future<SectionsPage> library(LibraryPage page) async =>
      parseSectionsPage(await _browse(BrowseEndpoint(page.browseId)));

  /// Sends menu feedback tokens (e.g. "Save to library" / "Remove from library").
  Future<void> feedback(List<String> tokens) => _post('feedback', {'feedbackTokens': tokens});

  Future<void> like(String videoId) => _post('like/like', {
    'target': {'videoId': videoId},
  });

  Future<void> removeLike(String videoId) => _post('like/removelike', {
    'target': {'videoId': videoId},
  });

  /// Saves/unsaves a playlist or album (by its playlist id) in the account library.
  Future<void> savePlaylist(String playlistId, {bool save = true}) => _post(save ? 'like/like' : 'like/removelike', {
    'target': {'playlistId': playlistId},
  });

  Future<void> subscribe(String channelId, {bool subscribe = true}) =>
      _post(subscribe ? 'subscription/subscribe' : 'subscription/unsubscribe', {
        'channelIds': [channelId],
      });

  /// Creates a private playlist; returns its id.
  Future<String?> createPlaylist(String title, {List<String> videoIds = const []}) async {
    final data = await _post('playlist/create', {
      'title': title,
      'privacyStatus': 'PRIVATE',
      if (videoIds.isNotEmpty) 'videoIds': videoIds,
    });
    return data['playlistId'] as String?;
  }

  Future<void> addToPlaylist(String playlistId, List<String> videoIds) => _post('browse/edit_playlist', {
    'playlistId': playlistId.startsWith('VL') ? playlistId.substring(2) : playlistId,
    'actions': [
      for (final id in videoIds) {'action': 'ACTION_ADD_VIDEO', 'addedVideoId': id},
    ],
  });

  Future<List<Section>> related(BrowseEndpoint endpoint) async => parseRelated(await _browse(endpoint));
}
