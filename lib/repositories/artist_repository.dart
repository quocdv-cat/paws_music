import 'package:drift/drift.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'album_repository.dart';
import 'song_repository.dart';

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

  static String _normalizeArtistKey(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? 'Unknown Artist' : trimmed;
  }

  static String _normalizeAlbumKey(String raw) {
    final trimmed = raw.trim();
    return trimmed.isEmpty ? 'Unknown Album' : trimmed;
  }

  static ArtistInfo _buildArtistInfo(String name, List<MusicSong> songs) {
    final distinctAlbums = songs.map((s) => _normalizeAlbumKey(s.album)).toSet();
    final firstWithArtwork = songs
        .where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty)
        .firstOrNull;

    return ArtistInfo(
      name: name,
      songCount: songs.length,
      albumCount: distinctAlbums.length,
      artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
    );
  }

  /// Aggregates artists directly in SQLite (GROUP BY) so large libraries are
  /// never loaded row-by-row into Dart memory.
  Future<List<ArtistInfo>> getArtists() async {
    final rows = await database.customSelect(
      '''
      SELECT
        CASE WHEN TRIM(artist) = '' THEN 'Unknown Artist' ELSE TRIM(artist) END AS artist_key,
        COUNT(*) AS song_count,
        COUNT(DISTINCT CASE WHEN TRIM(album) = '' THEN 'Unknown Album' ELSE TRIM(album) END)
          AS album_count,
        MAX(CASE WHEN artwork_path IS NOT NULL AND artwork_path <> ''
                 THEN artwork_path END) AS artwork
      FROM music_songs
      GROUP BY artist_key
      ''',
      readsFrom: {database.musicSongs},
    ).get();

    final artists = [
      for (final row in rows)
        ArtistInfo(
          name: row.read<String>('artist_key'),
          songCount: row.read<int>('song_count'),
          albumCount: row.read<int>('album_count'),
          artworkPath: row.readNullable<String>('artwork'),
        ),
    ];

    artists.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return artists;
  }

  Future<List<ArtistInfo>> searchArtists(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return [];

    final pattern = SongRepository.escapeLikePattern(trimmed);
    final rows = await (database.select(database.musicSongs)
          ..where((tbl) => tbl.artist.like(pattern, escapeChar: r'\')))
        .get();

    final artistMap = <String, List<MusicSong>>{};
    for (final song in rows) {
      final key = _normalizeArtistKey(song.artist);
      artistMap.putIfAbsent(key, () => []).add(song);
    }

    final artists = [
      for (final entry in artistMap.entries)
        _buildArtistInfo(entry.key, entry.value),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return artists.take(limit).toList();
  }

  Future<ArtistDetails?> getArtistDetails(String artistName) async {
    final normalizedName = _normalizeArtistKey(artistName);
    final allRows = await (database.select(database.musicSongs)
          ..where((tbl) => normalizedName == 'Unknown Artist'
              ? (tbl.artist.trim().equals('') |
                  tbl.artist.trim().equals('Unknown Artist'))
              : tbl.artist.trim().equals(normalizedName))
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
      final key = _normalizeAlbumKey(song.album);
      albumMap.putIfAbsent(key, () => []).add(song);
    }

    final albums = <AlbumInfo>[];
    for (final entry in albumMap.entries) {
      final songs = entry.value;
      final firstWithArtwork = songs
          .where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty)
          .firstOrNull;
      final year = songs.map((s) => s.year).where((y) => y > 0).firstOrNull ?? 0;
      final totalDuration = songs.fold<int>(0, (sum, s) => sum + s.duration);

      albums.add(
        AlbumInfo(
          name: entry.key,
          artist: normalizedName,
          year: year,
          songCount: songs.length,
          totalDurationMs: totalDuration,
          artworkPath: firstWithArtwork?.artworkPath ?? songs.first.artworkPath,
        ),
      );
    }

    final firstWithArtwork = allSongs
        .where((s) => s.artworkPath != null && s.artworkPath!.isNotEmpty)
        .firstOrNull;
    final info = ArtistInfo(
      name: normalizedName,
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
