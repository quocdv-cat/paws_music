import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../models/song.dart';
import '../diagnostics/app_logger.dart';
import 'youtube_auth_service.dart';

class YtmAccountProfile {
  const YtmAccountProfile({
    required this.name,
    this.handle,
    this.avatarUrl,
  });

  final String name;
  final String? handle;
  final String? avatarUrl;
}

class YtmPlaylistInfo {
  const YtmPlaylistInfo({
    required this.id,
    required this.browseId,
    required this.title,
    required this.subtitle,
    this.thumbnailUrl,
  });

  final String id;
  final String browseId;
  final String title;
  final String subtitle;
  final String? thumbnailUrl;
}

class YouTubeInnerTubeException implements Exception {
  const YouTubeInnerTubeException(
    this.message, {
    this.statusCode,
    this.isAuthExpired = false,
  });

  final String message;
  final int? statusCode;
  final bool isAuthExpired;

  @override
  String toString() => message;
}

class YouTubeInnerTubeService {
  YouTubeInnerTubeService({http.Client? client})
      : _ownsClient = client == null,
        _client = client ?? http.Client();

  static const String _baseUrl = 'https://music.youtube.com/youtubei/v1';
  static const String _clientVersion = '1.20260101.01.00';

  final bool _ownsClient;
  final http.Client _client;

  void close() {
    if (_ownsClient) {
      _client.close();
    }
  }

  Map<String, dynamic> _buildContext(YouTubeAccountSession session) {
    return {
      'client': {
        'clientName': 'WEB_REMIX',
        'clientVersion': _clientVersion,
        'hl': 'en',
        'gl': 'US',
        if (session.visitorData.isNotEmpty) 'visitorData': session.visitorData,
      },
      'user': {
        'lockedSafetyMode': false,
      },
    };
  }

  static const String _publicUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String _songsSearchParams = 'EgWKAQIIAWoMEAMQBBAJEAoQBRAV';

  Future<Map<String, dynamic>> _postPublic(
    String endpoint,
    Map<String, dynamic> body, {
    String? visitorData,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': _publicUserAgent,
      'Origin': 'https://music.youtube.com',
      'Referer': 'https://music.youtube.com/',
      'Accept-Language': 'en-US,en;q=0.9',
    };
    final payload = {
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': _clientVersion,
          'hl': 'en',
          'gl': 'US',
          if (visitorData != null && visitorData.isNotEmpty)
            'visitorData': visitorData,
        },
        'user': {
          'lockedSafetyMode': false,
        },
      },
      ...body,
    };

    final uri = Uri.parse('$_baseUrl/$endpoint?prettyPrint=false');
    final response = await _client
        .post(uri, headers: headers, body: jsonEncode(payload))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw YouTubeInnerTubeException(
        'YouTube Music public request failed (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const YouTubeInnerTubeException('Invalid InnerTube JSON response.');
    }
    return decoded;
  }

  /// Performs an anonymous YouTube Music `WEB_REMIX` search so unsigned users
  /// can search and stream public tracks reliably without web scraping failures.
  Future<List<Song>> searchPublicSongs(
    String query, {
    int limit = 20,
    String? visitorData,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];

    final filtered = await _postPublic(
      'search',
      {
        'query': trimmed,
        'params': _songsSearchParams,
      },
      visitorData: visitorData,
    );
    var songs = parseSongsFromBrowse(
      filtered,
      defaultAlbum: 'YouTube Music',
    );
    if (songs.isEmpty) {
      final broad = await _postPublic(
        'search',
        {'query': trimmed},
        visitorData: visitorData,
      );
      songs = parseSongsFromBrowse(
        broad,
        defaultAlbum: 'YouTube Music',
      );
    }
    if (songs.length <= limit) return songs;
    return songs.sublist(0, limit);
  }

  Future<Map<String, dynamic>> _post(
    String endpoint,
    Map<String, dynamic> body,
    YouTubeAccountSession session,
  ) async {
    final headers = YouTubeAuthService.buildAuthHeaders(session);
    final payload = {
      'context': _buildContext(session),
      ...body,
    };

    final uri = Uri.parse('$_baseUrl/$endpoint?prettyPrint=false');
    final response = await _client
        .post(uri, headers: headers, body: jsonEncode(payload))
        .timeout(const Duration(seconds: 20));

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw YouTubeInnerTubeException(
        'YouTube Music session expired or unauthorized (${response.statusCode}). Please sign in again.',
        statusCode: response.statusCode,
        isAuthExpired: true,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw YouTubeInnerTubeException(
        'YouTube Music API request failed (${response.statusCode}).',
        statusCode: response.statusCode,
      );
    }

    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw const YouTubeInnerTubeException('Invalid InnerTube JSON response.');
    }
    return decoded;
  }

  Future<YtmAccountProfile?> getAccountInfo(
    YouTubeAccountSession session,
  ) async {
    final json = await _post('account/account_menu', {}, session);
    return parseAccountProfile(json);
  }

  /// Extracts a continuation token from InnerTube `nextContinuationData` or
  /// `continuationItemRenderer.continuationEndpoint.continuationCommand`.
  static String? extractContinuationToken(Map<String, dynamic> root) {
    final nextNodes = _findAllByKey(root, 'nextContinuationData');
    for (final node in nextNodes) {
      if (node is Map<String, dynamic>) {
        final token = (node['continuation'] as String?)?.trim();
        if (token != null && token.isNotEmpty) return token;
      }
    }
    final itemNodes = _findAllByKey(root, 'continuationItemRenderer');
    for (final node in itemNodes) {
      if (node is Map<String, dynamic>) {
        final token = (node['continuationEndpoint']?['continuationCommand']
                ?['token'] as String?)
            ?.trim();
        if (token != null && token.isNotEmpty) return token;
      }
    }
    return null;
  }

  Future<List<Song>> _fetchBrowseSongsPaginated(
    YouTubeAccountSession session,
    Map<String, dynamic> initialBody, {
    required String defaultAlbum,
    int maxPages = 10,
  }) async {
    final allSongs = <Song>[];
    final seenSongIds = <String>{};
    final seenTokens = <String>{};

    var responseJson = await _post('browse', initialBody, session);
    for (var page = 0; page < maxPages; page++) {
      final pageSongs = parseSongsFromBrowse(
        responseJson,
        defaultAlbum: defaultAlbum,
      );
      if (page == 0 &&
          pageSongs.isEmpty &&
          (responseJson.containsKey('contents') ||
              responseJson.containsKey('continuationContents'))) {
        unawaited(
          AppLogger.w(
            'InnerTube browse returned 0 playable tracks despite non-empty payload for "$defaultAlbum"',
            tag: 'YTM-InnerTube',
          ),
        );
      }
      for (final song in pageSongs) {
        if (seenSongIds.add(song.id)) {
          allSongs.add(song);
        }
      }

      if (page + 1 >= maxPages) break;
      final token = extractContinuationToken(responseJson);
      if (token == null || !seenTokens.add(token)) break;

      responseJson = await _post(
        'browse',
        {'continuation': token},
        session,
      );
    }
    return allSongs;
  }

  Future<List<Song>> getLikedSongs(
    YouTubeAccountSession session, {
    int maxPages = 10,
  }) async {
    final songs = await _fetchBrowseSongsPaginated(
      session,
      {'browseId': 'FEmusic_liked_videos'},
      defaultAlbum: 'Liked Songs',
      maxPages: maxPages,
    );
    if (songs.isNotEmpty) return songs;

    return _fetchBrowseSongsPaginated(
      session,
      {'browseId': 'VLLM'},
      defaultAlbum: 'Liked Songs',
      maxPages: maxPages,
    );
  }

  Future<List<YtmPlaylistInfo>> getUserPlaylists(
    YouTubeAccountSession session,
  ) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_liked_playlists'},
      session,
    );
    return parsePlaylistsFromBrowse(json);
  }

  Future<List<Song>> getPlaylistTracks(
    YouTubeAccountSession session,
    String browseId, {
    String? playlistTitle,
    int maxPages = 10,
  }) async {
    final trimmed = browseId.trim();
    if (trimmed.isEmpty) return const [];

    final normalizedBrowseId = (trimmed.startsWith('VL') ||
            trimmed.startsWith('FE') ||
            trimmed.startsWith('MPREb_') ||
            trimmed.startsWith('OLAK5uy_') ||
            trimmed.startsWith('FEmusic_'))
        ? trimmed
        : 'VL$trimmed';

    return _fetchBrowseSongsPaginated(
      session,
      {'browseId': normalizedBrowseId},
      defaultAlbum: playlistTitle ?? 'YouTube Music Playlist',
      maxPages: maxPages,
    );
  }

  Future<List<Song>> getPersonalizedHome(YouTubeAccountSession session) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_home'},
      session,
    );
    return parseSongsFromBrowse(json, defaultAlbum: 'YouTube Music');
  }

  Future<List<Song>> getExploreSongs(YouTubeAccountSession session) async {
    final json = await _post(
      'browse',
      {'browseId': 'FEmusic_explore'},
      session,
    );
    return parseSongsFromBrowse(json, defaultAlbum: 'New Releases');
  }

  // ==================== Parsers ====================

  static YtmAccountProfile? parseAccountProfile(Map<String, dynamic> root) {
    final header = _findFirstByKey(root, 'activeAccountHeaderRenderer');
    if (header is! Map<String, dynamic>) return null;

    final name = _extractRunsText(header['accountName']);
    if (name.isEmpty) return null;

    final handleText = _extractRunsText(header['channelHandle']);
    final emailText = _extractRunsText(header['email']);
    final handle = handleText.isNotEmpty
        ? handleText
        : (emailText.isNotEmpty ? emailText : null);

    final avatarUrl = _extractThumbnailUrl(header['accountPhoto']);

    return YtmAccountProfile(
      name: name,
      handle: handle,
      avatarUrl: avatarUrl,
    );
  }

  static List<Song> parseSongsFromBrowse(
    Map<String, dynamic> root, {
    String defaultAlbum = 'YouTube Music',
  }) {
    final songs = <Song>[];
    final seenVideoIds = <String>{};

    final responsiveItems =
        _findAllByKey(root, 'musicResponsiveListItemRenderer');
    for (final item in responsiveItems) {
      if (item is! Map<String, dynamic>) continue;
      final song = _parseResponsiveSong(item, defaultAlbum: defaultAlbum);
      if (song != null && seenVideoIds.add(song.id)) {
        songs.add(song);
      }
    }

    final twoRowItems = _findAllByKey(root, 'musicTwoRowItemRenderer');
    for (final item in twoRowItems) {
      if (item is! Map<String, dynamic>) continue;
      final song = _parseTwoRowSong(item, defaultAlbum: defaultAlbum);
      if (song != null && seenVideoIds.add(song.id)) {
        songs.add(song);
      }
    }

    return songs;
  }

  static List<YtmPlaylistInfo> parsePlaylistsFromBrowse(
    Map<String, dynamic> root,
  ) {
    final playlists = <YtmPlaylistInfo>[];
    final seenBrowseIds = <String>{};

    final twoRowItems = _findAllByKey(root, 'musicTwoRowItemRenderer');
    for (final item in twoRowItems) {
      if (item is! Map<String, dynamic>) continue;
      final nav = item['navigationEndpoint'] as Map<String, dynamic>?;
      final browse = nav?['browseEndpoint'] as Map<String, dynamic>?;
      final browseId = browse?['browseId'] as String?;
      if (browseId == null || browseId.isEmpty) continue;

      final pageType = browse?['browseEndpointContextSupportedConfigs']
              ?['browseEndpointContextMusicConfig']?['pageType']
          as String?;

      final looksLikePlaylist = browseId.startsWith('VL') ||
          browseId.startsWith('PL') ||
          pageType == 'MUSIC_PAGE_TYPE_PLAYLIST';
      if (!looksLikePlaylist) continue;
      if (browseId == 'VLSE' || !seenBrowseIds.add(browseId)) continue;

      final title = _extractRunsText(item['title']);
      if (title.isEmpty) continue;

      final subtitle = _extractRunsText(item['subtitle']);
      final thumbnailUrl = _extractThumbnailUrl(
        item['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail'] ??
            item['thumbnailRenderer'],
      );
      final id = browseId.startsWith('VL') ? browseId.substring(2) : browseId;

      playlists.add(
        YtmPlaylistInfo(
          id: id,
          browseId: browseId,
          title: title,
          subtitle: subtitle.isEmpty ? 'YouTube Music Playlist' : subtitle,
          thumbnailUrl: thumbnailUrl,
        ),
      );
    }

    return playlists;
  }

  static Song? _parseResponsiveSong(
    Map<String, dynamic> renderer, {
    required String defaultAlbum,
  }) {
    final videoId = _extractVideoIdFromResponsive(renderer);
    if (videoId == null || videoId.isEmpty) return null;

    final flexColumns = renderer['flexColumns'] as List<dynamic>? ?? const [];
    String title = '';
    if (flexColumns.isNotEmpty) {
      final col0 = flexColumns[0]?['musicResponsiveListItemFlexColumnRenderer'];
      if (col0 is Map<String, dynamic>) {
        title = _extractRunsText(col0['text']);
      }
    }
    if (title.isEmpty) return null;

    String artist = '';
    String album = defaultAlbum;
    int durationMs = 0;

    if (flexColumns.length > 1) {
      final col1 = flexColumns[1]?['musicResponsiveListItemFlexColumnRenderer'];
      if (col1 is Map<String, dynamic>) {
        final runs = (col1['text']?['runs'] as List<dynamic>?) ?? const [];
        final candidateArtists = <String>[];

        for (final run in runs) {
          if (run is! Map<String, dynamic>) continue;
          final text = (run['text'] as String? ?? '').trim();
          if (text.isEmpty || text == '•' || text == ',' || text == '&') {
            continue;
          }

          final parsedDuration = parseDurationMs(text);
          if (parsedDuration > 0 && durationMs == 0) {
            durationMs = parsedDuration;
            continue;
          }

          if (_looksLikeMetadataBadge(text)) continue;

          final navBrowseId = run['navigationEndpoint']?['browseEndpoint']
              ?['browseId'] as String?;
          if (navBrowseId != null && navBrowseId.startsWith('MPRE')) {
            album = text;
          } else {
            candidateArtists.add(text);
          }
        }

        if (candidateArtists.isNotEmpty) {
          artist = candidateArtists.first;
        }
      }
    }

    if (durationMs == 0) {
      final fixedCols = renderer['fixedColumns'] as List<dynamic>? ?? const [];
      for (final col in fixedCols) {
        final fixedRenderer = col?['musicResponsiveListItemFixedColumnRenderer'];
        if (fixedRenderer is Map<String, dynamic>) {
          final text = _extractRunsText(fixedRenderer['text']);
          final ms = parseDurationMs(text);
          if (ms > 0) {
            durationMs = ms;
            break;
          }
        }
      }
    }

    final artworkUrl = _extractThumbnailUrl(
      renderer['thumbnail']?['musicThumbnailRenderer']?['thumbnail'] ??
          renderer['thumbnail'],
    );

    return _buildYtmSong(
      videoId: videoId,
      title: title,
      artist: artist.isEmpty ? 'YouTube Music' : artist,
      album: album,
      durationMs: durationMs,
      artworkUrl: artworkUrl,
    );
  }

  static Song? _parseTwoRowSong(
    Map<String, dynamic> renderer, {
    required String defaultAlbum,
  }) {
    final watch =
        renderer['navigationEndpoint']?['watchEndpoint'] as Map<String, dynamic>?;
    final videoId = watch?['videoId'] as String?;
    if (videoId == null || videoId.isEmpty) return null;

    final title = _extractRunsText(renderer['title']);
    if (title.isEmpty) return null;

    final subtitleRuns =
        (renderer['subtitle']?['runs'] as List<dynamic>?) ?? const [];
    var artist = 'YouTube Music';
    for (final run in subtitleRuns) {
      if (run is! Map<String, dynamic>) continue;
      final text = (run['text'] as String? ?? '').trim();
      if (text.isEmpty || text == '•' || _looksLikeMetadataBadge(text)) {
        continue;
      }
      artist = text;
      break;
    }

    final artworkUrl = _extractThumbnailUrl(
      renderer['thumbnailRenderer']?['musicThumbnailRenderer']?['thumbnail'] ??
          renderer['thumbnailRenderer'],
    );

    return _buildYtmSong(
      videoId: videoId,
      title: title,
      artist: artist,
      album: defaultAlbum,
      durationMs: 0,
      artworkUrl: artworkUrl,
    );
  }

  static Song _buildYtmSong({
    required String videoId,
    required String title,
    required String artist,
    required String album,
    required int durationMs,
    String? artworkUrl,
  }) {
    return Song(
      id: 'ytm_$videoId',
      title: title,
      artist: artist,
      album: album,
      albumArtist: artist,
      genre: 'YouTube Music',
      year: 0,
      trackNumber: 0,
      discNumber: 0,
      duration: durationMs,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.webm',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 48000,
      fileSize: 0,
      artworkPath: artworkUrl,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  static String? _extractVideoIdFromResponsive(Map<String, dynamic> renderer) {
    final direct = renderer['playlistItemData']?['videoId'] as String?;
    if (direct != null && direct.isNotEmpty) return direct;

    final overlay = renderer['overlay']?['musicItemThumbnailOverlayRenderer']
            ?['content']?['musicPlayButtonRenderer']?['playNavigationEndpoint']
        ?['watchEndpoint']?['videoId'] as String?;
    if (overlay != null && overlay.isNotEmpty) return overlay;

    final flexWatch = _findFirstByKey(renderer, 'watchEndpoint');
    if (flexWatch is Map<String, dynamic>) {
      final id = flexWatch['videoId'] as String?;
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  static int parseDurationMs(String text) {
    final match = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(
      text.trim(),
    );
    if (match == null) return 0;

    final first = int.parse(match.group(1)!);
    final second = int.parse(match.group(2)!);
    final thirdGroup = match.group(3);

    final totalSeconds = thirdGroup != null
        ? (first * 3600) + (second * 60) + int.parse(thirdGroup)
        : (first * 60) + second;
    return totalSeconds * 1000;
  }

  static final RegExp _playCountBadgePattern = RegExp(
    r'^\d+(?:[.,]\d+)?\s*[kmbtr]?\s*(?:plays|views|lượt phát|lượt xem|người nghe)$',
    caseSensitive: false,
  );

  static bool _looksLikeMetadataBadge(String text) {
    final lower = text.trim().toLowerCase();
    return lower == 'song' ||
        lower == 'video' ||
        lower == 'album' ||
        lower == 'single' ||
        lower == 'ep' ||
        lower == 'playlist' ||
        lower == 'bài hát' ||
        lower == 'đĩa đơn' ||
        lower == 'danh sách phát' ||
        lower.endsWith('plays') ||
        lower.endsWith('views') ||
        lower.contains('lượt phát') ||
        lower.contains('lượt xem') ||
        _playCountBadgePattern.hasMatch(lower);
  }

  static String _extractRunsText(dynamic node) {
    if (node is! Map<String, dynamic>) return '';
    final simple = node['simpleText'] as String?;
    if (simple != null && simple.trim().isNotEmpty) return simple.trim();

    final runs = node['runs'] as List<dynamic>?;
    if (runs == null || runs.isEmpty) return '';

    final buf = StringBuffer();
    for (final run in runs) {
      if (run is Map<String, dynamic> && run['text'] is String) {
        buf.write(run['text'] as String);
      }
    }
    return buf.toString().trim();
  }

  static String? _extractThumbnailUrl(dynamic node) {
    if (node is! Map<String, dynamic>) return null;
    final list = node['thumbnails'] as List<dynamic>?;
    if (list != null && list.isNotEmpty) {
      final last = list.last;
      if (last is Map<String, dynamic>) {
        final url = last['url'] as String?;
        if (url != null && url.isNotEmpty) return url;
      }
    }
    final nested = _findFirstByKey(node, 'thumbnails');
    if (nested is List<dynamic> && nested.isNotEmpty) {
      final last = nested.last;
      if (last is Map<String, dynamic>) {
        final url = last['url'] as String?;
        if (url != null && url.isNotEmpty) return url;
      }
    }
    return null;
  }

  static dynamic _findFirstByKey(dynamic node, String targetKey) {
    if (node is Map<String, dynamic>) {
      if (node.containsKey(targetKey)) return node[targetKey];
      for (final value in node.values) {
        final found = _findFirstByKey(value, targetKey);
        if (found != null) return found;
      }
    } else if (node is List<dynamic>) {
      for (final item in node) {
        final found = _findFirstByKey(item, targetKey);
        if (found != null) return found;
      }
    }
    return null;
  }

  static List<dynamic> _findAllByKey(dynamic node, String targetKey) {
    final results = <dynamic>[];
    void walk(dynamic current) {
      if (current is Map<String, dynamic>) {
        if (current.containsKey(targetKey)) {
          results.add(current[targetKey]);
        }
        for (final value in current.values) {
          walk(value);
        }
      } else if (current is List<dynamic>) {
        for (final item in current) {
          walk(item);
        }
      }
    }

    walk(node);
    return results;
  }
}
