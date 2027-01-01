import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../../models/song.dart';
import 'youtube_auth_service.dart';
import 'youtube_challenge_solver.dart';
import 'youtube_innertube_service.dart';
import 'youtube_music_service.dart';
import 'youtube_song_counterparts.dart';
import 'youtube_stream_proxy.dart';
import 'youtube_watchtime_reporter.dart';

typedef StreamResolverFn = Future<ResolvedAudioStream> Function(
  String videoId, {
  StreamQuality quality,
});

class _TtlEntry<T> {
  const _TtlEntry(this.value, this.expiresAt);

  final T value;
  final DateTime expiresAt;

  bool isValidAt(DateTime now) => now.isBefore(expiresAt);
}

class _InflightStreamResolve {
  _InflightStreamResolve({
    required this.sharedCancelToken,
    required this.future,
  });

  final YouTubeCancelToken sharedCancelToken;
  final Future<ResolvedAudioStream> future;
  int _activeWaiters = 0;

  Future<ResolvedAudioStream> join(YouTubeCancelToken? callerToken) {
    callerToken?.throwIfCancelled();
    _activeWaiters++;
    var settled = false;
    final completer = Completer<ResolvedAudioStream>();

    void detachOnCancel() {
      if (settled) return;
      settled = true;
      _activeWaiters--;
      if (_activeWaiters <= 0) {
        sharedCancelToken.cancel();
      }
      if (!completer.isCompleted) {
        completer.completeError(const YouTubeCancelledException());
      }
    }

    if (callerToken != null) {
      callerToken.addListener(detachOnCancel);
    }

    future.then(
      (value) {
        if (settled) return;
        settled = true;
        _activeWaiters--;
        if (!completer.isCompleted) {
          completer.complete(value);
        }
      },
      onError: (Object err, StackTrace st) {
        if (settled) return;
        settled = true;
        _activeWaiters--;
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      },
    );

    return completer.future;
  }
}

class YtmRadioFeedPage {
  const YtmRadioFeedPage({
    required this.categories,
    required this.shelves,
    this.continuationToken,
    this.visitorData,
    required this.fetchedAt,
  });

  final List<YtmMoodCategory> categories;
  final List<YtmHomeShelf> shelves;
  final String? continuationToken;
  final String? visitorData;
  final DateTime fetchedAt;
}

class _PlaylistStampCacheEntry {
  const _PlaylistStampCacheEntry({
    required this.stamp,
    required this.tracks,
    required this.setVideoIds,
    this.musicVideoIds = const {},
    this.isComplete = true,
  });

  final String? stamp;
  final List<Song> tracks;
  final Map<String, String> setVideoIds;
  final Set<String> musicVideoIds;
  final bool isComplete;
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
    YouTubeChallengeSolver? challengeSolver,
    YouTubeSongCounterpartsService? counterpartsService,
    DateTime Function()? nowFn,
    this.streamResolverOverride,
    this.connectivityChecker,
    this.onAuthExpired,
  })  : _authService = authService ?? YouTubeAuthService(),
        _innerTubeService = innerTubeService ?? YouTubeInnerTubeService(),
        _musicService = musicService ?? YouTubeMusicService.instance,
        _hasInjectedSolver = challengeSolver != null,
        _challengeSolver =
            challengeSolver ?? MethodChannelYouTubeChallengeSolver(),
        _hasInjectedCounterparts = counterpartsService != null,
        _counterpartsService =
            counterpartsService ?? YouTubeSongCounterpartsService(),
        _nowFn = nowFn ?? DateTime.now {
    final previousCallback = _innerTubeService.onSessionUpdated;
    _innerTubeService.onSessionUpdated = (updated) async {
      await _handleSessionUpdated(updated);
      if (previousCallback != null) {
        await previousCallback(updated);
      }
    };
    _musicService.clientVersionProvider ??= resolveWebRemixClientVersion;
  }

  static final YouTubeBackend instance = YouTubeBackend();

  static const Duration _streamTtl = YouTubeMusicService.streamCacheTtl;
  static const Duration _feedTtl = Duration(minutes: 5);
  static const Duration _homeRealtimeTtl = Duration(minutes: 2);
  static const Duration _relatedTtl = Duration(minutes: 10);
  static const Duration premiumErrorRetryBackoff = Duration(minutes: 5);
  static const int _maxStreamCacheEntries = 64;
  static const int _maxSongListCacheEntries = 64;
  static const int _maxPlaylistsCacheEntries = 32;
  static const int _maxHomePageCacheEntries = 16;

  final YouTubeAuthService _authService;
  final YouTubeInnerTubeService _innerTubeService;
  final YouTubeMusicService _musicService;
  final bool _hasInjectedSolver;
  final YouTubeChallengeSolver _challengeSolver;
  final bool _hasInjectedCounterparts;
  final YouTubeSongCounterpartsService _counterpartsService;
  final DateTime Function() _nowFn;
  StreamResolverFn? streamResolverOverride;
  Future<bool> Function()? connectivityChecker;
  void Function(YouTubeInnerTubeException error)? onAuthExpired;

  YouTubeChallengeSolver get challengeSolver => _challengeSolver;
  YouTubeSongCounterpartsService get counterpartsService =>
      _counterpartsService;

  /// Clears persistent and in-memory song counterpart cache and reverse maps.
  Future<void> clearCounterpartsCache() => _counterpartsService.clearCache();

  final StreamController<YouTubeInnerTubeException> _authExpiredController =
      StreamController<YouTubeInnerTubeException>.broadcast();

  Stream<YouTubeInnerTubeException> get authExpiredStream =>
      _authExpiredController.stream;

  final StreamController<YouTubeAccountSession> _sessionUpdatedController =
      StreamController<YouTubeAccountSession>.broadcast();

  Stream<YouTubeAccountSession> get sessionUpdatedStream =>
      _sessionUpdatedController.stream;

  int _sessionEpoch = 0;
  int get sessionEpoch => _sessionEpoch;

  final StreamController<int> _sessionEpochController =
      StreamController<int>.broadcast();

  Stream<int> get sessionEpochStream => _sessionEpochController.stream;

  YouTubeAccountSession? _activeSession;
  bool _sessionLoaded = false;
  Future<YouTubeAccountSession?>? _inflightSessionLoad;
  String? _sessionRegionFallbackGl;
  final Map<String, _TtlEntry<ResolvedAudioStream>> _streamCache = {};
  final Map<String, _InflightStreamResolve> _inflightStreamResolves = {};
  final Map<String, int> _streamResolveGen = {};
  final Map<String, _TtlEntry<List<Song>>> _songListCache = {};
  final Map<String, Future<List<Song>>> _inflightSongLists = {};
  final Map<String, _TtlEntry<List<YtmPlaylistInfo>>> _playlistsCache = {};
  final Map<String, Future<List<YtmPlaylistInfo>>> _inflightPlaylists = {};
  final Map<String, _TtlEntry<YtmHomeFeedPage>> _homePageCache = {};
  final Map<String, _TtlEntry<YtmRadioFeedPage>> _radioPageCache = {};
  final Map<String, _TtlEntry<YtmSearchResult>> _searchResultCache = {};
  final Map<String, Map<String, String>> _playlistSetVideoIds = {};
  final Map<String, _PlaylistStampCacheEntry> _playlistStampCache = {};
  final Set<String> _editablePlaylistIds = {};

  bool? _cachedIsPremium;
  int? _cachedIsPremiumEpoch;
  DateTime? _premiumErrorBackoffUntil;
  int? _premiumErrorEpoch;
  Future<bool>? _inflightPremiumCheck;
  int? _inflightPremiumEpoch;
  int? _warmedUpEpoch;

  void _resetPremiumCache() {
    _cachedIsPremium = null;
    _cachedIsPremiumEpoch = null;
    _premiumErrorBackoffUntil = null;
    _premiumErrorEpoch = null;
    _inflightPremiumCheck = null;
    _inflightPremiumEpoch = null;
    _warmedUpEpoch = null;
  }

  void _bumpSessionEpoch() {
    _sessionEpoch++;
    _resetPremiumCache();
    if (!_sessionEpochController.isClosed) {
      _sessionEpochController.add(_sessionEpoch);
    }
  }

  @visibleForTesting
  int get streamCacheLengthForTest => _streamCache.length;

  @visibleForTesting
  int get songListCacheLengthForTest => _songListCache.length;

  @visibleForTesting
  String? get activeRegionFallbackGlForTest => _sessionRegionFallbackGl;

  @visibleForTesting
  void resetRegionFallbackForTest() {
    _sessionRegionFallbackGl = null;
  }

  void sweepExpiredCaches() {
    final now = _nowFn();
    _streamCache.removeWhere((_, e) => !e.isValidAt(now));
    _songListCache.removeWhere((_, e) => !e.isValidAt(now));
    _playlistsCache.removeWhere((_, e) => !e.isValidAt(now));
    _homePageCache.removeWhere((_, e) => !e.isValidAt(now));
    _radioPageCache.removeWhere((_, e) => !e.isValidAt(now));
    _searchResultCache.removeWhere((_, e) => !e.isValidAt(now));
    _musicService.sweepExpiredCaches();
  }

  T? _getBoundedTtl<T>(Map<String, _TtlEntry<T>> cache, String key) {
    final entry = cache[key];
    if (entry == null) return null;
    if (!entry.isValidAt(_nowFn())) {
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
    final now = _nowFn();
    cache.removeWhere((_, e) => !e.isValidAt(now));
    cache.remove(key);
    cache[key] = _TtlEntry(value, now.add(ttl));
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

  YouTubeAccountSession _preferFresherCookies(
    YouTubeAccountSession incoming,
    YouTubeAccountSession? current,
  ) {
    if (current == null || !current.isValid) return incoming;
    final sameIdentity = incoming.authUser == current.authUser &&
        (incoming.pageId ?? '') == (current.pageId ?? '');
    if (!sameIdentity || incoming.cookie == current.cookie) return incoming;
    final merged = YouTubeAuthService.parseCookieMap(incoming.cookie)
      ..addAll(YouTubeAuthService.parseCookieMap(current.cookie));
    final serialized =
        merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
    return incoming.copyWith(cookie: serialized);
  }

  Future<YouTubeAccountSession?> _resolveActiveSession(
    YouTubeAccountSession? explicitSession,
  ) async {
    if (explicitSession != null) {
      if (!explicitSession.isValid) return null;
      return _preferFresherCookies(explicitSession, _activeSession);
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

  Future<void> _handleSessionUpdated(YouTubeAccountSession updated) async {
    final merged = _activeSession != null &&
            _activeSession!.isValid &&
            _activeSession!.authUser == updated.authUser &&
            (_activeSession!.pageId ?? '') == (updated.pageId ?? '') &&
            _activeSession!.cookie != updated.cookie
        ? updated.copyWith(
            cookie: (YouTubeAuthService.parseCookieMap(_activeSession!.cookie)
                  ..addAll(YouTubeAuthService.parseCookieMap(updated.cookie)))
                .entries
                .map((e) => '${e.key}=${e.value}')
                .join('; '),
          )
        : updated;
    _activeSession = merged;
    _sessionLoaded = true;
    await _authService.saveSession(merged);
    if (!_sessionUpdatedController.isClosed) {
      _sessionUpdatedController.add(merged);
    }
  }

  /// Clears persisted session/cookies/saved-YTM-queue artifacts plus all user,
  /// stream, music-service, and loopback-proxy caches without bumping
  /// [sessionEpoch].
  Future<void> clearSessionArtifacts() async {
    await _authService.signOut();
    invalidateUserCache();
    invalidateStreamCache();
    _musicService.clearCaches();
    YouTubeStreamProxy.instance.clearAllStreams();
  }

  Future<void> _handleAuthExpired(YouTubeInnerTubeException error) async {
    _activeSession = null;
    _sessionLoaded = true;
    _sessionRegionFallbackGl = null;
    _innerTubeService.resetRotateCookiesDebounce();
    _innerTubeService.resetSignedInFailureState();
    await clearSessionArtifacts();
    _bumpSessionEpoch();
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

  Future<YouTubeAccountSession?> currentSession() =>
      _resolveActiveSession(null);

  Map<String, String> authHeadersForSession(
    YouTubeAccountSession session, {
    int? timestampSeconds,
    String origin = YouTubeAuthService.ytmOrigin,
  }) =>
      YouTubeAuthService.buildAuthHeaders(
        session,
        timestampSeconds: timestampSeconds,
        origin: origin,
      );

  Future<YouTubeAccountSession?> signInWithWebView() async {
    final session = await _authService.signInWithWebView();
    _activeSession = session;
    _sessionLoaded = true;
    if (session != null) {
      _sessionRegionFallbackGl = null;
      _innerTubeService.resetRotateCookiesDebounce();
      _innerTubeService.resetSignedInFailureState();
      invalidateUserCache();
      invalidateStreamCache();
      _musicService.clearCaches();
      YouTubeStreamProxy.instance.clearAllStreams();
      _bumpSessionEpoch();
    }
    return session;
  }

  Future<YouTubeAccountSession> signInWithCookie(
    String rawCookie, {
    String visitorData = '',
    String dataSyncId = '',
    String? pageId,
    String authUser = '0',
  }) async {
    final session = await _authService.signInWithCookie(
      rawCookie,
      visitorData: visitorData,
      dataSyncId: dataSyncId,
      pageId: pageId,
      authUser: authUser,
    );
    _activeSession = session;
    _sessionLoaded = true;
    _sessionRegionFallbackGl = null;
    _innerTubeService.resetRotateCookiesDebounce();
    _innerTubeService.resetSignedInFailureState();
    invalidateUserCache();
    invalidateStreamCache();
    _musicService.clearCaches();
    YouTubeStreamProxy.instance.clearAllStreams();
    _bumpSessionEpoch();
    return session;
  }

  Future<void> signOut() async {
    _activeSession = null;
    _sessionLoaded = true;
    _sessionRegionFallbackGl = null;
    _innerTubeService.resetRotateCookiesDebounce();
    _innerTubeService.resetSignedInFailureState();
    await _authService.signOut();
    invalidateUserCache();
    invalidateStreamCache();
    _musicService.clearCaches();
    YouTubeStreamProxy.instance.clearAllStreams();
    _bumpSessionEpoch();
  }

  Future<YouTubeAccountSession?> rotateCookies({
    YouTubeAccountSession? session,
    bool force = false,
    bool allowLogoutOn401 = true,
  }) async {
    final activeSession = await _resolveActiveSession(session);
    if (activeSession == null || !activeSession.isValid) return null;
    await _ensureOnline();
    if (allowLogoutOn401) {
      return _runInnerTube(
        () => _innerTubeService.rotateCookies(activeSession, force: force),
      );
    }
    try {
      final rotated =
          await _innerTubeService.rotateCookies(activeSession, force: force);
      if (rotated != null && rotated.cookie != activeSession.cookie) {
        return rotated;
      }
      return rotated ??
          await _innerTubeService.refreshCookiesFromOrigin(activeSession);
    } on YouTubeInnerTubeException catch (e) {
      if (e.isAuthExpired) {
        return _innerTubeService.refreshCookiesFromOrigin(activeSession);
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<YtmAccountProfile?> getAccountInfo(YouTubeAccountSession session) =>
      _runInnerTube(() => _innerTubeService.getAccountInfo(session));

  /// Checks whether the active signed-in session has YouTube Premium.
  ///
  /// Cached in memory per [sessionEpoch]. On transient/network failure, caches
  /// an error backoff of 5 minutes ([premiumErrorRetryBackoff]) before retrying
  /// (reset on [sessionEpoch] changes or [invalidateUserCache]).
  /// When Premium is confirmed (`true`), triggers a fire-and-forget background
  /// solver warm-up (`preparePlayer()`) outside `FLUTTER_TEST` (or when an
  /// injected [YouTubeChallengeSolver] is supplied).
  Future<bool> checkIsPremium({
    YouTubeAccountSession? session,
    bool forceRefresh = false,
    bool? allowInTest,
  }) async {
    final activeSession = await _resolveActiveSession(session);
    if (activeSession == null || !activeSession.isValid) return false;

    final effectiveAllow = allowInTest ??
        (!Platform.environment.containsKey('FLUTTER_TEST') ||
            _innerTubeService.hasInjectedClient);
    if (!effectiveAllow) return false;

    final epoch = _sessionEpoch;
    if (!forceRefresh) {
      if (_cachedIsPremium != null && _cachedIsPremiumEpoch == epoch) {
        return _cachedIsPremium!;
      }
      final backoffUntil = _premiumErrorBackoffUntil;
      if (backoffUntil != null &&
          _premiumErrorEpoch == epoch &&
          _nowFn().isBefore(backoffUntil)) {
        return false;
      }
      final inflight = _inflightPremiumCheck;
      if (inflight != null && _inflightPremiumEpoch == epoch) {
        return inflight;
      }
    }

    final future = () async {
      try {
        await _ensureOnline();
        final isPremium =
            await _innerTubeService.checkIsPremium(activeSession);
        if (_sessionEpoch == epoch) {
          _cachedIsPremium = isPremium;
          _cachedIsPremiumEpoch = epoch;
          _premiumErrorBackoffUntil = null;
          _premiumErrorEpoch = null;
          if (isPremium) {
            _triggerBackgroundSolverWarmup(epoch);
          }
        }
        return isPremium;
      } on YouTubeInnerTubeException {
        if (_sessionEpoch == epoch) {
          _premiumErrorBackoffUntil = _nowFn().add(premiumErrorRetryBackoff);
          _premiumErrorEpoch = epoch;
        }
        return false;
      } catch (_) {
        if (_sessionEpoch == epoch) {
          _premiumErrorBackoffUntil = _nowFn().add(premiumErrorRetryBackoff);
          _premiumErrorEpoch = epoch;
        }
        return false;
      }
    }();

    _inflightPremiumCheck = future;
    _inflightPremiumEpoch = epoch;
    try {
      return await future;
    } finally {
      if (identical(_inflightPremiumCheck, future)) {
        _inflightPremiumCheck = null;
        _inflightPremiumEpoch = null;
      }
    }
  }

  void _triggerBackgroundSolverWarmup(int epoch) {
    if (_warmedUpEpoch == epoch) return;
    final allowWarmup = _hasInjectedSolver ||
        !Platform.environment.containsKey('FLUTTER_TEST');
    if (!allowWarmup) return;
    _warmedUpEpoch = epoch;
    unawaited(() async {
      try {
        if (await _challengeSolver.isSupported()) {
          await _challengeSolver.preparePlayer();
        }
      } catch (_) {
        // Best-effort warm-up only.
      }
    }());
  }

  /// Resolves the live `WEB_REMIX` InnerTube client version (cached 24h),
  /// falling back safely to [YouTubeInnerTubeService.fallbackClientVersion].
  Future<String> resolveWebRemixClientVersion() async {
    try {
      final cfg = await _innerTubeService.resolveClientConfig();
      if (cfg.clientVersion.trim().isNotEmpty) {
        return cfg.clientVersion.trim();
      }
    } catch (_) {}
    return YouTubeInnerTubeService.fallbackClientVersion;
  }

  /// Resolves the current player `signatureTimestamp` via the challenge solver
  /// (used by [YouTubeWatchtimeReporter] for signed-in `/player` tracking).
  Future<int?> resolveSignatureTimestamp() async {
    final allow = _hasInjectedSolver ||
        !Platform.environment.containsKey('FLUTTER_TEST');
    if (!allow) return null;
    try {
      if (!await _challengeSolver.isSupported()) return null;
      final prepared = await _challengeSolver.preparePlayer();
      if (prepared != null && prepared.signatureTimestamp > 0) {
        return prepared.signatureTimestamp;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Switches the active YouTube Music identity to a Personal or Brand Channel.
  ///
  /// Verifies the candidate session via `getAccountInfo` before committing. If
  /// verification fails or returns null, keeps the previous session intact and
  /// rethrows without incrementing [sessionEpoch].
  Future<YouTubeAccountSession> switchChannel(
    YtmAccountChannel channel, {
    YouTubeAccountSession? session,
  }) async {
    final previousSession = await _resolveActiveSession(session);
    if (previousSession == null || !previousSession.isValid) {
      throw const YouTubeInnerTubeException(
        'Cannot switch YouTube Music channel without an active signed-in session.',
        isAuthExpired: true,
      );
    }

    await _ensureOnline();

    final normalizedPageId =
        (channel.pageId != null && channel.pageId!.trim().isNotEmpty)
            ? channel.pageId!.trim()
            : null;
    final normalizedDataSyncId =
        (channel.dataSyncId != null && channel.dataSyncId!.trim().isNotEmpty)
            ? channel.dataSyncId!.trim()
            : (normalizedPageId == null ? '' : previousSession.dataSyncId);

    final candidate = YouTubeAccountSession(
      cookie: previousSession.cookie,
      visitorData: previousSession.visitorData,
      dataSyncId: normalizedDataSyncId,
      pageId: normalizedPageId,
      authUser: previousSession.authUser,
      accountName: channel.name.isNotEmpty
          ? channel.name
          : previousSession.accountName,
      accountHandle: channel.handle ?? previousSession.accountHandle,
      avatarUrl: channel.avatarUrl ?? previousSession.avatarUrl,
      signedInAt: previousSession.signedInAt,
    );

    final YtmAccountProfile? profile;
    try {
      profile = await _innerTubeService.getAccountInfo(candidate);
      if (profile == null) {
        throw const YouTubeInnerTubeException(
          'Failed to verify selected YouTube Music channel.',
        );
      }
    } catch (_) {
      _activeSession = previousSession;
      _sessionLoaded = true;
      rethrow;
    }

    final latestCookie = _activeSession?.cookie ?? candidate.cookie;
    final verified = YouTubeAccountSession(
      cookie: latestCookie,
      visitorData: candidate.visitorData,
      dataSyncId: candidate.dataSyncId,
      pageId: candidate.pageId,
      authUser: candidate.authUser,
      accountName: profile.name.isNotEmpty ? profile.name : candidate.accountName,
      accountHandle: profile.handle ?? candidate.accountHandle,
      avatarUrl: profile.avatarUrl ?? candidate.avatarUrl,
      signedInAt: candidate.signedInAt,
    );

    _activeSession = verified;
    _sessionLoaded = true;
    _sessionRegionFallbackGl = null;
    _innerTubeService.resetSignedInFailureState();
    await _authService.saveSession(verified);
    invalidateUserCache();
    invalidateStreamCache();
    _musicService.clearCaches();
    YouTubeStreamProxy.instance.clearAllStreams();
    _bumpSessionEpoch();
    if (!_sessionUpdatedController.isClosed) {
      _sessionUpdatedController.add(verified);
    }
    return verified;
  }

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
    cancelToken?.throwIfCancelled();
    final authScope = activeSession != null
        ? 'auth_${activeSession.authUser}_${activeSession.pageId ?? ''}'
        : 'anon';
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
      final inflight = _inflightStreamResolves[key];
      if (inflight != null && !inflight.sharedCancelToken.isCancelled) {
        return inflight.join(cancelToken);
      }
    }

    final gen = (_streamResolveGen[key] ?? 0) + 1;
    _streamResolveGen[key] = gen;

    final sharedToken = YouTubeCancelToken();
    final future = _fetchAndCacheStream(
      key,
      videoId,
      quality,
      forceRefresh: forceRefresh,
      resolveGen: gen,
      session: activeSession,
      hl: locale.hl,
      gl: locale.gl,
      cancelToken: sharedToken,
    );
    final entry = _InflightStreamResolve(
      sharedCancelToken: sharedToken,
      future: future,
    );
    sharedToken.addListener(() {
      if (identical(_inflightStreamResolves[key], entry)) {
        _inflightStreamResolves.remove(key);
      }
    });
    _inflightStreamResolves[key] = entry;
    unawaited(
      future.then<void>(
        (_) {},
        onError: (_) {},
      ).whenComplete(() {
        if (identical(_inflightStreamResolves[key], entry)) {
          _inflightStreamResolves.remove(key);
        }
      }),
    );
    return entry.join(cancelToken);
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
    bool? isPremiumAccount;
    if (resolver == null &&
        session != null &&
        session.isValid &&
        quality == StreamQuality.high &&
        (_hasInjectedSolver ||
            !Platform.environment.containsKey('FLUTTER_TEST'))) {
      try {
        if (await _challengeSolver.isSupported()) {
          isPremiumAccount = await checkIsPremium(session: session);
        }
      } catch (_) {
        isPremiumAccount = false;
      }
    }

    final resolved = resolver != null
        ? await resolver(videoId, quality: quality)
        : await _musicService.resolveAudioStream(
            videoId,
            quality: quality,
            forceRefresh: forceRefresh,
            session: session,
            isPremiumAccount: isPremiumAccount,
            challengeSolver: _challengeSolver,
            hl: hl,
            gl: gl,
            cancelToken: cancelToken,
          );

    if (_streamResolveGen[cacheKey] == resolveGen) {
      final now = _nowFn();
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

  bool get preferNonDrcAudio => _musicService.preferNonDrcAudio;

  void setPreferNonDrcAudio(bool enabled) {
    if (_musicService.preferNonDrcAudio == enabled) return;
    _musicService.preferNonDrcAudio = enabled;
    _streamCache.clear();
    _musicService.invalidateStreamCache();
  }

  void invalidateStreamCache([String? videoId]) {
    if (videoId == null) {
      _streamCache.clear();
      _streamResolveGen.clear();
      _inflightStreamResolves.clear();
    } else {
      _streamCache.removeWhere((key, _) => key.startsWith('${videoId}_'));
      _streamResolveGen.removeWhere((key, _) => key.startsWith('${videoId}_'));
      _inflightStreamResolves
          .removeWhere((key, _) => key.startsWith('${videoId}_'));
    }
    _musicService.invalidateStreamCache(videoId);
  }

  // ==================== Feeds, Search & Library ====================

  Future<YtmHomeFeedPage> getHomeFeedPage({
    YouTubeAccountSession? session,
    String? params,
    String? continuation,
    String? visitorData,
    String? hl,
    String? gl,
    bool forceRefresh = false,
  }) async {
    final activeSession = (session != null && session.isValid) ? session : null;
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final effectiveGl = _sessionRegionFallbackGl ?? locale.gl;
    final trimmedParams = params?.trim() ?? '';
    final trimmedCont = continuation?.trim() ?? '';
    final isCont = trimmedCont.isNotEmpty;
    final scope = activeSession != null ? 'auth_${activeSession.authUser}' : 'anon';
    final cacheKey = 'home_${scope}_${locale.hl}_${effectiveGl}_$trimmedParams';

    if (!isCont && !forceRefresh) {
      final cached = _getBoundedTtl(_homePageCache, cacheKey);
      if (cached != null) return cached;
    }

    await _ensureOnline();

    Future<YtmHomeFeedPage> loadWith(
      YouTubeAccountSession? s, {
      required String targetGl,
    }) =>
        _innerTubeService.getHomeFeedPage(
          session: s,
          params: isCont ? null : (trimmedParams.isEmpty ? null : trimmedParams),
          continuation: isCont ? trimmedCont : null,
          visitorData: visitorData,
          hl: locale.hl,
          gl: targetGl,
        );

    Future<YtmHomeFeedPage> fetchForGl(String targetGl) async {
      if (activeSession != null) {
        try {
          return await _runInnerTube(
            () => loadWith(activeSession, targetGl: targetGl),
          );
        } on YouTubeInnerTubeException catch (e) {
          if (e.isAuthExpired) rethrow;
          return loadWith(null, targetGl: targetGl);
        } catch (_) {
          return loadWith(null, targetGl: targetGl);
        }
      }
      return loadWith(null, targetGl: targetGl);
    }

    var page = await fetchForGl(effectiveGl);
    var resolvedCacheKey = cacheKey;

    if (!isCont &&
        page.shelves.isEmpty &&
        effectiveGl.toUpperCase() != 'US') {
      final usPage = await fetchForGl('US');
      if (usPage.shelves.isNotEmpty) {
        _sessionRegionFallbackGl = 'US';
        page = usPage;
        resolvedCacheKey = 'home_${scope}_${locale.hl}_US_$trimmedParams';
      }
    }

    if (!isCont && page.shelves.isNotEmpty) {
      _putBoundedTtl(
        _homePageCache,
        resolvedCacheKey,
        page,
        _homeRealtimeTtl,
        _maxHomePageCacheEntries,
      );
    }
    return page;
  }

  /// Fetches the **New** tab feed by combining `FEmusic_new_releases` and
  /// `FEmusic_charts` in parallel, deduplicating shelves by normalized title,
  /// and falling back to `gl: 'US'` (while preserving `hl`) when empty.
  Future<YtmHomeFeedPage> getNewFeedPage({
    YouTubeAccountSession? session,
    String? params,
    String? continuation,
    String? visitorData,
    String? hl,
    String? gl,
    bool forceRefresh = false,
  }) async {
    final activeSession = (session != null && session.isValid) ? session : null;
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final effectiveGl = _sessionRegionFallbackGl ?? locale.gl;
    final trimmedParams = params?.trim() ?? '';
    final trimmedCont = continuation?.trim() ?? '';
    final isCont = trimmedCont.isNotEmpty;
    final scope =
        activeSession != null ? 'auth_${activeSession.authUser}' : 'anon';
    final cacheKey = 'new_${scope}_${locale.hl}_${effectiveGl}_$trimmedParams';

    if (!isCont && !forceRefresh) {
      final cached = _getBoundedTtl(_homePageCache, cacheKey);
      if (cached != null) return cached;
    }

    await _ensureOnline();

    Future<YtmHomeFeedPage> runEndpoint(
      Future<YtmHomeFeedPage> Function(YouTubeAccountSession? s) loader,
    ) async {
      if (activeSession != null) {
        try {
          return await _runInnerTube(() => loader(activeSession));
        } on YouTubeInnerTubeException catch (e) {
          if (e.isAuthExpired) rethrow;
          return loader(null);
        } catch (_) {
          return loader(null);
        }
      }
      return loader(null);
    }

    if (isCont) {
      return runEndpoint(
        (s) => _innerTubeService.getNewReleasesPage(
          session: s,
          continuation: trimmedCont,
          visitorData: visitorData,
          hl: locale.hl,
          gl: effectiveGl,
        ),
      );
    }

    Future<YtmHomeFeedPage> fetchMergedForGl(String targetGl) async {
      Object? firstError;
      StackTrace? firstStack;
      final results = await Future.wait<YtmHomeFeedPage?>([
        runEndpoint(
          (s) => _innerTubeService.getNewReleasesPage(
            session: s,
            params: trimmedParams.isEmpty ? null : trimmedParams,
            hl: locale.hl,
            gl: targetGl,
          ),
        ).then<YtmHomeFeedPage?>((v) => v).catchError((Object e, StackTrace st) {
          if (e is YouTubeInnerTubeException && e.isAuthExpired) throw e;
          firstError ??= e;
          firstStack ??= st;
          return null;
        }),
        runEndpoint(
          (s) => _innerTubeService.getChartsPage(
            session: s,
            params: trimmedParams.isEmpty ? null : trimmedParams,
            hl: locale.hl,
            gl: targetGl,
          ),
        ).then<YtmHomeFeedPage?>((v) => v).catchError((Object e, StackTrace st) {
          if (e is YouTubeInnerTubeException && e.isAuthExpired) throw e;
          firstError ??= e;
          firstStack ??= st;
          return null;
        }),
      ]);

      final nonNullPages = results.whereType<YtmHomeFeedPage>().toList();
      if (nonNullPages.isEmpty && firstError != null) {
        Error.throwWithStackTrace(firstError!, firstStack!);
      }

      final mergedShelves = <YtmHomeShelf>[];
      final seenTitles = <String>{};
      final mergedChips = <YtmHomeChip>[];
      final seenChipParams = <String>{};
      String? cont;
      String? nextVisitor;
      DateTime fetchedAt = _nowFn();

      for (final p in nonNullPages) {
        cont ??= p.continuationToken;
        nextVisitor ??= p.visitorData;
        fetchedAt = p.fetchedAt;
        for (final chip in p.chips) {
          if (seenChipParams.add(chip.params)) {
            mergedChips.add(chip);
          }
        }
        for (final shelf in p.shelves) {
          final normTitle = shelf.title.trim().toLowerCase();
          if (seenTitles.add(normTitle)) {
            mergedShelves.add(shelf);
          }
        }
      }

      return YtmHomeFeedPage(
        chips: List<YtmHomeChip>.unmodifiable(mergedChips),
        shelves: List<YtmHomeShelf>.unmodifiable(mergedShelves),
        continuationToken: cont,
        visitorData: nextVisitor,
        fetchedAt: fetchedAt,
      );
    }

    var page = await fetchMergedForGl(effectiveGl);
    var resolvedCacheKey = cacheKey;

    if (page.shelves.isEmpty && effectiveGl.toUpperCase() != 'US') {
      final usPage = await fetchMergedForGl('US');
      if (usPage.shelves.isNotEmpty) {
        _sessionRegionFallbackGl = 'US';
        page = usPage;
        resolvedCacheKey = 'new_${scope}_${locale.hl}_US_$trimmedParams';
      }
    }

    if (page.shelves.isNotEmpty) {
      _putBoundedTtl(
        _homePageCache,
        resolvedCacheKey,
        page,
        _homeRealtimeTtl,
        _maxHomePageCacheEntries,
      );
    }
    return page;
  }

  /// Fetches live YouTube Music moods & genres plus initial mood shelves in
  /// parallel (capped at [initialBatchLimit] categories), or loads shelves for
  /// a specific mood [browseId]/[params].
  ///
  /// Works both signed-in (with anonymous fallback on non-auth errors) and
  /// anonymous, with `US` region fallback preserving `hl`.
  Future<YtmRadioFeedPage> getRadioMoodsAndShelves({
    YouTubeAccountSession? session,
    String? browseId,
    String? params,
    String? continuation,
    String? visitorData,
    String? hl,
    String? gl,
    int initialBatchLimit = 6,
    bool forceRefresh = false,
  }) async {
    final activeSession = (session != null && session.isValid) ? session : null;
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final effectiveGl = _sessionRegionFallbackGl ?? locale.gl;
    final trimmedBrowseId = browseId?.trim() ?? '';
    final trimmedParams = params?.trim() ?? '';
    final trimmedCont = continuation?.trim() ?? '';
    final isCont = trimmedCont.isNotEmpty;
    final scope =
        activeSession != null ? 'auth_${activeSession.authUser}' : 'anon';
    final cacheKey =
        'radio_${scope}_${locale.hl}_${effectiveGl}_${trimmedBrowseId}_$trimmedParams';

    if (!isCont && !forceRefresh) {
      final cached = _getBoundedTtl(_radioPageCache, cacheKey);
      if (cached != null) return cached;
    }

    await _ensureOnline();

    Future<T> runWithFallback<T>(
      Future<T> Function(YouTubeAccountSession? s) loader,
    ) async {
      if (activeSession != null) {
        try {
          return await _runInnerTube(() => loader(activeSession));
        } on YouTubeInnerTubeException catch (e) {
          if (e.isAuthExpired) rethrow;
          return loader(null);
        } catch (_) {
          return loader(null);
        }
      }
      return loader(null);
    }

    List<YtmHomeShelf> dedupeShelves(Iterable<YtmHomeShelf> incoming) {
      final seen = <String>{};
      final out = <YtmHomeShelf>[];
      for (final shelf in incoming) {
        final normTitle = shelf.title.trim().toLowerCase();
        if (seen.add(normTitle)) {
          out.add(shelf);
        }
      }
      return List<YtmHomeShelf>.unmodifiable(out);
    }

    if (trimmedBrowseId.isNotEmpty || isCont) {
      Future<YtmHomeFeedPage> fetchCategoryForGl(String targetGl) =>
          runWithFallback(
            (s) => _innerTubeService.getMoodCategoryShelves(
              browseId: trimmedBrowseId.isNotEmpty
                  ? trimmedBrowseId
                  : 'FEmusic_moods_and_genres',
              params: isCont || trimmedParams.isEmpty ? null : trimmedParams,
              continuation: isCont ? trimmedCont : null,
              visitorData: visitorData,
              session: s,
              hl: locale.hl,
              gl: targetGl,
            ),
          );

      var page = await fetchCategoryForGl(effectiveGl);
      var resolvedCacheKey = cacheKey;
      if (!isCont &&
          page.shelves.isEmpty &&
          effectiveGl.toUpperCase() != 'US') {
        final usPage = await fetchCategoryForGl('US');
        if (usPage.shelves.isNotEmpty) {
          _sessionRegionFallbackGl = 'US';
          page = usPage;
          resolvedCacheKey =
              'radio_${scope}_${locale.hl}_US_${trimmedBrowseId}_$trimmedParams';
        }
      }

      final radioPage = YtmRadioFeedPage(
        categories: const [],
        shelves: dedupeShelves(page.shelves),
        continuationToken: page.continuationToken,
        visitorData: page.visitorData,
        fetchedAt: page.fetchedAt,
      );
      if (!isCont && radioPage.shelves.isNotEmpty) {
        _putBoundedTtl(
          _radioPageCache,
          resolvedCacheKey,
          radioPage,
          _homeRealtimeTtl,
          _maxHomePageCacheEntries,
        );
      }
      return radioPage;
    }

    Future<YtmRadioFeedPage> fetchInitialForGl(String targetGl) async {
      final categories = await runWithFallback(
        (s) => _innerTubeService.getMoodsAndGenres(
          session: s,
          hl: locale.hl,
          gl: targetGl,
        ),
      );
      if (categories.isEmpty) {
        return YtmRadioFeedPage(
          categories: const [],
          shelves: const [],
          fetchedAt: _nowFn(),
        );
      }

      final batch = categories.take(initialBatchLimit.clamp(1, 12)).toList();
      final shelfPages = await Future.wait<YtmHomeFeedPage?>(
        batch.map(
          (cat) => runWithFallback(
            (s) => _innerTubeService.getMoodCategoryShelves(
              browseId: cat.browseId,
              params: cat.params,
              session: s,
              hl: locale.hl,
              gl: targetGl,
            ),
          ).then<YtmHomeFeedPage?>((v) => v).catchError((Object e) {
            if (e is YouTubeInnerTubeException && e.isAuthExpired) throw e;
            return null;
          }),
        ),
      );

      final allShelves = <YtmHomeShelf>[];
      DateTime fetchedAt = _nowFn();
      for (final p in shelfPages) {
        if (p == null) continue;
        fetchedAt = p.fetchedAt;
        allShelves.addAll(p.shelves);
      }

      return YtmRadioFeedPage(
        categories: List<YtmMoodCategory>.unmodifiable(categories),
        shelves: dedupeShelves(allShelves),
        fetchedAt: fetchedAt,
      );
    }

    var radioPage = await fetchInitialForGl(effectiveGl);
    var resolvedCacheKey = cacheKey;
    if (radioPage.categories.isEmpty &&
        radioPage.shelves.isEmpty &&
        effectiveGl.toUpperCase() != 'US') {
      final usPage = await fetchInitialForGl('US');
      if (usPage.categories.isNotEmpty || usPage.shelves.isNotEmpty) {
        _sessionRegionFallbackGl = 'US';
        radioPage = usPage;
        resolvedCacheKey = 'radio_${scope}_${locale.hl}_US__';
      }
    }

    if (radioPage.categories.isNotEmpty || radioPage.shelves.isNotEmpty) {
      _putBoundedTtl(
        _radioPageCache,
        resolvedCacheKey,
        radioPage,
        _homeRealtimeTtl,
        _maxHomePageCacheEntries,
      );
    }
    return radioPage;
  }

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
    String? hl,
    String? gl,
    bool forceRefresh = false,
  }) async {
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final effectiveGl = _sessionRegionFallbackGl ?? locale.gl;
    final key =
        'explore_feed_${session.visitorData}_${locale.hl}_$effectiveGl';
    if (!forceRefresh) {
      final cached = _getBoundedTtl(_songListCache, key);
      if (cached != null) return cached;
    }

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        var songs = await _runInnerTube(
          () => _innerTubeService.getExploreSongs(
            session,
            hl: locale.hl,
            gl: effectiveGl,
          ),
        );
        var resolvedKey = key;
        if (songs.isEmpty && effectiveGl.toUpperCase() != 'US') {
          final usSongs = await _runInnerTube(
            () => _innerTubeService.getExploreSongs(
              session,
              hl: locale.hl,
              gl: 'US',
            ),
          );
          if (usSongs.isNotEmpty) {
            _sessionRegionFallbackGl = 'US';
            songs = usSongs;
            resolvedKey =
                'explore_feed_${session.visitorData}_${locale.hl}_US';
          }
        }
        if (songs.isNotEmpty) {
          _putBoundedTtl(
            _songListCache,
            resolvedKey,
            songs,
            _feedTtl,
            _maxSongListCacheEntries,
          );
        }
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
      for (final playlist in playlists) {
        if (playlist.isEditable) {
          _editablePlaylistIds.add(
            YouTubeInnerTubeService.normalizeRawPlaylistId(playlist.id),
          );
          _editablePlaylistIds.add(
            YouTubeInnerTubeService.normalizeRawPlaylistId(playlist.browseId),
          );
        }
      }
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

  static String _normalizeVideoIdKey(String videoId) {
    final trimmed = videoId.trim();
    if (trimmed.startsWith('ytm://')) {
      return YouTubeMusicService.extractVideoId(trimmed) ?? trimmed;
    }
    if (trimmed.startsWith('ytm_')) {
      return trimmed.substring(4);
    }
    return trimmed;
  }

  /// Resolves a possibly swapped counterpart [videoId] (or `ytm_` / `ytm://`
  /// identifier) back to the original playlist item's raw `videoId`.
  String resolveOriginalVideoId(String playlistId, String videoId) {
    final vid = _normalizeVideoIdKey(videoId);
    return _counterpartsService.originalVideoIdFor(playlistId, vid) ?? vid;
  }

  /// Looks up a previously cached `playlistSetVideoId` for [videoId] inside
  /// [playlistId] (accepting both `VL...` and normalized raw playlist IDs, as
  /// well as swapped studio-audio counterpart IDs).
  String? getSetVideoId(String playlistId, String videoId) {
    final rawPl = playlistId.trim();
    final normPl = YouTubeInnerTubeService.normalizeRawPlaylistId(rawPl);
    final vid = _normalizeVideoIdKey(videoId);
    final direct =
        _playlistSetVideoIds[normPl]?[vid] ?? _playlistSetVideoIds[rawPl]?[vid];
    if (direct != null) return direct;
    final originalVid =
        _counterpartsService.originalVideoIdFor(playlistId, vid);
    if (originalVid == null || originalVid == vid) return null;
    return _playlistSetVideoIds[normPl]?[originalVid] ??
        _playlistSetVideoIds[rawPl]?[originalVid];
  }

  bool _isPersonalPlaylist(
    String browseId, {
    required bool hasValidSession,
    bool? isPersonalPlaylist,
    bool isEditable = false,
    bool hasSetVideoIds = false,
  }) {
    if (isPersonalPlaylist != null) return isPersonalPlaylist;
    if (isEditable) return true;
    final norm = YouTubeInnerTubeService.normalizeRawPlaylistId(browseId);
    if (norm == 'LM' || norm == 'VLLM') return true;
    if (_editablePlaylistIds.contains(norm)) return true;
    if (hasValidSession && hasSetVideoIds) return true;
    return false;
  }

  Future<List<Song>> _maybeResolveCounterparts({
    required String playlistId,
    required List<Song> tracks,
    required Set<String> musicVideoIds,
    required Map<String, String> setVideoIds,
    required bool preferStudioAudio,
    required bool isPersonal,
    required Set<String> locallyDownloadedVideoIds,
    bool? allowInTest,
  }) async {
    if (!preferStudioAudio || !isPersonal || musicVideoIds.isEmpty) {
      return tracks;
    }
    final effectiveAllow = allowInTest ??
        (!Platform.environment.containsKey('FLUTTER_TEST') ||
            _hasInjectedCounterparts ||
            _innerTubeService.hasInjectedClient);
    if (!effectiveAllow) return tracks;

    final resolved = await _counterpartsService.resolvePlaylistCounterparts(
      playlistId: playlistId,
      tracks: tracks,
      musicVideoIds: musicVideoIds,
      locallyDownloadedVideoIds: locallyDownloadedVideoIds,
      searchSongs: (query) => _innerTubeService.searchPublicSongs(
        query,
        limit: 8,
        allowBroadFallback: false,
      ),
      enabled: true,
    );

    if (setVideoIds.isNotEmpty) {
      final counterpartSetIds = <String, String>{};
      for (final song in resolved) {
        final cid = _normalizeVideoIdKey(song.id);
        final orig =
            _counterpartsService.originalVideoIdForPlaylistOnly(playlistId, cid);
        if (orig != null) {
          final setId = setVideoIds[orig] ?? getSetVideoId(playlistId, orig);
          if (setId != null && setId.isNotEmpty) {
            counterpartSetIds[cid] = setId;
          }
        }
      }
      _recordPlaylistSetVideoIds(playlistId, counterpartSetIds);
    }

    return resolved;
  }

  void _recordPlaylistSetVideoIds(
    String playlistId,
    Map<String, String> setVideoIds,
  ) {
    if (setVideoIds.isEmpty) return;
    final rawPl = playlistId.trim();
    final normPl = YouTubeInnerTubeService.normalizeRawPlaylistId(rawPl);
    final normMap = _playlistSetVideoIds.putIfAbsent(normPl, () => {});
    normMap.addAll(setVideoIds);
    if (rawPl.isNotEmpty && rawPl != normPl) {
      final rawMap = _playlistSetVideoIds.putIfAbsent(rawPl, () => {});
      rawMap.addAll(setVideoIds);
    }
  }

  void _putPlaylistStampEntry(
    String key,
    _PlaylistStampCacheEntry entry,
  ) {
    _playlistStampCache.remove(key);
    _playlistStampCache[key] = entry;
    while (_playlistStampCache.length > _maxSongListCacheEntries) {
      _playlistStampCache.remove(_playlistStampCache.keys.first);
    }
  }

  void _invalidatePlaylistCache(String playlistId) {
    final rawPl = playlistId.trim();
    final normPl = YouTubeInnerTubeService.normalizeRawPlaylistId(rawPl);
    final vlPl = 'VL$normPl';
    _playlistsCache.clear();
    _editablePlaylistIds.remove(normPl);
    _editablePlaylistIds.remove(rawPl);
    _editablePlaylistIds.remove(vlPl);
    _playlistSetVideoIds.remove(normPl);
    _playlistSetVideoIds.remove(rawPl);
    _playlistSetVideoIds.remove(vlPl);
    _playlistStampCache.removeWhere(
      (key, _) =>
          key == normPl ||
          key == rawPl ||
          key == vlPl ||
          key.endsWith('_$normPl') ||
          key.endsWith('_$vlPl') ||
          (rawPl.isNotEmpty && key.endsWith('_$rawPl')),
    );
    _songListCache.removeWhere(
      (key, _) =>
          key.startsWith('playlist_tracks_') &&
          (key.endsWith('_$normPl') ||
              key.endsWith('_$vlPl') ||
              (rawPl.isNotEmpty && key.endsWith('_$rawPl'))),
    );
  }

  Future<List<Song>> getPlaylistTracks(
    YouTubeAccountSession session,
    String browseId, {
    String? playlistTitle,
    bool forceRefresh = false,
    bool preferStudioAudio = false,
    Set<String> locallyDownloadedVideoIds = const {},
    bool? isPersonalPlaylist,
    bool isEditable = false,
    bool? allowCounterpartsInTest,
  }) async {
    final normalizedId = YouTubeInnerTubeService.normalizeRawPlaylistId(browseId);
    final key = preferStudioAudio
        ? 'playlist_tracks_studio_$browseId'
        : 'playlist_tracks_$browseId';
    final stampKey = 'auth_$normalizedId';

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        final rawCached = _playlistStampCache[stampKey];
        final cachedStampEntry =
            (rawCached != null && rawCached.isComplete) ? rawCached : null;
        final result = await _runInnerTube(
          () => _innerTubeService.fetchPlaylistTracksWithStamp(
            session,
            browseId,
            playlistTitle: playlistTitle,
            cachedStamp: cachedStampEntry?.stamp,
            cachedTracks: cachedStampEntry?.tracks,
            cachedSetVideoIds: cachedStampEntry?.setVideoIds,
            cachedMusicVideoIds: cachedStampEntry?.musicVideoIds,
            cachedIsComplete: cachedStampEntry?.isComplete ?? false,
          ),
        );
        _recordPlaylistSetVideoIds(browseId, result.setVideoIds);
        if (result.isComplete && result.tracks.isNotEmpty) {
          _putPlaylistStampEntry(
            stampKey,
            _PlaylistStampCacheEntry(
              stamp: result.stamp,
              tracks: result.tracks,
              setVideoIds: result.setVideoIds,
              musicVideoIds: result.musicVideoIds,
              isComplete: result.isComplete,
            ),
          );
        }
        final isPersonal = _isPersonalPlaylist(
          browseId,
          hasValidSession: session.isValid,
          isPersonalPlaylist: isPersonalPlaylist,
          isEditable: isEditable,
          hasSetVideoIds: result.setVideoIds.isNotEmpty,
        );
        final resolvedTracks = await _maybeResolveCounterparts(
          playlistId: browseId,
          tracks: result.tracks,
          musicVideoIds: result.musicVideoIds,
          setVideoIds: result.setVideoIds,
          preferStudioAudio: preferStudioAudio,
          isPersonal: isPersonal,
          locallyDownloadedVideoIds: locallyDownloadedVideoIds,
          allowInTest: allowCounterpartsInTest,
        );
        if (resolvedTracks.isNotEmpty) {
          _putBoundedTtl(
            _songListCache,
            key,
            resolvedTracks,
            _feedTtl,
            _maxSongListCacheEntries,
          );
        }
        return resolvedTracks;
      },
      forceRefresh: forceRefresh,
    );
  }

  Future<List<Song>> getPublicOrAuthPlaylistTracks({
    YouTubeAccountSession? session,
    required String browseId,
    String? playlistTitle,
    String? fallbackArtworkUrl,
    String? hl,
    String? gl,
    bool forceRefresh = false,
    bool preferStudioAudio = false,
    Set<String> locallyDownloadedVideoIds = const {},
    bool? isPersonalPlaylist,
    bool isEditable = false,
    bool? allowCounterpartsInTest,
  }) async {
    final activeSession = (session != null && session.isValid) ? session : null;
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final scope = activeSession != null ? 'auth' : 'anon';
    final normalizedId = YouTubeInnerTubeService.normalizeRawPlaylistId(browseId);
    final studioTag = preferStudioAudio ? '_studio' : '';
    final key =
        'playlist_tracks_$scope${studioTag}_${locale.hl}_${locale.gl}_$browseId';
    final authStampKey = 'auth_${locale.hl}_${locale.gl}_$normalizedId';
    final anonStampKey = 'anon_${locale.hl}_${locale.gl}_$normalizedId';

    return _coalesceSongList(
      key,
      () async {
        await _ensureOnline();
        List<Song> songs = const [];
        String? resolvedStamp;
        Map<String, String> resolvedSetVideoIds = const {};
        Set<String> resolvedMusicVideoIds = const {};
        var resolvedIsComplete = false;
        var usedStampKey = anonStampKey;

        if (activeSession != null) {
          try {
            final rawCached =
                forceRefresh ? null : _playlistStampCache[authStampKey];
            final cached =
                (rawCached != null && rawCached.isComplete) ? rawCached : null;
            final result = await _runInnerTube(
              () => _innerTubeService.fetchPlaylistTracksWithStamp(
                activeSession,
                browseId,
                playlistTitle: playlistTitle,
                fallbackArtworkUrl: fallbackArtworkUrl,
                cachedStamp: forceRefresh ? null : cached?.stamp,
                cachedTracks: forceRefresh ? null : cached?.tracks,
                cachedSetVideoIds: forceRefresh ? null : cached?.setVideoIds,
                cachedMusicVideoIds:
                    forceRefresh ? null : cached?.musicVideoIds,
                cachedIsComplete: !forceRefresh && (cached?.isComplete ?? false),
                hl: locale.hl,
                gl: locale.gl,
              ),
            );
            songs = result.tracks;
            resolvedStamp = result.stamp;
            resolvedSetVideoIds = result.setVideoIds;
            resolvedMusicVideoIds = result.musicVideoIds;
            resolvedIsComplete = result.isComplete;
            usedStampKey = authStampKey;
          } on YouTubeInnerTubeException catch (e) {
            if (e.isAuthExpired) rethrow;
            // Fallback to public browse for community/chart playlists/albums.
          } catch (_) {
            // Fallback to public browse for community/chart playlists/albums.
          }
        }
        if (songs.isEmpty) {
          final rawCached =
              forceRefresh ? null : _playlistStampCache[anonStampKey];
          final cached =
              (rawCached != null && rawCached.isComplete) ? rawCached : null;
          final result = await _innerTubeService.fetchPlaylistTracksWithStamp(
            null,
            browseId,
            playlistTitle: playlistTitle,
            fallbackArtworkUrl: fallbackArtworkUrl,
            cachedStamp: forceRefresh ? null : cached?.stamp,
            cachedTracks: forceRefresh ? null : cached?.tracks,
            cachedSetVideoIds: forceRefresh ? null : cached?.setVideoIds,
            cachedMusicVideoIds: forceRefresh ? null : cached?.musicVideoIds,
            cachedIsComplete: !forceRefresh && (cached?.isComplete ?? false),
            hl: locale.hl,
            gl: locale.gl,
            maxPages: 50,
          );
          songs = result.tracks;
          resolvedStamp = result.stamp;
          resolvedSetVideoIds = result.setVideoIds;
          resolvedMusicVideoIds = result.musicVideoIds;
          resolvedIsComplete = result.isComplete;
          usedStampKey = anonStampKey;
        }
        _recordPlaylistSetVideoIds(browseId, resolvedSetVideoIds);
        if (resolvedIsComplete && songs.isNotEmpty) {
          _putPlaylistStampEntry(
            usedStampKey,
            _PlaylistStampCacheEntry(
              stamp: resolvedStamp,
              tracks: songs,
              setVideoIds: resolvedSetVideoIds,
              musicVideoIds: resolvedMusicVideoIds,
              isComplete: resolvedIsComplete,
            ),
          );
        }
        final isPersonal = _isPersonalPlaylist(
          browseId,
          hasValidSession: activeSession != null,
          isPersonalPlaylist: isPersonalPlaylist,
          isEditable: isEditable,
          hasSetVideoIds: resolvedSetVideoIds.isNotEmpty,
        );
        final resolvedTracks = await _maybeResolveCounterparts(
          playlistId: browseId,
          tracks: songs,
          musicVideoIds: resolvedMusicVideoIds,
          setVideoIds: resolvedSetVideoIds,
          preferStudioAudio: preferStudioAudio,
          isPersonal: isPersonal,
          locallyDownloadedVideoIds: locallyDownloadedVideoIds,
          allowInTest: allowCounterpartsInTest,
        );
        if (resolvedTracks.isNotEmpty) {
          _putBoundedTtl(
            _songListCache,
            key,
            resolvedTracks,
            _feedTtl,
            _maxSongListCacheEntries,
          );
        }
        return resolvedTracks;
      },
      forceRefresh: forceRefresh,
    );
  }

  // ==================== Two-Way Sync, History, Channels & Queue ====================

  Future<YouTubeAccountSession> _requireValidSession(
    YouTubeAccountSession? session,
  ) async {
    final active = await _resolveActiveSession(session);
    if (active == null || !active.isValid) {
      throw const YouTubeInnerTubeException(
        'YouTube Music sign-in is required for this action.',
        isAuthExpired: true,
      );
    }
    return active;
  }

  Future<void> setLikeStatus(
    String videoId,
    YtmLikeStatus status, {
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    await _ensureOnline();
    await _runInnerTube(
      () => _innerTubeService.setLikeStatus(active, videoId, status),
    );
    _songListCache.remove('user_liked_songs');
    _invalidatePlaylistCache('LM');
  }

  Future<String> createPlaylist(
    String title, {
    String description = '',
    String privacyStatus = 'PRIVATE',
    List<String> videoIds = const [],
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    await _ensureOnline();
    final playlistId = await _runInnerTube(
      () => _innerTubeService.createPlaylist(
        active,
        title,
        description: description,
        privacyStatus: privacyStatus,
        videoIds: videoIds,
      ),
    );
    _playlistsCache.clear();
    return playlistId;
  }

  Future<void> deletePlaylist(
    String playlistId, {
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    await _ensureOnline();
    await _runInnerTube(
      () => _innerTubeService.deletePlaylist(active, playlistId),
    );
    _invalidatePlaylistCache(playlistId);
  }

  Future<void> addTracksToPlaylist(
    String playlistId,
    List<String> videoIds, {
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    await _ensureOnline();
    await _runInnerTube(
      () => _innerTubeService.addTracksToPlaylist(active, playlistId, videoIds),
    );
    _invalidatePlaylistCache(playlistId);
  }

  Future<void> removeTrackFromPlaylist(
    String playlistId,
    String videoId, {
    String? setVideoId,
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    final originalVideoId = resolveOriginalVideoId(playlistId, videoId);
    final resolvedSetVideoId =
        (setVideoId != null && setVideoId.trim().isNotEmpty)
            ? (getSetVideoId(playlistId, setVideoId) ?? setVideoId.trim())
            : (getSetVideoId(playlistId, videoId) ??
                getSetVideoId(playlistId, originalVideoId));
    if (resolvedSetVideoId == null || resolvedSetVideoId.isEmpty) {
      throw YouTubeInnerTubeException(
        'Missing setVideoId for track $videoId in playlist $playlistId.',
      );
    }
    await _ensureOnline();
    await _runInnerTube(
      () => _innerTubeService.removeTrackFromPlaylist(
        active,
        playlistId,
        originalVideoId,
        resolvedSetVideoId,
      ),
    );
    _invalidatePlaylistCache(playlistId);
  }

  Future<void> moveTrackInPlaylist(
    String playlistId,
    String setVideoId,
    String? movedBeforeSetVideoId, {
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    final resolvedSetVideoId =
        getSetVideoId(playlistId, setVideoId) ?? setVideoId.trim();
    final resolvedBeforeSetVideoId =
        (movedBeforeSetVideoId != null && movedBeforeSetVideoId.trim().isNotEmpty)
            ? (getSetVideoId(playlistId, movedBeforeSetVideoId) ??
                movedBeforeSetVideoId.trim())
            : movedBeforeSetVideoId;
    await _ensureOnline();
    await _runInnerTube(
      () => _innerTubeService.moveTrackInPlaylist(
        active,
        playlistId,
        resolvedSetVideoId,
        resolvedBeforeSetVideoId,
      ),
    );
    _invalidatePlaylistCache(playlistId);
  }

  Future<List<YtmHistorySection>> getHistory({
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    await _ensureOnline();
    return _runInnerTube(() => _innerTubeService.getHistory(active));
  }

  Future<List<YtmAccountChannel>> getAccountChannels({
    YouTubeAccountSession? session,
  }) async {
    final active = await _requireValidSession(session);
    await _ensureOnline();
    return _runInnerTube(() => _innerTubeService.getAccountChannels(active));
  }

  /// Fetches the user's cross-device YouTube Music server queue (`POST next`).
  ///
  /// Strictly fail-safe (returns `null` on errors) and skips live network calls
  /// under `FLUTTER_TEST` unless an injected mock `http.Client` or
  /// `allowInTest: true` is provided.
  Future<YtmServerQueue?> getServerQueue({
    YouTubeAccountSession? session,
    bool? allowInTest,
  }) async {
    final effectiveAllow = allowInTest ??
        (!Platform.environment.containsKey('FLUTTER_TEST') ||
            _innerTubeService.hasInjectedClient);
    if (!effectiveAllow) return null;

    try {
      final active = await _resolveActiveSession(session);
      if (active == null || !active.isValid) return null;
      await _ensureOnline();
      return await _runInnerTube(
        () => _innerTubeService.getServerQueue(active),
      );
    } catch (_) {
      return null;
    }
  }

  /// Fetches signed-in `playbackTracking` URLs from `/youtubei/v1/player`
  /// (`WEB_REMIX`) for watch history and watchtime reporting.
  ///
  /// Strictly fail-safe and skips live network calls under `FLUTTER_TEST`
  /// unless an injected mock `http.Client` or `allowInTest: true` is provided.
  Future<YouTubePlaybackTracking?> fetchPlaybackTracking(
    String videoId, {
    int? signatureTimestamp,
    YouTubeAccountSession? session,
    bool? allowInTest,
  }) async {
    final effectiveAllow = allowInTest ??
        (!Platform.environment.containsKey('FLUTTER_TEST') ||
            _innerTubeService.hasInjectedClient);
    if (!effectiveAllow) return null;

    try {
      final active = await _resolveActiveSession(session);
      if (active == null || !active.isValid) return null;
      await _ensureOnline();
      final json = await _runInnerTube(
        () => _innerTubeService.fetchPlayerResponse(
          active,
          videoId,
          signatureTimestamp: signatureTimestamp,
        ),
      );
      return YouTubePlaybackTracking.fromPlayerResponse(json);
    } catch (_) {
      return null;
    }
  }

  Future<List<Song>> searchTracks(
    String query, {
    int limit = 20,
    bool forceRefresh = false,
    String? hl,
    String? gl,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final key = 'search_${trimmed.toLowerCase()}_${locale.hl}_${locale.gl}_$limit';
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
            hl: locale.hl,
            gl: locale.gl,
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

  /// Performs a primary unified YouTube Music search returning Top Result,
  /// Songs, Artists, Albums, and Playlists with short TTL caching.
  Future<YtmSearchResult> searchYouTubeMusic(
    String query, {
    YouTubeAccountSession? session,
    String? filter,
    String? hl,
    String? gl,
    int limit = 25,
    bool forceRefresh = false,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const YtmSearchResult();

    final activeSession = (session != null && session.isValid)
        ? _preferFresherCookies(session, _activeSession)
        : null;
    final locale = YouTubeMusicService.resolveLocale(
      hlOverride: hl,
      glOverride: gl,
    );
    final normalizedFilter = (filter ?? 'all').trim().toLowerCase();
    final scope = activeSession != null ? 'auth' : 'anon';
    final key =
        'unified_${scope}_${normalizedFilter}_${locale.hl}_${locale.gl}_${trimmed.toLowerCase()}_$limit';

    if (!forceRefresh) {
      final cached = _getBoundedTtl(_searchResultCache, key);
      if (cached != null) return cached;
    }

    await _ensureOnline();

    YtmSearchResult result;
    try {
      result = await _innerTubeService.searchUnified(
        trimmed,
        session: activeSession,
        filter: normalizedFilter,
        hl: locale.hl,
        gl: locale.gl,
        limit: limit,
      );
    } on YouTubeInnerTubeException catch (e) {
      if (e.isAuthExpired) {
        await _handleAuthExpired(e);
        result = await _innerTubeService.searchUnified(
          trimmed,
          session: null,
          filter: normalizedFilter,
          hl: locale.hl,
          gl: locale.gl,
          limit: limit,
        );
      } else {
        result = const YtmSearchResult();
      }
    } catch (_) {
      result = const YtmSearchResult();
    }

    if (result.isEmpty &&
        (normalizedFilter == 'all' || normalizedFilter == 'songs')) {
      final fallbackSongs = await searchTracks(
        trimmed,
        limit: limit,
        forceRefresh: forceRefresh,
        hl: locale.hl,
        gl: locale.gl,
      );
      if (fallbackSongs.isNotEmpty) {
        result = YtmSearchResult(songs: fallbackSongs);
      }
    }

    if (result.isNotEmpty) {
      _putBoundedTtl(
        _searchResultCache,
        key,
        result,
        _feedTtl,
        _maxSongListCacheEntries,
      );
    }
    return result;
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

  Future<bool> upgradeExistingOfflineArtwork(
    Song song, {
    YouTubeAccountSession? session,
  }) async {
    final activeSession = await _resolveActiveSession(session);
    return _musicService.upgradeExistingOfflineArtwork(
      song,
      session: activeSession,
    );
  }

  void invalidateUserCache() {
    _resetPremiumCache();
    _playlistsCache.clear();
    _homePageCache.clear();
    _radioPageCache.clear();
    _playlistSetVideoIds.clear();
    _playlistStampCache.clear();
    _editablePlaylistIds.clear();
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
