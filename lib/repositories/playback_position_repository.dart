import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';

class PlaybackPositionRepository {
  final AppDatabase _db;

  PlaybackPositionRepository(this._db);

  /// Save playback position for a song
  Future<void> savePosition(String songId, int positionMs) async {
    await _db.into(_db.playbackPositions).insertOnConflictUpdate(
      PlaybackPositionsCompanion(
        songId: Value(songId),
        positionMs: Value(positionMs),
        lastUpdated: Value(DateTime.now()),
      ),
    );
  }

  /// Get playback position for a song
  Future<int?> getPosition(String songId) async {
    final row = await (_db.select(_db.playbackPositions)
          ..where((p) => p.songId.equals(songId)))
        .getSingleOrNull();
    return row?.positionMs;
  }

  /// Get all playback positions
  Future<Map<String, int>> getAllPositions() async {
    final rows = await _db.select(_db.playbackPositions).get();
    return {for (final row in rows) row.songId: row.positionMs};
  }

  /// Clear position for a song
  Future<void> clearPosition(String songId) async {
    await (_db.delete(_db.playbackPositions)
          ..where((p) => p.songId.equals(songId)))
        .go();
  }

  /// Clear all positions
  Future<void> clearAllPositions() async {
    await _db.delete(_db.playbackPositions).go();
  }

  /// Get recently played songs with positions (for "Continue Listening")
  Future<List<SongWithPosition>> getRecentlyPlayedWithPositions({int limit = 10}) async {
    final rows = await (_db.select(_db.playbackPositions)
          ..where((p) => p.positionMs.isBiggerThanValue(0))
          ..orderBy([(t) => OrderingTerm(expression: t.lastUpdated, mode: OrderingMode.desc)])
          ..limit(limit))
        .get();

    if (rows.isEmpty) return const [];
    final songIds = rows.map((r) => r.songId).toSet().toList();
    final songRows = await (_db.select(_db.musicSongs)
          ..where((s) => s.id.isIn(songIds)))
        .get();
    final songsById = {for (final s in songRows) s.id: s};

    final result = <SongWithPosition>[];
    for (final row in rows) {
      final song = songsById[row.songId];
      if (song != null && row.positionMs > 0) {
        result.add(
          SongWithPosition(
            songId: song.id,
            title: song.title,
            artist: song.artist,
            duration: song.duration,
            position: row.positionMs,
            artworkPath: song.artworkPath,
          ),
        );
      }
    }
    return result;
  }
}

class SongWithPosition {
  final String songId;
  final String title;
  final String artist;
  final int duration;
  final int position;
  final String? artworkPath;

  SongWithPosition({
    required this.songId,
    required this.title,
    required this.artist,
    required this.duration,
    required this.position,
    this.artworkPath,
  });

  double get progress => duration > 0 ? (position / duration).clamp(0.0, 1.0) : 0.0;
}
