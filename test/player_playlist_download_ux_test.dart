import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
import 'package:paws_music/widgets/artwork_image.dart';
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

    test('upgradeArtworkUrlForOffline upgrades Google and ytimg URLs to HD', () {
      expect(
        YouTubeMusicService.upgradeArtworkUrlForOffline(
          'https://lh3.googleusercontent.com/abc=w120-h120-l90-rj',
        ),
        'https://lh3.googleusercontent.com/abc=w1200-h1200-l90-rj',
      );
      expect(
        YouTubeMusicService.upgradeArtworkUrlForOffline(
          'https://lh5.googleusercontent.com/def=s120-c-k',
        ),
        'https://lh5.googleusercontent.com/def=w1200-h1200-l90-rj',
      );
      expect(
        YouTubeMusicService.upgradeArtworkUrlForOffline(
          'https://i.ytimg.com/vi/xyz/hqdefault.jpg',
        ),
        'https://i.ytimg.com/vi/xyz/maxresdefault.jpg',
      );
      expect(
        YouTubeMusicService.upgradeArtworkUrlForOffline(
          'https://example.com/cover=w120-h120.jpg',
        ),
        'https://example.com/cover=w120-h120.jpg',
      );
    });

    test('readImageDimensions parses PNG and JPEG headers accurately', () {
      // Minimal valid PNG header with width=1200, height=1200
      final png = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
        0x00, 0x00, 0x00, 0x0D, // length 13
        0x49, 0x48, 0x44, 0x52, // 'IHDR'
        0x00, 0x00, 0x04, 0xB0, // width 1200
        0x00, 0x00, 0x04, 0xB0, // height 1200
      ]);
      expect(
        YouTubeMusicService.readImageDimensions(png),
        (width: 1200, height: 1200),
      );

      // Minimal valid JPEG SOI + SOF0 with height=120, width=120
      final jpeg = Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0xFF, 0xC0, // SOF0
        0x00, 0x11, // length
        0x08, // precision
        0x00, 0x78, // height 120
        0x00, 0x78, // width 120
        0x03, 0x01, 0x11, 0x00, 0x02, 0x11, 0x01,
      ]);
      expect(
        YouTubeMusicService.readImageDimensions(jpeg),
        (width: 120, height: 120),
      );
    });

    test('downloadTrackToLocal upgrades existing low-res cached artwork to HD', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_art_upg_');
      addTearDown(() => tempDir.delete(recursive: true));
      final artDir = Directory('${tempDir.path}/art');
      await artDir.create(recursive: true);
      final lowResFile = File('${artDir.path}/art_upg_1.jpg');
      await lowResFile.writeAsBytes([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x78, // 120px
        0x00, 0x00, 0x00, 0x78, // 120px
      ]);
      final hdBytes = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x04, 0xB0, // 1200px
        0x00, 0x00, 0x04, 0xB0, // 1200px
      ];
      final payload = List<int>.filled(256, 3);
      final requestedArtUrls = <String>[];

      final client = MockClient.streaming((req, _) async {
        final url = req.url.toString();
        if (url.contains('youtubei/v1/player')) {
          final body = utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'videoDetails': {
                'thumbnail': {
                  'thumbnails': [
                    {
                      'url': 'https://lh3.googleusercontent.com/cover=w120-h120-l90-rj',
                      'width': 120,
                      'height': 120,
                    },
                  ],
                },
              },
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 128000,
                    'contentLength': '${payload.length}',
                    'url': 'https://cdn.example/audio/art_upg_1',
                  },
                ],
              },
            }),
          );
          return http.StreamedResponse(Stream.value(body), 200);
        }
        if (req.url.host.contains('googleusercontent.com')) {
          requestedArtUrls.add(url);
          return http.StreamedResponse(Stream.value(hdBytes), 200);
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

      await svc.downloadTrackToLocal(_ytmSong('art_upg_1', 'HD Art Track'));
      expect(
        requestedArtUrls,
        contains('https://lh3.googleusercontent.com/cover=w1200-h1200-l90-rj'),
      );
      final upgradedDims =
          YouTubeMusicService.readImageDimensions(await lowResFile.readAsBytes());
      expect(upgradedDims, (width: 1200, height: 1200));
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

    test('upgradeExistingOfflineArtwork upgrades 640x480 sddefault to 1200x1200 square via WEB_REMIX', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_webremix_upg_');
      addTearDown(() => tempDir.delete(recursive: true));
      final artFile = File('${tempDir.path}/GTjetMxu5dA.jpg');
      // 640x480 PNG (non-square sddefault equivalent)
      await artFile.writeAsBytes([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x02, 0x80, // 640px
        0x00, 0x00, 0x01, 0xE0, // 480px
      ]);
      // 1200x1200 PNG
      final hdBytes = [
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x04, 0xB0, // 1200px
        0x00, 0x00, 0x04, 0xB0, // 1200px
      ];

      var hitWebRemix = false;
      String? requestedGoogleUrl;
      final client = MockClient.streaming((req, _) async {
        final url = req.url.toString();
        if (url.contains('music.youtube.com/youtubei/v1/player')) {
          hitWebRemix = true;
          final body = utf8.encode(
            jsonEncode({
              'videoDetails': {
                'thumbnail': {
                  'thumbnails': [
                    {
                      'url': 'https://yt3.googleusercontent.com/abc123=w544-h544-l90-rj',
                      'width': 544,
                      'height': 544,
                    },
                  ],
                },
              },
            }),
          );
          return http.StreamedResponse(Stream.value(body), 200);
        }
        if (url.contains('yt3.googleusercontent.com')) {
          requestedGoogleUrl = url;
          return http.StreamedResponse(Stream.value(hdBytes), 200);
        }
        return http.StreamedResponse(const Stream.empty(), 404);
      });

      final svc = YouTubeMusicService.forTesting(httpClient: client);
      addTearDown(svc.dispose);

      final offline = _ytmSong('GTjetMxu5dA', '10 toes down').copyWith(
        id: 'local_ytm_GTjetMxu5dA',
        filePath: '${tempDir.path}/GTjetMxu5dA.webm',
        artworkPath: artFile.path,
      );
      final upgraded = await svc.upgradeExistingOfflineArtwork(offline);
      expect(upgraded, isTrue);
      expect(hitWebRemix, isTrue);
      expect(
        requestedGoogleUrl,
        'https://yt3.googleusercontent.com/abc123=w1200-h1200-l90-rj',
      );
      expect(
        YouTubeMusicService.readImageDimensions(await artFile.readAsBytes()),
        (width: 1200, height: 1200),
      );
    });

    test('upgradeExistingOfflineArtwork skips network when artwork is already 1200x1200 square', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_hd_skip_');
      addTearDown(() => tempDir.delete(recursive: true));
      final artFile = File('${tempDir.path}/already_hd.jpg');
      await artFile.writeAsBytes([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x04, 0xB0, // 1200px
        0x00, 0x00, 0x04, 0xB0, // 1200px
      ]);

      var requests = 0;
      final client = MockClient.streaming((req, _) async {
        requests++;
        return http.StreamedResponse(const Stream.empty(), 500);
      });
      final svc = YouTubeMusicService.forTesting(httpClient: client);
      addTearDown(svc.dispose);

      final offline = _ytmSong('already_hd', 'Already HD').copyWith(
        id: 'local_ytm_already_hd',
        filePath: '${tempDir.path}/already_hd.webm',
        artworkPath: artFile.path,
      );
      final upgraded = await svc.upgradeExistingOfflineArtwork(offline);
      expect(upgraded, isFalse);
      expect(requests, 0);
    });

    testWidgets('ArtworkImage sets only one of cacheWidth/cacheHeight to preserve aspect ratio', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('art_aspect_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final imgFile = File('${tempDir.path}/sample.png');
      imgFile.writeAsBytesSync([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
        0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
        0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
        0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
        0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
        0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
        0x42, 0x60, 0x82,
      ]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ArtworkImage(
                artworkPath: imgFile.path,
                width: 320,
                height: 480,
                maxCacheDimension: 1200,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final image = tester.widget<Image>(find.byType(Image));
      final provider = image.image;
      expect(provider, isA<ResizeImage>());
      final resized = provider as ResizeImage;
      expect((resized.width != null) ^ (resized.height != null), isTrue);
      expect(resized.width, isNull);
      expect(resized.height, isNotNull);
    });

    test('downloadTrackToLocal falls back to localDurationProber when player JSON has no duration', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_dur_probe_');
      addTearDown(() => tempDir.delete(recursive: true));
      final payload = List<int>.filled(512, 5);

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
                    'url': 'https://cdn.example/audio/probe_track',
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
        localDurationProber: (path) async => path.endsWith('probe_track.m4a') ? 218000 : 0,
      );
      addTearDown(svc.dispose);

      final zeroDurSong = _ytmSong('probe_track', 'No Metadata Duration').copyWith(duration: 0);
      final saved = await svc.downloadTrackToLocal(zeroDurSong);
      expect(saved.duration, 218000);
    });

    test('downloadTrackToLocal falls back to videoDetails.lengthSeconds when approxDurationMs is missing', () async {
      final tempDir = await Directory.systemTemp.createTemp('ytm_dur_len_');
      addTearDown(() => tempDir.delete(recursive: true));
      final payload = List<int>.filled(512, 9);

      final client = MockClient.streaming((req, _) async {
        if (req.url.toString().contains('youtubei/v1/player')) {
          final body = utf8.encode(
            jsonEncode({
              'playabilityStatus': {'status': 'OK'},
              'videoDetails': {'lengthSeconds': '198'},
              'streamingData': {
                'adaptiveFormats': [
                  {
                    'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                    'bitrate': 128000,
                    'contentLength': '${payload.length}',
                    'url': 'https://cdn.example/audio/len_track',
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

      final zeroDurSong = _ytmSong('len_track', 'Length Seconds Track').copyWith(duration: 0);
      final saved = await svc.downloadTrackToLocal(zeroDurSong);
      expect(saved.duration, 198000);
    });

    test('downloadedSongsProvider backfills missing durations into SQLite and skips re-probing', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final songRepo = SongRepository(db);
      final zeroDurLocal = _ytmSong('dl_zero', 'Downloaded Zero').copyWith(
        id: 'local_ytm_dl_zero',
        filePath: '/data/user/0/com.example.paws_music/app_flutter/downloads/dl_zero.webm',
        duration: 0,
      );
      await songRepo.upsertSongs([zeroDurLocal]);

      var probeCalls = 0;
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          localDurationProberProvider.overrideWithValue((path) async {
            probeCalls++;
            return 218000;
          }),
        ],
      );
      addTearDown(container.dispose);

      final first = await container.read(downloadedSongsProvider.future);
      expect(first.single.duration, 218000);
      expect(probeCalls, 1);

      // Verify persisted to SQLite and second read skips probing entirely.
      final dbRow = await songRepo.getDownloadedSongs();
      expect(dbRow.single.duration, 218000);

      container.invalidate(downloadedSongsProvider);
      final second = await container.read(downloadedSongsProvider.future);
      expect(second.single.duration, 218000);
      expect(probeCalls, 1);
    });
  });
}
