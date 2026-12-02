import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'song_repository.dart';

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

  static String _normalizeAlbumKey(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? 'Unknown Album' : trimmed;
  }

  static AlbumInfo _buildAlbumInfo(String name, List<MusicSong> songs) {
    final firstWithArtwork = songs
        .where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty)
        .firstOrNull;
    final year = songs.map((s) => s.year).where((y) => y > 0).firstOrNull ?? 0;
    final rawAlbumArtist = songs.first.albumArtist.trim();
    final rawArtist = songs.first.artist.trim();
    final artist = rawAlbumArtist.isNotEmpty && rawAlbumArtist != 'Unknown Artist'
        ? rawAlbumArtist
        : (rawArtist.isNotEmpty ? rawArtist : 'Unknown Artist');
    final totalDuration = songs.fold<int>(0, (sum, s) => sum + s.duration);

    return AlbumInfo(
      name: name,
      artist: artist,
      year: year,
      songCount: songs.length,
      totalDurationMs: totalDuration,
      artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
    );
  }

  Future<List<AlbumInfo>> getAlbums() async {
    final rows = await database.select(database.musicSongs).get();
    final albumMap = <String, List<MusicSong>>{};

    for (final song in rows) {
      final key = _normalizeAlbumKey(song.album);
      albumMap.putIfAbsent(key, () => []).add(song);
    }

    final albums = [
      for (final entry in albumMap.entries)
        _buildAlbumInfo(entry.key, entry.value),
    ];

    albums.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return albums;
  }

  Future<List<AlbumInfo>> searchAlbums(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return [];

    final pattern = SongRepository.escapeLikePattern(trimmed);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) =>
              tbl.album.like(pattern, escapeChar: r'\') |
              tbl.artist.like(pattern, escapeChar: r'\') |
              tbl.albumArtist.like(pattern, escapeChar: r'\')))
        .get();

    final albumMap = <String, List<MusicSong>>{};
    for (final song in rows) {
      final key = _normalizeAlbumKey(song.album);
      albumMap.putIfAbsent(key, () => []).add(song);
    }

    final albums = [
      for (final entry in albumMap.entries)
        _buildAlbumInfo(entry.key, entry.value),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return albums.take(limit).toList();
  }

  Future<AlbumDetails?> getAlbumDetails(String albumName) async {
    final normalizedName = _normalizeAlbumKey(albumName);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => normalizedName == 'Unknown Album'
              ? (tbl.album.trim().equals('') |
                  tbl.album.trim().equals('Unknown Album'))
              : tbl.album.trim().equals(normalizedName))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.discNumber, mode: OrderingMode.asc),
            (tbl) => OrderingTerm(expression: tbl.trackNumber, mode: OrderingMode.asc),
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    if (rows.isEmpty) return null;

    final songs = rows.map(Song.fromDriftRow).toList();
    final info = _buildAlbumInfo(normalizedName, rows);

    return AlbumDetails(info: info, songs: songs);
  }
}
