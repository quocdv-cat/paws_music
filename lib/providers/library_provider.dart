import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/audio/audio_player_service.dart';
import '../core/services/audio/playback_tracker.dart';
import '../core/services/discord/discord_rpc_service.dart';
import '../core/services/scrobble/scrobble_service.dart';
import '../core/services/youtube/youtube_watchtime_reporter.dart';
import '../repositories/favorites_repository.dart';
import '../repositories/history_repository.dart';
import '../repositories/playback_position_repository.dart';
import '../repositories/playlist_repository.dart';
import '../repositories/smart_playlist_repository.dart';
import '../models/song.dart';
import 'database_provider.dart';
import 'online_music_provider.dart';
import 'player_provider.dart';
import 'settings_provider.dart';

// ==================== Favorites Providers ====================

final favoritesRepositoryProvider = Provider<FavoritesRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return FavoritesRepository(db);
});

final favoriteSongsProvider = FutureProvider<List<Song>>((ref) async {
  final repository = ref.watch(favoritesRepositoryProvider);
  return repository.getFavoriteSongs();
});

final favoritesCountProvider = FutureProvider<int>((ref) async {
  final repository = ref.watch(favoritesRepositoryProvider);
  return repository.getFavoritesCount();
});

final isSongFavoriteProvider = FutureProvider.family<bool, String>((ref, songId) async {
  final repository = ref.watch(favoritesRepositoryProvider);
  return repository.isFavorite(songId);
});

// ==================== Playlists Providers ====================

final playlistRepositoryProvider = Provider<PlaylistRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return PlaylistRepository(db);
});

final playlistsProvider = FutureProvider<List<PlaylistData>>((ref) async {
  final repository = ref.watch(playlistRepositoryProvider);
  return repository.getAllPlaylists();
});

final playlistWithSongsProvider =
    FutureProvider.family<PlaylistWithSongs?, String>((ref, playlistId) async {
  final repository = ref.watch(playlistRepositoryProvider);
  return repository.getPlaylistWithSongs(playlistId);
});

final playlistSongCountProvider = FutureProvider.family<int, String>((ref, playlistId) async {
  final repository = ref.watch(playlistRepositoryProvider);
  return repository.getPlaylistSongCount(playlistId);
});

/// Returns alternate IDs representing the same YouTube track across online
/// (`ytm_<videoId>`) and offline downloaded (`local_ytm_<videoId>`) records.
List<String> alternateSongIdsFor(String songId) {
  if (songId.startsWith('ytm_') && songId.length > 4) {
    return ['local_ytm_${songId.substring(4)}'];
  }
  if (songId.startsWith('local_ytm_') && songId.length > 10) {
    return ['ytm_${songId.substring(10)}'];
  }
  return const <String>[];
}

final songPlaylistIdsProvider =
    FutureProvider.family<Set<String>, String>((ref, songId) async {
  final repository = ref.watch(playlistRepositoryProvider);
  return repository.getPlaylistIdsContainingSong(
    songId,
    alternateSongIds: alternateSongIdsFor(songId),
  );
});

// ==================== Recently Played Providers ====================

final historyRepositoryProvider = Provider<HistoryRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return HistoryRepository(db);
});

final recentlyPlayedProvider = FutureProvider<List<Song>>((ref) async {
  final repository = ref.watch(historyRepositoryProvider);
  return repository.getUniqueRecentlyPlayedSongs(limit: 10);
});

final allPlayHistoryProvider = FutureProvider<List<Song>>((ref) async {
  final repository = ref.watch(historyRepositoryProvider);
  return repository.getRecentlyPlayedSongs(limit: 50);
});

final songPlayHistoryProvider = FutureProvider.family<List<DateTime>, String>((ref, songId) async {
  final repository = ref.watch(historyRepositoryProvider);
  return repository.getPlayHistoryForSong(songId);
});

// ==================== Most Played Providers ====================

final mostPlayedSongsProvider = FutureProvider<List<Song>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  final rows = await (db.select(db.musicSongs)
        ..where((s) => s.playCount.isBiggerThanValue(0))
        ..orderBy([(t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.desc)])
        ..limit(20))
      .get();
  return rows.map((row) => Song.fromDriftRow(row)).toList();
});

final mostPlayedArtistsProvider = FutureProvider<Map<String, int>>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  final rows = await (db.select(db.musicSongs)
        ..where((s) => s.playCount.isBiggerThanValue(0))
        ..orderBy([(t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.desc)]))
      .get();

  final artistPlayCounts = <String, int>{};
  for (final song in rows) {
    final artist = song.artist;
    artistPlayCounts[artist] = (artistPlayCounts[artist] ?? 0) + song.playCount;
  }

  // Sort by play count descending
  final sortedEntries = artistPlayCounts.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return {for (final entry in sortedEntries.take(20)) entry.key: entry.value};
});

// ==================== Playback Position (Continue Listening) Providers ====================

final playbackPositionRepositoryProvider = Provider<PlaybackPositionRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return PlaybackPositionRepository(db);
});

final playbackPositionProvider =
    FutureProvider.family<int?, String>((ref, songId) async {
  final repository = ref.watch(playbackPositionRepositoryProvider);
  return repository.getPosition(songId);
});

final continueListeningProvider = FutureProvider<List<SongWithPosition>>((ref) async {
  final repository = ref.watch(playbackPositionRepositoryProvider);
  return repository.getRecentlyPlayedWithPositions(limit: 10);
});

// ==================== Home Screen Aggregated Provider ====================

class HomeScreenData {
  final List<Song> recentlyPlayed;
  final List<Song> recentlyAdded;
  final List<Song> favorites;
  final List<Song> mostPlayed;
  final List<SongWithPosition> continueListening;

  HomeScreenData({
    required this.recentlyPlayed,
    required this.recentlyAdded,
    required this.favorites,
    required this.mostPlayed,
    required this.continueListening,
  });
}

final homeScreenDataProvider = FutureProvider<HomeScreenData>((ref) async {
  final db = ref.watch(appDatabaseProvider);
  final historyRepo = ref.watch(historyRepositoryProvider);
  final favoritesRepo = ref.watch(favoritesRepositoryProvider);
  final positionRepo = ref.watch(playbackPositionRepositoryProvider);

  // Recently played (unique, ordered)
  final recentlyPlayed = await historyRepo.getUniqueRecentlyPlayedSongs(limit: 8);

  // Recently added (by date added)
  final recentlyAddedRows = await (db.select(db.musicSongs)
        ..orderBy([(t) => OrderingTerm(expression: t.dateAdded, mode: OrderingMode.desc)])
        ..limit(8))
      .get();
  final recentlyAdded = recentlyAddedRows.map((row) => Song.fromDriftRow(row)).toList();

  // Favorites
  final favorites = await favoritesRepo.getFavoriteSongs();

  // Most played
  final mostPlayedRows = await (db.select(db.musicSongs)
        ..where((s) => s.playCount.isBiggerThanValue(0))
        ..orderBy([(t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.desc)])
        ..limit(8))
      .get();
  final mostPlayed = mostPlayedRows.map((row) => Song.fromDriftRow(row)).toList();

  // Continue listening
  final continueListening = await positionRepo.getRecentlyPlayedWithPositions(limit: 5);

  return HomeScreenData(
    recentlyPlayed: recentlyPlayed,
    recentlyAdded: recentlyAdded,
    favorites: favorites,
    mostPlayed: mostPlayed,
    continueListening: continueListening,
  );
});

// ==================== Playback Tracker Provider ====================

/// Real-time scrobbling (Last.fm / ListenBrainz). Credentials live ONLY in
/// SecureSessionStore; enable flags are non-secret SharedPreferences booleans.
final scrobbleServiceProvider = Provider<ScrobbleService>((ref) {
  final settings = ref.read(settingsRepositoryProvider);
  final service = ScrobbleService(
    isLastFmEnabled: settings.getLastFmEnabled,
    isListenBrainzEnabled: settings.getListenBrainzEnabled,
  );
  service.startAutoFlush();
  ref.onDispose(service.dispose);
  return service;
});

class DiscordRpcEnabledNotifier extends Notifier<bool> {
  bool _hasMutation = false;
  bool _disposed = false;

  @override
  bool build() {
    _disposed = false;
    _hasMutation = false;
    ref.onDispose(() => _disposed = true);
    unawaited(_load());
    return false;
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _hasMutation) return;
      state = prefs.getBool(DiscordRpcService.prefsEnabledKey) ?? false;
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    _hasMutation = true;
    state = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(DiscordRpcService.prefsEnabledKey, enabled);
    } catch (_) {}
    if (!enabled) {
      await ref.read(discordRpcServiceProvider).clearAndDisconnect();
    } else {
      final current = ref.read(audioPlayerServiceProvider).currentState;
      await ref.read(discordRpcServiceProvider).updatePlayback(
            song: current.currentSong,
            isPlaying: current.isPlaying,
            position: current.position,
            duration: current.duration,
          );
    }
  }
}

final discordRpcEnabledProvider =
    NotifierProvider<DiscordRpcEnabledNotifier, bool>(
  DiscordRpcEnabledNotifier.new,
);

/// Opt-in Discord Rich Presence gateway client. User token lives ONLY in
/// SecureSessionStore, never SharedPreferences.
final discordRpcServiceProvider = Provider<DiscordRpcService>((ref) {
  final playerService = ref.read(audioPlayerServiceProvider);
  final service = DiscordRpcService(
    isEnabled: () async => ref.read(discordRpcEnabledProvider),
  );
  final sub = playerService.stateStream
      .distinct(
        (a, b) =>
            a.currentSong?.id == b.currentSong?.id &&
            a.isPlaying == b.isPlaying,
      )
      .listen((state) {
    unawaited(
      service.updatePlayback(
        song: state.currentSong,
        isPlaying: state.isPlaying,
        position: state.position,
        duration: state.duration,
      ),
    );
  });
  ref.onDispose(() {
    sub.cancel();
    unawaited(service.dispose());
  });
  return service;
});

final playbackTrackerProvider = Provider<PlaybackTracker>((ref) {
  final backend = ref.watch(youtubeBackendProvider);
  // Keep ytmSyncHistoryProvider hydrated without recreating PlaybackTracker
  // whenever the user toggles the setting.
  ref.listen<AsyncValue<bool>>(ytmSyncHistoryProvider, (_, _) {});
  final watchtimeReporter = YouTubeWatchtimeReporter.fromBackend(
    backend,
    isEnabledProvider: () => ref.read(ytmSyncHistoryProvider).value ?? true,
  );
  final epochSub = backend.sessionEpochStream.listen((_) {
    watchtimeReporter.onSessionEpochChanged();
  });
  final tracker = PlaybackTracker(
    playerService: AudioPlayerService.instance,
    historyRepository: ref.watch(historyRepositoryProvider),
    playbackPositionRepository: ref.watch(playbackPositionRepositoryProvider),
    database: ref.watch(appDatabaseProvider),
    watchtimeReporter: watchtimeReporter,
    scrobbleService: ref.watch(scrobbleServiceProvider),
  );
  tracker.start();
  ref.onDispose(() {
    epochSub.cancel();
    tracker.dispose();
  });
  return tracker;
});

// ==================== Smart Playlists Provider ====================

final smartPlaylistRepositoryProvider = Provider<SmartPlaylistRepository>((ref) {
  return SmartPlaylistRepository(ref.watch(songRepositoryProvider));
});

final smartPlaylistsProvider = FutureProvider<List<SmartPlaylist>>((ref) async {
  return ref.watch(smartPlaylistRepositoryProvider).getSmartPlaylists();
});


