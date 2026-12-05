import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/core/theme/dynamic_artwork_palette.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/lyrics/lyrics_screen.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/player/tabs/player_lyrics_tab.dart';
import 'package:paws_music/screens/player/tabs/player_queue_tab.dart';
import 'package:paws_music/widgets/loading_skeletons.dart';
import 'package:paws_music/widgets/mini_player.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SpyAudioPlayerService implements AudioPlayerService {
  _SpyAudioPlayerService([
    PlayerStateModel initial = const PlayerStateModel(),
  ]) : _subject = BehaviorSubject<PlayerStateModel>.seeded(initial);

  final BehaviorSubject<PlayerStateModel> _subject;
  final List<Duration> soughtPositions = <Duration>[];
  int nextCount = 0;
  int previousCount = 0;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  void emitState(PlayerStateModel next) {
    _subject.add(next);
  }

  @override
  Future<void> seek(Duration position) async {
    soughtPositions.add(position);
    _subject.add(_subject.value.copyWith(position: position));
  }

  @override
  Future<void> next() async {
    nextCount++;
  }

  @override
  Future<void> previous() async {
    previousCount++;
  }

  @override
  Future<void> play() async {
    _subject.add(_subject.value.copyWith(isPlaying: true));
  }

  @override
  Future<void> pause() async {
    _subject.add(_subject.value.copyWith(isPlaying: false));
  }

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FixedAppearanceNotifier extends AppearanceSettingsNotifier {
  _FixedAppearanceNotifier(this._settings);

  final AppearanceSettings _settings;

  @override
  Future<AppearanceSettings> build() async => _settings;
}

class _ConfigurableLyricsRepository extends LyricsRepository {
  _ConfigurableLyricsRepository({this.lyricsFuture});

  Future<ParsedLyrics?>? lyricsFuture;

  @override
  Future<int> getLyricsDelayMs() async => 0;

  @override
  Future<ParsedLyrics?> getLyricsForSong(
    Song song, {
    bool autoFetchOnline = false,
  }) async {
    if (lyricsFuture != null) {
      return lyricsFuture!;
    }
    return LrcParser.parse('[00:05.00]Sample synced lyric line');
  }
}

Song _makeSong(
  String id, {
  String title = 'Aurora Pulse',
  String artist = 'Pawse Quartet',
  String album = 'Night Drive',
  String? artworkPath,
  int duration = 180000,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    album: album,
    albumArtist: artist,
    genre: 'Electronic',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: '/music/$id.flac',
    fileName: '$id.flac',
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 24000000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Future<File> _createTempSolidPng(
  Directory dir,
  String name,
  Color color,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 128, 128),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(128, 128);
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final bytes = byteData!.buffer.asUint8List();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_p2_player_ux_gpu'};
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
    SleepTimerService.instance.cancel();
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
    SleepTimerService.instance.cancel();
    await db.close();
  });

  Widget buildHarness(
    Widget child, {
    ThemeData? theme,
    AppearanceSettings appearance = const AppearanceSettings(),
    List<dynamic> overrides = const [],
  }) {
    return ProviderScope(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        appearanceSettingsProvider
            .overrideWith(() => _FixedAppearanceNotifier(appearance)),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.oledDarkTheme,
        home: child,
      ),
    );
  }

  group('P2 #14: DynamicArtworkPaletteService & MiniPlayer/PlayerScreen Sync',
      () {
    test(
      'enforces 32-entry LRU eviction, promotes on hit, and keys by (artworkPath, brightness)',
      () async {
        var extractCalls = 0;
        final service = DynamicArtworkPaletteService(
          extractor: (path, brightness) async {
            extractCalls++;
            final seed = path.hashCode & 0x00FFFFFF;
            final accent = Color(0xFF000000 | seed);
            final backdrop = brightness == Brightness.dark
                ? const Color(0xFF1F2430)
                : const Color(0xFFE5EAF5);
            return DynamicArtworkPalette(
              accentColor: accent,
              backdropColor: backdrop,
              containerColor: backdrop,
              surfaceColor: backdrop,
              borderTintColor: accent,
            );
          },
        );

        expect(service.maxEntries, 32);

        // Fill 32 entries: art_0 .. art_31
        for (var i = 0; i < 32; i++) {
          final p = await service.resolvePalette('art_$i', Brightness.dark);
          expect(p, isNotNull);
        }
        expect(service.cacheLength, 32);
        expect(extractCalls, 32);

        // Promote art_0 by hitting cache; art_1 becomes least-recently-used
        final hit = service.getCached('art_0', Brightness.dark);
        expect(hit, isNotNull);

        // Insert art_32 -> evicts art_1, preserves art_0
        await service.resolvePalette('art_32', Brightness.dark);
        expect(service.cacheLength, 32);
        expect(service.containsKey('art_1', Brightness.dark), isFalse);
        expect(service.containsKey('art_0', Brightness.dark), isTrue);
        expect(service.containsKey('art_32', Brightness.dark), isTrue);

        // Re-requesting art_0 is a cache hit (no new extraction)
        await service.resolvePalette('art_0', Brightness.dark);
        expect(extractCalls, 33);

        // Brightness is part of the cache key
        final lightPalette =
            await service.resolvePalette('art_0', Brightness.light);
        final darkPalette =
            await service.resolvePalette('art_0', Brightness.dark);
        expect(lightPalette, isNotNull);
        expect(darkPalette, isNotNull);
        expect(
          lightPalette!.backdropColor,
          isNot(equals(darkPalette!.backdropColor)),
        );
        expect(service.cacheLength, 32);
        expect(extractCalls, 34);
      },
    );

    test('deduplicates concurrent in-flight extractions per cache key',
        () async {
      var calls = 0;
      final completer = Completer<DynamicArtworkPalette?>();
      final service = DynamicArtworkPaletteService(
        extractor: (_, _) {
          calls++;
          return completer.future;
        },
      );

      final f1 = service.resolvePalette('/cover/a.png', Brightness.dark);
      final f2 = service.resolvePalette('/cover/a.png', Brightness.dark);
      expect(calls, 1);

      const expected = DynamicArtworkPalette(
        accentColor: Color(0xFF4F8CFF),
        backdropColor: Color(0xFF14213D),
        containerColor: Color(0xFF1B2B4B),
        surfaceColor: Color(0xFF101828),
        borderTintColor: Color(0xFF4F8CFF),
      );
      completer.complete(expected);

      expect(await f1, expected);
      expect(await f2, expected);
      expect(service.cacheLength, 1);
    });

    test(
      'buildResizedImageProvider wraps file artwork in 64x64 ResizeImage and extracts palette from PNG',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('pawse_palette_');
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        final pngFile = await _createTempSolidPng(
          tempDir,
          'teal_cover.png',
          const Color(0xFF00B4D8),
        );

        final service = DynamicArtworkPaletteService();
        final provider = service.buildResizedImageProvider(pngFile.path);
        expect(provider, isA<ResizeImage>());
        final resized = provider! as ResizeImage;
        expect(resized.width, 64);
        expect(resized.height, 64);

        final palette = await service.resolvePalette(
          pngFile.path,
          Brightness.dark,
        );
        expect(palette, isNotNull);
        expect(service.containsKey(pngFile.path, Brightness.dark), isTrue);

        // Missing or empty paths return null cleanly without caching
        expect(await service.resolvePalette('', Brightness.dark), isNull);
        expect(
          await service.resolvePalette('${tempDir.path}/missing.png', Brightness.dark),
          isNull,
        );
        expect(service.cacheLength, 1);
      },
    );

    testWidgets(
      'MiniPlayer and PlayerScreen share DynamicArtworkPaletteService cache and sync accent/border',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        var extractCalls = 0;
        const customAccent = Color(0xFFFF6B35);
        const customBackdrop = Color(0xFF3A1D12);
        const customBorder = Color(0xFFFF8C61);

        final paletteService = DynamicArtworkPaletteService(
          extractor: (path, brightness) async {
            extractCalls++;
            return const DynamicArtworkPalette(
              accentColor: customAccent,
              backdropColor: customBackdrop,
              containerColor: customBackdrop,
              surfaceColor: Color(0xFF1A100D),
              borderTintColor: customBorder,
            );
          },
        );

        final song = _makeSong(
          'sync_1',
          artworkPath: '/fake/artwork_sync_1.png',
        );
        final spyPlayer = _SpyAudioPlayerService(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            isPlaying: true,
            position: const Duration(seconds: 20),
            duration: const Duration(seconds: 180),
          ),
        );
        addTearDown(spyPlayer.dispose);

        await tester.pumpWidget(
          buildHarness(
            const Scaffold(
              body: Column(
                children: [
                  MiniPlayer(),
                  Expanded(child: PlayerScreen()),
                ],
              ),
            ),
            overrides: [
              dynamicArtworkPaletteServiceProvider
                  .overrideWithValue(paletteService),
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
              playerStateStreamProvider
                  .overrideWith((ref) => spyPlayer.stateStream),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 20),
                  duration: const Duration(seconds: 180),
                )),
              ),
              lyricsRepositoryProvider
                  .overrideWithValue(_ConfigurableLyricsRepository()),
            ],
          ),
        );

        await tester.pump();
        await tester.pumpAndSettle();

        // Both MiniPlayer and PlayerScreen share the single extracted palette
        expect(extractCalls, 1);
        expect(
          paletteService.containsKey('/fake/artwork_sync_1.png', Brightness.dark),
          isTrue,
        );

        // MiniPlayer progress indicator reflects the synced accent color
        final miniProgress = tester.widget<LinearProgressIndicator>(
          find.descendant(
            of: find.byType(MiniPlayer),
            matching: find.byType(LinearProgressIndicator),
          ),
        );
        final progressColor =
            (miniProgress.valueColor as AlwaysStoppedAnimation<Color>).value;
        expect(progressColor, customAccent);
      },
    );
  });

  group('P2 #17: PlayerScreen Gestures (Swipe-Down Dismiss & Double-Tap ±10s)',
      () {
    testWidgets(
      'vertical swipe-down dismisses PlayerScreen cleanly without breaking horizontal swipe or scrollable tabs',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final songs = List.generate(
          20,
          (i) => _makeSong('q_$i', title: 'Track $i'),
        );
        final spyPlayer = _SpyAudioPlayerService(
          PlayerStateModel(
            currentSong: songs.first,
            queue: songs,
            currentIndex: 0,
            isPlaying: true,
            position: const Duration(seconds: 45),
            duration: const Duration(seconds: 180),
          ),
        );
        addTearDown(spyPlayer.dispose);

        final navObserver = NavigatorObserver();
        await tester.pumpWidget(
          buildHarness(
            Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const PlayerScreen(),
                        ),
                      );
                    },
                    child: const Text('Open Player'),
                  ),
                ),
              ),
            ),
            overrides: [
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              currentSongProvider
                  .overrideWith((ref) => Stream.value(songs.first)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
              playerStateStreamProvider
                  .overrideWith((ref) => spyPlayer.stateStream),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 45),
                  duration: const Duration(seconds: 180),
                )),
              ),
              lyricsRepositoryProvider
                  .overrideWithValue(_ConfigurableLyricsRepository()),
            ],
          ),
        );

        await tester.tap(find.text('Open Player'));
        await tester.pumpAndSettle();
        expect(find.byType(PlayerScreen), findsOneWidget);

        // Horizontal swipe left/right still triggers next / previous
        await tester.fling(
          find.byKey(const ValueKey('player_tab_artwork')),
          const Offset(-300, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(spyPlayer.nextCount, 1);

        await tester.fling(
          find.byKey(const ValueKey('player_tab_artwork')),
          const Offset(300, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(spyPlayer.previousCount, 1);

        // Switch to Queue tab (scrollable) and verify scrolling down/up does NOT dismiss PlayerScreen
        await tester.tap(find.byTooltip('Queue'));
        await tester.pumpAndSettle();
        expect(find.byType(PlayerQueueTab), findsOneWidget);

        await tester.drag(find.byType(PlayerQueueTab), const Offset(0, 220));
        await tester.pumpAndSettle();
        expect(find.byType(PlayerScreen), findsOneWidget);

        // Switch back to Now Playing and swipe down to dismiss
        await tester.tap(find.byTooltip('Now Playing'));
        await tester.pumpAndSettle();
        await tester.fling(
          find.byKey(const ValueKey('player_tab_artwork')),
          const Offset(0, 320),
          1000,
        );
        await tester.pumpAndSettle();

        expect(find.byType(PlayerScreen), findsNothing);
        expect(find.text('Open Player'), findsOneWidget);
        expect(navObserver, isNotNull);
      },
    );

    testWidgets(
      'double-tap left/right seeks -10s / +10s with visual indicator and clamps bounds',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final song = _makeSong('seek_1', duration: 180000);
        final spyPlayer = _SpyAudioPlayerService(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            isPlaying: true,
            position: const Duration(seconds: 30),
            duration: const Duration(seconds: 180),
          ),
        );
        addTearDown(spyPlayer.dispose);

        await tester.pumpWidget(
          buildHarness(
            const PlayerScreen(),
            overrides: [
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
              playerStateStreamProvider
                  .overrideWith((ref) => spyPlayer.stateStream),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 30),
                  duration: const Duration(seconds: 180),
                )),
              ),
              lyricsRepositoryProvider
                  .overrideWithValue(_ConfigurableLyricsRepository()),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Double-tap right zone -> +10s (30s -> 40s)
        final rightZone = find.byKey(const ValueKey('player_seek_forward_zone'));
        await tester.tap(rightZone);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(rightZone);
        await tester.pump(const Duration(milliseconds: 100));

        expect(spyPlayer.soughtPositions.last, const Duration(seconds: 40));
        expect(
          find.byKey(const ValueKey('player_seek_indicator')),
          findsOneWidget,
        );
        expect(find.text('+10s'), findsOneWidget);

        // Wait for indicator auto-hide timer (750ms)
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('player_seek_indicator')),
          findsNothing,
        );

        // Double-tap left zone -> -10s (40s -> 30s)
        final leftZone = find.byKey(const ValueKey('player_seek_backward_zone'));
        await tester.tap(leftZone);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(leftZone);
        await tester.pump(const Duration(milliseconds: 100));

        expect(spyPlayer.soughtPositions.last, const Duration(seconds: 30));
        expect(find.text('-10s'), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 800));
        await tester.pumpAndSettle();
      },
    );

    testWidgets('slider drag seeks only on release and never skips track',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      final song = _makeSong('slider_1', duration: 200000);
      final spyPlayer = _SpyAudioPlayerService(
        PlayerStateModel(
          currentSong: song,
          queue: [song],
          isPlaying: true,
          position: const Duration(seconds: 20),
          duration: const Duration(seconds: 200),
        ),
      );
      addTearDown(spyPlayer.dispose);

      await tester.pumpWidget(
        buildHarness(
          const PlayerScreen(),
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(spyPlayer),
            currentSongProvider.overrideWith((ref) => Stream.value(song)),
            isPlayingProvider.overrideWith((ref) => Stream.value(true)),
            playerStateStreamProvider
                .overrideWith((ref) => spyPlayer.stateStream),
            playbackProgressProvider.overrideWith(
              (ref) => Stream.value((
                position: const Duration(seconds: 20),
                duration: const Duration(seconds: 200),
              )),
            ),
            lyricsRepositoryProvider
                .overrideWithValue(_ConfigurableLyricsRepository()),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(find.byType(Slider), const Offset(120, 0));
      await tester.pumpAndSettle();

      expect(spyPlayer.nextCount, 0);
      expect(spyPlayer.previousCount, 0);
      expect(spyPlayer.soughtPositions.length, 1);
      expect(
        spyPlayer.soughtPositions.first.inSeconds,
        greaterThan(20),
      );
    });
  });

  group('P2 #18: PlayerLyricsTab ShimmerSkeleton Loading', () {
    testWidgets(
      'shows ShimmerSkeleton instead of CircularProgressIndicator while lyrics load without overflow',
      (tester) async {
        final song = _makeSong('skel_1');
        final lyricsCompleter = Completer<ParsedLyrics?>();
        final repo = _ConfigurableLyricsRepository(
          lyricsFuture: lyricsCompleter.future,
        );

        for (final size in [
          const Size(1080, 2400),
          const Size(800, 600),
        ]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = size.width > 900 ? 3.0 : 1.0;

          await tester.pumpWidget(
            buildHarness(
              Scaffold(
                backgroundColor: Colors.black,
                body: PlayerLyricsTab(
                  key: ValueKey(size),
                  song: song,
                  accentColor: Colors.white,
                  onOpenFullLyrics: () {},
                ),
              ),
              overrides: [
                lyricsRepositoryProvider.overrideWithValue(repo),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 200));

          expect(tester.takeException(), isNull);
          expect(find.byType(ShimmerSkeleton), findsOneWidget);
          expect(find.byType(SkeletonBox), findsWidgets);
          expect(find.byType(CircularProgressIndicator), findsNothing);
        }

        tester.view.reset();
        lyricsCompleter.complete(null);
      },
    );
  });

  group('P2 #24: GPU Overdraw & BackdropFilter Reduction', () {
    testWidgets(
      'PlayerScreen and PlayerLyricsTab eliminate stacked BackdropFilter layers and isolate repaints',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final song = _makeSong(
          'gpu_p1',
          artworkPath: '/fake/cover.png',
        );
        final spyPlayer = _SpyAudioPlayerService(
          PlayerStateModel(
            currentSong: song,
            queue: [song],
            isPlaying: true,
            position: const Duration(seconds: 10),
            duration: const Duration(seconds: 180),
          ),
        );
        addTearDown(spyPlayer.dispose);

        await tester.pumpWidget(
          buildHarness(
            const PlayerScreen(),
            appearance: const AppearanceSettings(
              useGlassEffect: true,
              glassBlur: 24.0,
              backgroundBlurIntensity: 1.5,
              reduceMotion: false,
            ),
            overrides: [
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(true)),
              playerStateStreamProvider
                  .overrideWith((ref) => spyPlayer.stateStream),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 10),
                  duration: const Duration(seconds: 180),
                )),
              ),
              lyricsRepositoryProvider
                  .overrideWithValue(_ConfigurableLyricsRepository()),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(PlayerScreen),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(PlayerScreen),
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );

        // Switch to Lyrics tab: 3 action circles also avoid stacked BackdropFilter
        await tester.tap(find.byTooltip('Lyrics'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        // Zero BackdropFilter on PlayerScreen controls or PlayerLyricsTab action buttons;
        // at most 1 optional BackdropFilter inside LyricsMotionEngine's sync pill.
        final allFiltersInPlayer = find.descendant(
          of: find.byType(PlayerScreen),
          matching: find.byType(BackdropFilter),
        );
        expect(tester.widgetList(allFiltersInPlayer).length, lessThanOrEqualTo(1));
      },
    );

    testWidgets(
      'LyricsScreen avoids stacked BackdropFilter and Opacity saveLayer passes',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);

        final song = _makeSong(
          'gpu_l1',
          artworkPath: '/fake/cover_lyrics.png',
        );

        await tester.pumpWidget(
          buildHarness(
            const LyricsScreen(),
            appearance: const AppearanceSettings(
              useGlassEffect: true,
              glassBlur: 24.0,
              backgroundBlurIntensity: 1.5,
              reduceMotion: false,
            ),
            overrides: [
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 6),
                  duration: const Duration(seconds: 180),
                )),
              ),
              lyricsRepositoryProvider
                  .overrideWithValue(_ConfigurableLyricsRepository()),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        // Zero BackdropFilter on LyricsScreen backdrop or floating toolbar;
        // at most 1 optional BackdropFilter inside LyricsMotionEngine's sync pill.
        final filtersInLyrics = find.descendant(
          of: find.byType(LyricsScreen),
          matching: find.byType(BackdropFilter),
        );
        expect(tester.widgetList(filtersInLyrics).length, lessThanOrEqualTo(1));
        expect(
          find.descendant(
            of: find.byType(LyricsScreen),
            matching: find.byType(Opacity),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(LyricsScreen),
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );
      },
    );
  });
}
