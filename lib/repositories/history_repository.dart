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

class DailyListeningActivity {
  const DailyListeningActivity({
    required this.date,
    required this.playCount,
    required this.listeningTimeMs,
  });

  final DateTime date;
  final int playCount;
  final int listeningTimeMs;

  double get minutes => listeningTimeMs / 60000.0;
}

class ListeningInsights {
  const ListeningInsights({
    required this.currentStreakDays,
    required this.longestStreakDays,
    required this.dailyActivity,
    required this.totalPlaysInPeriod,
    required this.totalTimeMsInPeriod,
    this.peakListeningHour,
    this.peakHourPlayCount = 0,
    this.activeDaysCount = 0,
  });

  final int currentStreakDays;
  final int longestStreakDays;
  final List<DailyListeningActivity> dailyActivity;
  final int totalPlaysInPeriod;
  final int totalTimeMsInPeriod;
  final int? peakListeningHour;
  final int peakHourPlayCount;
  final int activeDaysCount;

  String get formattedPeakHour {
    final hour = peakListeningHour;
    if (hour == null) return '--';
    final period = hour >= 12 ? 'PM' : 'AM';
    final hour12 = hour % 12 == 0 ? 12 : hour % 12;
    return '$hour12 $period';
  }
}

class HistoryRepository {
  static const int defaultHistoryPageLimit = 500;
  static const int defaultMaxHistoryEntries = 5000;

  final AppDatabase _db;
  final int maxHistoryEntries;

  HistoryRepository(
    this._db, {
    this.maxHistoryEntries = defaultMaxHistoryEntries,
  });

  /// Record a song as recently played (no-op if song is not in music_songs, e.g., unpersisted ytm:// stream)
  /// and atomically prune oldest rows beyond [maxHistoryEntries] (P3-4).
  Future<void> recordPlayedSong(String songId, {DateTime? playedAt}) async {
    await _db.transaction(() async {
      final existingSong = await (_db.select(_db.musicSongs)
            ..where((s) => s.id.equals(songId)))
          .getSingleOrNull();
      if (existingSong == null) {
        return;
      }

      final timestamp = playedAt ?? DateTime.now();
      await _db.into(_db.recentlyPlayedHistory).insert(
            RecentlyPlayedHistoryCompanion(
              songId: Value(songId),
              playedAt: Value(timestamp),
            ),
          );

      // Update lastPlayed in MusicSongs
      await (_db.update(_db.musicSongs)..where((s) => s.id.equals(songId)))
          .write(MusicSongsCompanion(lastPlayed: Value(timestamp)));

      if (maxHistoryEntries > 0) {
        await _pruneExcessHistoryInTx(maxHistoryEntries);
      }
    });
  }

  /// Explicitly prunes oldest rows in `recently_played_history` exceeding
  /// [maxEntries] (defaults to [maxHistoryEntries]) inside a transaction.
  /// Returns the number of deleted rows.
  Future<int> pruneExcessHistory({int? maxEntries}) async {
    final cap = maxEntries ?? maxHistoryEntries;
    if (cap <= 0) return 0;
    return _db.transaction(() => _pruneExcessHistoryInTx(cap));
  }

  Future<int> _pruneExcessHistoryInTx(int cap) async {
    final countRow = await _db
        .customSelect(
          'SELECT COUNT(*) AS c FROM recently_played_history',
          readsFrom: {_db.recentlyPlayedHistory},
        )
        .getSingle();
    final total = countRow.read<int>('c');
    if (total <= cap) return 0;

    await _db.customStatement(
      'DELETE FROM recently_played_history '
      'WHERE id NOT IN ('
      '  SELECT id FROM recently_played_history '
      '  ORDER BY played_at DESC, id DESC '
      '  LIMIT ?'
      ')',
      [cap],
    );
    return total - cap;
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

  /// Get history entries filtered by period with bounded pagination so large
  /// histories (`allTime` or heavy monthly listening) never decode unbounded rows.
  Future<List<HistoryEntry>> getHistoryEntriesByPeriod(
    HistoryPeriod period, {
    int limit = defaultHistoryPageLimit,
    int offset = 0,
  }) async {
    if (limit <= 0) return const [];
    final safeOffset = offset < 0 ? 0 : offset;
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

    final query = _db.select(_db.recentlyPlayedHistory).join([
      innerJoin(
        _db.musicSongs,
        _db.musicSongs.id.equalsExp(_db.recentlyPlayedHistory.songId),
      ),
    ])
      ..orderBy([
        OrderingTerm(
          expression: _db.recentlyPlayedHistory.playedAt,
          mode: OrderingMode.desc,
        ),
        OrderingTerm(
          expression: _db.recentlyPlayedHistory.id,
          mode: OrderingMode.desc,
        ),
      ])
      ..limit(limit, offset: safeOffset);

    if (startDate != null) {
      query.where(
        _db.recentlyPlayedHistory.playedAt.isBiggerOrEqualValue(startDate),
      );
    }

    final rows = await query.get();
    return [
      for (final row in rows)
        HistoryEntry(
          id: row.readTable(_db.recentlyPlayedHistory).id,
          song: Song.fromDriftRow(row.readTable(_db.musicSongs)),
          playedAt: row.readTable(_db.recentlyPlayedHistory).playedAt,
        ),
    ];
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

  static DateTime? _parseLocalDayKey(String? raw) {
    if (raw == null) return null;
    final parts = raw.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  /// Computes listening streaks, daily activity over the last [days] days,
  /// and peak listening hour via SQLite `GROUP BY` aggregations so large
  /// histories never decode unbounded raw rows into Dart memory.
  Future<ListeningInsights> getListeningInsights({
    int days = 14,
    DateTime? nowOverride,
  }) async {
    final safeDays = days.clamp(1, 90);
    final now = (nowOverride ?? DateTime.now()).toLocal();
    final today = DateTime(now.year, now.month, now.day);
    final periodStart =
        DateTime(today.year, today.month, today.day - (safeDays - 1));
    final periodEndExclusive = DateTime(today.year, today.month, today.day + 1);
    final periodStartSec = periodStart.millisecondsSinceEpoch ~/ 1000;
    final periodEndSec = periodEndExclusive.millisecondsSinceEpoch ~/ 1000;

    // 1. Bounded daily buckets within [periodStart, today] (<= 90 rows).
    final dailyRows = await _db.customSelect(
      '''
      SELECT
        strftime('%Y-%m-%d', h.played_at, 'unixepoch', 'localtime') AS local_day,
        COUNT(*) AS play_count,
        COALESCE(SUM(CASE WHEN m.duration > 0 THEN m.duration ELSE 0 END), 0) AS total_ms
      FROM recently_played_history h
      INNER JOIN music_songs m ON m.id = h.song_id
      WHERE h.played_at >= ? AND h.played_at < ?
      GROUP BY local_day
      ''',
      variables: [
        Variable.withInt(periodStartSec),
        Variable.withInt(periodEndSec),
      ],
      readsFrom: {_db.recentlyPlayedHistory, _db.musicSongs},
    ).get();

    final dailyPlays = <DateTime, int>{};
    final dailyMs = <DateTime, int>{};
    for (final row in dailyRows) {
      final day = _parseLocalDayKey(row.readNullable<String>('local_day'));
      if (day == null) continue;
      dailyPlays[day] = row.read<int>('play_count');
      dailyMs[day] = row.read<int>('total_ms');
    }

    // 2. Peak listening hour via SQLite GROUP BY + LIMIT 1 (<= 1 row).
    final peakHourRow = await _db.customSelect(
      '''
      SELECT
        CAST(strftime('%H', h.played_at, 'unixepoch', 'localtime') AS INTEGER) AS local_hour,
        COUNT(*) AS play_count
      FROM recently_played_history h
      INNER JOIN music_songs m ON m.id = h.song_id
      GROUP BY local_hour
      ORDER BY play_count DESC, local_hour ASC
      LIMIT 1
      ''',
      readsFrom: {_db.recentlyPlayedHistory, _db.musicSongs},
    ).getSingleOrNull();

    final int? peakHour = peakHourRow?.readNullable<int>('local_hour');
    final int peakHourCount = peakHourRow?.read<int>('play_count') ?? 0;

    // 3. Distinct active local calendar days (1 row per active day, sorted).
    final activeDayRows = await _db.customSelect(
      '''
      SELECT DISTINCT
        strftime('%Y-%m-%d', h.played_at, 'unixepoch', 'localtime') AS local_day
      FROM recently_played_history h
      INNER JOIN music_songs m ON m.id = h.song_id
      ORDER BY local_day ASC
      ''',
      readsFrom: {_db.recentlyPlayedHistory, _db.musicSongs},
    ).get();

    final activeDays = <DateTime>{};
    final sortedDays = <DateTime>[];
    for (final row in activeDayRows) {
      final day = _parseLocalDayKey(row.readNullable<String>('local_day'));
      if (day != null && activeDays.add(day)) {
        sortedDays.add(day);
      }
    }

    // Compute longest streak across all recorded active days.
    var longestStreak = 0;
    var runningStreak = 0;
    DateTime? prevDay;
    for (final day in sortedDays) {
      if (prevDay != null &&
          day == DateTime(prevDay.year, prevDay.month, prevDay.day + 1)) {
        runningStreak++;
      } else {
        runningStreak = 1;
      }
      if (runningStreak > longestStreak) {
        longestStreak = runningStreak;
      }
      prevDay = day;
    }

    // Compute current streak ending today (or yesterday if nothing played today yet).
    var currentStreak = 0;
    final yesterday = DateTime(today.year, today.month, today.day - 1);
    DateTime? cursor;
    if (activeDays.contains(today)) {
      cursor = today;
    } else if (activeDays.contains(yesterday)) {
      cursor = yesterday;
    }
    while (cursor != null && activeDays.contains(cursor)) {
      currentStreak++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }

    // Build chronological daily buckets for the requested window.
    final dailyActivity = <DailyListeningActivity>[];
    var totalPlays = 0;
    var totalTimeMs = 0;
    for (var i = 0; i < safeDays; i++) {
      final day = DateTime(
        periodStart.year,
        periodStart.month,
        periodStart.day + i,
      );
      final plays = dailyPlays[day] ?? 0;
      final ms = dailyMs[day] ?? 0;
      totalPlays += plays;
      totalTimeMs += ms;
      dailyActivity.add(
        DailyListeningActivity(
          date: day,
          playCount: plays,
          listeningTimeMs: ms,
        ),
      );
    }

    return ListeningInsights(
      currentStreakDays: currentStreak,
      longestStreakDays: longestStreak,
      dailyActivity: dailyActivity,
      totalPlaysInPeriod: totalPlays,
      totalTimeMsInPeriod: totalTimeMs,
      peakListeningHour: peakHour,
      peakHourPlayCount: peakHourCount,
      activeDaysCount: activeDays.length,
    );
  }
}
