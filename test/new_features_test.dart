import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/smart_playlist_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeSong({
  required String id,
  required String title,
  String artist = 'Artist',
  int playCount = 0,
  bool isFavorite = false,
  int duration = 180000,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: 'Album',
    albumArtist: artist,
    genre: 'Pop',
    year: 2024,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: '/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: playCount > 0 ? DateTime(2026, 2, 1) : null,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Song JSON serialization', () {
    test('round-trips all fields accurately', () {
      final song = _makeSong(id: 's1', title: 'Track 1', playCount: 5, isFavorite: true);
      final restored = Song.fromJson(song.toJson());
      expect(restored.id, song.id);
      expect(restored.title, song.title);
      expect(restored.artist, song.artist);
      expect(restored.playCount, 5);
      expect(restored.isFavorite, true);
      expect(restored.filePath, song.filePath);
    });
  });

  group('Database-backed new features', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late PlaylistRepository playlistRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      playlistRepo = PlaylistRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('SongRepository.updateSongMetadata updates tags', () async {
      await songRepo.upsertSongs([_makeSong(id: 's1', title: 'Old Title')]);
      await songRepo.updateSongMetadata(
        id: 's1',
        title: 'New Title',
        artist: 'New Artist',
        album: 'New Album',
        genre: 'Rock',
        year: 2025,
        trackNumber: 3,
      );

      final updated = await songRepo.getSongById('s1');
      expect(updated, isNotNull);
      expect(updated!.title, 'New Title');
      expect(updated.artist, 'New Artist');
      expect(updated.album, 'New Album');
      expect(updated.genre, 'Rock');
      expect(updated.year, 2025);
      expect(updated.trackNumber, 3);
    });

    test('SmartPlaylistRepository generates expected smart playlists', () async {
      await songRepo.upsertSongs([
        _makeSong(id: 's1', title: 'Hit Song', playCount: 20, isFavorite: true),
        _makeSong(id: 's2', title: 'Long Epic', playCount: 0, duration: 400000),
      ]);

      final smartRepo = SmartPlaylistRepository(songRepo);
      final playlists = await smartRepo.getSmartPlaylists();

      expect(
        playlists.any((p) => p.type == SmartPlaylistType.mostPlayed && p.songs.first.id == 's1'),
        isTrue,
      );
      expect(
        playlists.any((p) => p.type == SmartPlaylistType.favoritesMix && p.songs.length == 1),
        isTrue,
      );
      expect(
        playlists.any((p) => p.type == SmartPlaylistType.longTracks && p.songs.first.id == 's2'),
        isTrue,
      );
    });

    test('BackupService exports and restores playlists and favorites', () async {
      await songRepo.upsertSongs([
        _makeSong(id: 's1', title: 'Song 1', isFavorite: true),
        _makeSong(id: 's2', title: 'Song 2', isFavorite: false),
      ]);
      final plId = await playlistRepo.createPlaylist(name: 'Roadtrip');
      await playlistRepo.addSongToPlaylist(plId, 's1');
      await playlistRepo.addSongToPlaylist(plId, 's2');

      final backupService = BackupService(db);
      final payload = await backupService.buildBackupPayload();
      final jsonStr = jsonEncode(payload);

      // Reset favorites and playlists
      await songRepo.toggleFavorite('s1', false);
      await playlistRepo.deletePlaylist(plId);

      final result = await backupService.restoreFromJsonString(jsonStr);
      expect(result.playlistsRestored, 1);
      expect(result.favoritesRestored, 1);

      final restoredSong = await songRepo.getSongById('s1');
      expect(restoredSong?.isFavorite, isTrue);

      final restoredPlaylists = await playlistRepo.getAllPlaylists();
      expect(restoredPlaylists.length, 1);
      expect(restoredPlaylists.first.name, 'Roadtrip');
    });
  });
}
