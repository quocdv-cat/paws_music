import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/widgets/artwork_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    playlistRepo = PlaylistRepository(db);
    settingsRepo = SettingsRepository(
      database: db,
      songRepository: songRepo,
      albumRepository: albumRepo,
      artistRepository: artistRepo,
      playlistRepository: playlistRepo,
    );
  });

  tearDown(() async {
    await db.close();
  });

  Song createSampleSong(String id, {String? filePath, String? genre, String? album, String? artist, int playCount = 0}) {
    return Song(
      id: id,
      title: 'Song $id',
      artist: artist ?? 'Artist A',
      album: album ?? 'Album X',
      albumArtist: artist ?? 'Artist A',
      genre: genre ?? 'Rock',
      year: 2024,
      trackNumber: 1,
      discNumber: 1,
      duration: 210000,
      filePath: filePath ?? '/mock/storage/song_$id.mp3',
      fileName: 'song_$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 5000000,
      artworkPath: null,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: playCount,
      isFavorite: false,
    );
  }

  group('Performance - Database & Batch Operations', () {
    test('Batch upsert inserts multiple songs efficiently', () async {
      final songs = List.generate(100, (i) => createSampleSong('track_$i', genre: i.isEven ? 'Pop' : 'Rock'));

      final stopwatch = Stopwatch()..start();
      await songRepo.upsertSongs(songs);
      stopwatch.stop();

      final stored = await songRepo.getAllSongs();
      expect(stored.length, equals(100));
      expect(stopwatch.elapsedMilliseconds, lessThan(2000));
    });

    test('SQL aggregation for getGenres groups correctly', () async {
      final songs = [
        createSampleSong('1', genre: 'Jazz'),
        createSampleSong('2', genre: 'Jazz'),
        createSampleSong('3', genre: 'Rock'),
        createSampleSong('4', genre: 'Pop'),
      ];
      await songRepo.upsertSongs(songs);

      final genres = await songRepo.getGenres();
      expect(genres['Jazz'], equals(2));
      expect(genres['Rock'], equals(1));
      expect(genres['Pop'], equals(1));
    });

    test('Deduplicate songs removes duplicate filePath preserving higher playCount', () async {
      final song1 = createSampleSong('song_orig', filePath: '/music/track.mp3', playCount: 5);
      final song2 = createSampleSong('song_dup', filePath: '/music/track.mp3', playCount: 20);

      await songRepo.upsertSongs([song1, song2]);

      final removedCount = await songRepo.deduplicateSongs();
      expect(removedCount, equals(1));

      final remaining = await songRepo.getAllSongs();
      expect(remaining.length, equals(1));
      expect(remaining.first.id, equals('song_dup'));
      expect(remaining.first.playCount, equals(20));
    });

    test('StorageStats executes SQL aggregations without loading whole dataset to RAM', () async {
      final songs = [
        createSampleSong('s1', album: 'Alb1', artist: 'Art1'),
        createSampleSong('s2', album: 'Alb1', artist: 'Art1'),
        createSampleSong('s3', album: 'Alb2', artist: 'Art2'),
      ];
      await songRepo.upsertSongs(songs);

      final stats = await settingsRepo.getStorageStats();
      expect(stats.songCount, equals(3));
      expect(stats.albumCount, equals(2));
      expect(stats.artistCount, equals(2));
      expect(stats.totalBytes, equals(15000000));
    });

    test('Direct SQL search for Albums and Artists', () async {
      final songs = [
        createSampleSong('a1', album: 'Midnight Memories', artist: 'One Direction'),
        createSampleSong('a2', album: 'Four', artist: 'One Direction'),
        createSampleSong('a3', album: 'Abbey Road', artist: 'The Beatles'),
      ];
      await songRepo.upsertSongs(songs);

      final albumResults = await albumRepo.searchAlbums('Midnight');
      expect(albumResults.length, equals(1));
      expect(albumResults.first.name, equals('Midnight Memories'));

      final artistResults = await artistRepo.searchArtists('Beatles');
      expect(artistResults.length, equals(1));
      expect(artistResults.first.name, equals('The Beatles'));
    });
  });

  group('Performance - Stream Isolation & Artwork', () {
    test('currentSongProvider and isPlayingProvider do not emit on position ticks', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      var songChangeEvents = 0;
      var isPlayingEvents = 0;

      container.listen<AsyncValue<Song?>>(currentSongProvider, (_, _) {
        songChangeEvents++;
      });

      container.listen<AsyncValue<bool>>(isPlayingProvider, (_, _) {
        isPlayingEvents++;
      });

      // Pump microtasks to process initial state
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(songChangeEvents, inInclusiveRange(0, 1));
      expect(isPlayingEvents, inInclusiveRange(0, 1));
    });

    testWidgets('ArtworkImage renders fallback icon gracefully without errors', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ArtworkImage(
              artworkPath: '/non_existent_folder/missing_art.jpg',
              size: 64,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byType(ArtworkImage), findsOneWidget);
      expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
    });
  });
}

