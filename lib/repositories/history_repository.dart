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

  /// Record a song as recently played
  Future<void> recordPlayedSong(String songId) async {
    await _db.into(_db.recentlyPlayedHistory).insert(
      RecentlyPlayedHistoryCompanion(
        songId: Value(songId),
        playedAt: Value(DateTime.now()),
      ),
    );

    // Update lastPlayed in MusicSongs
    await (_db.update(_db.musicSongs)..where((s) => s.id.equals(songId)))
        .write(MusicSongsCompanion(lastPlayed: Value(DateTime.now())));
  }

  /// Get recently played songs (limit to last N)
  Future<List<Song>> getRecentlyPlayedSongs({int limit = 20}) async {
    final rows = await (_db.select(_db.recentlyPlayedHistory)
          ..orderBy([(t) => OrderingTerm(expression: t.playedAt, mode: OrderingMode.desc)])
          ..limit(limit))
        .get();

    final songs = <Song>[];
    final seenIds = <String>{};

    for (final entry in rows) {
      if (seenIds.contains(entry.songId)) continue;
      seenIds.add(entry.songId);

      final song = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.equals(entry.songId)))
          .getSingleOrNull();
      if (song != null) {
        songs.add(Song.fromDriftRow(song));
      }
    }

    return songs;
  }

  /// Get unique recently played songs (no duplicates)
  Future<List<Song>> getUniqueRecentlyPlayedSongs({int limit = 10}) async {
    final allHistory = await (_db.select(_db.recentlyPlayedHistory)
          ..orderBy([(t) => OrderingTerm(expression: t.playedAt, mode: OrderingMode.desc)]))
        .get();

    final songs = <Song>[];
    final seenIds = <String>{};

    for (final entry in allHistory) {
      if (seenIds.contains(entry.songId)) continue;
      if (songs.length >= limit) break;

      seenIds.add(entry.songId);
      final song = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.equals(entry.songId)))
          .getSingleOrNull();
      if (song != null) {
        songs.add(Song.fromDriftRow(song));
      }
    }

    return songs;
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
    final entries = <HistoryEntry>[];

    for (final row in rows) {
      final songRow = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.equals(row.songId)))
          .getSingleOrNull();
      if (songRow != null) {
        entries.add(
          HistoryEntry(
            id: row.id,
            song: Song.fromDriftRow(songRow),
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
    final songs = await _db.select(_db.musicSongs).get();
    var totalMs = 0;
    for (final song in songs) {
      if (song.playCount > 0 && song.duration > 0) {
        totalMs += song.playCount * song.duration;
      }
    }
    return totalMs;
  }

  /// Get history size
  Future<int> getHistoryCount() async {
    final rows = await _db.select(_db.recentlyPlayedHistory).get();
    return rows.length;
  }
}
