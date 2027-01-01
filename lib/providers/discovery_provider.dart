import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/song.dart';
import '../repositories/album_repository.dart';
import '../repositories/artist_repository.dart';
import '../repositories/search_repository.dart';
import 'database_provider.dart';
import 'library_provider.dart';

// ==================== Repositories Providers ====================

final albumRepositoryProvider = Provider<AlbumRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return AlbumRepository(db);
});

final artistRepositoryProvider = Provider<ArtistRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return ArtistRepository(db);
});

final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  final db = ref.watch(appDatabaseProvider);
  final songRepo = ref.watch(songRepositoryProvider);
  final albumRepo = ref.watch(albumRepositoryProvider);
  final artistRepo = ref.watch(artistRepositoryProvider);
  final playlistRepo = ref.watch(playlistRepositoryProvider);

  return SearchRepository(
    database: db,
    songRepository: songRepo,
    albumRepository: albumRepo,
    artistRepository: artistRepo,
    playlistRepository: playlistRepo,
  );
});

// ==================== Discovery Lists Providers ====================

final albumsListProvider = FutureProvider<List<AlbumInfo>>((ref) async {
  final repo = ref.watch(albumRepositoryProvider);
  return repo.getAlbums();
});

final artistsListProvider = FutureProvider<List<ArtistInfo>>((ref) async {
  final repo = ref.watch(artistRepositoryProvider);
  return repo.getArtists();
});

final genresListProvider = FutureProvider<Map<String, int>>((ref) async {
  final repo = ref.watch(songRepositoryProvider);
  return repo.getGenres();
});

final albumDetailsProvider =
    FutureProvider.family<AlbumDetails?, String>((ref, albumName) async {
  final repo = ref.watch(albumRepositoryProvider);
  return repo.getAlbumDetails(albumName);
});

final artistDetailsProvider =
    FutureProvider.family<ArtistDetails?, String>((ref, artistName) async {
  final repo = ref.watch(artistRepositoryProvider);
  return repo.getArtistDetails(artistName);
});

final genreSongsProvider =
    FutureProvider.family<List<Song>, String>((ref, genreName) async {
  final repo = ref.watch(songRepositoryProvider);
  return repo.getSongsByGenre(genreName);
});

// ==================== Search & History Providers ====================

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;
  void clear() => state = '';
}

final searchQueryProvider =
    NotifierProvider<SearchQueryNotifier, String>(SearchQueryNotifier.new);

final searchResultsProvider = FutureProvider<SearchResult>((ref) async {
  final query = ref.watch(searchQueryProvider);
  if (query.trim().isEmpty) {
    return const SearchResult();
  }
  final repo = ref.watch(searchRepositoryProvider);
  return repo.searchAll(query);
});

class RecentSearchesNotifier extends AsyncNotifier<List<String>> {
  @override
  Future<List<String>> build() async {
    final repo = ref.watch(searchRepositoryProvider);
    return repo.getRecentSearches();
  }

  Future<void> addQuery(String query) async {
    final repo = ref.read(searchRepositoryProvider);
    state = await AsyncValue.guard(() => repo.addRecentSearch(query));
  }

  Future<void> removeQuery(String query) async {
    final repo = ref.read(searchRepositoryProvider);
    state = await AsyncValue.guard(() => repo.removeRecentSearch(query));
  }

  Future<void> clearAll() async {
    final repo = ref.read(searchRepositoryProvider);
    state = await AsyncValue.guard(() async {
      await repo.clearRecentSearches();
      return <String>[];
    });
  }
}

final recentSearchesProvider =
    AsyncNotifierProvider<RecentSearchesNotifier, List<String>>(RecentSearchesNotifier.new);

// ==================== Pinned Playlists Provider ====================

class PinnedPlaylistIdsNotifier extends AsyncNotifier<List<String>> {
  static const String storageKey = 'pinned_playlist_ids';

  static String localKey(String id) => 'local:$id';
  static String ytmKey(String id) => 'ytm:$id';

  @override
  Future<List<String>> build() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(storageKey) ?? const <String>[];
    final seen = <String>{};
    return [
      for (final id in saved)
        if (id.trim().isNotEmpty && seen.add(id.trim())) id.trim(),
    ];
  }

  Future<void> _persist(List<String> ids) async {
    final seen = <String>{};
    final normalized = [
      for (final id in ids)
        if (id.trim().isNotEmpty && seen.add(id.trim())) id.trim(),
    ];
    state = AsyncData(normalized);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(storageKey, normalized);
  }

  Future<void> togglePin(String id) async {
    final current = List<String>.from(
      state.asData?.value ?? await future,
    );
    if (current.contains(id)) {
      current.remove(id);
    } else {
      current.add(id);
    }
    await _persist(current);
  }

  Future<void> unpin(String id) async {
    final normalized = id.trim();
    if (normalized.isEmpty) return;
    final current = List<String>.from(
      state.asData?.value ?? await future,
    );
    if (!current.remove(normalized)) return;
    await _persist(current);
  }

  Future<void> setOrder(List<String> ids) async {
    await _persist(ids);
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    final current = List<String>.from(
      state.asData?.value ?? await future,
    );
    if (oldIndex < 0 || oldIndex >= current.length) return;
    final targetIndex = newIndex.clamp(0, current.length - 1);
    if (targetIndex == oldIndex) return;
    final moved = current.removeAt(oldIndex);
    current.insert(targetIndex, moved);
    await _persist(current);
  }
}

final pinnedPlaylistIdsProvider =
    AsyncNotifierProvider<PinnedPlaylistIdsNotifier, List<String>>(
  PinnedPlaylistIdsNotifier.new,
);
