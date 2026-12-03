import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';

enum HistoryPeriod {
  today,
  thisWeek,
  thisMonth,
  allTime,
}

class HistoryEntry {
  const HistoryEntry({
    required this.id,
    required this.song,
    required this.playedAt,
  });

  final int id;
  final Song song;
  final DateTime playedAt;
}

class HistoryRepository {
  final AppDatabase _db;

  HistoryRepository(this._db);

  /// Record a song as recently played (no-op if song is not in music_songs, e.g., unpersisted ytm:// stream)
  Future<void> recordPlayedSong(String songId) async {
    await _db.transaction(() async {
      final existingSong = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.equals(songId)))
          .getSingleOrNull();
      if (existingSong == null) {
        return;
      }

      final now = DateTime.now();
      await _db.into(_db.recentlyPlayedHistory).insert(
            RecentlyPlayedHistoryCompanion(
              songId: Value(songId),
              playedAt: Value(now),
            ),
          );

      // Update lastPlayed in MusicSongs
      await (_db.update(_db.musicSongs)..where((s) => s.id.equals(songId)))
          .write(MusicSongsCompanion(lastPlayed: Value(now)));
    });
  }

  /// Batch-fetch songs by IDs to avoid N+1 database queries.
  Future<Map<String, Song>> _fetchSongsByIds(Iterable<String> songIds) async {
    final uniqueIds = songIds.toSet().toList();
    if (uniqueIds.isEmpty) return const {};
    final map = <String, Song>{};
    for (var i = 0; i < uniqueIds.length; i += 400) {
      final end = (i + 400).clamp(0, uniqueIds.length);
      final chunk = uniqueIds.sublist(i, end);
      final rows = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.isIn(chunk)))
          .get();
      for (final row in rows) {
        map[row.id] = Song.fromDriftRow(row);
      }
    }
    return map;
  }

  /// Get recently played songs, deduplicated by song_id before applying LIMIT
  Future<List<Song>> getRecentlyPlayedSongs({int limit = 20}) async {
    if (limit <= 0) return const [];
    final rows = await _db.customSelect(
      '''
      SELECT m.*
      FROM music_songs m
      INNER JOIN (
        SELECT song_id, MAX(played_at) AS max_played
        FROM recently_played_history
        GROUP BY song_id
      ) h ON h.song_id = m.id
      ORDER BY h.max_played DESC
      LIMIT ?
      ''',
      variables: [Variable.withInt(limit)],
      readsFrom: {_db.recentlyPlayedHistory, _db.musicSongs},
    ).get();

    return rows
        .map((row) => Song.fromDriftRow(_db.musicSongs.map(row.data)))
        .toList();
  }

  /// Get unique recently played songs (no duplicates)
  Future<List<Song>> getUniqueRecentlyPlayedSongs({int limit = 10}) {
    return getRecentlyPlayedSongs(limit: limit);
  }

  /// Get history entries filtered by period
  Future<List<HistoryEntry>> getHistoryEntriesByPeriod(HistoryPeriod period) async {
    final now = DateTime.now();
    DateTime? startDate;

    switch (period) {
      case HistoryPeriod.today:
        startDate = DateTime(now.year, now.month, now.day);
      case HistoryPeriod.thisWeek:
        // Start of week (Monday)
        startDate = DateTime(now.year, now.month, now.day - (now.weekday - 1));
      case HistoryPeriod.thisMonth:
        startDate = DateTime(now.year, now.month, 1);
      case HistoryPeriod.allTime:
        startDate = null;
    }

    final query = _db.select(_db.recentlyPlayedHistory)
      ..orderBy([(t) => OrderingTerm(expression: t.playedAt, mode: OrderingMode.desc)]);

    if (startDate != null) {
      query.where((t) => t.playedAt.isBiggerOrEqualValue(startDate!));
    }

    final rows = await query.get();
    final songsById = await _fetchSongsByIds(rows.map((r) => r.songId));
    final entries = <HistoryEntry>[];

    for (final row in rows) {
      final song = songsById[row.songId];
      if (song != null) {
        entries.add(
          HistoryEntry(
            id: row.id,
            song: song,
            playedAt: row.playedAt,
          ),
        );
      }
    }

    return entries;
  }

  /// Delete specific history entry by id
  Future<void> deleteHistoryEntry(int id) async {
    await (_db.delete(_db.recentlyPlayedHistory)..where((h) => h.id.equals(id))).go();
  }

  /// Clear all history
  Future<void> clearAllHistory() async {
    await _db.delete(_db.recentlyPlayedHistory).go();
  }

  /// Clear history for a specific song
  Future<void> clearSongHistory(String songId) async {
    await (_db.delete(_db.recentlyPlayedHistory)
          ..where((h) => h.songId.equals(songId)))
        .go();
  }

  /// Get play timestamps for a specific song
  Future<List<DateTime>> getPlayHistoryForSong(String songId) async {
    final rows = await (_db.select(_db.recentlyPlayedHistory)
          ..where((h) => h.songId.equals(songId))
          ..orderBy([(t) => OrderingTerm(expression: t.playedAt, mode: OrderingMode.desc)]))
        .get();
    return rows.map((r) => r.playedAt).toList();
  }

  /// Get total listening time in milliseconds
  Future<int> getTotalListeningTimeMs() async {
    // Aggregate in SQLite instead of loading the full music_songs table into RAM.
    final row = await _db.customSelect(
      'SELECT COALESCE(SUM(play_count * duration), 0) AS total_ms '
      'FROM music_songs WHERE play_count > 0 AND duration > 0',
      readsFrom: {_db.musicSongs},
    ).getSingle();
    return row.read<int>('total_ms');
  }

  /// Get history size (inner-joined with music_songs)
  Future<int> getHistoryCount() async {
    final countCol = _db.recentlyPlayedHistory.id.count();
    final row = await (_db.selectOnly(_db.recentlyPlayedHistory)
          ..addColumns([countCol])
          ..join([
            innerJoin(
              _db.musicSongs,
              _db.musicSongs.id.equalsExp(_db.recentlyPlayedHistory.songId),
            ),
          ]))
        .getSingle();
    return row.read(countCol) ?? 0;
  }
}
