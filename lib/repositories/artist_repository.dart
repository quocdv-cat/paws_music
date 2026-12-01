import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'album_repository.dart';

class ArtistInfo {
  const ArtistInfo({
    required this.name,
    required this.songCount,
    required this.albumCount,
    this.artworkPath,
  });

  final String name;
  final int songCount;
  final int albumCount;
  final String? artworkPath;
}

class ArtistDetails {
  const ArtistDetails({
    required this.info,
    required this.topSongs,
    required this.allSongs,
    required this.albums,
  });

  final ArtistInfo info;
  final List<Song> topSongs;
  final List<Song> allSongs;
  final List<AlbumInfo> albums;
}

class ArtistRepository {
  const ArtistRepository(this.database);

  final AppDatabase database;

  Future<List<ArtistInfo>> getArtists() async {
    final rows = await database.select(database.musicSongs).get();
    final artistMap = <String, List<MusicSong>>{};

    for (final song in rows) {
      final key = song.artist.trim().isEmpty ? 'Unknown Artist' : song.artist.trim();
      artistMap.putIfAbsent(key, () => []).add(song);
    }

    final artists = <ArtistInfo>[];
    for (final entry in artistMap.entries) {
      final songs = entry.value;
      final distinctAlbums = songs.map((s) => s.album.trim().isEmpty ? 'Unknown Album' : s.album.trim()).toSet();
      final firstWithArtwork = songs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;

      artists.add(
        ArtistInfo(
          name: entry.key,
          songCount: songs.length,
          albumCount: distinctAlbums.length,
          artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
        ),
      );
    }

    artists.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return artists;
  }

  Future<List<ArtistInfo>> searchArtists(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return [];

    final pattern = '%$trimmed%';
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.like(pattern))
          ..limit(limit * 5))
        .get();

    final artistMap = <String, List<MusicSong>>{};
    for (final song in rows) {
      final key = song.artist.trim().isEmpty ? 'Unknown Artist' : song.artist.trim();
      artistMap.putIfAbsent(key, () => []).add(song);
    }

    final artists = <ArtistInfo>[];
    for (final entry in artistMap.entries) {
      final songs = entry.value;
      final distinctAlbums = songs.map((s) => s.album.trim().isEmpty ? 'Unknown Album' : s.album.trim()).toSet();
      final firstWithArtwork = songs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;

      artists.add(
        ArtistInfo(
          name: entry.key,
          songCount: songs.length,
          albumCount: distinctAlbums.length,
          artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
        ),
      );
      if (artists.length >= limit) break;
    }

    return artists;
  }

  Future<ArtistDetails?> getArtistDetails(String artistName) async {
    final allRows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.equals(artistName))
          ..orderBy([
            (tbl) => OrderingTerm(expression: tbl.title, mode: OrderingMode.asc),
          ]))
        .get();

    if (allRows.isEmpty) return null;

    final allSongs = allRows.map(Song.fromDriftRow).toList();

    // Top most played songs (sorted by playCount desc, up to 5)
    final topSongs = List<Song>.from(allSongs)
      ..sort((a, b) => b.playCount.compareTo(a.playCount));
    final top5 = topSongs.take(5).toList();

    // Group into albums
    final albumMap = <String, List<Song>>{};
    for (final song in allSongs) {
      final key = song.album.trim().isEmpty ? 'Unknown Album' : song.album.trim();
      albumMap.putIfAbsent(key, () => []).add(song);
    }

    final albums = <AlbumInfo>[];
    for (final entry in albumMap.entries) {
      final songs = entry.value;
      final firstWithArtwork = songs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;
      final year = songs.map((s) => s.year).where((y) => y > 0).firstOrNull ?? 0;
      final totalDuration = songs.fold<int>(0, (sum, s) => sum + s.duration);

      albums.add(
        AlbumInfo(
          name: entry.key,
          artist: artistName,
          year: year,
          songCount: songs.length,
          totalDurationMs: totalDuration,
          artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
        ),
      );
    }

    final firstWithArtwork = allSongs.where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty).firstOrNull;
    final info = ArtistInfo(
      name: artistName,
      songCount: allSongs.length,
      albumCount: albums.length,
      artworkPath: firstWithArtwork?.artworkPath ?? allSongs.first.artworkPath,
    );

    return ArtistDetails(
      info: info,
      topSongs: top5,
      allSongs: allSongs,
      albums: albums,
    );
  }
}
