import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/l10n/app_strings.dart';
import '../core/services/youtube/youtube_auth_service.dart';
import '../core/services/youtube/youtube_backend.dart';
import '../core/services/youtube/youtube_innertube_service.dart';
import '../core/services/youtube/youtube_music_service.dart';
import '../models/song.dart';
import 'database_provider.dart';
import 'discovery_provider.dart';
import 'player_provider.dart';
import 'settings_provider.dart';
import 'spotify_transfer_provider.dart';

final youtubeMusicServiceProvider = Provider<YouTubeMusicService>((ref) {
  return YouTubeMusicService.instance;
});

final youtubeAuthServiceProvider = Provider<YouTubeAuthService>((ref) {
  return YouTubeAuthService();
});

final youtubeInnerTubeServiceProvider = Provider<YouTubeInnerTubeService>((ref) {
  final service = YouTubeInnerTubeService();
  ref.onDispose(service.close);
  return service;
});

final youtubeBackendProvider = Provider<YouTubeBackend>((ref) {
  return YouTubeBackend.instance;
});

class YtmAuthExpiredNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setExpired(bool expired) {
    state = expired;
  }

  void clear() {
    state = false;
  }
}

final ytmAuthExpiredProvider =
    NotifierProvider<YtmAuthExpiredNotifier, bool>(
  YtmAuthExpiredNotifier.new,
);

class YtmSearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String q) => state = q;
}

final ytmSearchQueryProvider =
    NotifierProvider<YtmSearchQueryNotifier, String>(
  YtmSearchQueryNotifier.new,
);

class YtmCategoryNotifier extends Notifier<String> {
  @override
  String build() => 'Top Hits';

  void setCategory(String category) => state = category;
}

final ytmCategoryProvider =
    NotifierProvider<YtmCategoryNotifier, String>(
  YtmCategoryNotifier.new,
);

typedef YouTubeAuthNotifier = YtmAccountNotifier;

class YtmAccountNotifier extends AsyncNotifier<YouTubeAccountSession?> {
  static const Duration resumeRotateThrottle = Duration(minutes: 10);

  StreamSubscription<YouTubeInnerTubeException>? _authExpiredSub;
  StreamSubscription<YouTubeAccountSession>? _sessionUpdatedSub;
  DateTime? _lastCookieRotationAt;

  @override
  Future<YouTubeAccountSession?> build() async {
    final backend = ref.read(youtubeBackendProvider);
    _authExpiredSub?.cancel();
    _authExpiredSub = backend.authExpiredStream.listen((_) {
      if (!ref.mounted) return;
      unawaited(markSessionExpired(clearBackendSession: false));
    });
    _sessionUpdatedSub?.cancel();
    _sessionUpdatedSub = backend.sessionUpdatedStream.listen((updated) {
      if (!ref.mounted) return;
      if (state.asData?.value != null) {
        state = AsyncData(updated);
      }
    });
    ref.onDispose(() {
      _authExpiredSub?.cancel();
      _authExpiredSub = null;
      _sessionUpdatedSub?.cancel();
      _sessionUpdatedSub = null;
    });
    final session = await backend.loadSession();
    if (session != null &&
        session.isValid &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      unawaited(_startupRefreshAndRevalidate(backend, session));
    }
    return session;
  }

  /// Serializes startup cookie rotation BEFORE session revalidation so stale
  /// `__Secure-1PSIDTS` tokens are refreshed before hitting `account_menu`.
  Future<void> _startupRefreshAndRevalidate(
    YouTubeBackend backend,
    YouTubeAccountSession session,
  ) async {
    var latest = session;
    await rotateCookiesIfDue(sessionOverride: session);
    if (!ref.mounted) return;
    latest = state.asData?.value ?? await backend.currentSession() ?? session;
    if (!latest.isValid || !ref.mounted) return;
    await _revalidateSession(backend, latest);
  }

  /// Best-effort background cookie rotation throttled to [minInterval]
  /// (defaults to 10 minutes for app-resume triggers).
  ///
  /// Never signs out on transient errors or background `RotateCookies` 401;
  /// only real `music.youtube.com` InnerTube calls (after silent recovery
  /// fails) may mark a session expired.
  ///
  /// Automatically skipped in `FLUTTER_TEST` unless [allowInTest] is true.
  Future<void> rotateCookiesIfDue({
    YouTubeAccountSession? sessionOverride,
    Duration minInterval = resumeRotateThrottle,
    DateTime? now,
    bool allowInTest = false,
  }) async {
    if (!allowInTest && Platform.environment.containsKey('FLUTTER_TEST')) {
      return;
    }
    final current = sessionOverride ?? state.asData?.value;
    if (current == null || !current.isValid) return;

    final effectiveNow = now ?? DateTime.now();
    if (_lastCookieRotationAt != null &&
        effectiveNow.difference(_lastCookieRotationAt!) < minInterval) {
      return;
    }
    _lastCookieRotationAt = effectiveNow;

    try {
      final rotated = await ref.read(youtubeBackendProvider).rotateCookies(
            session: current,
            allowLogoutOn401: false,
          );
      if (rotated != null &&
          ref.mounted &&
          state.asData?.value != null &&
          rotated.cookie != current.cookie) {
        state = AsyncData(rotated);
      }
    } catch (_) {
      // Transient offline / timeout / RotateCookies 401 does not revoke
      // stored credentials.
    }
  }

  @visibleForTesting
  Future<void> revalidateSessionForTest() async {
    final current = state.asData?.value;
    if (current == null || !current.isValid) return;
    await _revalidateSession(ref.read(youtubeBackendProvider), current);
  }

  Future<void> _revalidateSession(
    YouTubeBackend backend,
    YouTubeAccountSession session,
  ) async {
    try {
      final profile = await backend.getAccountInfo(session);
      if (profile != null && ref.mounted) {
        final current = state.asData?.value ?? session;
        if (!current.isValid) return;
        final nextName = profile.name.trim().isNotEmpty
            ? profile.name.trim()
            : current.accountName;
        final nextHandle = (profile.handle?.trim().isNotEmpty ?? false)
            ? profile.handle!.trim()
            : current.accountHandle;
        final nextAvatar = (profile.avatarUrl?.trim().isNotEmpty ?? false)
            ? profile.avatarUrl!.trim()
            : current.avatarUrl;
        if (nextName != current.accountName ||
            nextHandle != current.accountHandle ||
            nextAvatar != current.avatarUrl) {
          final updated = current.copyWith(
            accountName: nextName,
            accountHandle: nextHandle,
            avatarUrl: nextAvatar,
          );
          await backend.saveSession(updated);
          if (ref.mounted && state.asData?.value != null) {
            state = AsyncData(updated);
          }
        }
      }
    } on YouTubeInnerTubeException catch (e) {
      if (e.isAuthExpired && ref.mounted) {
        await markSessionExpired();
      }
    } catch (_) {
      // Transient offline / timeout does not revoke stored credentials.
    }
  }

  Future<void> markSessionExpired({bool clearBackendSession = true}) async {
    _lastCookieRotationAt = null;
    final backend = ref.read(youtubeBackendProvider);
    await ref
        .read(audioPlayerServiceProvider)
        .stopAndStripYouTubeTracksOnSignOut();
    if (clearBackendSession) {
      await backend.signOut();
    } else {
      await backend.clearSessionArtifacts();
    }
    if (!ref.mounted) return;
    ref.read(ytmAuthExpiredProvider.notifier).setExpired(true);
    state = const AsyncData(null);
    _invalidateAccountData();
  }

  Future<YouTubeAccountSession?> signInWithWebView() async {
    _lastCookieRotationAt = null;
    final backend = ref.read(youtubeBackendProvider);
    final session = await backend.signInWithWebView();
    if (session == null) return null;

    if (ref.mounted) {
      ref.read(ytmAuthExpiredProvider.notifier).clear();
    }
    final enriched = await _enrichAccountProfile(backend, session);
    if (enriched == null) return null;
    await backend.saveSession(enriched);
    if (!ref.mounted) return enriched;
    state = AsyncData(enriched);
    _invalidateAccountData();
    return enriched;
  }

  Future<YouTubeAccountSession> signInWithCookie(
    String rawCookie, {
    String visitorData = '',
    String dataSyncId = '',
    String? pageId,
    String authUser = '0',
  }) async {
    _lastCookieRotationAt = null;
    final backend = ref.read(youtubeBackendProvider);
    final session = await backend.signInWithCookie(
      rawCookie,
      visitorData: visitorData,
      dataSyncId: dataSyncId,
      pageId: pageId,
      authUser: authUser,
    );

    if (ref.mounted) {
      ref.read(ytmAuthExpiredProvider.notifier).clear();
    }
    final enriched = await _enrichAccountProfile(backend, session);
    if (enriched == null) {
      throw const YouTubeInnerTubeException(
        'YouTube Music session expired or unauthorized.',
        statusCode: 401,
        isAuthExpired: true,
      );
    }
    await backend.saveSession(enriched);
    if (!ref.mounted) return enriched;
    state = AsyncData(enriched);
    _invalidateAccountData();
    return enriched;
  }

  Future<void> refreshProfile() async {
    final current = state.asData?.value;
    if (current == null || !current.isValid) return;

    final backend = ref.read(youtubeBackendProvider);
    backend.invalidateUserCache();
    final enriched = await _enrichAccountProfile(backend, current);
    if (enriched == null) return;
    await backend.saveSession(enriched);
    if (!ref.mounted) return;
    state = AsyncData(enriched);
  }

  Future<void> signOut() async {
    _lastCookieRotationAt = null;
    await ref.read(audioPlayerServiceProvider).stopAndStripYouTubeTracksOnSignOut();
    await ref.read(youtubeBackendProvider).signOut();
    if (!ref.mounted) return;
    ref.read(ytmAuthExpiredProvider.notifier).clear();
    state = const AsyncData(null);
    _invalidateAccountData();
  }

  /// Switches the active YouTube Music Personal or Brand Channel.
  ///
  /// Verifies the candidate channel via [YouTubeBackend.switchChannel] (which
  /// rolls back cleanly without bumping `sessionEpoch` on failure). On success,
  /// updates account state and invalidates all user YTM providers.
  Future<YouTubeAccountSession> switchChannel(
    YtmAccountChannel channel,
  ) async {
    final current = state.asData?.value;
    if (current == null || !current.isValid) {
      throw const YouTubeInnerTubeException(
        'Cannot switch YouTube Music channel while signed out.',
        isAuthExpired: true,
      );
    }
    final backend = ref.read(youtubeBackendProvider);
    final updated = await backend.switchChannel(channel, session: current);
    if (!ref.mounted) return updated;
    state = AsyncData(updated);
    _invalidateAccountData();
    return updated;
  }

  Future<YouTubeAccountSession?> _enrichAccountProfile(
    YouTubeBackend backend,
    YouTubeAccountSession session,
  ) async {
    try {
      final profile = await backend.getAccountInfo(session);
      if (profile != null) {
        return session.copyWith(
          accountName: profile.name,
          accountHandle: profile.handle,
          avatarUrl: profile.avatarUrl,
        );
      }
    } on YouTubeInnerTubeException catch (e) {
      if (e.isAuthExpired) {
        await markSessionExpired();
        return null;
      }
    } catch (_) {
      // Best-effort profile lookup; keep authenticated cookie session intact.
    }
    return session;
  }

  void _invalidateAccountData() {
    ref.read(youtubeBackendProvider).invalidateUserCache();
    ref.invalidate(ytmLikedSongsProvider);
    ref.invalidate(ytmLikedStatusProvider);
    ref.invalidate(ytmUserPlaylistsProvider);
    ref.invalidate(ytmPlaylistTracksProvider);
    ref.invalidate(ytmPersonalizedHomeProvider);
    ref.invalidate(ytmTracksProvider);
    ref.invalidate(ytmHomeFeedProvider);
    ref.invalidate(ytmNewFeedProvider);
    ref.invalidate(ytmRadioFeedProvider);
    ref.invalidate(ytmNewReleasesProvider);
    ref.invalidate(ytmMusicVideosProvider);
    ref.invalidate(ytmHistoryProvider);
    ref.invalidate(ytmAccountChannelsProvider);
  }
}

final ytmAccountProvider =
    AsyncNotifierProvider<YtmAccountNotifier, YouTubeAccountSession?>(
  YtmAccountNotifier.new,
);

final ytmLikedSongsProvider = FutureProvider<List<Song>>((ref) async {
  final session = ref.watch(ytmAccountProvider).asData?.value;
  if (session == null || !session.isValid) return const [];
  return ref.watch(youtubeBackendProvider).getLikedSongs(session);
});

final ytmUserPlaylistsProvider =
    FutureProvider<List<YtmPlaylistInfo>>((ref) async {
  final session = ref.watch(ytmAccountProvider).asData?.value;
  if (session == null || !session.isValid) return const [];
  return ref.watch(youtubeBackendProvider).getUserPlaylists(session);
});

final ytmHistoryProvider =
    FutureProvider.autoDispose<List<YtmHistorySection>>((ref) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return const [];
  final session = ref.watch(ytmAccountProvider).asData?.value;
  if (session == null || !session.isValid) return const [];
  return ref.watch(youtubeBackendProvider).getHistory(session: session);
});

final ytmAccountChannelsProvider =
    FutureProvider.autoDispose<List<YtmAccountChannel>>((ref) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return const [];
  final session = ref.watch(ytmAccountProvider).asData?.value;
  if (session == null || !session.isValid) return const [];
  return ref.watch(youtubeBackendProvider).getAccountChannels(session: session);
});

/// Optimistic YouTube Music liked-track videoId set synced with
/// [ytmLikedSongsProvider].
class YtmLikedStateNotifier extends Notifier<Set<String>> {
  final Map<String, bool> _optimisticOverrides = <String, bool>{};
  String? _lastSessionKey;

  static String? videoIdForSong(Song song) {
    final fromPath = YouTubeMusicService.extractVideoId(song.filePath);
    if (fromPath != null && fromPath.isNotEmpty) return fromPath;
    if (song.id.startsWith('ytm_') && song.id.length > 4) {
      return song.id.substring(4);
    }
    if (song.id.startsWith('local_ytm_') && song.id.length > 10) {
      return song.id.substring(10);
    }
    return null;
  }

  @override
  Set<String> build() {
    final session = ref.watch(ytmAccountProvider).asData?.value;
    final sessionKey = (session == null || !session.isValid)
        ? null
        : '${session.pageId ?? ''}|${session.dataSyncId}|${session.accountHandle ?? ''}';
    if (sessionKey != _lastSessionKey) {
      _lastSessionKey = sessionKey;
      _optimisticOverrides.clear();
    }
    if (sessionKey == null) {
      return const <String>{};
    }

    final likedAsync = ref.watch(ytmLikedSongsProvider);
    final likedSongs = likedAsync.asData?.value ?? const <Song>[];
    final ids = <String>{};
    for (final song in likedSongs) {
      final vid = videoIdForSong(song);
      if (vid != null && vid.isNotEmpty) {
        ids.add(vid);
      }
    }

    if (!likedAsync.isLoading && likedAsync.hasValue) {
      _optimisticOverrides.removeWhere(
        (vid, expectedLiked) => ids.contains(vid) == expectedLiked,
      );
    }
    for (final entry in _optimisticOverrides.entries) {
      if (entry.value) {
        ids.add(entry.key);
      } else {
        ids.remove(entry.key);
      }
    }
    return Set<String>.unmodifiable(ids);
  }

  bool isSongLiked(Song song) {
    final vid = videoIdForSong(song);
    if (vid == null) return false;
    return state.contains(vid);
  }

  bool isVideoLiked(String videoId) => state.contains(videoId.trim());

  /// Toggles like status for a `ytm://` [song] optimistically with rollback on
  /// backend failure. Returns the new liked boolean (`true` = liked).
  Future<bool> toggleLike(Song song) async {
    final videoId = videoIdForSong(song);
    if (videoId == null || videoId.isEmpty) {
      throw const YouTubeInnerTubeException(
        'Cannot toggle YouTube Music like for a non-YTM track.',
      );
    }
    final currentlyLiked = state.contains(videoId);
    final targetStatus =
        currentlyLiked ? YtmLikeStatus.indifferent : YtmLikeStatus.like;
    return setLikeStatus(videoId, targetStatus);
  }

  /// Sets [status] for [videoId] optimistically with rollback on failure.
  /// Invalidates [ytmLikedSongsProvider] and `LM` playlist tracks on success.
  Future<bool> setLikeStatus(
    String videoId,
    YtmLikeStatus status,
  ) async {
    final normalizedId = videoId.trim();
    if (normalizedId.isEmpty) return false;

    final previousState = state;
    final hadOverride = _optimisticOverrides.containsKey(normalizedId);
    final previousOverride = _optimisticOverrides[normalizedId];
    final nextLiked = status == YtmLikeStatus.like;

    _optimisticOverrides[normalizedId] = nextLiked;
    final updated = Set<String>.from(previousState);
    if (nextLiked) {
      updated.add(normalizedId);
    } else {
      updated.remove(normalizedId);
    }
    state = Set<String>.unmodifiable(updated);

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      await ref.read(youtubeBackendProvider).setLikeStatus(
            normalizedId,
            status,
            session: session,
          );
      if (ref.mounted) {
        ref.invalidate(ytmLikedSongsProvider);
        ref.invalidate(ytmPlaylistTracksProvider('VLLM'));
        ref.invalidate(ytmPlaylistTracksProvider('LM'));
      }
      return nextLiked;
    } catch (_) {
      if (hadOverride && previousOverride != null) {
        _optimisticOverrides[normalizedId] = previousOverride;
      } else {
        _optimisticOverrides.remove(normalizedId);
      }
      if (ref.mounted) {
        state = previousState;
      }
      rethrow;
    }
  }
}

final ytmLikedStatusProvider =
    NotifierProvider<YtmLikedStateNotifier, Set<String>>(
  YtmLikedStateNotifier.new,
);

/// Clean Riverpod action facade for two-way YouTube Music playlist mutations
/// with automatic cache & provider invalidation.
class YtmLibraryActions {
  YtmLibraryActions(this._ref);

  final Ref _ref;

  YouTubeAccountSession? get _session =>
      _ref.read(ytmAccountProvider).asData?.value;

  void _invalidatePlaylistProviders(String playlistId) {
    final raw = playlistId.trim();
    final norm = YouTubeInnerTubeService.normalizeRawPlaylistId(raw);
    final vl = norm.isNotEmpty ? 'VL$norm' : '';
    _ref.invalidate(ytmUserPlaylistsProvider);
    if (raw.isNotEmpty) {
      _ref.invalidate(ytmPlaylistTracksProvider(raw));
    }
    if (norm.isNotEmpty) {
      _ref.invalidate(ytmPlaylistTracksProvider(norm));
    }
    if (vl.isNotEmpty) {
      _ref.invalidate(ytmPlaylistTracksProvider(vl));
    }
  }

  Future<String> createYtmPlaylist({
    required String title,
    String description = '',
    String privacyStatus = 'PRIVATE',
    List<String> videoIds = const [],
  }) async {
    final playlistId = await _ref.read(youtubeBackendProvider).createPlaylist(
          title,
          description: description,
          privacyStatus: privacyStatus,
          videoIds: videoIds,
          session: _session,
        );
    _ref.invalidate(ytmUserPlaylistsProvider);
    return playlistId;
  }

  Future<void> deleteYtmPlaylist(String playlistId) async {
    final trimmed = playlistId.trim();
    final rawId = YouTubeInnerTubeService.normalizeRawPlaylistId(trimmed);
    final vlId = rawId.isNotEmpty ? 'VL$rawId' : '';

    await _ref.read(youtubeBackendProvider).deletePlaylist(
          playlistId,
          session: _session,
        );

    final idsToClean = <String>{
      if (trimmed.isNotEmpty) trimmed,
      if (rawId.isNotEmpty) rawId,
      if (vlId.isNotEmpty) vlId,
    };

    try {
      final syncStore = _ref.read(spotifySyncStoreProvider);
      for (final id in idsToClean) {
        await syncStore.removeByLocalPlaylistId(id);
      }
    } catch (_) {
      // Best-effort cleanup when SharedPreferences is unavailable in headless tests.
    }

    try {
      final pinnedNotifier = _ref.read(pinnedPlaylistIdsProvider.notifier);
      for (final id in idsToClean) {
        await pinnedNotifier.unpin(PinnedPlaylistIdsNotifier.ytmKey(id));
      }
    } catch (_) {
      // Best-effort cleanup when SharedPreferences is unavailable in headless tests.
    }

    _invalidatePlaylistProviders(playlistId);
    _ref.invalidate(spotifySyncedPlaylistsProvider);
    for (final id in idsToClean) {
      _ref.invalidate(spotifySyncRecordProvider(id));
    }
  }

  Future<void> addTracksToYtmPlaylist({
    required String playlistId,
    required List<String> videoIds,
  }) async {
    await _ref.read(youtubeBackendProvider).addTracksToPlaylist(
          playlistId,
          videoIds,
          session: _session,
        );
    _invalidatePlaylistProviders(playlistId);
  }

  Future<void> removeTrackFromYtmPlaylist({
    required String playlistId,
    required String videoId,
    String? setVideoId,
  }) async {
    await _ref.read(youtubeBackendProvider).removeTrackFromPlaylist(
          playlistId,
          videoId,
          setVideoId: setVideoId,
          session: _session,
        );
    _invalidatePlaylistProviders(playlistId);
  }

  Future<void> moveTrackInYtmPlaylist({
    required String playlistId,
    required String setVideoId,
    String? movedBeforeSetVideoId,
  }) async {
    await _ref.read(youtubeBackendProvider).moveTrackInPlaylist(
          playlistId,
          setVideoId,
          movedBeforeSetVideoId,
          session: _session,
        );
    _invalidatePlaylistProviders(playlistId);
  }
}

final ytmLibraryActionsProvider = Provider<YtmLibraryActions>((ref) {
  return YtmLibraryActions(ref);
});

final ytmPlaylistTracksProvider =
    FutureProvider.family<List<Song>, String>((ref, browseId) async {
  final session = ref.watch(ytmAccountProvider).asData?.value;
  final lang = ref.watch(appStringsProvider.select((s) => s.language));
  final preferStudioAudio =
      ref.watch(ytmPreferStudioAudioProvider).asData?.value ?? true;
  final hl = lang == AppLanguage.vi ? 'vi' : 'en';
  final gl =
      lang == AppLanguage.vi ? 'VN' : YouTubeMusicService.resolveLocale().gl;

  final locallyDownloadedVideoIds = <String>{};
  if (preferStudioAudio) {
    try {
      final localSongs = await ref.read(songRepositoryProvider).getAllSongs();
      for (final song in localSongs) {
        if (song.id.startsWith('local_ytm_')) {
          final vid = song.id.substring('local_ytm_'.length).trim();
          if (vid.isNotEmpty) locallyDownloadedVideoIds.add(vid);
        } else if (song.id.startsWith('ytm_') &&
            !song.filePath.startsWith('ytm://')) {
          final vid = song.id.substring(4).trim();
          if (vid.isNotEmpty) locallyDownloadedVideoIds.add(vid);
        }
      }
    } catch (_) {
      // Fail-safe in headless/test environments without a DB binding.
    }
  }

  return ref.watch(youtubeBackendProvider).getPublicOrAuthPlaylistTracks(
        session: session,
        browseId: browseId,
        hl: hl,
        gl: gl,
        preferStudioAudio: preferStudioAudio,
        locallyDownloadedVideoIds: locallyDownloadedVideoIds,
      );
});

class YtmHomeFeedState {
  const YtmHomeFeedState({
    this.chips = const [],
    this.shelves = const [],
    this.selectedChipParams,
    this.continuationToken,
    this.visitorData,
    this.isLoadingMore = false,
    this.isRefreshing = false,
    this.lastSyncedAt,
    this.errorMessage,
  });

  final List<YtmHomeChip> chips;
  final List<YtmHomeShelf> shelves;
  final String? selectedChipParams;
  final String? continuationToken;
  final String? visitorData;
  final bool isLoadingMore;
  final bool isRefreshing;
  final DateTime? lastSyncedAt;
  final String? errorMessage;

  YtmHomeFeedState copyWith({
    List<YtmHomeChip>? chips,
    List<YtmHomeShelf>? shelves,
    String? selectedChipParams,
    bool clearSelectedChip = false,
    String? continuationToken,
    bool clearContinuationToken = false,
    String? visitorData,
    bool? isLoadingMore,
    bool? isRefreshing,
    DateTime? lastSyncedAt,
    String? errorMessage,
    bool clearError = false,
  }) {
    return YtmHomeFeedState(
      chips: chips ?? this.chips,
      shelves: shelves ?? this.shelves,
      selectedChipParams: clearSelectedChip
          ? null
          : (selectedChipParams ?? this.selectedChipParams),
      continuationToken: clearContinuationToken
          ? null
          : (continuationToken ?? this.continuationToken),
      visitorData: visitorData ?? this.visitorData,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class YtmHomeFeedNotifier extends AsyncNotifier<YtmHomeFeedState> {
  static const int _maxPages = 6;

  String? _selectedChipParams;
  int _pagesLoaded = 0;
  int _requestSeq = 0;

  bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  ({String hl, String gl}) _resolveFeedLocale(AppLanguage lang) {
    if (lang == AppLanguage.vi) {
      return (hl: 'vi', gl: 'VN');
    }
    return (hl: 'en', gl: YouTubeMusicService.resolveLocale().gl);
  }

  @override
  Future<YtmHomeFeedState> build() async {
    if (_isTestEnv) {
      return const YtmHomeFeedState();
    }
    final session = ref.watch(ytmAccountProvider).asData?.value;
    final lang = ref.watch(appStringsProvider.select((s) => s.language));
    final locale = _resolveFeedLocale(lang);
    final reqId = ++_requestSeq;
    _pagesLoaded = 0;

    return _fetchInitialFeed(
      session: session,
      hl: locale.hl,
      gl: locale.gl,
      params: _selectedChipParams,
      reqId: reqId,
      forceRefresh: false,
    );
  }

  Future<YtmHomeFeedState> _fetchInitialFeed({
    required YouTubeAccountSession? session,
    required String hl,
    required String gl,
    String? params,
    required int reqId,
    required bool forceRefresh,
  }) async {
    final backend = ref.read(youtubeBackendProvider);
    final page1 = await backend.getHomeFeedPage(
      session: session,
      params: params,
      hl: hl,
      gl: gl,
      forceRefresh: forceRefresh,
    );

    var shelves = page1.shelves;
    var chips = _applyChipSelection(page1.chips, params);
    var cont = page1.continuationToken;
    var visitor = page1.visitorData;
    _pagesLoaded = 1;

    // Eagerly fetch Page 2 (and Page 3 if feed still compact) so initial scroll
    // exposes charts, New releases, and Today's Hits immediately.
    while (cont != null &&
        cont.isNotEmpty &&
        _pagesLoaded < 3 &&
        (shelves.length < 5 || _pagesLoaded < 2)) {
      if (reqId != _requestSeq) break;
      try {
        final nextPage = await backend.getHomeFeedPage(
          session: session,
          continuation: cont,
          visitorData: visitor,
          hl: hl,
          gl: gl,
          forceRefresh: true,
        );
        if (nextPage.chips.isNotEmpty && chips.isEmpty) {
          chips = _applyChipSelection(nextPage.chips, params);
        }
        shelves = _mergeShelves(shelves, nextPage.shelves);
        cont = nextPage.continuationToken;
        visitor = nextPage.visitorData ?? visitor;
        _pagesLoaded++;
      } catch (_) {
        break;
      }
    }

    return YtmHomeFeedState(
      chips: chips,
      shelves: shelves,
      selectedChipParams: params,
      continuationToken: cont,
      visitorData: visitor,
      lastSyncedAt: page1.fetchedAt,
    );
  }

  List<YtmHomeChip> _applyChipSelection(
    List<YtmHomeChip> rawChips,
    String? activeParams,
  ) {
    if (rawChips.isEmpty) return const [];
    return rawChips
        .map(
          (c) => c.copyWith(
            isSelected: activeParams != null && c.params == activeParams,
          ),
        )
        .toList(growable: false);
  }

  List<YtmHomeShelf> _mergeShelves(
    List<YtmHomeShelf> existing,
    List<YtmHomeShelf> incoming,
  ) {
    String keyFor(YtmHomeShelf s) {
      final firstId = s.items.isNotEmpty ? s.items.first.id : '';
      return '${s.title.trim().toLowerCase()}::$firstId';
    }

    final seen = existing.map(keyFor).toSet();
    final merged = List<YtmHomeShelf>.from(existing);
    for (final shelf in incoming) {
      if (seen.add(keyFor(shelf))) {
        merged.add(shelf);
      }
    }
    return List<YtmHomeShelf>.unmodifiable(merged);
  }

  Future<void> selectChip(YtmHomeChip chip) async {
    final nextParams =
        _selectedChipParams == chip.params ? null : chip.params;
    _selectedChipParams = nextParams;
    final reqId = ++_requestSeq;

    final prev = state.asData?.value;
    if (prev != null) {
      state = AsyncData(
        prev.copyWith(
          chips: _applyChipSelection(prev.chips, nextParams),
          selectedChipParams: nextParams,
          clearSelectedChip: nextParams == null,
          isRefreshing: true,
          clearError: true,
        ),
      );
    }
    if (_isTestEnv) return;

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final nextState = await _fetchInitialFeed(
        session: session,
        hl: locale.hl,
        gl: locale.gl,
        params: nextParams,
        reqId: reqId,
        forceRefresh: true,
      );
      if (reqId != _requestSeq || !ref.mounted) return;
      final preservedChips =
          nextState.chips.isNotEmpty ? nextState.chips : (prev?.chips ?? const []);
      state = AsyncData(
        nextState.copyWith(
          chips: _applyChipSelection(preservedChips, nextParams),
          selectedChipParams: nextParams,
          clearSelectedChip: nextParams == null,
          isRefreshing: false,
        ),
      );
    } catch (e) {
      if (reqId != _requestSeq || !ref.mounted) return;
      if (prev != null) {
        state = AsyncData(
          prev.copyWith(
            chips: _applyChipSelection(prev.chips, nextParams),
            selectedChipParams: nextParams,
            clearSelectedChip: nextParams == null,
            isRefreshing: false,
            errorMessage: e.toString(),
          ),
        );
      } else {
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> refresh({bool force = true}) async {
    if (_isTestEnv) return;
    final reqId = ++_requestSeq;
    final prev = state.asData?.value;
    if (prev != null) {
      state = AsyncData(prev.copyWith(isRefreshing: true, clearError: true));
    }

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final nextState = await _fetchInitialFeed(
        session: session,
        hl: locale.hl,
        gl: locale.gl,
        params: _selectedChipParams,
        reqId: reqId,
        forceRefresh: force,
      );
      if (reqId != _requestSeq || !ref.mounted) return;
      state = AsyncData(nextState);
    } catch (e) {
      if (reqId != _requestSeq || !ref.mounted) return;
      if (prev != null) {
        state = AsyncData(
          prev.copyWith(
            isRefreshing: false,
            errorMessage: e.toString(),
          ),
        );
      } else {
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (_isTestEnv ||
        current == null ||
        current.isLoadingMore ||
        _pagesLoaded >= _maxPages) {
      return;
    }
    final tok = current.continuationToken;
    if (tok == null || tok.isEmpty) return;

    final reqId = _requestSeq;
    state = AsyncData(current.copyWith(isLoadingMore: true));
    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final page = await ref.read(youtubeBackendProvider).getHomeFeedPage(
            session: session,
            continuation: tok,
            visitorData: current.visitorData,
            hl: locale.hl,
            gl: locale.gl,
            forceRefresh: true,
          );
      if (reqId != _requestSeq || !ref.mounted) return;
      _pagesLoaded++;
      final merged = _mergeShelves(current.shelves, page.shelves);
      state = AsyncData(
        current.copyWith(
          shelves: merged,
          continuationToken: page.continuationToken,
          clearContinuationToken:
              page.continuationToken == null || page.continuationToken!.isEmpty,
          visitorData: page.visitorData ?? current.visitorData,
          isLoadingMore: false,
          lastSyncedAt: page.fetchedAt,
        ),
      );
    } catch (_) {
      if (reqId == _requestSeq && ref.mounted) {
        state = AsyncData(current.copyWith(isLoadingMore: false));
      }
    }
  }

  Future<void> syncIfStale({Duration maxAge = const Duration(minutes: 2)}) async {
    if (_isTestEnv) return;
    final current = state.asData?.value;
    if (current == null || current.isRefreshing || current.isLoadingMore) return;
    final syncedAt = current.lastSyncedAt;
    if (syncedAt == null || DateTime.now().difference(syncedAt) >= maxAge) {
      await refresh(force: true);
    }
  }
}

final ytmHomeFeedProvider =
    AsyncNotifierProvider<YtmHomeFeedNotifier, YtmHomeFeedState>(
  YtmHomeFeedNotifier.new,
);

/// Dedicated **New** tab feed notifier backed by `FEmusic_new_releases` and
/// `FEmusic_charts` merged in parallel.
class YtmNewFeedNotifier extends AsyncNotifier<YtmHomeFeedState> {
  static const int _maxPages = 6;

  String? _selectedChipParams;
  int _pagesLoaded = 0;
  int _requestSeq = 0;

  bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  ({String hl, String gl}) _resolveFeedLocale(AppLanguage lang) {
    if (lang == AppLanguage.vi) {
      return (hl: 'vi', gl: 'VN');
    }
    return (hl: 'en', gl: YouTubeMusicService.resolveLocale().gl);
  }

  @override
  Future<YtmHomeFeedState> build() async {
    if (_isTestEnv) {
      return const YtmHomeFeedState();
    }
    final session = ref.watch(ytmAccountProvider).asData?.value;
    final lang = ref.watch(appStringsProvider.select((s) => s.language));
    final locale = _resolveFeedLocale(lang);
    ++_requestSeq;
    _pagesLoaded = 0;

    return _fetchInitialFeed(
      session: session,
      hl: locale.hl,
      gl: locale.gl,
      params: _selectedChipParams,
      forceRefresh: false,
    );
  }

  Future<YtmHomeFeedState> _fetchInitialFeed({
    required YouTubeAccountSession? session,
    required String hl,
    required String gl,
    String? params,
    required bool forceRefresh,
  }) async {
    final backend = ref.read(youtubeBackendProvider);
    final page = await backend.getNewFeedPage(
      session: session,
      params: params,
      hl: hl,
      gl: gl,
      forceRefresh: forceRefresh,
    );
    _pagesLoaded = 1;
    return YtmHomeFeedState(
      chips: _applyChipSelection(page.chips, params),
      shelves: page.shelves,
      selectedChipParams: params,
      continuationToken: page.continuationToken,
      visitorData: page.visitorData,
      lastSyncedAt: page.fetchedAt,
    );
  }

  List<YtmHomeChip> _applyChipSelection(
    List<YtmHomeChip> rawChips,
    String? activeParams,
  ) {
    if (rawChips.isEmpty) return const [];
    return rawChips
        .map(
          (c) => c.copyWith(
            isSelected: activeParams != null && c.params == activeParams,
          ),
        )
        .toList(growable: false);
  }

  List<YtmHomeShelf> _mergeShelves(
    List<YtmHomeShelf> existing,
    List<YtmHomeShelf> incoming,
  ) {
    final seen = existing.map((s) => s.title.trim().toLowerCase()).toSet();
    final merged = List<YtmHomeShelf>.from(existing);
    for (final shelf in incoming) {
      if (seen.add(shelf.title.trim().toLowerCase())) {
        merged.add(shelf);
      }
    }
    return List<YtmHomeShelf>.unmodifiable(merged);
  }

  Future<void> selectChip(YtmHomeChip chip) async {
    final nextParams =
        _selectedChipParams == chip.params ? null : chip.params;
    _selectedChipParams = nextParams;
    final reqId = ++_requestSeq;

    final prev = state.asData?.value;
    if (prev != null) {
      state = AsyncData(
        prev.copyWith(
          chips: _applyChipSelection(prev.chips, nextParams),
          selectedChipParams: nextParams,
          clearSelectedChip: nextParams == null,
          isRefreshing: true,
          clearError: true,
        ),
      );
    }
    if (_isTestEnv) return;

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final nextState = await _fetchInitialFeed(
        session: session,
        hl: locale.hl,
        gl: locale.gl,
        params: nextParams,
        forceRefresh: true,
      );
      if (reqId != _requestSeq || !ref.mounted) return;
      final preservedChips =
          nextState.chips.isNotEmpty ? nextState.chips : (prev?.chips ?? const []);
      state = AsyncData(
        nextState.copyWith(
          chips: _applyChipSelection(preservedChips, nextParams),
          selectedChipParams: nextParams,
          clearSelectedChip: nextParams == null,
          isRefreshing: false,
        ),
      );
    } catch (e) {
      if (reqId != _requestSeq || !ref.mounted) return;
      if (prev != null) {
        state = AsyncData(
          prev.copyWith(
            chips: _applyChipSelection(prev.chips, nextParams),
            selectedChipParams: nextParams,
            clearSelectedChip: nextParams == null,
            isRefreshing: false,
            errorMessage: e.toString(),
          ),
        );
      } else {
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> refresh({bool force = true}) async {
    if (_isTestEnv) return;
    final reqId = ++_requestSeq;
    final prev = state.asData?.value;
    if (prev != null) {
      state = AsyncData(prev.copyWith(isRefreshing: true, clearError: true));
    }

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final nextState = await _fetchInitialFeed(
        session: session,
        hl: locale.hl,
        gl: locale.gl,
        params: _selectedChipParams,
        forceRefresh: force,
      );
      if (reqId != _requestSeq || !ref.mounted) return;
      state = AsyncData(nextState);
    } catch (e) {
      if (reqId != _requestSeq || !ref.mounted) return;
      if (prev != null) {
        state = AsyncData(
          prev.copyWith(
            isRefreshing: false,
            errorMessage: e.toString(),
          ),
        );
      } else {
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (_isTestEnv ||
        current == null ||
        current.isLoadingMore ||
        _pagesLoaded >= _maxPages) {
      return;
    }
    final tok = current.continuationToken;
    if (tok == null || tok.isEmpty) return;

    final reqId = _requestSeq;
    state = AsyncData(current.copyWith(isLoadingMore: true));
    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final page = await ref.read(youtubeBackendProvider).getNewFeedPage(
            session: session,
            continuation: tok,
            visitorData: current.visitorData,
            hl: locale.hl,
            gl: locale.gl,
            forceRefresh: true,
          );
      if (reqId != _requestSeq || !ref.mounted) return;
      _pagesLoaded++;
      state = AsyncData(
        current.copyWith(
          shelves: _mergeShelves(current.shelves, page.shelves),
          continuationToken: page.continuationToken,
          clearContinuationToken:
              page.continuationToken == null || page.continuationToken!.isEmpty,
          visitorData: page.visitorData ?? current.visitorData,
          isLoadingMore: false,
          lastSyncedAt: page.fetchedAt,
        ),
      );
    } catch (_) {
      if (reqId == _requestSeq && ref.mounted) {
        state = AsyncData(current.copyWith(isLoadingMore: false));
      }
    }
  }

  Future<void> syncIfStale({Duration maxAge = const Duration(minutes: 10)}) async {
    if (_isTestEnv) return;
    final current = state.asData?.value;
    if (current == null || current.isRefreshing || current.isLoadingMore) return;
    final syncedAt = current.lastSyncedAt;
    if (syncedAt == null || DateTime.now().difference(syncedAt) >= maxAge) {
      await refresh(force: true);
    }
  }
}

final ytmNewFeedProvider =
    AsyncNotifierProvider<YtmNewFeedNotifier, YtmHomeFeedState>(
  YtmNewFeedNotifier.new,
);

class YtmRadioFeedState {
  const YtmRadioFeedState({
    this.categories = const [],
    this.shelves = const [],
    this.selectedCategory,
    this.continuationToken,
    this.visitorData,
    this.isLoadingMore = false,
    this.isRefreshing = false,
    this.lastSyncedAt,
    this.errorMessage,
  });

  final List<YtmMoodCategory> categories;
  final List<YtmHomeShelf> shelves;
  final YtmMoodCategory? selectedCategory;
  final String? continuationToken;
  final String? visitorData;
  final bool isLoadingMore;
  final bool isRefreshing;
  final DateTime? lastSyncedAt;
  final String? errorMessage;

  YtmRadioFeedState copyWith({
    List<YtmMoodCategory>? categories,
    List<YtmHomeShelf>? shelves,
    YtmMoodCategory? selectedCategory,
    bool clearSelectedCategory = false,
    String? continuationToken,
    bool clearContinuationToken = false,
    String? visitorData,
    bool? isLoadingMore,
    bool? isRefreshing,
    DateTime? lastSyncedAt,
    String? errorMessage,
    bool clearError = false,
  }) {
    return YtmRadioFeedState(
      categories: categories ?? this.categories,
      shelves: shelves ?? this.shelves,
      selectedCategory: clearSelectedCategory
          ? null
          : (selectedCategory ?? this.selectedCategory),
      continuationToken: clearContinuationToken
          ? null
          : (continuationToken ?? this.continuationToken),
      visitorData: visitorData ?? this.visitorData,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Dedicated **Radio** tab feed notifier backed by `FEmusic_moods_and_genres`
/// and mood category shelves.
class YtmRadioFeedNotifier extends AsyncNotifier<YtmRadioFeedState> {
  static const int _maxPages = 6;

  YtmMoodCategory? _selectedCategory;
  int _pagesLoaded = 0;
  int _requestSeq = 0;

  bool get _isTestEnv => Platform.environment.containsKey('FLUTTER_TEST');

  ({String hl, String gl}) _resolveFeedLocale(AppLanguage lang) {
    if (lang == AppLanguage.vi) {
      return (hl: 'vi', gl: 'VN');
    }
    return (hl: 'en', gl: YouTubeMusicService.resolveLocale().gl);
  }

  @override
  Future<YtmRadioFeedState> build() async {
    if (_isTestEnv) {
      return const YtmRadioFeedState();
    }
    final session = ref.watch(ytmAccountProvider).asData?.value;
    final lang = ref.watch(appStringsProvider.select((s) => s.language));
    final locale = _resolveFeedLocale(lang);
    ++_requestSeq;
    _pagesLoaded = 0;

    return _fetchFeed(
      session: session,
      hl: locale.hl,
      gl: locale.gl,
      selected: _selectedCategory,
      forceRefresh: false,
    );
  }

  Future<YtmRadioFeedState> _fetchFeed({
    required YouTubeAccountSession? session,
    required String hl,
    required String gl,
    YtmMoodCategory? selected,
    List<YtmMoodCategory> existingCategories = const [],
    required bool forceRefresh,
  }) async {
    final backend = ref.read(youtubeBackendProvider);
    final page = await backend.getRadioMoodsAndShelves(
      session: session,
      browseId: selected?.browseId,
      params: selected?.params,
      hl: hl,
      gl: gl,
      forceRefresh: forceRefresh,
    );
    _pagesLoaded = 1;
    return YtmRadioFeedState(
      categories:
          page.categories.isNotEmpty ? page.categories : existingCategories,
      shelves: page.shelves,
      selectedCategory: selected,
      continuationToken: page.continuationToken,
      visitorData: page.visitorData,
      lastSyncedAt: page.fetchedAt,
    );
  }

  List<YtmHomeShelf> _mergeShelves(
    List<YtmHomeShelf> existing,
    List<YtmHomeShelf> incoming,
  ) {
    final seen = existing.map((s) => s.title.trim().toLowerCase()).toSet();
    final merged = List<YtmHomeShelf>.from(existing);
    for (final shelf in incoming) {
      if (seen.add(shelf.title.trim().toLowerCase())) {
        merged.add(shelf);
      }
    }
    return List<YtmHomeShelf>.unmodifiable(merged);
  }

  Future<void> selectMood(YtmMoodCategory category) async {
    final isDeselect = _selectedCategory?.key == category.key;
    final nextCategory = isDeselect ? null : category;
    _selectedCategory = nextCategory;
    final reqId = ++_requestSeq;

    final prev = state.asData?.value;
    if (prev != null) {
      state = AsyncData(
        prev.copyWith(
          selectedCategory: nextCategory,
          clearSelectedCategory: nextCategory == null,
          isRefreshing: true,
          clearError: true,
        ),
      );
    }
    if (_isTestEnv) return;

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final nextState = await _fetchFeed(
        session: session,
        hl: locale.hl,
        gl: locale.gl,
        selected: nextCategory,
        existingCategories: prev?.categories ?? const [],
        forceRefresh: true,
      );
      if (reqId != _requestSeq || !ref.mounted) return;
      state = AsyncData(nextState);
    } catch (e) {
      if (reqId != _requestSeq || !ref.mounted) return;
      if (prev != null) {
        state = AsyncData(
          prev.copyWith(
            selectedCategory: nextCategory,
            clearSelectedCategory: nextCategory == null,
            isRefreshing: false,
            errorMessage: e.toString(),
          ),
        );
      } else {
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> selectChip(YtmMoodCategory category) => selectMood(category);

  Future<void> refresh({bool force = true}) async {
    if (_isTestEnv) return;
    final reqId = ++_requestSeq;
    final prev = state.asData?.value;
    if (prev != null) {
      state = AsyncData(prev.copyWith(isRefreshing: true, clearError: true));
    }

    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final nextState = await _fetchFeed(
        session: session,
        hl: locale.hl,
        gl: locale.gl,
        selected: _selectedCategory,
        existingCategories: prev?.categories ?? const [],
        forceRefresh: force,
      );
      if (reqId != _requestSeq || !ref.mounted) return;
      state = AsyncData(nextState);
    } catch (e) {
      if (reqId != _requestSeq || !ref.mounted) return;
      if (prev != null) {
        state = AsyncData(
          prev.copyWith(
            isRefreshing: false,
            errorMessage: e.toString(),
          ),
        );
      } else {
        state = AsyncError(e, StackTrace.current);
      }
    }
  }

  Future<void> loadMore() async {
    final current = state.asData?.value;
    if (_isTestEnv ||
        current == null ||
        current.isLoadingMore ||
        _pagesLoaded >= _maxPages) {
      return;
    }
    final tok = current.continuationToken;
    if (tok == null || tok.isEmpty) return;

    final reqId = _requestSeq;
    state = AsyncData(current.copyWith(isLoadingMore: true));
    try {
      final session = ref.read(ytmAccountProvider).asData?.value;
      final lang = ref.read(appStringsProvider).language;
      final locale = _resolveFeedLocale(lang);
      final page =
          await ref.read(youtubeBackendProvider).getRadioMoodsAndShelves(
                session: session,
                browseId: current.selectedCategory?.browseId,
                continuation: tok,
                visitorData: current.visitorData,
                hl: locale.hl,
                gl: locale.gl,
                forceRefresh: true,
              );
      if (reqId != _requestSeq || !ref.mounted) return;
      _pagesLoaded++;
      state = AsyncData(
        current.copyWith(
          shelves: _mergeShelves(current.shelves, page.shelves),
          continuationToken: page.continuationToken,
          clearContinuationToken:
              page.continuationToken == null || page.continuationToken!.isEmpty,
          visitorData: page.visitorData ?? current.visitorData,
          isLoadingMore: false,
          lastSyncedAt: page.fetchedAt,
        ),
      );
    } catch (_) {
      if (reqId == _requestSeq && ref.mounted) {
        state = AsyncData(current.copyWith(isLoadingMore: false));
      }
    }
  }

  Future<void> syncIfStale({Duration maxAge = const Duration(minutes: 10)}) async {
    if (_isTestEnv) return;
    final current = state.asData?.value;
    if (current == null || current.isRefreshing || current.isLoadingMore) return;
    final syncedAt = current.lastSyncedAt;
    if (syncedAt == null || DateTime.now().difference(syncedAt) >= maxAge) {
      await refresh(force: true);
    }
  }
}

final ytmRadioFeedProvider =
    AsyncNotifierProvider<YtmRadioFeedNotifier, YtmRadioFeedState>(
  YtmRadioFeedNotifier.new,
);

class ShellNavCollapsedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setCollapsed(bool collapsed) {
    if (state != collapsed) state = collapsed;
  }
}

final shellNavCollapsedProvider =
    NotifierProvider<ShellNavCollapsedNotifier, bool>(
  ShellNavCollapsedNotifier.new,
);

class HomeScrollToTopNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void trigger() => state++;
}

final homeScrollToTopSignalProvider =
    NotifierProvider<HomeScrollToTopNotifier, int>(
  HomeScrollToTopNotifier.new,
);

final ytmPersonalizedHomeProvider = FutureProvider<List<Song>>((ref) async {
  final session = ref.watch(ytmAccountProvider).asData?.value;
  if (session == null || !session.isValid) return const [];
  return ref.watch(youtubeBackendProvider).getPersonalizedHome(session);
});

final ytmRelatedTracksProvider =
    FutureProvider.family<List<Song>, String>((ref, videoId) async {
  if (videoId.trim().isEmpty) return const [];
  return ref.watch(youtubeBackendProvider).getRelatedTracks(videoId);
});

enum YtmSearchFilter { all, songs, artists, albums }

/// Primary unified YouTube Music search provider returning Top Result, Songs,
/// Artists, Albums, and Playlists.
final ytmUnifiedSearchProvider = FutureProvider.family<YtmSearchResult,
    ({String query, YtmSearchFilter filter})>((ref, args) async {
  final trimmed = args.query.trim();
  if (trimmed.isEmpty) return const YtmSearchResult();
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return const YtmSearchResult();
  }
  final session = ref.watch(ytmAccountProvider).asData?.value;
  final lang = ref.watch(appStringsProvider.select((s) => s.language));
  final hl = lang == AppLanguage.vi ? 'vi' : 'en';
  final gl =
      lang == AppLanguage.vi ? 'VN' : YouTubeMusicService.resolveLocale().gl;
  final filterKey = switch (args.filter) {
    YtmSearchFilter.all => 'all',
    YtmSearchFilter.songs => 'songs',
    YtmSearchFilter.artists => 'artists',
    YtmSearchFilter.albums => 'albums',
  };
  return ref.watch(youtubeBackendProvider).searchYouTubeMusic(
        trimmed,
        session: session,
        filter: filterKey,
        hl: hl,
        gl: gl,
      );
});

/// Dedicated YouTube Music search results provider isolated from New/Radio
/// browse state. Returns empty immediately when [ytmSearchQueryProvider] is blank.
final ytmSearchResultsProvider = FutureProvider<List<Song>>((ref) async {
  final query = ref.watch(ytmSearchQueryProvider).trim();
  if (query.isEmpty) return const [];
  return ref.watch(youtubeBackendProvider).searchTracks(query);
});

final ytmTracksProvider = FutureProvider<List<Song>>((ref) async {
  final backend = ref.watch(youtubeBackendProvider);
  final query = ref.watch(ytmSearchQueryProvider).trim();
  if (query.isNotEmpty) {
    return backend.searchTracks(query);
  }

  final category = ref.watch(ytmCategoryProvider);
  final session = ref.watch(ytmAccountProvider).asData?.value;
  return backend.getHomeFeed(session: session, category: category);
});

List<Song> _filterIndividualTracks(List<Song> songs) {
  final filtered =
      songs.where((s) => s.duration == 0 || s.duration <= 600000).toList();
  return filtered.isNotEmpty ? filtered : songs;
}

final ytmNewReleasesProvider = FutureProvider<List<Song>>((ref) async {
  final backend = ref.watch(youtubeBackendProvider);
  final session = ref.watch(ytmAccountProvider).asData?.value;
  final lang = ref.watch(appStringsProvider.select((s) => s.language));
  final hl = lang == AppLanguage.vi ? 'vi' : 'en';
  final gl =
      lang == AppLanguage.vi ? 'VN' : YouTubeMusicService.resolveLocale().gl;

  try {
    final page = await backend.getNewFeedPage(
      session: session,
      hl: hl,
      gl: gl,
    );
    final songs = page.shelves
        .expand((s) => s.items)
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);
    if (songs.isNotEmpty) return _filterIndividualTracks(songs);
  } on YouTubeInnerTubeException catch (e) {
    if (e.isAuthExpired) {
      await ref.read(ytmAccountProvider.notifier).markSessionExpired();
    }
  } catch (_) {}

  if (session != null && session.isValid) {
    try {
      final explore = await backend.getExploreFeed(session, hl: hl, gl: gl);
      if (explore.isNotEmpty) return _filterIndividualTracks(explore);
    } on YouTubeInnerTubeException catch (e) {
      if (e.isAuthExpired) {
        await ref.read(ytmAccountProvider.notifier).markSessionExpired();
      }
    } catch (_) {}
  }

  return const [];
});

final ytmMusicVideosProvider = FutureProvider<List<Song>>((ref) async {
  final backend = ref.watch(youtubeBackendProvider);
  final session = ref.watch(ytmAccountProvider).asData?.value;
  final lang = ref.watch(appStringsProvider.select((s) => s.language));
  final hl = lang == AppLanguage.vi ? 'vi' : 'en';
  final gl =
      lang == AppLanguage.vi ? 'VN' : YouTubeMusicService.resolveLocale().gl;

  try {
    final page = await backend.getNewFeedPage(
      session: session,
      hl: hl,
      gl: gl,
    );
    final videoShelves = page.shelves.where((s) {
      final lower = s.title.toLowerCase();
      return lower.contains('video') ||
          lower.contains('mv') ||
          lower.contains('chart') ||
          lower.contains('bảng xếp hạng');
    });
    final videoSongs = videoShelves
        .expand((s) => s.items)
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);
    if (videoSongs.isNotEmpty) return _filterIndividualTracks(videoSongs);

    final allSongs = page.shelves
        .expand((s) => s.items)
        .map((i) => i.song)
        .whereType<Song>()
        .toList(growable: false);
    if (allSongs.isNotEmpty) return _filterIndividualTracks(allSongs);
  } on YouTubeInnerTubeException catch (e) {
    if (e.isAuthExpired) {
      await ref.read(ytmAccountProvider.notifier).markSessionExpired();
    }
  } catch (_) {}

  return const [];
});
