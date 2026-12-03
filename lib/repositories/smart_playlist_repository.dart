import 'package:drift/drift.dart';
import 'package:flutter/material.dart';

import '../core/services/database/app_database.dart';
import '../models/song.dart';
import 'song_repository.dart';

enum SmartPlaylistType {
  mostPlayed,
  recentlyAdded,
  forgottenGems,
  favoritesMix,
  longTracks,
}

class SmartPlaylist {
  const SmartPlaylist({
    required this.type,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.songs,
  });

  final SmartPlaylistType type;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Song> songs;
}

class SmartPlaylistRepository {
  SmartPlaylistRepository(this._songRepository);

  final SongRepository _songRepository;

  static const int _topLimit = 25;

  Future<List<Song>> _query(
    void Function(SimpleSelectStatement<$MusicSongsTable, MusicSong> q) build,
  ) async {
    final db = _songRepository.database;
    final query = db.select(db.musicSongs);
    build(query);
    final rows = await query.get();
    return rows.map(Song.fromDriftRow).toList();
  }

  /// Builds every smart playlist with targeted SQL queries (WHERE / ORDER BY /
  /// LIMIT) instead of loading the whole library into Dart memory.
  Future<List<SmartPlaylist>> getSmartPlaylists() async {
    final db = _songRepository.database;
    final totalRow = await db.customSelect(
      'SELECT COUNT(*) AS c FROM music_songs',
      readsFrom: {db.musicSongs},
    ).getSingle();
    if (totalRow.read<int>('c') == 0) return const [];

    final mostPlayed = await _query(
      (q) => q
        ..where((t) => t.playCount.isBiggerThanValue(0))
        ..orderBy([
          (t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.desc),
        ])
        ..limit(_topLimit),
    );

    final recentlyAdded = await _query(
      (q) => q
        ..orderBy([
          (t) => OrderingTerm(expression: t.dateAdded, mode: OrderingMode.desc),
        ])
        ..limit(_topLimit),
    );

    final forgottenGems = await _query(
      (q) => q
        ..orderBy([
          (t) => OrderingTerm(expression: t.playCount, mode: OrderingMode.asc),
          (t) => OrderingTerm(
                expression: t.lastPlayed,
                mode: OrderingMode.asc,
                nulls: NullsOrder.first,
              ),
        ])
        ..limit(_topLimit),
    );

    final favorites = await _query(
      (q) => q
        ..where((t) => t.isFavorite.equals(true))
        ..orderBy([
          (t) => OrderingTerm(expression: t.title, mode: OrderingMode.asc),
        ]),
    );

    final longTracks = await _query(
      (q) => q
        ..where((t) => t.duration.isBiggerOrEqualValue(300000))
        ..orderBy([
          (t) => OrderingTerm(expression: t.duration, mode: OrderingMode.desc),
        ]),
    );

    return [
      if (mostPlayed.isNotEmpty)
        SmartPlaylist(
          type: SmartPlaylistType.mostPlayed,
          title: 'Top 25 Most Played',
          subtitle: '${mostPlayed.length} tracks',
          icon: Icons.trending_up_rounded,
          songs: mostPlayed,
        ),
      SmartPlaylist(
        type: SmartPlaylistType.recentlyAdded,
        title: 'Recently Added',
        subtitle: '${recentlyAdded.length} tracks',
        icon: Icons.new_releases_rounded,
        songs: recentlyAdded,
      ),
      SmartPlaylist(
        type: SmartPlaylistType.forgottenGems,
        title: 'Forgotten Gems',
        subtitle: '${forgottenGems.length} tracks',
        icon: Icons.auto_awesome_rounded,
        songs: forgottenGems,
      ),
      if (favorites.isNotEmpty)
        SmartPlaylist(
          type: SmartPlaylistType.favoritesMix,
          title: 'Favorites Mix',
          subtitle: '${favorites.length} tracks',
          icon: Icons.favorite_rounded,
          songs: favorites,
        ),
      if (longTracks.isNotEmpty)
        SmartPlaylist(
          type: SmartPlaylistType.longTracks,
          title: 'Long Tracks (5+ min)',
          subtitle: '${longTracks.length} tracks',
          icon: Icons.timer_rounded,
          songs: longTracks,
        ),
    ];
  }
}
