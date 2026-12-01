import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'album_repository.dart';
import 'artist_repository.dart';
import 'playlist_repository.dart';
import 'song_repository.dart';

class SearchResult {
  const SearchResult({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.genres = const [],
    this.playlists = const [],
  });

  final List<Song> songs;
  final List<ArtistInfo> artists;
  final List<AlbumInfo> albums;
  final List<String> genres;
  final List<PlaylistData> playlists;

  bool get isEmpty =>
      songs.isEmpty &&
      artists.isEmpty &&
      albums.isEmpty &&
      genres.isEmpty &&
      playlists.isEmpty;

  bool get isNotEmpty => !isEmpty;

  int get totalCount =>
      songs.length + artists.length + albums.length + genres.length + playlists.length;
}

class SearchRepository {
  SearchRepository({
    required this.database,
    required this.songRepository,
    required this.albumRepository,
    required this.artistRepository,
    required this.playlistRepository,
  });

  final AppDatabase database;
  final SongRepository songRepository;
  final AlbumRepository albumRepository;
  final ArtistRepository artistRepository;
  final PlaylistRepository playlistRepository;

  static const String _recentSearchesKey = 'recent_search_queries';
  static const int _maxRecentSearches = 10;

  /// Perform a unified database search across all categories
  Future<SearchResult> searchAll(String query, {int limitPerCategory = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return const SearchResult();
    }

    final lowerQuery = trimmed.toLowerCase();

    // Parallel searches in database
    final results = await Future.wait([
      songRepository.searchSongs(trimmed, limit: limitPerCategory),
      artistRepository.searchArtists(trimmed, limit: limitPerCategory),
      albumRepository.searchAlbums(trimmed, limit: limitPerCategory),
      playlistRepository.getAllPlaylists(),
      songRepository.getGenres(),
    ]);

    final songs = results[0] as List<Song>;
    final artists = results[1] as List<ArtistInfo>;
    final albums = results[2] as List<AlbumInfo>;
    final allPlaylists = results[3] as List<PlaylistData>;
    final allGenresMap = results[4] as Map<String, int>;

    // Filter playlists matching query
    final matchedPlaylists = allPlaylists
        .where((p) =>
            p.name.toLowerCase().contains(lowerQuery) ||
            p.description.toLowerCase().contains(lowerQuery))
        .take(limitPerCategory)
        .toList();

    // Filter genres matching query
    final matchedGenres = allGenresMap.keys
        .where((g) => g.toLowerCase().contains(lowerQuery))
        .take(limitPerCategory)
        .toList();

    return SearchResult(
      songs: songs,
      artists: artists,
      albums: albums,
      genres: matchedGenres,
      playlists: matchedPlaylists,
    );
  }

  /// Get list of recent search queries
  Future<List<String>> getRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_recentSearchesKey) ?? [];
  }

  /// Add query to recent searches (deduplicated, latest at top)
  Future<List<String>> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return getRecentSearches();

    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getStringList(_recentSearchesKey) ?? [];

    current.removeWhere((q) => q.toLowerCase() == trimmed.toLowerCase());
    current.insert(0, trimmed);

    if (current.length > _maxRecentSearches) {
      current.removeRange(_maxRecentSearches, current.length);
    }

    await prefs.setStringList(_recentSearchesKey, current);
    return current;
  }

  /// Remove single query from recent searches
  Future<List<String>> removeRecentSearch(String query) async {
    final prefs = await SharedPreferences.getInstance();
    final current = prefs.getStringList(_recentSearchesKey) ?? [];
    current.removeWhere((q) => q.toLowerCase() == query.trim().toLowerCase());
    await prefs.setStringList(_recentSearchesKey, current);
    return current;
  }

  /// Clear all recent searches
  Future<void> clearRecentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_recentSearchesKey);
  }
}

