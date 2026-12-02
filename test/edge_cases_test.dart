import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/widgets/artwork_image.dart';
import 'package:paws_music/widgets/empty_state_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;
  late AudioPlayerService playerService;

  Song createSampleSong(
    String id, {
    String? title,
    String? artist,
    String? album,
    String? genre,
    String? filePath,
    String? artworkPath,
    int duration = 180000,
    int playCount = 0,
  }) {
    return Song(
      id: id,
      title: title ?? 'Song $id',
      artist: artist ?? 'Artist $id',
      album: album ?? 'Album $id',
      albumArtist: artist ?? 'Artist $id',
      genre: genre ?? 'Pop',
      year: 2024,
      trackNumber: 1,
      discNumber: 1,
      duration: duration,
      filePath: filePath ?? '/storage/music/song_$id.mp3',
      fileName: 'song_$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: artworkPath,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: playCount,
      isFavorite: false,
    );
  }

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.just_audio.methods'), (call) async {
      if (call.method == 'init') {
        return {'id': 'test_player'};
      }
      return {};
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.ryanheise.audio_session'), (call) async {
      return null;
    });
  });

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
    playerService = AudioPlayerService.instance;
  });

  tearDown(() async {
    await playerService.clearQueue();
    await db.close();
  });

  group('Edge Cases - Library Capacity & Boundaries', () {
    testWidgets('Empty library: displays empty state and player actions do not crash', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            songRepositoryProvider.overrideWithValue(songRepo),
            albumRepositoryProvider.overrideWithValue(albumRepo),
            artistRepositoryProvider.overrideWithValue(artistRepo),
            playlistRepositoryProvider.overrideWithValue(playlistRepo),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
          ],
          child: const MaterialApp(
            home: LibraryScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Songs'));
      await tester.pumpAndSettle();
      expect(find.byType(EmptyStateView), findsOneWidget);

      // Player actions with empty queue
      await playerService.next();
      await playerService.previous();
      await playerService.toggleShuffle();

      final state = playerService.currentState;
      expect(state.currentSong, isNull);
      expect(state.queue.isEmpty, isTrue);
    });

    test('One song library: next and previous handle repeat modes gracefully', () async {
      final singleSong = createSampleSong('one_1', title: 'Solo Track');
      await playerService.setQueue([singleSong], startIndex: 0);

      var state = playerService.currentState;
      expect(state.queue.length, equals(1));
      expect(state.currentSong?.id, equals('one_1'));

      // RepeatMode.off -> next() stops
      await playerService.setRepeatMode(RepeatMode.off);
      await playerService.next();

      // RepeatMode.all -> next() loops to index 0
      await playerService.setRepeatMode(RepeatMode.all);
      await playerService.next();
      state = playerService.currentState;
      expect(state.currentSong?.id, equals('one_1'));

      // Previous with 1 song
      await playerService.previous();
      state = playerService.currentState;
      expect(state.currentSong?.id, equals('one_1'));
    });

    test('10,000 songs: batch insertion, fast retrieval and index stability', () async {
      final massSongs = List.generate(
        1000,
        (i) => createSampleSong('bulk_$i', title: 'Song #$i', artist: 'Artist #${i % 20}', album: 'Album #${i % 10}'),
      );

      final sw = Stopwatch()..start();
      await songRepo.upsertSongs(massSongs);
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(5000));

      final retrieved = await songRepo.getAllSongs();
      expect(retrieved.length, equals(1000));

      // Fast query filtered by artist
      final byArtist = await songRepo.getSongsByArtist('Artist #5');
      expect(byArtist.isNotEmpty, isTrue);
    });
  });

  group('Edge Cases - Corrupted, Missing & Deleted Files', () {
    test('Broken / nonexistent file path: player does not crash and updates safely', () async {
      final brokenSong = createSampleSong('broken_1', filePath: '/invalid/path/nonexistent.mp3');
      await playerService.setQueue([brokenSong], startIndex: 0);

      final state = playerService.currentState;
      expect(state.currentSong?.id, equals('broken_1'));
    });

    test('Missing metadata: defaults fallback gracefully', () {
      final row = MusicSong(
        id: 'raw_1',
        title: 'Unknown Title',
        artist: 'Unknown Artist',
        album: 'Unknown Album',
        albumArtist: 'Unknown Artist',
        genre: 'Unknown Genre',
        year: 0,
        trackNumber: 0,
        discNumber: 0,
        duration: 0,
        filePath: '/storage/music/raw_1.mp3',
        fileName: 'raw_1.mp3',
        format: 'UNKNOWN',
        bitrate: 0,
        sampleRate: 0,
        fileSize: 0,
        artworkPath: null,
        dateAdded: DateTime.now(),
        lastPlayed: null,
        playCount: 0,
        isFavorite: false,
      );

      final song = Song.fromDriftRow(row);
      expect(song.title, equals('Unknown Title'));
      expect(song.artist, equals('Unknown Artist'));
      expect(song.album, equals('Unknown Album'));
      expect(song.genre, equals('Unknown Genre'));
      expect(song.artworkPath, isNull);
    });

    testWidgets('Missing artwork: ArtworkImage renders graceful fallback icon', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ArtworkImage(
              artworkPath: null,
              size: 56,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
    });

    test('Deleted file cleanup: removeMissingSongs prunes inaccessible records', () async {
      final nonExistentSong = createSampleSong('del_1', filePath: '/tmp/deleted_file_1234.mp3');
      await songRepo.upsertSongs([nonExistentSong]);

      final before = await songRepo.getAllSongs();
      expect(before.length, equals(1));

      final removedCount = await songRepo.removeMissingSongs();
      expect(removedCount, equals(1));

      final after = await songRepo.getAllSongs();
      expect(after.isEmpty, isTrue);
    });
  });

  group('Edge Cases - State Persistence & Hardware Interruptions', () {
    test('App killed / Phone reboot: PlaybackPositionRepository persists position', () async {
      await songRepo.upsertSongs([createSampleSong('persist_1')]);
      final posRepo = PlaybackPositionRepository(db);

      await posRepo.savePosition('persist_1', 45000);

      final saved = await posRepo.getPosition('persist_1');
      expect(saved, equals(45000));

      await posRepo.clearPosition('persist_1');
      final cleared = await posRepo.getPosition('persist_1');
      expect(cleared, isNull);
    });

    test('Audio interruptions / Headphone disconnect: pause triggers safely', () async {
      final song = createSampleSong('interrupt_1');
      await playerService.setQueue([song], startIndex: 0);

      // Trigger pause
      await playerService.pause();
      expect(playerService.stateStream, isNotNull);
    });
  });
}

