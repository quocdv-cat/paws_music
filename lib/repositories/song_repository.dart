import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'lyrics_repository.dart';

enum DuplicateMatchReason {
  exactPath,
  contentUriAndPath,
  metadataFingerprint,
}

class DuplicateGroup {
  const DuplicateGroup({
    required this.canonical,
    required this.duplicates,
    required this.reason,
  });

  final Song canonical;
  final List<Song> duplicates;
  final DuplicateMatchReason reason;
}

class SongRepository {
  SongRepository(this.database, {this._lyricsRepository});

  final AppDatabase database;
  final LyricsRepository? _lyricsRepository;

  static const int _chunkSize = 400;

  static bool isRemoteOrContentUri(String path) {
    final lower = path.trim().toLowerCase();
    return lower.startsWith('ytm://') ||
        lower.startsWith('content://') ||
        lower.startsWith('http://') ||
        lower.startsWith('https://');
  }

  static String escapeLikePattern(String raw) {
    final escaped = raw
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
    return '%$escaped%';
  }

  static bool _isDefaultTag(String value, String defaultValue) {
    final trimmed = value.trim();
    return trimmed.isEmpty ||
        trimmed == defaultValue ||
        trimmed == '<unknown>';
  }

  static String _pickTag(String existing, String incoming, String defaultValue) {
    if (!_isDefaultTag(existing, defaultValue)) {
      return existing;
    }
    if (!_isDefaultTag(incoming, defaultValue)) {
      return incoming;
    }
    return existing.trim().isEmpty ? defaultValue : existing;
  }

  Future<void> _deleteLyricsBestEffort(Iterable<String> songIds) async {
    final ownsRepo = _lyricsRepository == null;
    final repo = _lyricsRepository ?? LyricsRepository();
    try {
      for (final id in songIds) {
        try {
          await repo.deleteLyricsForSong(id);
        } catch (_) {
          // Best-effort cleanup; do not fail DB mutations if filesystem/path_provider fails
        }
      }
    } finally {
      if (ownsRepo) {
        repo.close();
      }
    }
  }

  Future<List<Song>> getAllSongs() async {
    final rows = await (database.select(database.musicSongs)
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<int> getSongCount() async {
    final countCol = database.musicSongs.id.count();
    final row = await (database.selectOnly(database.musicSongs)
          ..addColumns([countCol]))
        .getSingle();
    return row.read(countCol) ?? 0;
  }

  Future<List<Song>> getSongsPage({
    required int limit,
    required int offset,
    String sortBy = 'title',
    bool ascending = true,
  }) async {
    if (limit <= 0) return const [];
    final safeOffset = offset < 0 ? 0 : offset;
    final mode = ascending ? OrderingMode.asc : OrderingMode.desc;

    final rows = await (database.select(database.musicSongs)
          ..orderBy([
            (tbl) => switch (sortBy) {
                  'dateAdded' ||
                  'date_added' ||
                  'recentlyAdded' =>
                    OrderingTerm(expression: tbl.dateAdded, mode: mode),
                  'playCount' ||
                  'play_count' ||
                  'mostPlayed' =>
                    OrderingTerm(expression: tbl.playCount, mode: mode),
                  'artist' => OrderingTerm(expression: tbl.artist, mode: mode),
                  'album' => OrderingTerm(expression: tbl.album, mode: mode),
                  'duration' => OrderingTerm(expression: tbl.duration, mode: mode),
                  _ => OrderingTerm(expression: tbl.title, mode: mode),
                },
            (tbl) => OrderingTerm(expression: tbl.id, mode: OrderingMode.asc),
          ])
          ..limit(limit, offset: safeOffset))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<Song?> getSongById(String id) async {
    final row = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.id.equals(id)))
        .getSingleOrNull();

    return row == null ? null : Song.fromDriftRow(row);
  }

  /// Hydrates [Song] rows for the ordered list of [ids] using chunked SQL queries,
  /// preserving the requested ID order.
  Future<List<Song>> getSongsByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final uniqueIds = ids.toSet().toList();
    final byId = <String, Song>{};
    for (var i = 0; i < uniqueIds.length; i += _chunkSize) {
      final end = (i + _chunkSize).clamp(0, uniqueIds.length);
      final chunk = uniqueIds.sublist(i, end);
      final rows = await (database.select(database.musicSongs)
            ..where((tbl) => tbl.id.isIn(chunk)))
          .get();
      for (final row in rows) {
        byId[row.id] = Song.fromDriftRow(row);
      }
    }
    return [
      for (final id in ids) ?byId[id],
    ];
  }

  /// Queries a paginated slice matching [query] against title, artist, or album.
  Future<List<Song>> searchSongsPage({
    required String query,
    required int limit,
    required int offset,
    String sortBy = 'title',
    bool ascending = true,
  }) async {
    if (limit <= 0) return const [];
    final trimmed = query.trim();
    if (trimmed.isEmpty) {
      return getSongsPage(
        limit: limit,
        offset: offset,
        sortBy: sortBy,
        ascending: ascending,
      );
    }
    final pattern = '%$trimmed%';
    final safeOffset = offset < 0 ? 0 : offset;
    final mode = ascending ? OrderingMode.asc : OrderingMode.desc;

    final rows = await (database.select(database.musicSongs)
          ..where((tbl) =>
              tbl.title.like(pattern) |
              tbl.artist.like(pattern) |
              tbl.album.like(pattern))
          ..orderBy([
            (tbl) => switch (sortBy) {
                  'dateAdded' ||
                  'date_added' ||
                  'recentlyAdded' =>
                    OrderingTerm(expression: tbl.dateAdded, mode: mode),
                  'playCount' ||
                  'play_count' ||
                  'mostPlayed' =>
                    OrderingTerm(expression: tbl.playCount, mode: mode),
                  'artist' => OrderingTerm(expression: tbl.artist, mode: mode),
                  'album' => OrderingTerm(expression: tbl.album, mode: mode),
                  'duration' => OrderingTerm(expression: tbl.duration, mode: mode),
                  _ => OrderingTerm(expression: tbl.title, mode: mode),
                },
            (tbl) => OrderingTerm(expression: tbl.id, mode: OrderingMode.asc),
          ])
          ..limit(limit, offset: safeOffset))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Expression<bool> _isDownloadedPredicate(MusicSongs tbl) =>
      tbl.id.like('local_ytm_%') |
      tbl.filePath.like('%/downloads/%') |
      tbl.filePath.like(r'%\downloads\%');

  Future<int> getDownloadedSongCount() async {
    final countCol = database.musicSongs.id.count();
    final row = await (database.selectOnly(database.musicSongs)
          ..where(_isDownloadedPredicate(database.musicSongs))
          ..addColumns([countCol]))
        .getSingle();
    return row.read(countCol) ?? 0;
  }

  Future<int> getLocalDeviceSongCount() async {
    final countCol = database.musicSongs.id.count();
    final tbl = database.musicSongs;
    final row = await (database.selectOnly(tbl)
          ..where(_isDownloadedPredicate(tbl).not() &
              tbl.filePath.like('ytm://%').not())
          ..addColumns([countCol]))
        .getSingle();
    return row.read(countCol) ?? 0;
  }

  Future<List<Song>> getDownloadedSongs({
    int limit = 500,
    int offset = 0,
  }) async {
    if (limit <= 0) return const [];
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await (database.select(database.musicSongs)
          ..where(_isDownloadedPredicate)
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
            (tbl) => OrderingTerm(expression: tbl.id, mode: OrderingMode.asc),
          ])
          ..limit(limit, offset: safeOffset))
        .get();
    return rows.map(Song.fromDriftRow).toList();
  }

  Future<Set<String>> getDownloadedSongIds() async {
    final query = database.selectOnly(database.musicSongs)
      ..where(_isDownloadedPredicate(database.musicSongs))
      ..addColumns([database.musicSongs.id]);
    final rows = await query.get();
    return {
      for (final row in rows) ?row.read(database.musicSongs.id),
    };
  }

  /// Resolves bounded local Smart Queue recommendations via SQL without loading
  /// the entire `music_songs` table into Dart memory.
  Future<List<Song>> getSmartQueueCandidates({
    required String seedArtist,
    required String seedGenre,
    Set<String> excludeIds = const {},
    Set<String> excludePaths = const {},
    int limit = 15,
  }) async {
    if (limit <= 0) return const [];
    final trimmedArtist = seedArtist.trim();
    final trimmedGenre = seedGenre.trim();
    final seenIds = <String>{...excludeIds};
    final seenPaths = <String>{...excludePaths};
    final results = <Song>[];

    bool accept(Song song) {
      if (song.duration <= 0 || song.filePath.trim().isEmpty) return false;
      if (!seenIds.add(song.id) || !seenPaths.add(song.filePath)) return false;
      results.add(song);
      return results.length >= limit;
    }

    if (trimmedArtist.isNotEmpty || trimmedGenre.isNotEmpty) {
      final matching = await (database.select(database.musicSongs)
            ..where((tbl) {
              var cond = tbl.duration.isBiggerThanValue(0) &
                  tbl.filePath.equals('').not();
              Expression<bool>? matchExpr;
              if (trimmedArtist.isNotEmpty) {
                matchExpr = tbl.artist.lower().equals(trimmedArtist.toLowerCase());
              }
              if (trimmedGenre.isNotEmpty) {
                final genreExpr =
                    tbl.genre.lower().equals(trimmedGenre.toLowerCase());
                matchExpr = matchExpr == null ? genreExpr : (matchExpr | genreExpr);
              }
              return cond & (matchExpr ?? const Constant(false));
            })
            ..limit(limit * 3 + excludeIds.length))
          .get();

      for (final row in matching) {
        if (accept(Song.fromDriftRow(row))) return results;
      }
    }

    if (results.isEmpty) {
      final fallbackLimit = limit.clamp(1, 10);
      final general = await (database.select(database.musicSongs)
            ..where((tbl) =>
                tbl.duration.isBiggerThanValue(0) &
                tbl.filePath.equals('').not())
            ..orderBy([
              (tbl) => OrderingTerm(expression: tbl.playCount, mode: OrderingMode.desc),
              (tbl) => OrderingTerm(expression: tbl.dateAdded, mode: OrderingMode.desc),
            ])
            ..limit(fallbackLimit * 3 + excludeIds.length))
          .get();

      for (final row in general) {
        final s = Song.fromDriftRow(row);
        if (accept(s) || results.length >= fallbackLimit) break;
      }
    }

    return results;
  }

  Future<void> upsertSongs(List<Song> songs) async {
    if (songs.isEmpty) {
      return;
    }

    // Deduplicate incoming batch by ID (last wins for file metadata)
    final incomingById = <String, Song>{};
    for (final song in songs) {
      incomingById[song.id] = song;
    }
    final uniqueSongs = incomingById.values.toList();
    final incomingIds = incomingById.keys.toList();

    await database.transaction(() async {
      final existingById = <String, MusicSong>{};
      for (var i = 0; i < incomingIds.length; i += _chunkSize) {
        final end = (i + _chunkSize).clamp(0, incomingIds.length);
        final chunk = incomingIds.sublist(i, end);
        final rows = await (database.select(database.musicSongs)
              ..where((tbl) => tbl.id.isIn(chunk)))
            .get();
        for (final row in rows) {
          existingById[row.id] = row;
        }
      }

      final toInsert = <MusicSongsCompanion>[];
      final toUpdate = <MusicSongsCompanion>[];

      for (final song in uniqueSongs) {
        final existing = existingById[song.id];
        if (existing == null) {
          toInsert.add(song.toCompanion());
          continue;
        }

        final existingArtwork = existing.artworkPath;
        final preservedArtwork =
            (existingArtwork != null && existingArtwork.trim().isNotEmpty)
                ? existingArtwork
                : song.artworkPath;

        toUpdate.add(
          MusicSongsCompanion(
            id: Value(song.id),
            title: Value(_pickTag(existing.title, song.title, 'Unknown Title')),
            artist: Value(_pickTag(existing.artist, song.artist, 'Unknown Artist')),
            album: Value(_pickTag(existing.album, song.album, 'Unknown Album')),
            albumArtist: Value(
              _pickTag(existing.albumArtist, song.albumArtist, 'Unknown Artist'),
            ),
            genre: Value(_pickTag(existing.genre, song.genre, 'Unknown Genre')),
            year: Value(existing.year > 0 ? existing.year : song.year),
            trackNumber: Value(
              existing.trackNumber > 0 ? existing.trackNumber : song.trackNumber,
            ),
            discNumber: Value(
              existing.discNumber > 0 ? existing.discNumber : song.discNumber,
            ),
            duration: Value(
              song.duration > 0 ? song.duration : existing.duration,
            ),
            filePath: Value(song.filePath),
            fileName: Value(song.fileName),
            format: Value(song.format),
            bitrate: Value(song.bitrate > 0 ? song.bitrate : existing.bitrate),
            sampleRate: Value(
              song.sampleRate > 0 ? song.sampleRate : existing.sampleRate,
            ),
            fileSize: Value(
              song.fileSize > 0 ? song.fileSize : existing.fileSize,
            ),
            artworkPath: Value(preservedArtwork),
            dateAdded: Value(existing.dateAdded),
            lastPlayed: Value(existing.lastPlayed),
            playCount: Value(existing.playCount),
            isFavorite: Value(existing.isFavorite),
          ),
        );
      }

      await database.batch((batch) {
        if (toInsert.isNotEmpty) {
          batch.insertAll(
            database.musicSongs,
            toInsert,
            mode: InsertMode.insertOrIgnore,
          );
        }
        for (final companion in toUpdate) {
          batch.update(
            database.musicSongs,
            companion,
            where: (tbl) => tbl.id.equals(companion.id.value),
          );
        }
      });
    });
  }

  Future<void> deleteSong(String id) async {
    await database.transaction(() async {
      await (database.delete(database.musicSongs)
            ..where((tbl) => tbl.id.equals(id)))
          .go();
    });
    await _deleteLyricsBestEffort([id]);
  }

  Future<void> toggleFavorite(String id, bool isFavorite) async {
    await database.transaction(() async {
      await (database.update(database.musicSongs)
            ..where((tbl) => tbl.id.equals(id)))
          .write(
        MusicSongsCompanion(
          isFavorite: Value(isFavorite),
        ),
      );
    });
  }

  Future<List<Song>> getSongsByAlbum(String albumName) async {
    final trimmed = albumName.trim();
    final key = trimmed.isEmpty ? 'Unknown Album' : trimmed;
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => key == 'Unknown Album'
              ? (tbl.album.trim().equals('') |
                  tbl.album.trim().equals('Unknown Album'))
              : tbl.album.trim().equals(key))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getSongsByArtist(String artistName) async {
    final trimmed = artistName.trim();
    final key = trimmed.isEmpty ? 'Unknown Artist' : trimmed;
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => key == 'Unknown Artist'
              ? (tbl.artist.trim().equals('') |
                  tbl.artist.trim().equals('Unknown Artist'))
              : tbl.artist.trim().equals(key))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getSongsByGenre(String genreName) async {
    final trimmed = genreName.trim();
    final key = trimmed.isEmpty ? 'Unknown Genre' : trimmed;
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => key == 'Unknown Genre'
              ? (tbl.genre.trim().equals('') |
                  tbl.genre.trim().equals('Unknown Genre'))
              : tbl.genre.trim().equals(key))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> searchSongs(String query, {int limit = 30}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];
    final searchPattern = escapeLikePattern(trimmed);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) =>
              tbl.title.like(searchPattern, escapeChar: r'\') |
              tbl.artist.like(searchPattern, escapeChar: r'\') |
              tbl.album.like(searchPattern, escapeChar: r'\'))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.playCount, mode: OrderingMode.desc),
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ])
          ..limit(limit))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getMostPlayedSongsByArtist(String artistName, {int limit = 5}) async {
    final trimmed = artistName.trim();
    final key = trimmed.isEmpty ? 'Unknown Artist' : trimmed;
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => key == 'Unknown Artist'
              ? (tbl.artist.trim().equals('') |
                  tbl.artist.trim().equals('Unknown Artist'))
              : tbl.artist.trim().equals(key))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.playCount, mode: OrderingMode.desc),
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ])
          ..limit(limit))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<Map<String, int>> getGenres() async {
    final genreCol = database.musicSongs.genre;
    final countCol = database.musicSongs.id.count();

    final query = database.selectOnly(database.musicSongs)
      ..addColumns([genreCol, countCol])
      ..groupBy([genreCol])
      ..orderBy([OrderingTerm(expression: countCol, mode: OrderingMode.desc)]);

    final rows = await query.get();
    final map = <String, int>{};
    for (final row in rows) {
      final g = row.read(genreCol);
      final c = row.read(countCol) ?? 0;
      final genreName = (g == null || g.trim().isEmpty) ? 'Unknown Genre' : g.trim();
      map[genreName] = (map[genreName] ?? 0) + c;
    }
    return map;
  }

  Future<bool> _defaultCheckStoragePermission() async {
    if (!Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) {
      return true;
    }
    try {
      return await Permission.audio.isGranted || await Permission.storage.isGranted;
    } catch (_) {
      return false;
    }
  }

  static Future<List<bool>> _checkMissingFilesInIsolate(List<String> paths) {
    return Isolate.run(() {
      return [for (final path in paths) !File(path).existsSync()];
    });
  }

  Future<int> removeMissingSongs({
    Future<bool> Function()? checkStoragePermission,
    bool force = false,
  }) async {
    final hasPermission = await (checkStoragePermission != null
        ? checkStoragePermission()
        : _defaultCheckStoragePermission());
    if (!hasPermission) {
      return 0;
    }

    final query = database.selectOnly(database.musicSongs)
      ..addColumns([database.musicSongs.id, database.musicSongs.filePath]);
    final rows = await query.get();

    final localEntries = <({String id, String filePath})>[];
    for (final row in rows) {
      final id = row.read(database.musicSongs.id);
      final filePath = row.read(database.musicSongs.filePath);
      if (id != null &&
          filePath != null &&
          filePath.isNotEmpty &&
          !isRemoteOrContentUri(filePath)) {
        localEntries.add((id: id, filePath: filePath));
      }
    }

    if (localEntries.isEmpty) return 0;

    final paths = [for (final e in localEntries) e.filePath];
    final missingFlags = await _checkMissingFilesInIsolate(paths);

    final missingIds = <String>[];
    for (var i = 0; i < localEntries.length; i++) {
      if (missingFlags[i]) {
        missingIds.add(localEntries[i].id);
      }
    }

    if (missingIds.isEmpty) return 0;

    // Safety guard: avoid wiping >80% of a non-empty local library (> 5 songs)
    // when storage mount may be unavailable unless explicitly forced.
    if (!force &&
        localEntries.length > 5 &&
        missingIds.length * 5 > localEntries.length * 4) {
      return 0;
    }

    await database.transaction(() async {
      for (var i = 0; i < missingIds.length; i += _chunkSize) {
        final end = (i + _chunkSize).clamp(0, missingIds.length);
        final chunk = missingIds.sublist(i, end);
        await (database.delete(database.musicSongs)
              ..where((tbl) => tbl.id.isIn(chunk)))
            .go();
      }
    });

    await _deleteLyricsBestEffort(missingIds);
    return missingIds.length;
  }

  static const Set<String> _unknownTitles = {
    'unknown title',
    '<unknown>',
    'unknown',
  };

  static const Set<String> _unknownArtists = {
    'unknown artist',
    '<unknown>',
    'unknown',
  };

  static bool _isContentUri(String path) =>
      path.trim().toLowerCase().startsWith('content://');

  static bool _isLocalFilesystemPath(String path) =>
      path.trim().isNotEmpty && !isRemoteOrContentUri(path);

  static String _normalizedFileName(Song song) {
    final raw =
        song.fileName.trim().isNotEmpty ? song.fileName : p.basename(song.filePath);
    return raw.trim().toLowerCase();
  }

  static String? _normalizeTagForFingerprint(
    String raw,
    Set<String> unknownValues,
  ) {
    final normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty || unknownValues.contains(normalized)) {
      return null;
    }
    return normalized;
  }

  static int _compareCanonicalPriority(Song a, Song b) {
    final aLocal = _isLocalFilesystemPath(a.filePath);
    final bLocal = _isLocalFilesystemPath(b.filePath);
    if (aLocal != bLocal) return aLocal ? -1 : 1;

    final aContent = _isContentUri(a.filePath);
    final bContent = _isContentUri(b.filePath);
    if (aContent != bContent) return !aContent ? -1 : 1;

    if (a.playCount != b.playCount) {
      return b.playCount.compareTo(a.playCount);
    }
    if (a.isFavorite != b.isFavorite) {
      return a.isFavorite ? -1 : 1;
    }

    final aHasArt = a.artworkPath != null && a.artworkPath!.trim().isNotEmpty;
    final bHasArt = b.artworkPath != null && b.artworkPath!.trim().isNotEmpty;
    if (aHasArt != bHasArt) return aHasArt ? -1 : 1;

    final dateCmp = a.dateAdded.compareTo(b.dateAdded);
    if (dateCmp != 0) return dateCmp;
    return a.id.compareTo(b.id);
  }

  static DuplicateGroup _buildDuplicateGroup(
    List<Song> songs,
    DuplicateMatchReason reason,
  ) {
    final sorted = List<Song>.from(songs)..sort(_compareCanonicalPriority);
    return DuplicateGroup(
      canonical: sorted.first,
      duplicates: sorted.sublist(1),
      reason: reason,
    );
  }

  Future<List<DuplicateGroup>> findDuplicateGroups() async {
    final allSongs = await getAllSongs();
    if (allSongs.length < 2) return const [];

    final groups = <DuplicateGroup>[];
    final consumedIds = <String>{};

    // (a) Exact normalized file path
    final byExactPath = <String, List<Song>>{};
    for (final song in allSongs) {
      final key = song.filePath.trim().toLowerCase();
      if (key.isEmpty) continue;
      byExactPath.putIfAbsent(key, () => []).add(song);
    }
    for (final bucket in byExactPath.values) {
      if (bucket.length < 2) continue;
      groups.add(_buildDuplicateGroup(bucket, DuplicateMatchReason.exactPath));
      for (final s in bucket) {
        consumedIds.add(s.id);
      }
    }

    // (b) content:// URI vs filesystem path sharing fileName + similar duration (<= 2000ms)
    final byFileName = <String, List<Song>>{};
    for (final song in allSongs) {
      if (consumedIds.contains(song.id)) continue;
      if (!_isContentUri(song.filePath) && !_isLocalFilesystemPath(song.filePath)) {
        continue;
      }
      final nameKey = _normalizedFileName(song);
      if (nameKey.isEmpty) continue;
      byFileName.putIfAbsent(nameKey, () => []).add(song);
    }
    for (final bucket in byFileName.values) {
      if (bucket.length < 2) continue;
      bucket.sort((a, b) => a.duration.compareTo(b.duration));

      final clusters = <List<Song>>[];
      for (final song in bucket) {
        if (clusters.isEmpty ||
            (song.duration - clusters.last.first.duration).abs() > 2000) {
          clusters.add([song]);
        } else {
          clusters.last.add(song);
        }
      }

      for (final cluster in clusters) {
        if (cluster.length < 2) continue;
        final hasContent = cluster.any((s) => _isContentUri(s.filePath));
        final hasLocal = cluster.any((s) => _isLocalFilesystemPath(s.filePath));
        if (!hasContent || !hasLocal) continue;

        groups.add(
          _buildDuplicateGroup(cluster, DuplicateMatchReason.contentUriAndPath),
        );
        for (final s in cluster) {
          consumedIds.add(s.id);
        }
      }
    }

    // (c) Metadata fingerprint: normalized title + artist + duration ~/ 2000
    final byFingerprint = <String, List<Song>>{};
    for (final song in allSongs) {
      if (consumedIds.contains(song.id)) continue;
      final titleKey = _normalizeTagForFingerprint(song.title, _unknownTitles);
      final artistKey = _normalizeTagForFingerprint(song.artist, _unknownArtists);
      if (titleKey == null || artistKey == null) continue;
      final fpKey = '$titleKey\u0000$artistKey\u0000${song.duration ~/ 2000}';
      byFingerprint.putIfAbsent(fpKey, () => []).add(song);
    }
    for (final bucket in byFingerprint.values) {
      if (bucket.length < 2) continue;
      groups.add(
        _buildDuplicateGroup(bucket, DuplicateMatchReason.metadataFingerprint),
      );
      for (final s in bucket) {
        consumedIds.add(s.id);
      }
    }

    return groups;
  }

  Future<int> deduplicateSongs({List<DuplicateGroup>? groups}) async {
    final targetGroups = groups ?? await findDuplicateGroups();
    if (targetGroups.isEmpty) return 0;

    final allDeletedIds = <String>[];
    final deletedIdSet = <String>{};

    await database.transaction(() async {
      for (final group in targetGroups) {
        if (group.duplicates.isEmpty) continue;

        final canonical = group.canonical;
        final dupIds = <String>[];
        for (final dup in group.duplicates) {
          if (dup.id != canonical.id && deletedIdSet.add(dup.id)) {
            dupIds.add(dup.id);
          }
        }
        if (dupIds.isEmpty) continue;

        final allInGroup = [canonical, ...group.duplicates];
        final mergedPlayCount =
            allInGroup.fold<int>(0, (sum, s) => sum + s.playCount);
        final mergedIsFavorite = allInGroup.any((s) => s.isFavorite);

        DateTime? mergedLastPlayed;
        for (final s in allInGroup) {
          final lp = s.lastPlayed;
          if (lp != null &&
              (mergedLastPlayed == null || lp.isAfter(mergedLastPlayed))) {
            mergedLastPlayed = lp;
          }
        }

        var mergedDateAdded = canonical.dateAdded;
        for (final s in allInGroup) {
          if (s.dateAdded.isBefore(mergedDateAdded)) {
            mergedDateAdded = s.dateAdded;
          }
        }

        String? mergedArtworkPath;
        for (final s in allInGroup) {
          final art = s.artworkPath;
          if (art != null && art.trim().isNotEmpty) {
            mergedArtworkPath = art;
            break;
          }
        }

        await (database.update(database.musicSongs)
              ..where((tbl) => tbl.id.equals(canonical.id)))
            .write(
          MusicSongsCompanion(
            playCount: Value(mergedPlayCount),
            isFavorite: Value(mergedIsFavorite),
            lastPlayed: Value(mergedLastPlayed),
            dateAdded: Value(mergedDateAdded),
            artworkPath: Value(mergedArtworkPath),
          ),
        );

        // Migrate playlist entries to canonical.id without violating composite PK.
        final canonicalEntries = await (database.select(database.playlistEntries)
              ..where((tbl) => tbl.songId.equals(canonical.id)))
            .get();
        final canonicalPlaylistIds =
            canonicalEntries.map((e) => e.playlistId).toSet();

        for (var i = 0; i < dupIds.length; i += _chunkSize) {
          final end = (i + _chunkSize).clamp(0, dupIds.length);
          final chunk = dupIds.sublist(i, end);

          final dupEntries = await (database.select(database.playlistEntries)
                ..where((tbl) => tbl.songId.isIn(chunk)))
              .get();

          for (final entry in dupEntries) {
            if (canonicalPlaylistIds.add(entry.playlistId)) {
              await database.into(database.playlistEntries).insert(
                    PlaylistEntriesCompanion(
                      playlistId: Value(entry.playlistId),
                      songId: Value(canonical.id),
                      position: Value(entry.position),
                    ),
                    mode: InsertMode.insertOrIgnore,
                  );
            }
          }

          await (database.delete(database.playlistEntries)
                ..where((tbl) => tbl.songId.isIn(chunk)))
              .go();

          await (database.update(database.recentlyPlayedHistory)
                ..where((tbl) => tbl.songId.isIn(chunk)))
              .write(
            RecentlyPlayedHistoryCompanion(songId: Value(canonical.id)),
          );
        }

        // Migrate playback positions, retaining the most recently updated entry.
        final groupIds = [canonical.id, ...dupIds];
        final posRows = <PlaybackPosition>[];
        for (var i = 0; i < groupIds.length; i += _chunkSize) {
          final end = (i + _chunkSize).clamp(0, groupIds.length);
          final chunk = groupIds.sublist(i, end);
          final rows = await (database.select(database.playbackPositions)
                ..where((tbl) => tbl.songId.isIn(chunk)))
              .get();
          posRows.addAll(rows);
        }

        if (posRows.isNotEmpty) {
          posRows.sort((a, b) => b.lastUpdated.compareTo(a.lastUpdated));
          final latest = posRows.first;
          if (latest.songId != canonical.id) {
            await database.into(database.playbackPositions).insertOnConflictUpdate(
                  PlaybackPositionsCompanion(
                    songId: Value(canonical.id),
                    positionMs: Value(latest.positionMs),
                    lastUpdated: Value(latest.lastUpdated),
                  ),
                );
          }
          for (var i = 0; i < dupIds.length; i += _chunkSize) {
            final end = (i + _chunkSize).clamp(0, dupIds.length);
            final chunk = dupIds.sublist(i, end);
            await (database.delete(database.playbackPositions)
                  ..where((tbl) => tbl.songId.isIn(chunk)))
                .go();
          }
        }

        for (var i = 0; i < dupIds.length; i += _chunkSize) {
          final end = (i + _chunkSize).clamp(0, dupIds.length);
          final chunk = dupIds.sublist(i, end);
          await (database.delete(database.musicSongs)
                ..where((tbl) => tbl.id.isIn(chunk)))
              .go();
        }

        allDeletedIds.addAll(dupIds);
      }
    });

    if (allDeletedIds.isNotEmpty) {
      await _deleteLyricsBestEffort(allDeletedIds);
    }
    return allDeletedIds.length;
  }

  Future<void> updateSongMetadata({
    required String id,
    required String title,
    required String artist,
    required String album,
    String? albumArtist,
    String? genre,
    int? year,
    int? trackNumber,
    int? discNumber,
    String? artworkPath,
    bool clearArtwork = false,
  }) async {
    final Value<String?> artworkValue;
    if (clearArtwork || (artworkPath != null && artworkPath.trim().isEmpty)) {
      artworkValue = const Value<String?>(null);
    } else if (artworkPath != null) {
      artworkValue = Value(artworkPath.trim());
    } else {
      artworkValue = const Value.absent();
    }

    await (database.update(database.musicSongs)..where((tbl) => tbl.id.equals(id)))
        .write(
      MusicSongsCompanion(
        title: Value(title),
        artist: Value(artist),
        album: Value(album),
        albumArtist: albumArtist != null ? Value(albumArtist) : const Value.absent(),
        genre: genre != null ? Value(genre) : const Value.absent(),
        year: year != null ? Value(year) : const Value.absent(),
        trackNumber: trackNumber != null ? Value(trackNumber) : const Value.absent(),
        discNumber: discNumber != null ? Value(discNumber) : const Value.absent(),
        artworkPath: artworkValue,
      ),
    );
  }
}
