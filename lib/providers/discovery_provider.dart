import 'package:flutter_riverpod/flutter_riverpod.dart';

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
