import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/youtube/youtube_auth_service.dart';
import '../core/services/youtube/youtube_backend.dart';
import '../core/services/youtube/youtube_innertube_service.dart';
import '../core/services/youtube/youtube_music_service.dart';
import '../models/song.dart';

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

class YtmAccountNotifier extends AsyncNotifier<YouTubeAccountSession?> {
  @override
  Future<YouTubeAccountSession?> build() {
    return ref.read(youtubeBackendProvider).loadSession();
  }

  Future<YouTubeAccountSession?> signInWithWebView() async {
    final backend = ref.read(youtubeBackendProvider);
    final session = await backend.signInWithWebView();
    if (session == null) return null;

    final enriched = await _enrichAccountProfile(backend, session);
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
  }) async {
    final backend = ref.read(youtubeBackendProvider);
    final session = await backend.signInWithCookie(
      rawCookie,
      visitorData: visitorData,
      dataSyncId: dataSyncId,
    );

    final enriched = await _enrichAccountProfile(backend, session);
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
    await backend.saveSession(enriched);
    if (!ref.mounted) return;
    state = AsyncData(enriched);
  }

  Future<void> signOut() async {
    await ref.read(youtubeBackendProvider).signOut();
    if (!ref.mounted) return;
    state = const AsyncData(null);
    _invalidateAccountData();
  }

  Future<YouTubeAccountSession> _enrichAccountProfile(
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
    } catch (_) {
      // Best-effort profile lookup; keep authenticated cookie session intact.
    }
    return session;
  }

  void _invalidateAccountData() {
    ref.read(youtubeBackendProvider).invalidateUserCache();
    ref.invalidate(ytmLikedSongsProvider);
    ref.invalidate(ytmUserPlaylistsProvider);
    ref.invalidate(ytmPersonalizedHomeProvider);
    ref.invalidate(ytmTracksProvider);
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

final ytmPlaylistTracksProvider =
    FutureProvider.family<List<Song>, String>((ref, browseId) async {
  final session = ref.watch(ytmAccountProvider).asData?.value;
  if (session == null || !session.isValid) return const [];
  return ref
      .watch(youtubeBackendProvider)
      .getPlaylistTracks(session, browseId);
});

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

  if (session != null && session.isValid) {
    try {
      final explore = await backend.getExploreFeed(session);
      if (explore.isNotEmpty) return explore;
    } catch (_) {}
  }

  try {
    final results = await backend.searchTracks('V-Pop official audio single');
    final filtered = _filterIndividualTracks(results);
    if (filtered.isNotEmpty) return filtered;
  } catch (_) {}

  return backend.getHomeFeed(session: session, category: 'V-Pop');
});

final ytmMusicVideosProvider = FutureProvider<List<Song>>((ref) async {
  final backend = ref.watch(youtubeBackendProvider);
  final session = ref.watch(ytmAccountProvider).asData?.value;

  if (session != null && session.isValid) {
    try {
      final explore = await backend.getExploreFeed(session);
      if (explore.length > 8) {
        return explore.skip(6).toList();
      }
    } catch (_) {}
  }

  try {
    final results = await backend.searchTracks(
      'Official MV V-Pop Hoàng Dũng Low G Wren Evans',
    );
    final filtered = _filterIndividualTracks(results);
    if (filtered.isNotEmpty) return filtered;
  } catch (_) {}

  return backend.getHomeFeed(session: session, category: 'Top Hits');
});
