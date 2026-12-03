import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'helpers/just_audio_test_mock.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/search_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/library/library_screen.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  Song createSampleSong(String id,
      {required String title, required String artist}) {
    return Song(
      id: id,
      title: title,
      artist: artist,
      album: 'Test Album',
      albumArtist: artist,
      genre: 'Rock',
      year: 2024,
      trackNumber: 1,
      discNumber: 1,
      duration: 240000,
      filePath: '/storage/music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 5000000,
      artworkPath: null,
      dateAdded: DateTime.now(),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );
  }

  final justAudioMock = JustAudioTestMock();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    AudioPlayerService.instance;
    await Future<void>.delayed(const Duration(milliseconds: 20));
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
  });

  tearDown(() async {
    await db.close();
  });

  Widget buildApp(Widget child, {bool withMiniPlayer = false}) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        audioPlayerServiceProvider
            .overrideWithValue(AudioPlayerService.instance),
      ],
      child: MaterialApp(
        home: withMiniPlayer
            ? Scaffold(
                body: child, bottomNavigationBar: const MiniPlayer())
            : Material(child: child),
      ),
    );
  }

  group('End-to-End Flow Tests', () {
    // FLOW STEP 1 & 2: Import songs into database → verify Library UI
    testWidgets('Import songs → Library screen displays them',
        (WidgetTester tester) async {
      final song1 = createSampleSong('flow_s1',
          title: 'First Melody', artist: 'Paws Artist');
      final song2 = createSampleSong('flow_s2',
          title: 'Second Harmony', artist: 'Paws Band');
      await songRepo.upsertSongs([song1, song2]);

      // Verify DB import
      final allSongs = await songRepo.getAllSongs();
      expect(allSongs.length, equals(2));

      // Render Library and open Songs filter to verify songs appear
      await tester.pumpWidget(buildApp(const LibraryScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.text('Songs'));
      await tester.pumpAndSettle();

      expect(find.text('First Melody'), findsOneWidget);
      expect(find.text('Second Harmony'), findsOneWidget);
    });

    // FLOW STEP 3 → 4: Play from Library → MiniPlayer shows current song
    testWidgets('Library with MiniPlayer renders correctly',
        (WidgetTester tester) async {
      final song1 = createSampleSong('flow_s1',
          title: 'First Melody', artist: 'Paws Artist');
      await songRepo.upsertSongs([song1]);

      await tester.pumpWidget(
          buildApp(const LibraryScreen(), withMiniPlayer: true));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.text('Songs'));
      await tester.pumpAndSettle();

      // Library shows the song
      expect(find.text('First Melody'), findsWidgets);
      // MiniPlayer widget is present
      expect(find.byType(MiniPlayer), findsOneWidget);
    });

    // FLOW STEP 5: Full Player renders
    testWidgets('PlayerScreen renders without crash',
        (WidgetTester tester) async {
      await tester.pumpWidget(buildApp(const PlayerScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(PlayerScreen), findsOneWidget);
    });

    // FLOW: Real AudioPlayerService Queue navigation
    test('Queue: AudioPlayerService setQueue sets state and next() advances currentIndex',
        () async {
      final player = AudioPlayerService.instance;
      if (player.currentState.shuffleMode == ShuffleMode.on) {
        await player.toggleShuffle();
      }
      await player.setRepeatMode(RepeatMode.off);

      final song1 = createSampleSong('q1',
          title: 'First Melody', artist: 'Paws Artist');
      final song2 = createSampleSong('q2',
          title: 'Second Harmony', artist: 'Paws Band');
      final song3 = createSampleSong('q3',
          title: 'Third Beat', artist: 'Paws DJ');

      await player.setQueue([song1, song2, song3]);
      expect(player.currentState.queue.length, equals(3));
      expect(player.currentState.currentSong?.id, equals('q1'));
      expect(player.currentState.currentIndex, equals(0));

      await player.next();
      expect(player.currentState.currentSong?.id, equals('q2'));
      expect(player.currentState.currentIndex, equals(1));

      await player.next();
      expect(player.currentState.currentSong?.id, equals('q3'));
      expect(player.currentState.currentIndex, equals(2));

      await player.clearQueue();
    });

    // FLOW: Real Repeat all wraps around
    test('Queue: AudioPlayerService repeat all wraps to first song after last',
        () async {
      final player = AudioPlayerService.instance;
      if (player.currentState.shuffleMode == ShuffleMode.on) {
        await player.toggleShuffle();
      }
      final song1 = createSampleSong('r1',
          title: 'Song A', artist: 'Artist A');
      final song2 = createSampleSong('r2',
          title: 'Song B', artist: 'Artist B');

      await player.setRepeatMode(RepeatMode.all);
      await player.setQueue([song1, song2], startIndex: 1);
      expect(player.currentState.currentSong?.id, equals('r2'));
      expect(player.currentState.currentIndex, equals(1));

      await player.next();
      expect(player.currentState.currentSong?.id, equals('r1'));
      expect(player.currentState.currentIndex, equals(0));

      await player.setRepeatMode(RepeatMode.off);
      await player.clearQueue();
    });

    // FLOW: Real Shuffle order
    test('Queue: AudioPlayerService toggleShuffle preserves current song and visits all tracks',
        () async {
      final player = AudioPlayerService.instance;
      if (player.currentState.shuffleMode == ShuffleMode.on) {
        await player.toggleShuffle();
      }
      await player.setRepeatMode(RepeatMode.off);

      final songs = List.generate(
        8,
        (i) => createSampleSong('sh_$i',
            title: 'Shuffle Song $i', artist: 'Artist'),
      );

      await player.setQueue(songs, startIndex: 0);
      await player.toggleShuffle();
      expect(player.currentState.shuffleMode, equals(ShuffleMode.on));
      expect(player.currentState.currentSong?.id, equals('sh_0'));

      final visited = <String>{'sh_0'};
      for (var i = 0; i < 7; i++) {
        await player.next();
        visited.add(player.currentState.currentSong!.id);
      }
      expect(visited, equals(songs.map((s) => s.id).toSet()));

      await player.toggleShuffle();
      await player.clearQueue();
    });

    // FLOW: Background playback settings retained across track switches
    test('Background: AudioPlayerService retains volume, speed, and queue across next()',
        () async {
      final player = AudioPlayerService.instance;
      if (player.currentState.shuffleMode == ShuffleMode.on) {
        await player.toggleShuffle();
      }
      await player.setRepeatMode(RepeatMode.off);

      final song1 = createSampleSong('bg1',
          title: 'BG Song', artist: 'BG Artist');
      final song2 = createSampleSong('bg2',
          title: 'BG Song 2', artist: 'BG Artist 2');

      await player.setVolume(0.8);
      await player.setSpeed(1.5);
      await player.playQueue([song1, song2]);

      expect(player.currentState.currentSong?.id, equals('bg1'));
      expect(player.currentState.isPlaying, isTrue);
      expect(player.currentState.volume, closeTo(0.8, 0.001));
      expect(player.currentState.speed, closeTo(1.5, 0.001));

      await player.next();

      expect(player.currentState.currentSong?.id, equals('bg2'));
      expect(player.currentState.currentIndex, equals(1));
      expect(player.currentState.volume, closeTo(0.8, 0.001));
      expect(player.currentState.speed, closeTo(1.5, 0.001));
      expect(player.currentState.queue.length, equals(2));

      await player.setVolume(1.0);
      await player.setSpeed(1.0);
      await player.clearQueue();
    });

    // FLOW: History tracking
    test('History: play events are recorded in database', () async {
      await songRepo.upsertSongs([
        createSampleSong('hist1', title: 'History Track', artist: 'History Artist'),
      ]);
      final historyRepo = HistoryRepository(db);

      // Record play event
      await historyRepo.recordPlayedSong('hist1');

      final count = await historyRepo.getHistoryCount();
      expect(count, greaterThanOrEqualTo(1));
    });

    // FLOW: Search after import
    test('Search: imported songs are searchable', () async {
      final song1 = createSampleSong('srch1',
          title: 'Electric Dreams', artist: 'Synthwave');
      final song2 = createSampleSong('srch2',
          title: 'Ocean Waves', artist: 'Ambient');
      await songRepo.upsertSongs([song1, song2]);

      final searchRepo = SearchRepository(
        database: db,
        songRepository: songRepo,
        albumRepository: albumRepo,
        artistRepository: artistRepo,
        playlistRepository: playlistRepo,
      );
      final results = await searchRepo.searchAll('Electric');
      expect(results.songs.length, equals(1));
      expect(results.songs.first.title, equals('Electric Dreams'));
    });
  });
}
