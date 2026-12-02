import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:permission_handler/permission_handler.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'lyrics_repository.dart';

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

  Future<Song?> getSongById(String id) async {
    final row = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.id.equals(id)))
        .getSingleOrNull();

    return row == null ? null : Song.fromDriftRow(row);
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

  Future<int> deduplicateSongs() async {
    final allSongs = await getAllSongs();
    final seenPaths = <String, Song>{};
    final duplicateIds = <String>[];

    for (final song in allSongs) {
      final key = song.filePath.trim().toLowerCase();
      if (key.isEmpty) continue;

      if (seenPaths.containsKey(key)) {
        final existing = seenPaths[key]!;
        // Keep the record with higher playCount or if it is a favorite
        if (song.playCount > existing.playCount || (song.isFavorite && !existing.isFavorite)) {
          duplicateIds.add(existing.id);
          seenPaths[key] = song;
        } else {
          duplicateIds.add(song.id);
        }
      } else {
        seenPaths[key] = song;
      }
    }

    if (duplicateIds.isEmpty) return 0;

    await database.transaction(() async {
      for (var i = 0; i < duplicateIds.length; i += _chunkSize) {
        final end = (i + _chunkSize).clamp(0, duplicateIds.length);
        final chunk = duplicateIds.sublist(i, end);
        await (database.delete(database.musicSongs)
              ..where((tbl) => tbl.id.isIn(chunk)))
            .go();
      }
    });

    await _deleteLyricsBestEffort(duplicateIds);
    return duplicateIds.length;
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
  }) async {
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
      ),
    );
  }
}
