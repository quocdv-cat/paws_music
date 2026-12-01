import 'package:flutter/material.dart';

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

  Future<List<SmartPlaylist>> getSmartPlaylists() async {
    final allSongs = await _songRepository.getAllSongs();
    if (allSongs.isEmpty) return const [];

    final mostPlayed = allSongs.where((s) => s.playCount > 0).toList()
      ..sort((a, b) => b.playCount.compareTo(a.playCount));

    final recentlyAdded = List<Song>.from(allSongs)
      ..sort((a, b) => b.dateAdded.compareTo(a.dateAdded));

    final forgottenGems = List<Song>.from(allSongs)
      ..sort((a, b) {
        final cmp = a.playCount.compareTo(b.playCount);
        if (cmp != 0) return cmp;
        final aLast = a.lastPlayed ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bLast = b.lastPlayed ?? DateTime.fromMillisecondsSinceEpoch(0);
        return aLast.compareTo(bLast);
      });

    final favorites = allSongs.where((s) => s.isFavorite).toList();

    final longTracks = allSongs.where((s) => s.duration >= 300000).toList()
      ..sort((a, b) => b.duration.compareTo(a.duration));

    return [
      if (mostPlayed.isNotEmpty)
        SmartPlaylist(
          type: SmartPlaylistType.mostPlayed,
          title: 'Top 25 Most Played',
          subtitle: '${mostPlayed.take(25).length} tracks',
          icon: Icons.trending_up_rounded,
          songs: mostPlayed.take(25).toList(),
        ),
      SmartPlaylist(
        type: SmartPlaylistType.recentlyAdded,
        title: 'Recently Added',
        subtitle: '${recentlyAdded.take(25).length} tracks',
        icon: Icons.new_releases_rounded,
        songs: recentlyAdded.take(25).toList(),
      ),
      SmartPlaylist(
        type: SmartPlaylistType.forgottenGems,
        title: 'Forgotten Gems',
        subtitle: '${forgottenGems.take(25).length} tracks',
        icon: Icons.auto_awesome_rounded,
        songs: forgottenGems.take(25).toList(),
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
