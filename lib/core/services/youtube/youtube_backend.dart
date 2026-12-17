import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../models/song.dart';
import 'youtube_auth_service.dart';
import 'youtube_innertube_service.dart';
import 'youtube_music_service.dart';
import 'youtube_stream_proxy.dart';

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
    this.connectivityChecker,
    this.onAuthExpired,
  })  : _authService = authService ?? YouTubeAuthService(),
        _innerTubeService = innerTubeService ?? YouTubeInnerTubeService(),
        _musicService = musicService ?? YouTubeMusicService.instance;

  static final YouTubeBackend instance = YouTubeBackend();

  static const Duration _streamTtl = YouTubeMusicService.streamCacheTtl;
  static const Duration _feedTtl = Duration(minutes: 5);
  static const Duration _relatedTtl = Duration(minutes: 10);
  static const int _maxStreamCacheEntries = 64;
  static const int _maxSongListCacheEntries = 64;
  static const int _maxPlaylistsCacheEntries = 32;

  final YouTubeAuthService _authService;
  final YouTubeInnerTubeService _innerTubeService;
  final YouTubeMusicService _musicService;
  StreamResolverFn? streamResolverOverride;
  Future<bool> Function()? connectivityChecker;
  void Function(YouTubeInnerTubeException error)? onAuthExpired;

  final StreamController<YouTubeInnerTubeException> _authExpiredController =
      StreamController<YouTubeInnerTubeException>.broadcast();

  Stream<YouTubeInnerTubeException> get authExpiredStream =>
      _authExpiredController.stream;

  YouTubeAccountSession? _activeSession;
  bool _sessionLoaded = false;
  Future<YouTubeAccountSession?>? _inflightSessionLoad;
  final Map<String, _TtlEntry<ResolvedAudioStream>> _streamCache = {};
  final Map<String, Future<ResolvedAudioStream>> _inflightStreamResolves = {};
  final Map<String, int> _streamResolveGen = {};
  final Map<String, _TtlEntry<List<Song>>> _songListCache = {};
  final Map<String, Future<List<Song>>> _inflightSongLists = {};
  final Map<String, _TtlEntry<List<YtmPlaylistInfo>>> _playlistsCache = {};
  final Map<String, Future<List<YtmPlaylistInfo>>> _inflightPlaylists = {};

  @visibleForTesting
  int get streamCacheLengthForTest => _streamCache.length;

  @visibleForTesting
  int get songListCacheLengthForTest => _songListCache.length;

  void sweepExpiredCaches() {
    _streamCache.removeWhere((_, e) => !e.isValid);
    _songListCache.removeWhere((_, e) => !e.isValid);
    _playlistsCache.removeWhere((_, e) => !e.isValid);
    _musicService.sweepExpiredCaches();
  }

  T? _getBoundedTtl<T>(Map<String, _TtlEntry<T>> cache, String key) {
    final entry = cache[key];
    if (entry == null) return null;
    if (!entry.isValid) {
      cache.remove(key);
      return null;
    }
    // Refresh LRU order on hit
    cache.remove(key);
    cache[key] = entry;
    return entry.value;
  }

  void _putBoundedTtl<T>(
    Map<String, _TtlEntry<T>> cache,
    String key,
    T value,
    Duration ttl,
    int maxEntries,
  ) {
    cache.removeWhere((_, e) => !e.isValid);
    cache.remove(key);
    cache[key] = _TtlEntry(value, DateTime.now().add(ttl));
    while (cache.length > maxEntries) {
      cache.remove(cache.keys.first);
    }
  }

  Future<void> _ensureOnline() async {
    final checker = connectivityChecker;
    if (checker == null) return;
    final online = await checker();
    if (!online) {
      throw const SocketException('No internet connection');
    }
  }

  Future<YouTubeAccountSession?> _resolveActiveSession(
    YouTubeAccountSession? explicitSession,
  ) async {
    if (explicitSession != null) {
      return explicitSession.isValid ? explicitSession : null;
    }
    if (_sessionLoaded) {
      return (_activeSession != null && _activeSession!.isValid)
          ? _activeSession
          : null;
    }
    final inflight = _inflightSessionLoad;
    if (inflight != null) {
      return inflight;
    }
    final future = () async {
      try {
        final loaded = await _authService.loadSession();
        _activeSession = loaded;
        _sessionLoaded = true;
        return (loaded != null && loaded.isValid) ? loaded : null;
      } catch (_) {
        _sessionLoaded = true;
        return null;
      }
    }();
    _inflightSessionLoad = future;
    try {
      return await future;
    } finally {
      if (identical(_inflightSessionLoad, future)) {
        _inflightSessionLoad = null;
      }
    }
  }

  Future<List<Song>> _coalesceSongList(
    String key,
    Future<List<Song>> Function() loader, {
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final inflight = _inflightSongLists[key];
      if (inflight != null) return inflight;
    }
    final future = loader();
    _inflightSongLists[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inflightSongLists[key], future)) {
        _inflightSongLists.remove(key);
      }
    }
  }

  Future<void> _handleAuthExpired(YouTubeInnerTubeException error) async {
    _activeSession = null;
    _sessionLoaded = true;
    await _authService.clearSession();
    invalidateUserCache();
    onAuthExpired?.call(error);
    if (!_authExpiredController.isClosed) {
      _authExpiredController.add(error);
    }
  }

  Future<T> _runInnerTube<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on YouTubeInnerTubeException catch (e) {
      if (e.isAuthExpired) {
        await _handleAuthExpired(e);
      }
      rethrow;
    }
  }

  // ==================== Auth & Profile ====================

  Future<YouTubeAccountSession?> loadSession() async {
    final session = await _authService.loadSession();
    _activeSession = session;
    _sessionLoaded = true;
    return session;
  }

  Future<void> saveSession(YouTubeAccountSession session) async {
    _activeSession = session;
    _sessionLoaded = true;
    await _authService.saveSession(session);
  }

  Future<YouTubeAccountSession?> signInWithWebView() async {
    final session = await _authService.signInWithWebView();
    _activeSession = session;
    _sessionLoaded = true;
    if (session != null) invalidateUserCache();
    return session;
  }

  Future<YouTubeAccountSession> signInWithCookie(
    String rawCookie, {
    String visitorData = '',
    String dataSyncId = '',
    String authUser = '0',
  }) async {
    final session = await _authService.signInWithCookie(
      rawCookie,
      visitorData: visitorData,
      dataSyncId: dataSyncId,
      authUser: authUser,
    );
    _activeSession = session;
    _sessionLoaded = true;
    invalidateUserCache();
    return session;
  }

  Future<void> signOut() async {
    _activeSession = null;
    _sessionLoaded = true;
    await _authService.signOut();
    invalidateUserCache();
    invalidateStreamCache();
    _musicService.clearCaches();
    YouTubeStreamProxy.instance.clearAllStreams();
  }

  Future<YtmAccountProfile?> getAccountInfo(YouTubeAccountSession session) =>
      _runInnerTube(() => _innerTubeService.getAccountInfo(session));

  // ==================== Stream Resolution & Prefetch ====================

  Future<ResolvedAudioStream> resolveStream(
    String videoId, {
    StreamQuality quality = StreamQuality.high,
    bool forceRefresh = false,
    YouTubeAccountSession? session,
    String? hl,
    String? gl,
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final activeSession = await _resolveActiveSession(session);
    final authScope = activeSession != null ? 'auth' : 'anon';
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final key =
        '${videoId}_${quality.name}_${authScope}_${locale.hl}_${locale.gl}';
    if (forceRefresh) {
      _streamCache.remove(key);
    } else {
      final cached = _getBoundedTtl(_streamCache, key);
      if (cached != null) return cached;
      if (cancelToken == null) {
        final inflight = _inflightStreamResolves[key];
        if (inflight != null) {
          return inflight;
        }
      }
    }

    final gen = (_streamResolveGen[key] ?? 0) + 1;
    _streamResolveGen[key] = gen;

    final future = _fetchAndCacheStream(
      key,
      videoId,
      quality,
      forceRefresh: forceRefresh,
      resolveGen: gen,
      session: activeSession,
      hl: locale.hl,
      gl: locale.gl,
      cancelToken: cancelToken,
    );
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
    StreamQuality quality, {
    required bool forceRefresh,
    required int resolveGen,
    YouTubeAccountSession? session,
    String? hl,
    String? gl,
    YouTubeCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    await _ensureOnline();
    cancelToken?.throwIfCancelled();
    final resolver = streamResolverOverride;
    final resolved = resolver != null
        ? await resolver(videoId, quality: quality)
        : await _musicService.resolveAudioStream(
            videoId,
            quality: quality,
            forceRefresh: forceRefresh,
            session: session,
            hl: hl,
            gl: gl,
            cancelToken: cancelToken,
          );

    if (_streamResolveGen[cacheKey] == resolveGen) {
      final now = DateTime.now();
      final effectiveExpiry = resolved.expiresAt ??
          YouTubeMusicService.computeEffectiveStreamExpiry(
            resolved.url,
            now: now,
          );
      final remaining = effectiveExpiry.difference(now);
      if (remaining > Duration.zero) {
        final clampedTtl = remaining < _streamTtl ? remaining : _streamTtl;
        _putBoundedTtl(
          _streamCache,
          cacheKey,
          resolved,
          clampedTtl,
          _maxStreamCacheEntries,
        );
      }
    }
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
    } else {
      _streamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
    }
    _musicService.invalidateStreamCache(videoId);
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
        final cached = _getBoundedTtl(_songListCache, homeKey);
        if (cached != null) return cached;
      }
      try {
        final songs = await _runInnerTube(
          () => _innerTubeService.getPersonalizedHome(session),
        );
        if (songs.isNotEmpty) {
          _putBoundedTtl(
            _songListCache,
            homeKey,
            songs,
            _feedTtl,
            _maxSongListCacheEntries,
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
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final songs = await _musicService.getQuickPicks(category);
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _feedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
  }

  Future<List<Song>> getPersonalizedHome(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    final key = 'personalized_home_${session.visitorData}';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final songs = await _runInnerTube(
          () => _innerTubeService.getPersonalizedHome(session),
        );
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _feedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
  }

  Future<List<Song>> getExploreFeed(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    final key = 'explore_feed_${session.visitorData}';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final songs = await _runInnerTube(
          () => _innerTubeService.getExploreSongs(session),
        );
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _feedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
  }

  Future<List<Song>> getLikedSongs(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    const key = 'user_liked_songs';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final songs = await _runInnerTube(
          () => _innerTubeService.getLikedSongs(session),
        );
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _feedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
  }

  Future<List<YtmPlaylistInfo>> getUserPlaylists(
    YouTubeAccountSession session, {
    bool forceRefresh = false,
  }) async {
    const key = 'user_playlists';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_playlistsCache, key);
      if (cached != null) return cached;
      final inflight = _inflightPlaylists[key];
      if (inflight != null) return inflight;
    }

    final future = () async {
      await _ensureOnline();
      final playlists = await _runInnerTube(
        () => _innerTubeService.getUserPlaylists(session),
      );
      _putBoundedTtl(
        _playlistsCache,
        key,
        playlists,
        _feedTtl,
        _maxPlaylistsCacheEntries,
      );
      return playlists;
    }();
    _inflightPlaylists[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inflightPlaylists[key], future)) {
        _inflightPlaylists.remove(key);
      }
    }
  }

  Future<List<Song>> getPlaylistTracks(
    YouTubeAccountSession session,
    String browseId, {
    String? playlistTitle,
    bool forceRefresh = false,
  }) async {
    final key = 'playlist_tracks_$browseId';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final songs = await _runInnerTube(
          () => _innerTubeService.getPlaylistTracks(
            session,
            browseId,
            playlistTitle: playlistTitle,
          ),
        );
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _feedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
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
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        List<Song> songs = const [];
        try {
          songs = await _innerTubeService.searchPublicSongs(
            trimmed,
            limit: limit,
          );
        } catch (_) {
          // Fall back to youtube_explode_dart web search if public InnerTube fails.
        }
        if (songs.isEmpty) {
          songs = await _musicService.searchTracks(trimmed, limit: limit);
        }
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _feedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
  }

  Future<List<Song>> getRelatedTracks(
    String videoId, {
    int limit = 15,
    bool forceRefresh = false,
  }) async {
    final key = 'related_${videoId}_$limit';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final songs = await _musicService.getRelatedSongs(videoId, limit: limit);
        _putBoundedTtl(
          _songListCache,
          key,
          songs,
          _relatedTtl,
          _maxSongListCacheEntries,
        );
        return songs;
      },
      forceRefresh: forceRefresh,
    );
  }

  /// Resolves related tracks for Smart Queue / Auto-Radio from a seed [song].
  ///
  /// Uses YouTube related videos for `ytm://` tracks and falls back to an
  /// artist/title search query when needed, filtering out the seed track.
  Future<List<Song>> getRelatedTracksForSong(
    Song song, {
    int limit = 15,
    bool forceRefresh = false,
  }) async {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId != null) {
      try {
        final related = await getRelatedTracks(
          videoId,
          limit: limit,
          forceRefresh: forceRefresh,
        );
        final filtered = related
            .where((s) => s.id != song.id && s.filePath != song.filePath)
            .toList(growable: false);
        if (filtered.isNotEmpty) return filtered;
      } catch (_) {}
    }

    final cleanArtist = song.artist.trim();
    final hasArtist = cleanArtist.isNotEmpty &&
        cleanArtist.toLowerCase() != 'unknown artist' &&
        cleanArtist.toLowerCase() != 'youtube music';
    final query = hasArtist
        ? '$cleanArtist ${song.title}'.trim()
        : song.title.trim();
    if (query.isEmpty) return const [];

    try {
      final results = await searchTracks(
        query,
        limit: limit,
        forceRefresh: forceRefresh,
      );
      return results
          .where((s) => s.id != song.id && s.filePath != song.filePath)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  Future<Song> downloadToLocal(
    Song ytmSong, {
    void Function(double progress)? onProgress,
    StreamQuality quality = StreamQuality.high,
    YouTubeAccountSession? session,
    YouTubeCancelToken? cancelToken,
  }) async {
    final activeSession = await _resolveActiveSession(session);
    return _musicService.downloadTrackToLocal(
      ytmSong,
      onProgress: onProgress,
      quality: quality,
      session: activeSession,
      cancelToken: cancelToken,
    );
  }

  Future<int> cleanupOrphanPartFiles({
    Duration maxAge = const Duration(hours: 24),
  }) =>
      _musicService.cleanupOrphanPartFiles(maxAge: maxAge);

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
