import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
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

/// Classification of a local filesystem path during missing-song verification.
///
/// Only [definitelyMissing] entries are eligible for database pruning;
/// [inaccessible] (`EACCES`/`EPERM`/unmounted storage) and [error] (`EIO`,
/// transient OS failures) are preserved to prevent destructive false positives.
enum FilePresenceStatus {
  present,
  definitelyMissing,
  inaccessible,
  error,
}

typedef FileStatusProber = Future<Map<String, FilePresenceStatus>> Function(
  List<String> paths,
);

class MissingSongCleanupReport {
  const MissingSongCleanupReport({
    this.prunedCount = 0,
    this.skippedReferencedCount = 0,
    this.skippedInaccessibleCount = 0,
    this.skippedErrorCount = 0,
    this.abortedReason,
  });

  const MissingSongCleanupReport.aborted(String reason)
      : prunedCount = 0,
        skippedReferencedCount = 0,
        skippedInaccessibleCount = 0,
        skippedErrorCount = 0,
        abortedReason = reason;

  final int prunedCount;
  final int skippedReferencedCount;
  final int skippedInaccessibleCount;
  final int skippedErrorCount;
  final String? abortedReason;

  bool get wasAborted => abortedReason != null;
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

  static String _normalizeTag(String value, String defaultValue) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? defaultValue : trimmed;
  }

  static String normalizeTitle(String value) =>
      _normalizeTag(value, 'Unknown Title');

  static String normalizeArtist(String value) =>
      _normalizeTag(value, 'Unknown Artist');

  static String normalizeAlbum(String value) =>
      _normalizeTag(value, 'Unknown Album');

  static String normalizeAlbumArtist(String value) =>
      _normalizeTag(value, 'Unknown Artist');

  static String normalizeGenre(String value) =>
      _normalizeTag(value, 'Unknown Genre');

  static bool _isDefaultTag(String value, String defaultValue) {
    final trimmed = value.trim();
    return trimmed.isEmpty ||
        trimmed == defaultValue ||
        trimmed == '<unknown>';
  }

  static String _pickTag(String existing, String incoming, String defaultValue) {
    if (!_isDefaultTag(existing, defaultValue)) {
      return _normalizeTag(existing, defaultValue);
    }
    if (!_isDefaultTag(incoming, defaultValue)) {
      return _normalizeTag(incoming, defaultValue);
    }
    return _normalizeTag(existing, defaultValue);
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
    final pattern = escapeLikePattern(trimmed);
    final safeOffset = offset < 0 ? 0 : offset;
    final mode = ascending ? OrderingMode.asc : OrderingMode.desc;

    final rows = await (database.select(database.musicSongs)
          ..where((tbl) =>
              tbl.title.like(pattern, escapeChar: r'\') |
              tbl.artist.like(pattern, escapeChar: r'\') |
              tbl.album.like(pattern, escapeChar: r'\'))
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
          toInsert.add(
            song
                .copyWith(
                  title: normalizeTitle(song.title),
                  artist: normalizeArtist(song.artist),
                  album: normalizeAlbum(song.album),
                  albumArtist: normalizeAlbumArtist(song.albumArtist),
                  genre: normalizeGenre(song.genre),
                )
                .toCompanion(),
          );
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
    final key = normalizeAlbum(albumName);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.album.equals(key))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getSongsByArtist(String artistName) async {
    final key = normalizeArtist(artistName);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.equals(key))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getSongsByGenre(String genreName) async {
    final key = normalizeGenre(genreName);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.genre.equals(key))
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
    final key = normalizeArtist(artistName);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.equals(key))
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

  static String? _androidStorageVolumeRoot(String filePath) {
    final normalized = filePath.replaceAll(r'\', '/');
    final emulatedMatch =
        RegExp(r'^(/storage/emulated/\d+)(?:/|$)').firstMatch(normalized);
    if (emulatedMatch != null) {
      return emulatedMatch.group(1);
    }
    final volumeMatch =
        RegExp(r'^(/storage/[^/]+)(?:/|$)').firstMatch(normalized);
    if (volumeMatch != null) {
      return volumeMatch.group(1);
    }
    if (normalized == '/sdcard' || normalized.startsWith('/sdcard/')) {
      return '/sdcard';
    }
    return null;
  }

  static bool _isPermissionErrorCode(int? code, {required bool isWindows}) {
    if (code == null) return false;
    if (isWindows) {
      // ERROR_ACCESS_DENIED (5), ERROR_WRITE_PROTECT (19),
      // ERROR_NOT_READY (21), ERROR_SHARING_VIOLATION (32)
      return code == 5 || code == 19 || code == 21 || code == 32;
    }
    // POSIX EPERM (1), EACCES (13)
    return code == 1 || code == 13;
  }

  static bool _isMissingFileErrorCode(int? code, {required bool isWindows}) {
    if (code == null) return false;
    if (isWindows) {
      // ERROR_FILE_NOT_FOUND (2), ERROR_PATH_NOT_FOUND (3)
      return code == 2 || code == 3;
    }
    // POSIX ENOENT (2), ENOTDIR (20)
    return code == 2 || code == 20;
  }

  @visibleForTesting
  static FilePresenceStatus classifyFileSystemExceptionForTest(
    String path,
    FileSystemException exception, {
    required bool isWindows,
    required bool isAndroid,
  }) =>
      _classifyFileSystemException(
        path,
        exception,
        isWindows: isWindows,
        isAndroid: isAndroid,
      );

  static FilePresenceStatus _classifyFileSystemException(
    String path,
    FileSystemException exception, {
    required bool isWindows,
    required bool isAndroid,
  }) {
    final code = exception.osError?.errorCode;
    if (_isPermissionErrorCode(code, isWindows: isWindows)) {
      return FilePresenceStatus.inaccessible;
    }
    if (!_isMissingFileErrorCode(code, isWindows: isWindows)) {
      return FilePresenceStatus.error;
    }

    // On Android, verify that the storage mount root (/storage/emulated/0 or
    // /storage/<UUID>) is mounted and accessible so an unmounted SD card or
    // revoked volume never looks like deleted tracks.
    if (isAndroid) {
      final storageRoot = _androidStorageVolumeRoot(path);
      if (storageRoot != null) {
        try {
          final rootStat = Directory(storageRoot).statSync();
          if (rootStat.type != FileSystemEntityType.directory) {
            return FilePresenceStatus.inaccessible;
          }
        } on FileSystemException {
          return FilePresenceStatus.inaccessible;
        } catch (_) {
          return FilePresenceStatus.error;
        }
      }
    }

    return FilePresenceStatus.definitelyMissing;
  }

  /// Probes local file paths in a background isolate by opening read-only file
  /// descriptors (closing them in `finally`), classifying OS error codes so
  /// `EACCES`/`EPERM`/`EIO` and unmounted volumes are never misclassified as
  /// genuinely deleted files (`ENOENT`).
  static Future<Map<String, FilePresenceStatus>> _probeFilePresenceInIsolate(
    List<String> paths,
  ) {
    if (paths.isEmpty) {
      return Future.value(const <String, FilePresenceStatus>{});
    }
    final uniquePaths = paths.toSet().toList(growable: false);
    final isWindows = Platform.isWindows;
    final isAndroid = Platform.isAndroid;
    return Isolate.run(() {
      final result = <String, FilePresenceStatus>{};
      for (final path in uniquePaths) {
        RandomAccessFile? raf;
        try {
          raf = File(path).openSync(mode: FileMode.read);
          result[path] = FilePresenceStatus.present;
        } on FileSystemException catch (e) {
          result[path] = _classifyFileSystemException(
            path,
            e,
            isWindows: isWindows,
            isAndroid: isAndroid,
          );
        } catch (_) {
          result[path] = FilePresenceStatus.error;
        } finally {
          try {
            raf?.closeSync();
          } catch (_) {}
        }
      }
      return result;
    });
  }

  static bool _isRemoteUri(String path) {
    final lower = path.trim().toLowerCase();
    return lower.startsWith('ytm://') ||
        lower.startsWith('http://') ||
        lower.startsWith('https://');
  }

  Future<Set<String>> _findReferencedSongIds(List<String> candidateIds) async {
    if (candidateIds.isEmpty) return const <String>{};
    final referenced = <String>{};
    for (var i = 0; i < candidateIds.length; i += _chunkSize) {
      final end = (i + _chunkSize).clamp(0, candidateIds.length);
      final chunk = candidateIds.sublist(i, end);

      final playlistRows = await (database.selectOnly(database.playlistEntries)
            ..addColumns([database.playlistEntries.songId])
            ..where(database.playlistEntries.songId.isIn(chunk)))
          .get();
      for (final row in playlistRows) {
        final id = row.read(database.playlistEntries.songId);
        if (id != null) referenced.add(id);
      }

      final historyRows =
          await (database.selectOnly(database.recentlyPlayedHistory)
                ..addColumns([database.recentlyPlayedHistory.songId])
                ..where(database.recentlyPlayedHistory.songId.isIn(chunk)))
              .get();
      for (final row in historyRows) {
        final id = row.read(database.recentlyPlayedHistory.songId);
        if (id != null) referenced.add(id);
      }
    }
    return referenced;
  }

  /// Safely prunes local songs whose backing files are confirmed deleted.
  ///
  /// Enforces:
  /// - [scanCompleted] gate: when explicitly `false`, refuses to prune.
  /// - Confirmed storage permission via [checkStoragePermission].
  /// - Distinguishing `ENOENT` ([FilePresenceStatus.definitelyMissing]) from
  ///   `EACCES`/`EPERM`/unmounted-storage ([FilePresenceStatus.inaccessible])
  ///   and I/O errors ([FilePresenceStatus.error]).
  /// - Preserving songs referenced by `playlist_entries` or
  ///   `recently_played_history` by default ([preserveReferencedSongs] = true)
  ///   so SQLite `ON DELETE CASCADE` never destroys user playlists or history.
  Future<MissingSongCleanupReport> removeMissingSongsDetailed({
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
    bool? scanCompleted,
  }) async {
    if (scanCompleted == false) {
      return const MissingSongCleanupReport.aborted('scan_incomplete');
    }

    final hasPermission = await (checkStoragePermission != null
        ? checkStoragePermission()
        : _defaultCheckStoragePermission());
    if (!hasPermission) {
      return const MissingSongCleanupReport.aborted('permission_denied');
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

    if (localEntries.isEmpty) {
      return const MissingSongCleanupReport();
    }

    final paths = [for (final e in localEntries) e.filePath];
    final statuses = await (fileStatusProber != null
        ? fileStatusProber(paths)
        : _probeFilePresenceInIsolate(paths));

    return _applyVerifiedPrune(
      localEntryCount: localEntries.length,
      localEntries: localEntries,
      statuses: statuses,
      missingContentUriIds: const <String>[],
      force: force,
      preserveReferencedSongs: preserveReferencedSongs,
    );
  }

  /// Post-scan safe cleanup strictly gated on a positively completed scan
  /// ([scanCompleted] == `true`) and confirmed storage permission.
  ///
  /// Excludes all songs observed during the completed scan ([scannedIds] /
  /// [scannedPaths]), strictly excludes `ytm://` and `http(s)://` URIs, only
  /// evaluates `content://` entries when [isAuthoritativeMediaStoreScan] is
  /// `true`, verifies remaining local paths via OS error-code probing, and
  /// preserves playlist/history references by default.
  Future<MissingSongCleanupReport> pruneMissingSongsAfterScan({
    required bool scanCompleted,
    required Set<String> scannedIds,
    required Set<String> scannedPaths,
    bool isAuthoritativeMediaStoreScan = false,
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
  }) async {
    if (!scanCompleted) {
      return const MissingSongCleanupReport.aborted('scan_incomplete');
    }

    final hasPermission = await (checkStoragePermission != null
        ? checkStoragePermission()
        : _defaultCheckStoragePermission());
    if (!hasPermission) {
      return const MissingSongCleanupReport.aborted('permission_denied');
    }

    final normalizedScannedPaths = {
      for (final path in scannedPaths) path.trim().toLowerCase(),
    };

    final query = database.selectOnly(database.musicSongs)
      ..addColumns([database.musicSongs.id, database.musicSongs.filePath]);
    final rows = await query.get();

    var totalManagedLocalEntries = 0;
    final candidateLocalEntries = <({String id, String filePath})>[];
    final missingContentUriIds = <String>[];

    for (final row in rows) {
      final id = row.read(database.musicSongs.id);
      final filePath = row.read(database.musicSongs.filePath);
      if (id == null || filePath == null || filePath.trim().isEmpty) {
        continue;
      }
      if (_isRemoteUri(filePath)) {
        continue;
      }

      final normalizedPath = filePath.trim().toLowerCase();
      final seenInScan =
          scannedIds.contains(id) || normalizedScannedPaths.contains(normalizedPath);

      if (_isContentUri(filePath)) {
        if (isAuthoritativeMediaStoreScan) {
          totalManagedLocalEntries++;
          if (!seenInScan) {
            missingContentUriIds.add(id);
          }
        }
        continue;
      }

      totalManagedLocalEntries++;
      if (!seenInScan) {
        candidateLocalEntries.add((id: id, filePath: filePath));
      }
    }

    if (candidateLocalEntries.isEmpty && missingContentUriIds.isEmpty) {
      return const MissingSongCleanupReport();
    }

    final paths = [for (final e in candidateLocalEntries) e.filePath];
    final statuses = paths.isEmpty
        ? const <String, FilePresenceStatus>{}
        : await (fileStatusProber != null
            ? fileStatusProber(paths)
            : _probeFilePresenceInIsolate(paths));

    return _applyVerifiedPrune(
      localEntryCount: totalManagedLocalEntries,
      localEntries: candidateLocalEntries,
      statuses: statuses,
      missingContentUriIds: missingContentUriIds,
      force: force,
      preserveReferencedSongs: preserveReferencedSongs,
    );
  }

  Future<MissingSongCleanupReport> _applyVerifiedPrune({
    required int localEntryCount,
    required List<({String id, String filePath})> localEntries,
    required Map<String, FilePresenceStatus> statuses,
    required List<String> missingContentUriIds,
    required bool force,
    required bool preserveReferencedSongs,
  }) async {
    final confirmedMissingIds = <String>[...missingContentUriIds];
    var skippedInaccessible = 0;
    var skippedError = 0;

    for (final entry in localEntries) {
      final status = statuses[entry.filePath] ?? FilePresenceStatus.error;
      switch (status) {
        case FilePresenceStatus.definitelyMissing:
          confirmedMissingIds.add(entry.id);
        case FilePresenceStatus.inaccessible:
          skippedInaccessible++;
        case FilePresenceStatus.error:
          skippedError++;
        case FilePresenceStatus.present:
          break;
      }
    }

    // Abort completely if half or more probed paths hit EACCES/EPERM/unmounted
    // storage — indicates revoked permission or unavailable mount rather than
    // normal file deletions.
    if (!force &&
        skippedInaccessible > 0 &&
        localEntries.isNotEmpty &&
        skippedInaccessible * 2 >= localEntries.length) {
      return MissingSongCleanupReport(
        skippedInaccessibleCount: skippedInaccessible,
        skippedErrorCount: skippedError,
        abortedReason: 'storage_inaccessible',
      );
    }

    if (confirmedMissingIds.isEmpty) {
      return MissingSongCleanupReport(
        skippedInaccessibleCount: skippedInaccessible,
        skippedErrorCount: skippedError,
      );
    }

    // Safety guard: avoid wiping >80% of a non-empty local library (> 5 songs)
    // when storage mount may be unavailable unless explicitly forced.
    if (!force &&
        localEntryCount > 5 &&
        confirmedMissingIds.length * 5 > localEntryCount * 4) {
      return MissingSongCleanupReport(
        skippedInaccessibleCount: skippedInaccessible,
        skippedErrorCount: skippedError,
        abortedReason: 'safety_guard',
      );
    }

    final deletedIds = <String>[];
    var skippedReferenced = 0;

    await database.transaction(() async {
      final referencedIds = preserveReferencedSongs
          ? await _findReferencedSongIds(confirmedMissingIds)
          : const <String>{};

      for (final id in confirmedMissingIds) {
        if (referencedIds.contains(id)) {
          skippedReferenced++;
        } else {
          deletedIds.add(id);
        }
      }

      if (deletedIds.isEmpty) return;

      for (var i = 0; i < deletedIds.length; i += _chunkSize) {
        final end = (i + _chunkSize).clamp(0, deletedIds.length);
        final chunk = deletedIds.sublist(i, end);
        await (database.delete(database.musicSongs)
              ..where((tbl) => tbl.id.isIn(chunk)))
            .go();
      }
    });

    if (deletedIds.isNotEmpty) {
      await _deleteLyricsBestEffort(deletedIds);
    }

    return MissingSongCleanupReport(
      prunedCount: deletedIds.length,
      skippedReferencedCount: skippedReferenced,
      skippedInaccessibleCount: skippedInaccessible,
      skippedErrorCount: skippedError,
    );
  }

  Future<int> removeMissingSongs({
    Future<bool> Function()? checkStoragePermission,
    FileStatusProber? fileStatusProber,
    bool force = false,
    bool preserveReferencedSongs = true,
    bool? scanCompleted,
  }) async {
    final report = await removeMissingSongsDetailed(
      checkStoragePermission: checkStoragePermission,
      fileStatusProber: fileStatusProber,
      force: force,
      preserveReferencedSongs: preserveReferencedSongs,
      scanCompleted: scanCompleted,
    );
    return report.prunedCount;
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
        title: Value(normalizeTitle(title)),
        artist: Value(normalizeArtist(artist)),
        album: Value(normalizeAlbum(album)),
        albumArtist: albumArtist != null
            ? Value(normalizeAlbumArtist(albumArtist))
            : const Value.absent(),
        genre: genre != null
            ? Value(normalizeGenre(genre))
            : const Value.absent(),
        year: year != null ? Value(year) : const Value.absent(),
        trackNumber: trackNumber != null ? Value(trackNumber) : const Value.absent(),
        discNumber: discNumber != null ? Value(discNumber) : const Value.absent(),
        artworkPath: artworkValue,
      ),
    );
  }

  Future<void> updateSongDuration(String id, int durationMs) async {
    if (durationMs <= 0) return;
    await (database.update(database.musicSongs)
          ..where((tbl) => tbl.id.equals(id)))
        .write(MusicSongsCompanion(duration: Value(durationMs)));
  }
}
