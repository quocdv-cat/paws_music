import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';

class AlbumInfo {
  const AlbumInfo({
    required this.name,
    required this.artist,
    required this.year,
    required this.songCount,
    required this.totalDurationMs,
    this.artworkPath,
  });

  final String name;
  final String artist;
  final int year;
  final int songCount;
  final int totalDurationMs;
  final String? artworkPath;
}

class AlbumDetails {
  const AlbumDetails({
    required this.info,
    required this.songs,
  });

  final AlbumInfo info;
  final List<Song> songs;
}

class AlbumRepository {
  const AlbumRepository(this.database);

  final AppDatabase database;

  Future<List<AlbumInfo>> getAlbums() async {
    final rows = await database.select(database.musicSongs).get();
    final albumMap = <String, List<MusicSong>>{};

    for (final song in rows) {
      final key = song.album.trim().isEmpty ? 'Unknown Album' : song.album.trim();
      albumMap.putIfAbsent(key, () => []).add(song);
    }

    final albums = <AlbumInfo>[];
    for (final entry in albumMap.entries) {
      final songs = entry.value;
      final firstWithArtwork = songs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;
      final year = songs.map((s) => s.year).where((y) => y > 0).firstOrNull ?? 0;
      final artist = songs.first.albumArtist.isNotEmpty && songs.first.albumArtist != 'Unknown Artist'
          ? songs.first.albumArtist
          : songs.first.artist;
      final totalDuration = songs.fold<int>(0, (sum, s) => sum + s.duration);

      albums.add(
        AlbumInfo(
          name: entry.key,
          artist: artist.isEmpty ? 'Unknown Artist' : artist,
          year: year,
          songCount: songs.length,
          totalDurationMs: totalDuration,
          artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
        ),
      );
    }

    albums.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return albums;
  }

  Future<List<AlbumInfo>> searchAlbums(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];

    final pattern = '%$trimmed%';
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.album.like(pattern) | tbl.artist.like(pattern))
          ..limit(limit * 5))
        .get();

    final albumMap = <String, List<MusicSong>>{};
    for (final song in rows) {
      final key = song.album.trim().isEmpty ? 'Unknown Album' : song.album.trim();
      albumMap.putIfAbsent(key, () => []).add(song);
    }

    final albums = <AlbumInfo>[];
    for (final entry in albumMap.entries) {
      final songs = entry.value;
      final firstWithArtwork = songs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;
      final year = songs.map((s) => s.year).where((y) => y > 0).firstOrNull ?? 0;
      final artist = songs.first.albumArtist.isNotEmpty && songs.first.albumArtist != 'Unknown Artist'
          ? songs.first.albumArtist
          : songs.first.artist;
      final totalDuration = songs.fold<int>(0, (sum, s) => sum + s.duration);

      albums.add(
        AlbumInfo(
          name: entry.key,
          artist: artist.isEmpty ? 'Unknown Artist' : artist,
          year: year,
          songCount: songs.length,
          totalDurationMs: totalDuration,
          artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
        ),
      );
      if (albums.length >= limit) break;
    }

    return albums;
  }

  Future<AlbumDetails?> getAlbumDetails(String albumName) async {
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.album.equals(albumName))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.discNumber, mode: OrderingMode.asc),
            (tbl) => OrderingTerm(expression: tbl.trackNumber, mode: OrderingMode.asc),
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    if (rows.isEmpty) return null;

    final songs = rows.map(Song.fromDriftRow).toList();
    final firstWithArtwork = songs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;
    final year = songs.map((s) => s.year).where((y) => y > 0).firstOrNull ?? 0;
    final artist = songs.first.albumArtist.isNotEmpty && songs.first.albumArtist != 'Unknown Artist'
        ? songs.first.albumArtist
        : songs.first.artist;
    final totalDuration = songs.fold<int>(0, (sum, s) => sum + s.duration);

    final info = AlbumInfo(
      name: albumName,
      artist: artist.isEmpty ? 'Unknown Artist' : artist,
      year: year,
      songCount: songs.length,
      totalDurationMs: totalDuration,
      artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
    );

    return AlbumDetails(info: info, songs: songs);
  }
}
