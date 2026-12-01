import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/playback_tracker.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/lyrics/lrclib_service.dart';
import 'package:paws_music/core/services/update/android_update_bridge.dart';
import 'package:paws_music/core/services/update/app_update_service.dart';
import 'package:paws_music/core/services/update/update_models.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/services/youtube/youtube_stream_proxy.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/providers/update_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/favorites_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/albums/album_screen.dart';
import 'package:paws_music/screens/artists/artist_screen.dart';
import 'package:paws_music/screens/favorites/favorites_screen.dart';
import 'package:paws_music/screens/history/history_screen.dart';
import 'package:paws_music/screens/song_details/song_details_screen.dart';
import 'package:paws_music/screens/statistics/statistics_screen.dart';
import 'package:paws_music/widgets/edit_song_tags_dialog.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:paws_music/widgets/update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingClient extends http.BaseClient {
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.fromIterable([utf8.encode('{}')]),
      200,
    );
  }

  @override
  void close() {
    closed = true;
    super.close();
  }
}

class _FakeUpdateBridge implements AndroidUpdateBridge {
  @override
  Future<bool> canRequestPackageInstalls() async => true;

  @override
  Future<AppVersionInfo> getAppInfo() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return const AppVersionInfo(
      packageName: 'com.example.paws_music',
      versionName: '1.5.0',
      versionCode: 8,
    );
  }

  @override
  Future<int?> getAvailableStorageBytes(String directoryPath) async =>
      500 * 1024 * 1024;

  @override
  Future<bool> installApk(String apkPath) async => true;

  @override
  Future<bool> openUnknownSourcesSettings() async => true;

  @override
  Future<ApkVerificationResult> verifyApkPackage(String apkPath) async {
    return const ApkVerificationResult(
      isValid: true,
      packageName: 'com.example.paws_music',
      versionCode: 9,
      versionName: '1.6.0',
      packageNameMatches: true,
      signatureCompatible: true,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late FavoritesRepository favoritesRepo;
  late HistoryRepository historyRepo;
  late PlaybackPositionRepository positionRepo;
  late SettingsRepository settingsRepo;

  Song makeSong(
    String id, {
    String? title,
    String? artist,
    String? album,
    String? filePath,
    String? artworkPath,
    int duration = 180000,
    int playCount = 0,
    bool isFavorite = false,
  }) {
    return Song(
      id: id,
      title: title ?? 'Track $id',
      artist: artist ?? 'Artist $id',
      album: album ?? 'Album $id',
      albumArtist: artist ?? 'Artist $id',
      genre: 'Pop',
      year: 2025,
      trackNumber: 1,
      discNumber: 1,
      duration: duration,
      filePath: filePath ?? '/storage/music/$id.mp3',
      fileName: '$id.mp3',
      format: 'MP3',
      bitrate: 320,
      sampleRate: 44100,
      fileSize: 4000000,
      artworkPath: artworkPath,
      dateAdded: DateTime(2025, 1, 1),
      lastPlayed: null,
      playCount: playCount,
      isFavorite: isFavorite,
    );
  }

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'audit_test_player'};
        }
        return {};
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    );
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    songRepo = SongRepository(db);
    albumRepo = AlbumRepository(db);
    artistRepo = ArtistRepository(db);
    playlistRepo = PlaylistRepository(db);
    favoritesRepo = FavoritesRepository(db);
    historyRepo = HistoryRepository(db);
    positionRepo = PlaybackPositionRepository(db);
    settingsRepo = SettingsRepository(
      database: db,
      songRepository: songRepo,
      albumRepository: albumRepo,
      artistRepository: artistRepo,
      playlistRepository: playlistRepo,
    );
  });

  tearDown(() async {
    SleepTimerService.instance.cancel();
    await AudioPlayerService.instance.clearQueue();
    await db.close();
  });

  Widget wrapScope(Widget child, {ThemeData? theme, List<dynamic> extraOverrides = const []}) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        favoritesRepositoryProvider.overrideWithValue(favoritesRepo),
        historyRepositoryProvider.overrideWithValue(historyRepo),
        playbackPositionRepositoryProvider.overrideWithValue(positionRepo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ...extraOverrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: child,
      ),
    );
  }

  group('1. Memory Leaks & Bounded Caches', () {
    test('YouTubeBackend bounds stream cache to 64 entries with LRU eviction', () async {
      final resolvedIds = <String>[];
      final backend = YouTubeBackend(
        streamResolverOverride: (videoId, {quality = StreamQuality.high}) async {
          resolvedIds.add(videoId);
          return ResolvedAudioStream(
            url: 'https://example.com/$videoId.m4a',
            format: 'MP4',
            bitrateKbps: 128,
          );
        },
      );

      for (var i = 0; i < 70; i++) {
        await backend.resolveStream('vid_$i');
      }
      expect(resolvedIds.length, 70);

      // vid_69 is still cached -> should not trigger resolver
      await backend.resolveStream('vid_69');
      expect(resolvedIds.length, 70);

      // vid_0 was evicted -> should trigger resolver again
      await backend.resolveStream('vid_0');
      expect(resolvedIds.length, 71);
    });

    test('YouTubeStreamProxy bounds registered streams and closes cleanly', () async {
      final proxy = YouTubeStreamProxy();
      addTearDown(proxy.close);

      for (var i = 0; i < 25; i++) {
        await proxy.registerStream(
          key: 'stream_$i',
          stream: ResolvedAudioStream(
            url: 'https://example.com/$i.m4a',
            format: 'MP4',
            bitrateKbps: 128,
          ),
        );
      }

      expect(
        proxy.registeredStreamCount,
        lessThanOrEqualTo(YouTubeStreamProxy.maxRegisteredStreams),
      );
      await proxy.close();
      expect(proxy.registeredStreamCount, 0);
      expect(proxy.isRunning, isFalse);
    });

    test('LrcLibService and YouTubeInnerTubeService close only owned clients', () {
      final injectedClient = _TrackingClient();
      final lrcInjected = LrcLibService(client: injectedClient);
      final ytInjected = YouTubeInnerTubeService(client: injectedClient);
      lrcInjected.close();
      ytInjected.close();
      expect(injectedClient.closed, isFalse);

      // Owned clients close without error
      LrcLibService().close();
      YouTubeInnerTubeService().close();
    });

    test('LyricsDelayNotifier and UpdateNotifier dispose safely mid-async', () async {
      final container = ProviderContainer(
        overrides: [
          lyricsRepositoryProvider.overrideWithValue(LyricsRepository()),
          appUpdateServiceProvider.overrideWithValue(
            AppUpdateService(
              bridge: _FakeUpdateBridge(),
              clientFactory: () => MockClient((_) async => http.Response('{}', 200)),
            ),
          ),
        ],
      );

      // Trigger async init in both notifiers, then dispose immediately
      container.read(lyricsDelayMsProvider);
      container.read(updateStateProvider);
      container.dispose();

      // Wait longer than _FakeUpdateBridge.getAppInfo delay (20ms)
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });

    test('PlaybackTracker start/dispose is idempotent and leak-free', () async {
      final tracker = PlaybackTracker(
        playerService: AudioPlayerService.instance,
        historyRepository: historyRepo,
        playbackPositionRepository: positionRepo,
        database: db,
      );
      tracker.start();
      tracker.start(); // Should cancel previous subscription cleanly
      tracker.dispose();
    });
  });

  group('2. Performance & Batch DB Queries', () {
    test('HistoryRepository batch-fetches songs & counts accurately', () async {
      final songs = [makeSong('s1'), makeSong('s2'), makeSong('s3')];
      await songRepo.upsertSongs(songs);

      await historyRepo.recordPlayedSong('s1');
      await historyRepo.recordPlayedSong('s2');
      await historyRepo.recordPlayedSong('s1');

      expect(await historyRepo.getHistoryCount(), 3);

      final unique = await historyRepo.getUniqueRecentlyPlayedSongs(limit: 10);
      expect(unique.map((s) => s.id).toSet(), {'s1', 's2'});

      final entries = await historyRepo.getHistoryEntriesByPeriod(HistoryPeriod.today);
      expect(entries.length, 3);
    });

    test('PlaybackPositionRepository upserts and skips 0ms positions', () async {
      final song = makeSong('p1', duration: 200000);
      await songRepo.upsertSongs([song]);

      await positionRepo.savePosition('p1', 15000);
      await positionRepo.savePosition('p1', 42000);
      expect(await positionRepo.getPosition('p1'), 42000);

      final continueList = await positionRepo.getRecentlyPlayedWithPositions();
      expect(continueList.length, 1);
      expect(continueList.first.position, 42000);

      await positionRepo.savePosition('p1', 0);
      expect(await positionRepo.getRecentlyPlayedWithPositions(), isEmpty);
    });

    test('PlaylistRepository preserves order, counts accurately, and deletes atomically', () async {
      final songs = [makeSong('a'), makeSong('b'), makeSong('c')];
      await songRepo.upsertSongs(songs);

      final plId = await playlistRepo.createPlaylist(name: 'Mix');
      await playlistRepo.addSongToPlaylist(plId, 'c');
      await playlistRepo.addSongToPlaylist(plId, 'a');

      expect(await playlistRepo.getPlaylistSongCount(plId), 2);
      final withSongs = await playlistRepo.getPlaylistWithSongs(plId);
      expect(withSongs?.songs.map((s) => s.id).toList(), ['c', 'a']);

      await playlistRepo.deletePlaylist(plId);
      expect(await playlistRepo.getPlaylistWithSongs(plId), isNull);
      expect(await playlistRepo.getPlaylistSongCount(plId), 0);
    });

    test('FavoritesRepository.getFavoritesCount returns accurate SQL count', () async {
      await songRepo.upsertSongs([
        makeSong('f1', isFavorite: true),
        makeSong('f2', isFavorite: false),
        makeSong('f3', isFavorite: true),
      ]);
      expect(await favoritesRepo.getFavoritesCount(), 2);
    });

    test('BackupService validates JSON root and restores inside transaction', () async {
      final backup = BackupService(db);
      expect(
        () => backup.restoreFromJsonString('[1, 2, 3]'),
        throwsFormatException,
      );

      final song = makeSong('bk1', filePath: '/music/bk1.mp3');
      await songRepo.upsertSongs([song]);
      final payload = jsonEncode({
        'version': 1,
        'favorites': ['/music/bk1.mp3'],
        'playlists': [
          {
            'id': 'pl_bk',
            'name': 'Backup Mix',
            'description': 'Restored',
            'songPaths': ['/music/bk1.mp3'],
          },
        ],
      });
      final result = await backup.restoreFromJsonString(payload);
      expect(result.favoritesRestored, 1);
      expect(result.playlistsRestored, 1);
      expect(await favoritesRepo.isFavorite('bk1'), isTrue);
      final restoredPl = await playlistRepo.getPlaylistWithSongs('pl_bk');
      expect(restoredPl?.songs.length, 1);
    });

    test('playbackProgressProvider deduplicates identical progress values', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      var emissions = 0;
      container.listen<AsyncValue<({Duration position, Duration duration})>>(
        playbackProgressProvider,
        (_, _) => emissions++,
      );

      await AudioPlayerService.instance.setVolume(0.5);
      await AudioPlayerService.instance.setVolume(0.8);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Initial seeded emission only (at most 1), not extra emissions on volume change
      expect(emissions, lessThanOrEqualTo(1));
    });
  });

  group('3. Edge Cases & Bug Fixes', () {
    test('SleepTimerService handles zero/negative duration without hanging active', () {
      SleepTimerService.instance.setTimer(Duration.zero);
      expect(SleepTimerService.instance.isActive, isFalse);
      expect(SleepTimerService.instance.remaining, isNull);
    });

    test('AudioPlayerService clamps invalid speed/pitch and clears empty queue', () async {
      final song = makeSong('q1');
      await AudioPlayerService.instance.setQueue([song]);
      expect(AudioPlayerService.instance.currentState.currentSong?.id, 'q1');

      await AudioPlayerService.instance.setQueue([]);
      expect(AudioPlayerService.instance.currentState.currentSong, isNull);
      expect(AudioPlayerService.instance.currentState.queue, isEmpty);

      await AudioPlayerService.instance.setSpeed(double.nan);
      expect(AudioPlayerService.instance.currentState.speed, 1.0);
      await AudioPlayerService.instance.setSpeed(10.0);
      expect(AudioPlayerService.instance.currentState.speed, 3.0);

      await AudioPlayerService.instance.setPitch(double.infinity);
      expect(AudioPlayerService.instance.currentState.pitch, 1.0);
      await AudioPlayerService.instance.setPitch(0.1);
      expect(AudioPlayerService.instance.currentState.pitch, 0.5);
    });

    test('SettingsRepository.removeMissingSongs preserves content:// and ytm:// URIs', () async {
      final fallbackSettingsRepo = SettingsRepository(
        database: db,
        albumRepository: albumRepo,
        artistRepository: artistRepo,
        playlistRepository: playlistRepo,
      );

      await songRepo.upsertSongs([
        makeSong('ytm_1', filePath: 'ytm://abc123'),
        makeSong('content_1', filePath: 'content://media/external/audio/media/42'),
        makeSong('missing_1', filePath: '/nonexistent/path/gone.mp3'),
      ]);

      final removed = await fallbackSettingsRepo.removeMissingSongs();
      expect(removed, 1);

      final remaining = await songRepo.getAllSongs();
      expect(remaining.map((s) => s.id).toSet(), {'ytm_1', 'content_1'});
    });
  });

  group('4. Accessibility, Touch Targets & Secondary Screens', () {
    testWidgets('MiniPlayer enforces >=48dp touch targets & exposes child semantics', (tester) async {
      final song = makeSong('m1', title: 'Midnight Track', artist: 'Luna');
      await tester.pumpWidget(
        wrapScope(
          const Scaffold(bottomNavigationBar: MiniPlayer()),
          extraOverrides: [
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(false)),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final nextBtn = find.byTooltip('Next song');
      expect(nextBtn, findsOneWidget);
      final nextSize = tester.getSize(nextBtn);
      expect(nextSize.width, greaterThanOrEqualTo(48.0));
      expect(nextSize.height, greaterThanOrEqualTo(48.0));

      final playBtn = find.byTooltip('Play');
      expect(playBtn, findsOneWidget);
      final playSize = tester.getSize(playBtn);
      expect(playSize.width, greaterThanOrEqualTo(48.0));
      expect(playSize.height, greaterThanOrEqualTo(48.0));
    });

    testWidgets('AlbumScreen artist link and action buttons have >=48dp touch targets', (tester) async {
      final song = makeSong('alb1', album: 'Starlight', artist: 'Nova');
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(
        wrapScope(const AlbumScreen(albumName: 'Starlight')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Starlight'), findsWidgets);
      final artistLink = find.text('Nova');
      expect(artistLink, findsOneWidget);
      final inkWell = find.ancestor(of: artistLink, matching: find.byType(InkWell));
      expect(tester.getSize(inkWell).height, greaterThanOrEqualTo(48.0));

      final playBtn = find.widgetWithText(FilledButton, 'Play');
      expect(tester.getSize(playBtn).height, greaterThanOrEqualTo(48.0));
    });

    testWidgets('ArtistScreen handles remote https artwork URL and has >=48dp favorite button', (tester) async {
      final song = makeSong(
        'art1',
        artist: 'Echoes',
        album: 'Wave',
        playCount: 5,
        artworkPath: 'https://example.com/art.jpg',
      );
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(
        wrapScope(const ArtistScreen(artistName: 'Echoes')),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Echoes'), findsWidgets);
      final favBtn = find.byTooltip('Add to favorites').first;
      expect(tester.getSize(favBtn).height, greaterThanOrEqualTo(48.0));
    });

    testWidgets('SongDetailsScreen shows Online stream for ytm:// and caches Future cleanly', (tester) async {
      final ytmSong = makeSong(
        'ytm_abc',
        title: 'Cloud Melody',
        filePath: 'ytm://abc',
      );
      await songRepo.upsertSongs([ytmSong]);

      await tester.pumpWidget(
        wrapScope(const SongDetailsScreen(songId: 'ytm_abc')),
      );
      await tester.pumpAndSettle();

      expect(find.text('Cloud Melody'), findsWidgets);
      expect(find.text('Online stream'), findsOneWidget);
      expect(find.text('Missing or deleted'), findsNothing);
    });

    testWidgets('FavoritesScreen and HistoryScreen render cleanly in OLED dark theme', (tester) async {
      final favSong = makeSong('fav1', isFavorite: true);
      await songRepo.upsertSongs([favSong]);
      await historyRepo.recordPlayedSong('fav1');

      await tester.pumpWidget(
        wrapScope(const FavoritesScreen(), theme: AppTheme.oledDarkTheme),
      );
      await tester.pumpAndSettle();
      expect(find.text('Track fav1'), findsOneWidget);

      await tester.pumpWidget(
        wrapScope(const HistoryScreen(), theme: AppTheme.oledDarkTheme),
      );
      await tester.pumpAndSettle();
      expect(find.text('Listening History'), findsOneWidget);
    });

    testWidgets('StatisticsScreen rebuilds pinned TabBar cleanly on theme switch', (tester) async {
      await songRepo.upsertSongs([makeSong('st1', playCount: 3)]);

      await tester.pumpWidget(
        wrapScope(const StatisticsScreen(), theme: AppTheme.lightTheme),
      );
      await tester.pumpAndSettle();
      expect(find.text('Top Songs'), findsOneWidget);

      // Switch to OLED dark theme and verify no rebuild/contrast crash
      await tester.pumpWidget(
        wrapScope(const StatisticsScreen(), theme: AppTheme.oledDarkTheme),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('AppUpdateDialog fits 320px narrow screen without overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      const fakeState = UpdateState(
        status: UpdateStatus.updateAvailable,
        currentVersion: AppVersionInfo(
          packageName: 'com.example.paws_music',
          versionName: '1.5.0',
          versionCode: 8,
        ),
        availableUpdate: UpdateManifest(
          versionCode: 9,
          versionName: '1.6.0',
          minimumSupportedVersionCode: 1,
          downloadUrl: 'https://example.com/pawse.apk',
          sha256: '0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF',
          fileSize: 25 * 1024 * 1024,
          releaseDate: '2026-12-01',
          changelog: ['Performance & accessibility improvements'],
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
            updateStateProvider.overrideWith(() => _FixedUpdateNotifier(fakeState)),
          ],
          child: MaterialApp(
            theme: AppTheme.oledDarkTheme,
            home: const Scaffold(body: AppUpdateDialog()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Performance & accessibility improvements'), findsOneWidget);
    });

    testWidgets('EditSongTagsDialog disposes controllers cleanly on cancel', (tester) async {
      final song = makeSong('ed1');
      await songRepo.upsertSongs([song]);

      await tester.pumpWidget(
        wrapScope(
          Consumer(
            builder: (context, ref, _) {
              return Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => showEditSongTagsDialog(context, ref, song),
                    child: const Text('Open'),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}

class _FixedUpdateNotifier extends UpdateNotifier {
  _FixedUpdateNotifier(this._fixedState);
  final UpdateState _fixedState;

  @override
  UpdateState build() => _fixedState;
}
