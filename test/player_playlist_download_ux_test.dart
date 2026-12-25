import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/download_progress_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/music_library_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/widgets/glass_container.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

class _FakeDownloadBackend extends YouTubeBackend {
  _FakeDownloadBackend(this.handler)
      : super(
          musicService: YouTubeMusicService.forTesting(),
        );

  final Future<Song> Function(Song song) handler;

  @override
  Future<Song> downloadToLocal(
    Song ytmSong, {
    void Function(double progress)? onProgress,
    StreamQuality quality = StreamQuality.high,
    YouTubeAccountSession? session,
    YouTubeCancelToken? cancelToken,
  }) async {
    onProgress?.call(0.5);
    final saved = await handler(ytmSong);
    onProgress?.call(1.0);
    return saved;
  }
}

class _TestAppearanceNotifier extends AppearanceSettingsNotifier {
  @override
  Future<AppearanceSettings> build() async => const AppearanceSettings();
}

Song _ytmSong(String videoId, String title) => Song(
      id: 'ytm_$videoId',
      title: title,
      artist: 'Test Artist',
      album: 'Test Album',
      albumArtist: 'Test Artist',
      genre: 'Pop',
      year: 2026,
      trackNumber: 1,
      discNumber: 1,
      duration: 210000,
      filePath: 'ytm://$videoId',
      fileName: '$videoId.m4a',
      format: 'YTM',
      bitrate: 160,
      sampleRate: 44100,
      fileSize: 0,
      artworkPath: null,
      dateAdded: DateTime(2026, 1, 1),
      lastPlayed: null,
      playCount: 0,
      isFavorite: false,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final justAudioMock = JustAudioTestMock();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
  });

  group('PlaylistRepository membership helpers', () {
    test('matches alternate ytm_/local_ytm_ IDs and removes cleanly', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final songRepo = SongRepository(db);
      final playlistRepo = PlaylistRepository(db);

      final ytm = _ytmSong('abc123', 'Night Drive');
      final localYtm = ytm.copyWith(
        id: 'local_ytm_abc123',
        filePath: '/downloads/abc123.m4a',
      );
      await songRepo.upsertSongs([ytm, localYtm]);

      final p1 = await playlistRepo.createPlaylist(name: 'Chill');
      final p2 = await playlistRepo.createPlaylist(name: 'Focus');
      await playlistRepo.addSongToPlaylist(p1, localYtm.id);

      final ids = await playlistRepo.getPlaylistIdsContainingSong(
        ytm.id,
        alternateSongIds: alternateSongIdsFor(ytm.id),
      );
      expect(ids, equals({p1}));
      expect(ids.contains(p2), isFalse);

      await playlistRepo.removeSongFromPlaylistByIds(
        p1,
        [ytm.id, ...alternateSongIdsFor(ytm.id)],
      );
      final afterRemove = await playlistRepo.getPlaylistIdsContainingSong(
        ytm.id,
        alternateSongIds: alternateSongIdsFor(ytm.id),
      );
      expect(afterRemove, isEmpty);
    });
  });

  group('PlayerScreen More icon & Add to Playlist sheet', () {
    testWidgets(
      'renders more_horiz_rounded and toggles green checkmarks in Add to Playlist sheet',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2200);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final songRepo = SongRepository(db);
        final playlistRepo = PlaylistRepository(db);
        final song = _ytmSong('vid_playlist_1', '0512');
        await songRepo.upsertSongs([song]);
        final pChecked = await playlistRepo.createPlaylist(name: 'Favorites Mix');
        final pEmpty = await playlistRepo.createPlaylist(name: 'Workout');
        await playlistRepo.addSongToPlaylist(pChecked, song.id);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              appStringsProvider.overrideWithValue(const AppStrings.vi()),
              appearanceSettingsProvider.overrideWith(_TestAppearanceNotifier.new),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              shuffleModeProvider
                  .overrideWith((ref) => Stream.value(ShuffleMode.off)),
              repeatModeProvider
                  .overrideWith((ref) => Stream.value(RepeatMode.off)),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: Duration.zero,
                  duration: const Duration(seconds: 210),
                )),
              ),
              playerStateStreamProvider.overrideWith(
                (ref) => Stream.value(
                  PlayerStateModel(
                    currentSong: song,
                    isPlaying: false,
                    queue: [song],
                    currentIndex: 0,
                    processingState: ProcessingState.ready,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              home: const PlayerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Comment 1: More icon is horizontal dots, not smart_display
        expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
        expect(find.byIcon(Icons.smart_display_outlined), findsNothing);

        // More dialog opens centered with Liquid Glass (GlassContainer)
        await tester.tap(find.byIcon(Icons.more_horiz_rounded));
        await tester.pumpAndSettle();
        final moreGlass = find.byKey(const ValueKey('player_more_glass_dialog'));
        expect(moreGlass, findsOneWidget);
        expect(tester.widget(moreGlass), isA<GlassContainer>());
        expect(find.ancestor(of: moreGlass, matching: find.byType(Center)), findsWidgets);
        await tester.tap(
          find.descendant(
            of: moreGlass,
            matching: find.byIcon(Icons.close_rounded),
          ),
        );
        await tester.pumpAndSettle();

        // Comment 2: + button opens centered Liquid Glass Add to Playlist dialog and shows green checkmark
        await tester.tap(find.byKey(const ValueKey('player_add_to_playlist_button')));
        await tester.pumpAndSettle();

        final playlistGlass = find.byKey(const ValueKey('player_playlist_glass_dialog'));
        expect(playlistGlass, findsOneWidget);
        expect(tester.widget(playlistGlass), isA<GlassContainer>());
        expect(find.ancestor(of: playlistGlass, matching: find.byType(Center)), findsWidgets);

        expect(find.text('Thêm vào playlist'), findsOneWidget);
        expect(find.text('Favorites Mix'), findsOneWidget);
        expect(find.text('Workout'), findsOneWidget);

        final checkedFinder = find.byKey(ValueKey('playlist_checked_$pChecked'));
        expect(checkedFinder, findsOneWidget);
        final checkedIcon = tester.widget<Icon>(checkedFinder);
        expect(checkedIcon.color, const Color(0xFF1DB954));
        expect(find.byKey(ValueKey('playlist_checked_$pEmpty')), findsNothing);

        // Tap unchecked playlist -> adds song and shows green checkmark live
        await tester.tap(find.text('Workout'));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('playlist_checked_$pEmpty')), findsOneWidget);

        // Tap checked playlist -> removes song and removes green checkmark live
        await tester.tap(find.text('Favorites Mix'));
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('playlist_checked_$pChecked')), findsNothing);

        expect(tester.takeException(), isNull);
      },
    );
  });

  group('App-level DownloadProgressNotifier & chunked googlevideo download', () {
    test('enqueueTrackDownload persists to DB and invalidates downloadedSongIdsProvider headless', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final song = _ytmSong('headless_vid', 'Headless Track');
      final backend = _FakeDownloadBackend(
        (s) async => s.copyWith(
          id: 'local_ytm_headless_vid',
          filePath: '/downloads/headless_vid.m4a',
          fileSize: 2048,
        ),
      );
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          youtubeBackendProvider.overrideWithValue(backend),
        ],
      );
      addTearDown(container.dispose);

      expect(await container.read(downloadedSongIdsProvider.future), isEmpty);
      final saved = await container
          .read(downloadProgressProvider.notifier)
          .enqueueTrackDownload(song);
      expect(saved?.id, 'local_ytm_headless_vid');
      final ids = await container.read(downloadedSongIdsProvider.future);
      expect(ids, contains('local_ytm_headless_vid'));
    });

    test('downloadTrackToLocal fetches bounded 1MB Range chunks for googlevideo.com > 1MB', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_chunk_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final totalSize = 1024 * 1024 + 512; // 1 MB + 512 B
      final payload = List<int>.generate(totalSize, (i) => i % 251);
      final rangeHeaders = <String>[];

      final client = MockClient.streaming((req, _) async {
        final url = req.url.toString();
        if (url.contains('youtubei/v1/player')) {
          final body = utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 128000,
                    'contentLength': '$totalSize',
                    'url': 'https://rr1---sn-abc.googlevideo.com/videoplayback?id=chunk1',
                  },
                ],
              },
            }),
          );
          return http.StreamedResponse(Stream.value(body), 200);
        }
        if (req.url.host.endsWith('googlevideo.com')) {
          final range = req.headers['Range'] ?? req.headers['range'] ?? '';
          rangeHeaders.add(range);
          final parts = range.replaceFirst('bytes=', '').split('-');
          final start = int.parse(parts[0]);
          final end = int.parse(parts[1]);
          final slice = payload.sublist(start, end + 1);
          return http.StreamedResponse(
            Stream.value(slice),
            206,
            contentLength: slice.length,
          );
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final svc = YouTubeMusicService.forTesting(
        httpClient: client,
        downloadsDirectoryProvider: () async => tempDir,
        availableStorageBytesProvider: (_) async => 1024 * 1024 * 1024,
        downloadQuotaBytesProvider: () async => 500 * 1024 * 1024,
      );
      addTearDown(svc.dispose);

      final saved = await svc.downloadTrackToLocal(_ytmSong('chunk1', 'Chunked Song'));
      expect(rangeHeaders, ['bytes=0-1048575', 'bytes=1048576-1049087']);
      expect(saved.fileSize, totalSize);
      expect(await File(saved.filePath).length(), totalSize);
    });

    test('YtmLikedStateNotifier.videoIdForSong resolves local_ytm_ offline IDs', () {
      final offline = _ytmSong('abcXYZ123', 'Offline Track').copyWith(
        id: 'local_ytm_abcXYZ123',
        filePath: '/data/user/0/app_flutter/downloads/abcXYZ123.webm',
      );
      expect(YtmLikedStateNotifier.videoIdForSong(offline), 'abcXYZ123');
    });

    test('upgradeArtworkUrlForOffline upgrades Google artwork URLs to 544x544', () {
      expect(
        YouTubeMusicService.upgradeArtworkUrlForOffline(
          'https://lh3.googleusercontent.com/abc=w120-h120-l90-rj',
        ),
        'https://lh3.googleusercontent.com/abc=w544-h544-l90-rj',
      );
      expect(
        YouTubeMusicService.upgradeArtworkUrlForOffline(
          'https://example.com/cover=w120-h120.jpg',
        ),
        'https://example.com/cover=w120-h120.jpg',
      );
    });

    test('downloadTrackToLocal fills duration from approxDurationMs when song duration is 0', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_dur_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final payload = List<int>.filled(512, 7);

      final client = MockClient.streaming((req, _) async {
        if (req.url.toString().contains('youtubei/v1/player')) {
          final body = utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 128000,
                    'contentLength': '${payload.length}',
                    'approxDurationMs': '218000',
                    'url': 'https://cdn.example/audio/dur_track',
                  },
                ],
              },
            }),
          );
          return http.StreamedResponse(Stream.value(body), 200);
        }
        return http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        );
      });

      final svc = YouTubeMusicService.forTesting(
        httpClient: client,
        downloadsDirectoryProvider: () async => tempDir,
        availableStorageBytesProvider: (_) async => 1024 * 1024 * 1024,
        downloadQuotaBytesProvider: () async => 500 * 1024 * 1024,
      );
      addTearDown(svc.dispose);

      final zeroDurSong = _ytmSong('dur_track', 'Zero Duration').copyWith(duration: 0);
      final saved = await svc.downloadTrackToLocal(zeroDurSong);
      expect(saved.duration, 218000);
    });
  });
}
