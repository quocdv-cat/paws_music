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

  /// Aggregates albums directly in SQLite (GROUP BY) so large libraries are
  /// never loaded row-by-row into Dart memory.
  Future<List<AlbumInfo>> getAlbums() async {
    final rows = await database.customSelect(
      '''
      SELECT
        CASE WHEN TRIM(album) = '' THEN 'Unknown Album' ELSE TRIM(album) END AS album_key,
        COUNT(*) AS song_count,
        COALESCE(SUM(duration), 0) AS total_duration,
        COALESCE(MIN(CASE WHEN year > 0 THEN year END), 0) AS album_year,
        MAX(CASE WHEN TRIM(album_artist) <> '' AND TRIM(album_artist) <> 'Unknown Artist'
                 THEN TRIM(album_artist) END) AS album_artist_name,
        MAX(CASE WHEN TRIM(artist) <> '' THEN TRIM(artist) END) AS artist_name,
        MAX(CASE WHEN artwork_path IS NOT NULL AND artwork_path <> ''
                 THEN artwork_path END) AS artwork
      FROM music_songs
      GROUP BY album_key
      ''',
      readsFrom: {database.musicSongs},
    ).get();

    final albums = [
      for (final row in rows)
        AlbumInfo(
          name: row.read<String>('album_key'),
          artist: row.readNullable<String>('album_artist_name') ??
              row.readNullable<String>('artist_name') ??
              'Unknown Artist',
          year: row.read<int>('album_year'),
          songCount: row.read<int>('song_count'),
          totalDurationMs: row.read<int>('total_duration'),
          artworkPath: row.readNullable<String>('artwork'),
        ),
    ];

    albums.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return albums;
  }

  Future<List<AlbumInfo>> searchAlbums(String query, {int limit = 20}) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty || limit <= 0) return [];

    final pattern = SongRepository.escapeLikePattern(trimmed);
    final rows = await database.customSelect(
      '''
      SELECT
        CASE WHEN TRIM(album) = '' THEN 'Unknown Album' ELSE TRIM(album) END AS album_key,
        COUNT(*) AS song_count,
        COALESCE(SUM(duration), 0) AS total_duration,
        COALESCE(MIN(CASE WHEN year > 0 THEN year END), 0) AS album_year,
        MAX(CASE WHEN TRIM(album_artist) <> '' AND TRIM(album_artist) <> 'Unknown Artist'
                 THEN TRIM(album_artist) END) AS album_artist_name,
        MAX(CASE WHEN TRIM(artist) <> '' THEN TRIM(artist) END) AS artist_name,
        MAX(CASE WHEN artwork_path IS NOT NULL AND artwork_path <> ''
                 THEN artwork_path END) AS artwork
      FROM music_songs
      WHERE album LIKE ? ESCAPE '\\'
         OR artist LIKE ? ESCAPE '\\'
         OR album_artist LIKE ? ESCAPE '\\'
      GROUP BY album_key
      ORDER BY LOWER(album_key) ASC
      LIMIT ?
      ''',
      variables: [
        Variable.withString(pattern),
        Variable.withString(pattern),
        Variable.withString(pattern),
        Variable.withInt(limit),
      ],
      readsFrom: {database.musicSongs},
    ).get();

    return [
      for (final row in rows)
        AlbumInfo(
          name: row.read<String>('album_key'),
          artist: row.readNullable<String>('album_artist_name') ??
              row.readNullable<String>('artist_name') ??
              'Unknown Artist',
          year: row.read<int>('album_year'),
          songCount: row.read<int>('song_count'),
          totalDurationMs: row.read<int>('total_duration'),
          artworkPath: row.readNullable<String>('artwork'),
        ),
    ];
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
