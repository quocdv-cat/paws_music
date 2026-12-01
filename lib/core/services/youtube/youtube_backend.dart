import '../../../models/song.dart';
import 'youtube_auth_service.dart';
import 'youtube_innertube_service.dart';
import 'youtube_music_service.dart';

typedef StreamResolverFn = Future<ResolvedAudioStream> Function(
  String videoId, {
  StreamQuality quality,
});

class _TtlEntry<T> {
  const _TtlEntry(this.value, this.expiresAt);

  final T value;
  final DateTime expiresAt;

  bool get isValid => DateTime.now().isBefore(expiresAt);
}

/// Centralized YouTube / YouTube Music domain facade.
///
/// Orchestrates authentication ([YouTubeAuthService]), authenticated InnerTube
/// queries ([YouTubeInnerTubeService]), stream extraction & search/download
/// ([YouTubeMusicService]), plus TTL caching and stream pre-fetching.
class YouTubeBackend {
  YouTubeBackend({
    YouTubeAuthService? authService,
    YouTubeInnerTubeService? innerTubeService,
    YouTubeMusicService? musicService,
    this.streamResolverOverride,
  })  : _authService = authService ?? YouTubeAuthService(),
        _innerTubeService = innerTubeService ?? YouTubeInnerTubeService(),
        _musicService = musicService ?? YouTubeMusicService.instance;

  static final YouTubeBackend instance = YouTubeBackend();

  static const Duration _streamTtl = Duration(minutes: 15);
  static const Duration _feedTtl = Duration(minutes: 5);
  static const Duration _relatedTtl = Duration(minutes: 10);

  final YouTubeAuthService _authService;
  final YouTubeInnerTubeService _innerTubeService;
  final YouTubeMusicService _musicService;
  final StreamResolverFn? streamResolverOverride;

  final Map<String, _TtlEntry<ResolvedAudioStream>> _streamCache = {};
  final Map<String, Future<ResolvedAudioStream>> _inflightStreamResolves = {};
  final Map<String, _TtlEntry<List<Song>>> _songListCache = {};
  final Map<String, _TtlEntry<List<YtmPlaylistInfo>>> _playlistsCache = {};

  // ==================== Auth & Profile ====================

  Future<YouTubeAccountSession?> loadSession() => _authService.loadSession();

  Future<void> saveSession(YouTubeAccountSession session) =>
      _authService.saveSession(session);

  Future<YouTubeAccountSession?> signInWithWebView() async {
    final session = await _authService.signInWithWebView();
    if (session != null) invalidateUserCache();
    return session;
  }

  Future<YouTubeAccountSession> signInWithCookie(
    String rawCookie, {
    String visitorData = '',
    String dataSyncId = '',
  }) async {
    final session = await _authService.signInWithCookie(
      rawCookie,
      visitorData: visitorData,
      dataSyncId: dataSyncId,
    );
    invalidateUserCache();
    return session;
  }

  Future<void> signOut() async {
    await _authService.signOut();
    invalidateUserCache();
  }

  Future<YtmAccountProfile?> getAccountInfo(YouTubeAccountSession session) =>
      _innerTubeService.getAccountInfo(session);

  // ==================== Stream Resolution & Prefetch ====================

  Future<ResolvedAudioStream> resolveStream(
    String videoId, {
    StreamQuality quality = StreamQuality.high,
    bool forceRefresh = false,
  }) async {
    final key = '${videoId}_${quality.name}';
    if (forceRefresh) {
      _streamCache.remove(key);
    } else {
      final cached = _streamCache[key];
      if (cached != null && cached.isValid) {
        return cached.value;
      }
    }

    final inflight = _inflightStreamResolves[key];
    if (inflight != null && !forceRefresh) {
      return inflight;
    }

    final future = _fetchAndCacheStream(key, videoId, quality);
    _inflightStreamResolves[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inflightStreamResolves[key], future)) {
        _inflightStreamResolves.remove(key);
      }
    }
  }

  Future<ResolvedAudioStream> _fetchAndCacheStream(
    String cacheKey,
    String videoId,
    StreamQuality quality,
  ) async {
    final resolver = streamResolverOverride;
    final resolved = resolver != null
        ? await resolver(videoId, quality: quality)
        : await _musicService.resolveAudioStream(videoId, quality: quality);

    _streamCache[cacheKey] = _TtlEntry(
      resolved,
      DateTime.now().add(_streamTtl),
    );
    return resolved;
  }

  Future<void> prefetchStream(
    Song? song, {
    StreamQuality quality = StreamQuality.high,
  }) async {
    if (song == null || !YouTubeMusicService.isYouTubeSong(song)) return;
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;

    try {
      await resolveStream(videoId, quality: quality);
    } catch (_) {
      // Best-effort prefetch; ignore network errors silently.
    }
  }

  void invalidateStreamCache([String? videoId]) {
    if (videoId == null) {
      _streamCache.clear();
      return;
    }
    _streamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
  }

  // ==================== Feeds, Search & Library ====================

  Future<List<Song>> getHomeFeed({
    YouTubeAccountSession? session,
    String category = 'Top Hits',
    bool forceRefresh = false,
  }) async {
    if (category == 'For You' && session != null && session.isValid) {
      final homeKey = 'home_for_you_${session.visitorData}';
      if (!forceRefresh) {
        final cached = _songListCache[homeKey];
        if (cached != null && cached.isValid) return cached.value;
      }
      try {
        final songs = await _innerTubeService.getPersonalizedHome(session);
        if (songs.isNotEmpty) {
          _songListCache[homeKey] = _TtlEntry(
            songs,
            DateTime.now().add(_feedTtl),
          );
          return songs;
        }
      } catch (_) {
        // Fallback to Top Hits quick picks when InnerTube home is unavailable
      }
      return getHomeFeed(
        session: session,
        category: 'Top Hits',
        forceRefresh: forceRefresh,
      );
    }

    final key = 'quick_picks_$category';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _musicService.getQuickPicks(category);
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_feedTtl));
    return songs;
  }

  Future<List<Song>> getPersonalizedHome(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    final key = 'personalized_home_${session.visitorData}';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _innerTubeService.getPersonalizedHome(session);
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_feedTtl));
    return songs;
  }

  Future<List<Song>> getExploreFeed(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    final key = 'explore_feed_${session.visitorData}';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _innerTubeService.getExploreSongs(session);
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_feedTtl));
    return songs;
  }

  Future<List<Song>> getLikedSongs(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    const key = 'user_liked_songs';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _innerTubeService.getLikedSongs(session);
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_feedTtl));
    return songs;
  }

  Future<List<YtmPlaylistInfo>> getUserPlaylists(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    const key = 'user_playlists';
    if (!forceRefresh) {
      final cached = _playlistsCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final playlists = await _innerTubeService.getUserPlaylists(session);
    _playlistsCache[key] = _TtlEntry(playlists, DateTime.now().add(_feedTtl));
    return playlists;
  }

  Future<List<Song>> getPlaylistTracks(
    YouTubeAccountSession session,
    String browseId, {
    String? playlistTitle,
    bool forceRefresh = false,
  }) async {
    final key = 'playlist_tracks_$browseId';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _innerTubeService.getPlaylistTracks(
      session,
      browseId,
      playlistTitle: playlistTitle,
    );
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_feedTtl));
    return songs;
  }

  Future<List<Song>> searchTracks(
    String query, {
    int limit = 20,
    bool forceRefresh = false,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final key = 'search_${trimmed.toLowerCase()}_$limit';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _musicService.searchTracks(trimmed, limit: limit);
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_feedTtl));
    return songs;
  }

  Future<List<Song>> getRelatedTracks(
    String videoId, {
    int limit = 15,
    bool forceRefresh = false,
  }) async {
    final key = 'related_${videoId}_$limit';
    if (!forceRefresh) {
      final cached = _songListCache[key];
      if (cached != null && cached.isValid) return cached.value;
    }

    final songs = await _musicService.getRelatedSongs(videoId, limit: limit);
    _songListCache[key] = _TtlEntry(songs, DateTime.now().add(_relatedTtl));
    return songs;
  }

  Future<Song> downloadToLocal(
    Song ytmSong, {
    void Function(double progress)? onProgress,
  }) =>
      _musicService.downloadTrackToLocal(ytmSong, onProgress: onProgress);

  void invalidateUserCache() {
    _playlistsCache.clear();
    _songListCache.removeWhere(
      (key, _) =>
          key.startsWith('home_for_you_') ||
          key.startsWith('personalized_home_') ||
          key.startsWith('explore_feed_') ||
          key == 'user_liked_songs' ||
          key.startsWith('playlist_tracks_'),
    );
  }
}
