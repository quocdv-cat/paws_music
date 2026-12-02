import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';

class PlaybackPositionRepository {
  final AppDatabase _db;

  PlaybackPositionRepository(this._db);

  /// Save playback position for a song (skips if songId is not in music_songs)
  Future<void> savePosition(String songId, int positionMs) async {
    await _db.transaction(() async {
      final exists = await (_db.selectOnly(_db.musicSongs)
            ..addColumns([_db.musicSongs.id])
            ..where(_db.musicSongs.id.equals(songId)))
          .getSingleOrNull();
      if (exists == null) {
        return;
      }

      await _db.into(_db.playbackPositions).insertOnConflictUpdate(
            PlaybackPositionsCompanion(
              songId: Value(songId),
              positionMs: Value(positionMs),
              lastUpdated: Value(DateTime.now()),
            ),
          );
    });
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
    if (limit <= 0) return const [];
    final query = _db.select(_db.playbackPositions).join([
      innerJoin(
        _db.musicSongs,
        _db.musicSongs.id.equalsExp(_db.playbackPositions.songId),
      ),
    ])
      ..where(_db.playbackPositions.positionMs.isBiggerThanValue(0))
      ..orderBy([
        OrderingTerm(
          expression: _db.playbackPositions.lastUpdated,
          mode: OrderingMode.desc,
        ),
      ])
      ..limit(limit);

    final rows = await query.get();
    return rows.map((row) {
      final pos = row.readTable(_db.playbackPositions);
      final song = row.readTable(_db.musicSongs);
      return SongWithPosition(
        songId: song.id,
        title: song.title,
        artist: song.artist,
        duration: song.duration,
        position: pos.positionMs,
        artworkPath: song.artworkPath,
      );
    }).toList();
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
