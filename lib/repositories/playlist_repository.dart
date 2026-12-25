import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';

class PlaylistRepository {
  PlaylistRepository(this.database);

  final AppDatabase database;

  /// Get all playlists
  Future<List<PlaylistData>> getAllPlaylists() async {
    final rows = await (database.select(database.playlists)
          ..orderBy([(t) => OrderingTerm(expression: t.createdAt, mode: OrderingMode.desc)]))
        .get();
    return rows.map((row) => PlaylistData.fromDriftRow(row)).toList();
  }

  /// Create a new playlist
  Future<String> createPlaylist({
    required String name,
    String? description,
    String? cover,
  }) async {
    final id = const Uuid().v4();
    await database.into(database.playlists).insert(
      PlaylistsCompanion(
        id: Value(id),
        name: Value(name),
        description: Value(description ?? ''),
        cover: Value(cover),
      ),
    );
    return id;
  }

  /// Get playlist with songs
  Future<PlaylistWithSongs?> getPlaylistWithSongs(String playlistId) async {
    final playlist = await (database.select(database.playlists)
          ..where((p) => p.id.equals(playlistId)))
        .getSingleOrNull();

    if (playlist == null) return null;

    final entries = await (database.select(database.playlistEntries)
          ..where((e) => e.playlistId.equals(playlistId))
          ..orderBy([(e) => OrderingTerm(expression: e.position)]))
        .get();

    final songIds = entries.map((e) => e.songId).toSet().toList();
    final songsById = <String, Song>{};
    for (var i = 0; i < songIds.length; i += 400) {
      final end = (i + 400).clamp(0, songIds.length);
      final chunk = songIds.sublist(i, end);
      final songRows = await (database.select(database.musicSongs)
            ..where((s) => s.id.isIn(chunk)))
          .get();
      for (final row in songRows) {
        songsById[row.id] = Song.fromDriftRow(row);
      }
    }

    final songs = [
      for (final entry in entries)
        if (songsById[entry.songId] != null) songsById[entry.songId]!,
    ];

    return PlaylistWithSongs(
      id: playlist.id,
      name: playlist.name,
      description: playlist.description,
      cover: playlist.cover,
      songs: songs,
    );
  }

  /// Add song to playlist
  Future<void> addSongToPlaylist(String playlistId, String songId) async {
    await database.transaction(() async {
      final exists = await (database.select(database.playlistEntries)
            ..where((e) =>
                e.playlistId.equals(playlistId) &
                e.songId.equals(songId)))
          .getSingleOrNull();

      if (exists != null) return; // Already in playlist

      final maxPos = database.playlistEntries.position.max();
      final query = database.selectOnly(database.playlistEntries)
        ..where(database.playlistEntries.playlistId.equals(playlistId))
        ..addColumns([maxPos]);
      final maxRow = await query.getSingleOrNull();
      final maxPosition = maxRow?.read(maxPos) ?? -1;

      await database.into(database.playlistEntries).insert(
            PlaylistEntriesCompanion(
              playlistId: Value(playlistId),
              songId: Value(songId),
              position: Value(maxPosition + 1),
            ),
          );
    });
  }

  /// Remove song from playlist
  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    await (database.delete(database.playlistEntries)
          ..where((e) =>
              e.playlistId.equals(playlistId) &
              e.songId.equals(songId)))
        .go();
  }

  /// Remove any matching song IDs (e.g. `ytm_<id>` / `local_ytm_<id>`) from playlist
  Future<void> removeSongFromPlaylistByIds(
    String playlistId,
    Iterable<String> songIds,
  ) async {
    final ids = songIds.where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return;
    await (database.delete(database.playlistEntries)
          ..where((e) =>
              e.playlistId.equals(playlistId) &
              e.songId.isIn(ids)))
        .go();
  }

  /// Returns the set of local playlist IDs that contain [songId] or any [alternateSongIds].
  Future<Set<String>> getPlaylistIdsContainingSong(
    String songId, {
    Iterable<String> alternateSongIds = const [],
  }) async {
    final ids = <String>{
      if (songId.isNotEmpty) songId,
      for (final alt in alternateSongIds)
        if (alt.isNotEmpty) alt,
    }.toList();
    if (ids.isEmpty) return const <String>{};
    final query = database.selectOnly(database.playlistEntries)
      ..where(database.playlistEntries.songId.isIn(ids))
      ..addColumns([database.playlistEntries.playlistId]);
    final rows = await query.get();
    return {
      for (final row in rows) ?row.read(database.playlistEntries.playlistId),
    };
  }

  /// Reorder songs in playlist transactionally and normalize contiguous `0..N-1` positions.
  Future<void> reorderPlaylistSong(
    String playlistId,
    String songId,
    int newPosition,
  ) async {
    await database.transaction(() async {
      final entries = await (database.select(database.playlistEntries)
            ..where((e) => e.playlistId.equals(playlistId))
            ..orderBy([
              (e) => OrderingTerm(expression: e.position, mode: OrderingMode.asc),
              (e) => OrderingTerm(expression: e.songId, mode: OrderingMode.asc),
            ]))
          .get();

      final oldIdx = entries.indexWhere((e) => e.songId == songId);
      if (oldIdx < 0) return;

      final reordered = List<PlaylistEntry>.from(entries);
      final moved = reordered.removeAt(oldIdx);
      final targetIdx = newPosition.clamp(0, reordered.length);
      reordered.insert(targetIdx, moved);

      for (var i = 0; i < reordered.length; i++) {
        final entry = reordered[i];
        if (entry.position != i) {
          await (database.update(database.playlistEntries)
                ..where((e) =>
                    e.playlistId.equals(playlistId) &
                    e.songId.equals(entry.songId)))
              .write(PlaylistEntriesCompanion(position: Value(i)));
        }
      }
    });
  }

  /// Update playlist details (name and optional description)
  Future<void> updatePlaylist(String playlistId, String name, [String? description]) async {
    await (database.update(database.playlists)
          ..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(
      name: Value(name),
      description: description != null ? Value(description) : const Value.absent(),
    ));
  }

  /// Rename playlist
  Future<void> renamePlaylist(String playlistId, String newName) async {
    await (database.update(database.playlists)
          ..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(name: Value(newName)));
  }

  /// Update playlist description
  Future<void> updatePlaylistDescription(String playlistId, String description) async {
    await (database.update(database.playlists)
          ..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(description: Value(description)));
  }

  /// Update playlist cover
  Future<void> updatePlaylistCover(String playlistId, String? cover) async {
    await (database.update(database.playlists)
          ..where((p) => p.id.equals(playlistId)))
        .write(PlaylistsCompanion(cover: Value(cover)));
  }

  /// Delete playlist
  Future<void> deletePlaylist(String playlistId) async {
    await database.transaction(() async {
      await (database.delete(database.playlistEntries)
            ..where((e) => e.playlistId.equals(playlistId)))
          .go();
      await (database.delete(database.playlists)
            ..where((p) => p.id.equals(playlistId)))
          .go();
    });
  }

  /// Get playlist song count (inner-joined with music_songs to exclude orphaned entries)
  Future<int> getPlaylistSongCount(String playlistId) async {
    final countCol = database.playlistEntries.songId.count();
    final query = database.selectOnly(database.playlistEntries)
      ..addColumns([countCol])
      ..join([
        innerJoin(
          database.musicSongs,
          database.musicSongs.id.equalsExp(database.playlistEntries.songId),
        ),
      ])
      ..where(database.playlistEntries.playlistId.equals(playlistId));
    final row = await query.getSingle();
    return row.read(countCol) ?? 0;
  }

  /// Get playlists (legacy)
  Future<List<Playlist>> getPlaylists() async {
    final rows = await database.select(database.playlists).get();
    return rows.map((row) => Playlist(row.id, row.name, row.createdAt)).toList();
  }
}

class Playlist {
  const Playlist(this.id, this.name, this.createdAt);

  final String id;
  final String name;
  final DateTime createdAt;
}

class PlaylistData {
  final String id;
  final String name;
  final String description;
  final String? cover;

  PlaylistData({
    required this.id,
    required this.name,
    required this.description,
    this.cover,
  });

  factory PlaylistData.fromDriftRow(dynamic row) {
    return PlaylistData(
      id: row.id as String,
      name: row.name as String,
      description: row.description as String,
      cover: row.cover as String?,
    );
  }
}

class PlaylistWithSongs {
  final String id;
  final String name;
  final String description;
  final String? cover;
  final List<Song> songs;

  PlaylistWithSongs({
    required this.id,
    required this.name,
    required this.description,
    this.cover,
    required this.songs,
  });
}
