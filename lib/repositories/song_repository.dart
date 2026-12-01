import 'dart:io';

import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';

class SongRepository {
  SongRepository(this.database);

  final AppDatabase database;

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

    await database.batch((batch) {
      for (final song in songs) {
        final companion = MusicSongsCompanion(
          id: Value(song.id),
          title: Value(song.title),
          artist: Value(song.artist),
          album: Value(song.album),
          albumArtist: Value(song.albumArtist),
          genre: Value(song.genre),
          year: Value(song.year),
          trackNumber: Value(song.trackNumber),
          discNumber: Value(song.discNumber),
          duration: Value(song.duration),
          filePath: Value(song.filePath),
          fileName: Value(song.fileName),
          format: Value(song.format),
          bitrate: Value(song.bitrate),
          sampleRate: Value(song.sampleRate),
          fileSize: Value(song.fileSize),
          artworkPath: Value(song.artworkPath),
          dateAdded: Value(song.dateAdded),
          lastPlayed: Value(song.lastPlayed),
          playCount: Value(song.playCount),
          isFavorite: Value(song.isFavorite),
        );

        batch.insert(
          database.musicSongs,
          companion,
          mode: InsertMode.insertOrReplace,
        );
      }
    });
  }

  Future<void> deleteSong(String id) async {
    await (database.delete(database.musicSongs)..where((tbl) => tbl.id.equals(id))).go();
  }

  Future<void> toggleFavorite(String id, bool isFavorite) async {
    await (database.update(database.musicSongs)
          ..where((tbl) => tbl.id.equals(id)))
        .write(
      MusicSongsCompanion(
        isFavorite: Value(isFavorite),
      ),
    );
  }

  Future<List<Song>> getSongsByAlbum(String albumName) async {
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.album.equals(albumName))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getSongsByArtist(String artistName) async {
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.equals(artistName))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getSongsByGenre(String genreName) async {
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.genre.equals(genreName))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> searchSongs(String query, {int limit = 30}) async {
    if (query.trim().isEmpty) return [];
    final searchPattern = '%${query.trim()}%';
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) =>
              tbl.title.like(searchPattern) |
              tbl.artist.like(searchPattern) |
              tbl.album.like(searchPattern))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.playCount, mode: OrderingMode.desc),
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ])
          ..limit(limit))
        .get();

    return rows.map(Song.fromDriftRow).toList();
  }

  Future<List<Song>> getMostPlayedSongsByArtist(String artistName, {int limit = 5}) async {
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.equals(artistName))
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

  Future<int> removeMissingSongs() async {
    final query = database.selectOnly(database.musicSongs)
      ..addColumns([database.musicSongs.id, database.musicSongs.filePath]);
    final rows = await query.get();

    final missingIds = <String>[];
    for (final row in rows) {
      final id = row.read(database.musicSongs.id);
      final filePath = row.read(database.musicSongs.filePath);
      if (id != null && filePath != null && filePath.isNotEmpty) {
        final isRemote = filePath.startsWith('ytm://') ||
            filePath.startsWith('content://') ||
            filePath.startsWith('http://') ||
            filePath.startsWith('https://');
        if (!isRemote && !File(filePath).existsSync()) {
          missingIds.add(id);
        }
      }
    }

    if (missingIds.isEmpty) return 0;

    await database.batch((batch) {
      for (final id in missingIds) {
        batch.deleteWhere(database.musicSongs, (tbl) => tbl.id.equals(id));
      }
    });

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

    await database.batch((batch) {
      for (final id in duplicateIds) {
        batch.deleteWhere(database.musicSongs, (tbl) => tbl.id.equals(id));
      }
    });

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
