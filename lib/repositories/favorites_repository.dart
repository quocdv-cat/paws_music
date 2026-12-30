import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';

class FavoritesRepository {
  final AppDatabase _db;

  FavoritesRepository(this._db);

  /// Get all favorite songs
  Future<List<Song>> getFavoriteSongs() async {
    final rows = await (_db.select(_db.musicSongs)
          ..where((s) => s.isFavorite.equals(true))
          ..orderBy([(t) => OrderingTerm(expression: t.dateAdded, mode: OrderingMode.desc)]))
        .get();
    return rows.map((row) => Song.fromDriftRow(row)).toList();
  }

  /// Toggle favorite status for a song
  Future<void> toggleFavorite(String songId) async {
    await _db.transaction(() async {
      final song = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.equals(songId)))
          .getSingleOrNull();
      if (song != null) {
        await (_db.update(_db.musicSongs)..where((s) => s.id.equals(songId)))
            .write(MusicSongsCompanion(isFavorite: Value(!song.isFavorite)));
      }
    });
  }

  /// Set favorite status explicitly
  Future<void> setFavorite(String songId, bool isFavorite) async {
    await (_db.update(_db.musicSongs)..where((s) => s.id.equals(songId)))
        .write(MusicSongsCompanion(isFavorite: Value(isFavorite)));
  }

  /// Get count of favorite songs
  Future<int> getFavoritesCount() async {
    final countCol = _db.musicSongs.id.count();
    final row = await (_db.selectOnly(_db.musicSongs)
          ..addColumns([countCol])
          ..where(_db.musicSongs.isFavorite.equals(true)))
        .getSingle();
    return row.read(countCol) ?? 0;
  }

  /// Check if a song is favorite
  Future<bool> isFavorite(String songId) async {
    final song = await (_db.select(_db.musicSongs)
          ..where((s) => s.id.equals(songId)))
        .getSingleOrNull();
    return song?.isFavorite ?? false;
  }

  /// Clear all favorites
  Future<void> clearAllFavorites() async {
    await (_db.update(_db.musicSongs)..where((s) => s.isFavorite.equals(true)))
        .write(const MusicSongsCompanion(isFavorite: Value(false)));
  }
}
