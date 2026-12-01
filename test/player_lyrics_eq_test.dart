import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/theme/app_theme.dart';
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
import 'package:paws_music/screens/equalizer/equalizer_screen.dart';
import 'package:paws_music/screens/lyrics/lyrics_screen.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/queue/queue_screen.dart';
import 'package:paws_music/widgets/animated_play_pause_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeLyricsRepository extends LyricsRepository {
  _FakeLyricsRepository({ParsedLyrics? initialLyrics})
      : _stored = initialLyrics;

  ParsedLyrics? _stored;
  int delayMs = 0;
  int fetchCount = 0;
  String? lastSavedRaw;

  @override
  Future<int> getLyricsDelayMs() async => delayMs;

  @override
  Future<void> setLyricsDelayMs(int ms) async {
    delayMs = ms.clamp(-3000, 3000);
  }

  @override
  Future<ParsedLyrics?> getLyricsForSong(
    Song song, {
    bool autoFetchOnline = false,
  }) async {
    return _stored;
  }

  @override
  Future<ParsedLyrics?> fetchAndCacheFromLrcLib(Song song) async {
    fetchCount++;
    const fetched = '''
[00:02.00]Fetched line one
[00:06.00]Fetched line two
''';
    _stored = LrcParser.parse(fetched);
    return _stored;
  }

  @override
  Future<void> saveLyricsForSong(String songId, String rawContent) async {
    lastSavedRaw = rawContent;
    _stored = LrcParser.parse(rawContent);
  }

  @override
  Future<void> deleteLyricsForSong(String songId) async {
    _stored = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late SongRepository songRepo;
  late AlbumRepository albumRepo;
  late ArtistRepository artistRepo;
  late PlaylistRepository playlistRepo;
  late SettingsRepository settingsRepo;

  Song createSampleSong(
    String id, {
    String? title,
    String? artist,
    String? album,
  }) {
    return Song(
      id: id,
      title: title ?? 'Midnight Horizon',
      artist: artist ?? 'Pawse Ensemble',
      album: album ?? 'OLED Sessions',
      albumArtist: artist ?? 'Pawse Ensemble',
      genre: 'Electronic',
      year: 2026,
      trackNumber: 1,
      discNumber: 1,
      duration: 215000,
      filePath: '/music/song_$id.flac',
      fileName: 'song_$id.flac',
      format: 'FLAC',
      bitrate: 1411,
      sampleRate: 44100,
      fileSize: 28000000,
      artworkPath: null,
      dateAdded: DateTime(2026, 1, 1),
      lastPlayed: null,
      playCount: 3,
      isFavorite: false,
    );
  }

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_player_sq'};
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

  Widget buildHarness(
    Widget child, {
    Key? key,
    ThemeData? theme,
    List<dynamic> overrides = const [],
  }) {
    return ProviderScope(
      key: key,
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        songRepositoryProvider.overrideWithValue(songRepo),
        albumRepositoryProvider.overrideWithValue(albumRepo),
        artistRepositoryProvider.overrideWithValue(artistRepo),
        playlistRepositoryProvider.overrideWithValue(playlistRepo),
        settingsRepositoryProvider.overrideWithValue(settingsRepo),
        ...overrides.cast(),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.oledDarkTheme,
        home: child,
      ),
    );
  }

  Future<void> setViewport(
    WidgetTester tester, {
    required Size physicalSize,
    required double dpr,
  }) async {
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
  }

  group('PlayerScreen Square OLED & Responsive Tests', () {
    testWidgets(
      'renders cleanly on 1080x2400 (360x800dp) and 800x600 without overflow',
      (tester) async {
        final song = createSampleSong('p1');
        await songRepo.upsertSongs([song]);

        for (final viewport in [
          (size: const Size(1080, 2400), dpr: 3.0, theme: AppTheme.oledDarkTheme),
          (size: const Size(800, 600), dpr: 1.0, theme: AppTheme.lightTheme),
        ]) {
          await setViewport(
            tester,
            physicalSize: viewport.size,
            dpr: viewport.dpr,
          );

          await tester.pumpWidget(
            buildHarness(
              const PlayerScreen(),
              key: ValueKey(viewport.size),
              theme: viewport.theme,
              overrides: [
                currentSongProvider.overrideWith((ref) => Stream.value(song)),
                isPlayingProvider.overrideWith((ref) => Stream.value(true)),
                playbackProgressProvider.overrideWith(
                  (ref) => Stream.value((
                    position: const Duration(seconds: 42),
                    duration: const Duration(minutes: 3, seconds: 35),
                  )),
                ),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          expect(tester.takeException(), isNull);
          expect(find.text('Midnight Horizon'), findsOneWidget);
          expect(find.textContaining('Pawse Ensemble'), findsOneWidget);
          expect(find.byType(AnimatedPlayPauseButton), findsOneWidget);
          expect(find.byType(PlayerProgressBar), findsOneWidget);
          expect(find.text('Lyrics'), findsOneWidget);
          expect(find.text('Up Next'), findsOneWidget);
          expect(find.text('Equalizer'), findsOneWidget);
          final horizontalScrollable = find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
          );
          await tester.scrollUntilVisible(
            find.text('Speed & Pitch'),
            100,
            scrollable: horizontalScrollable,
          );
          expect(find.text('Speed & Pitch'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Sleep Timer'),
            100,
            scrollable: horizontalScrollable,
          );
          expect(find.text('Sleep Timer'), findsOneWidget);
          await tester.scrollUntilVisible(
            find.text('Favorites'),
            120,
            scrollable: horizontalScrollable,
          );
          expect(find.text('Driving Mode'), findsOneWidget);
          expect(find.text('Favorites'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'supports Driving Mode, Speed & Pitch sheet, Sleep Timer sheet, and Favorite toggle',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );
        final song = createSampleSong('p2');
        await songRepo.upsertSongs([song]);

        await tester.pumpWidget(
          buildHarness(
            const PlayerScreen(),
            overrides: [
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 15),
                  duration: const Duration(minutes: 3),
                )),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        final horizontalScrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
        );

        // Toggle Favorite via quick action pill
        await tester.scrollUntilVisible(
          find.text('Favorites'),
          120,
          scrollable: horizontalScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorites'));
        await tester.pumpAndSettle();
        final updatedSong = await songRepo.getSongById('p2');
        expect(updatedSong?.isFavorite, isTrue);

        // Open Speed & Pitch sheet
        await tester.scrollUntilVisible(
          find.text('Speed & Pitch'),
          -120,
          scrollable: horizontalScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Speed & Pitch'));
        await tester.pumpAndSettle();
        expect(find.text('Slowed'), findsOneWidget);
        expect(find.text('Nightcore'), findsOneWidget);
        Navigator.of(tester.element(find.text('Slowed'))).pop();
        await tester.pumpAndSettle();

        // Open Sleep Timer sheet
        await tester.scrollUntilVisible(
          find.text('Sleep Timer'),
          120,
          scrollable: horizontalScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sleep Timer'));
        await tester.pumpAndSettle();
        expect(find.text('Set Sleep Timer'), findsOneWidget);
        expect(find.text('15 min'), findsOneWidget);
        Navigator.of(tester.element(find.text('15 min'))).pop();
        await tester.pumpAndSettle();

        // Enter & exit Driving Mode
        await tester.scrollUntilVisible(
          find.text('Driving Mode'),
          120,
          scrollable: horizontalScrollable,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Driving Mode'));
        await tester.pumpAndSettle();
        expect(find.text('Exit'), findsOneWidget);
        await tester.tap(find.text('Exit'));
        await tester.pumpAndSettle();
        expect(find.byType(PlayerProgressBar), findsOneWidget);
      },
    );
  });

  group('LyricsScreen Synced Karaoke & Toolbar Tests', () {
    const sampleLrc = '''
[00:05.00]First glowing lyric line
[00:12.00]Second active karaoke line
[00:20.00]Third trailing lyric line
''';

    testWidgets(
      'renders synced karaoke lines and floating toolbar on 1080x2400 and 800x600',
      (tester) async {
        final song = createSampleSong('l1');
        final fakeLyricsRepo = _FakeLyricsRepository(
          initialLyrics: LrcParser.parse(sampleLrc),
        );

        for (final viewport in [
          (size: const Size(1080, 2400), dpr: 3.0),
          (size: const Size(800, 600), dpr: 1.0),
        ]) {
          await setViewport(
            tester,
            physicalSize: viewport.size,
            dpr: viewport.dpr,
          );

          await tester.pumpWidget(
            buildHarness(
              const LyricsScreen(),
              key: ValueKey(viewport.size),
              overrides: [
                lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
                currentSongProvider.overrideWith((ref) => Stream.value(song)),
                playbackProgressProvider.overrideWith(
                  (ref) => Stream.value((
                    position: const Duration(seconds: 13),
                    duration: const Duration(minutes: 3),
                  )),
                ),
              ],
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('First glowing lyric line'), findsOneWidget);
          expect(find.text('Second active karaoke line'), findsOneWidget);
          expect(find.text('-500ms'), findsOneWidget);
          expect(find.text('-100ms'), findsOneWidget);
          expect(find.text('+100ms'), findsOneWidget);
          expect(find.text('+500ms'), findsOneWidget);
          expect(find.text('Tap-to-Sync timestamps'), findsOneWidget);
          expect(find.text('LrcLib'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'adjusts Bluetooth delay offset, resets, opens Tap-to-Sync, and refetches LrcLib',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );
        final song = createSampleSong('l2');
        final fakeLyricsRepo = _FakeLyricsRepository(
          initialLyrics: LrcParser.parse(sampleLrc),
        );

        await tester.pumpWidget(
          buildHarness(
            const LyricsScreen(),
            overrides: [
              lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: const Duration(seconds: 13),
                  duration: const Duration(minutes: 3),
                )),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Adjust +100ms and +500ms
        await tester.tap(find.text('+100ms'));
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.delayMs, 100);
        expect(find.text('+100 ms'), findsWidgets);

        await tester.tap(find.text('+500ms'));
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.delayMs, 600);

        await tester.tap(find.text('-100ms'));
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.delayMs, 500);

        // Tap readout chip to reset to 0 ms
        await tester.tap(find.text('+500 ms').first);
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.delayMs, 0);

        // Tap LrcLib refetch button in floating toolbar
        await tester.tap(find.text('LrcLib'));
        await tester.pumpAndSettle();
        expect(fakeLyricsRepo.fetchCount, 1);
        expect(find.text('Fetched line one'), findsOneWidget);

        // Dismiss the SnackBar before tapping the floating toolbar below it
        ScaffoldMessenger.of(tester.element(find.byType(LyricsScreen)))
            .hideCurrentSnackBar();
        await tester.pumpAndSettle();

        // Open Tap-to-Sync sheet and stamp line 1
        await tester.tap(find.text('Tap-to-Sync timestamps'));
        await tester.pumpAndSettle();
        expect(find.text('Tap-to-Sync Lyrics'), findsOneWidget);
        await tester.tap(find.text('Stamp Line 1 / 2'));
        await tester.pumpAndSettle();
        expect(find.text('Stamp Line 2 / 2'), findsOneWidget);
      },
    );
  });

  group('EqualizerScreen Curve, Presets & Enhancements Tests', () {
    testWidgets(
      'renders EQ curve, 5-band dB badges, preset pills, and Loudness/Bass Boost on 1080x2400 & 800x600',
      (tester) async {
        for (final viewport in [
          (size: const Size(1080, 2400), dpr: 3.0, theme: AppTheme.oledDarkTheme),
          (size: const Size(800, 600), dpr: 1.0, theme: AppTheme.lightTheme),
        ]) {
          await setViewport(
            tester,
            physicalSize: viewport.size,
            dpr: viewport.dpr,
          );

          await tester.pumpWidget(
            buildHarness(
              const EqualizerScreen(),
              key: ValueKey(viewport.size),
              theme: viewport.theme,
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.text('Equalizer'), findsOneWidget);
          expect(find.text('Equalizer Effect'), findsOneWidget);
          expect(find.text('Frequency Curve'), findsOneWidget);
          expect(find.text('60 Hz'), findsOneWidget);
          expect(find.text('14 kHz'), findsOneWidget);
          expect(find.byType(CustomPaint), findsWidgets);

          final eqPresetsScrollable = find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
          );
          await tester.scrollUntilVisible(
            find.text('Rock'),
            120,
            scrollable: eqPresetsScrollable,
          );
          expect(find.text('Rock'), findsOneWidget);

          final eqVerticalScrollable = find.byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          );
          await tester.scrollUntilVisible(
            find.text('Virtualizer / 3D Audio'),
            150,
            scrollable: eqVerticalScrollable,
          );
          expect(find.text('Bass Boost'), findsOneWidget);
          expect(find.text('Virtualizer / 3D Audio'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'selects preset pill, toggles master switch, and resets EQ',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );

        await tester.pumpWidget(buildHarness(const EqualizerScreen()));
        await tester.pumpAndSettle();

        final eqPresetsScrollable = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.right,
        );
        await tester.scrollUntilVisible(
          find.text('Rock'),
          120,
          scrollable: eqPresetsScrollable,
        );
        await tester.pumpAndSettle();

        // Tap Rock preset: [4, 2, -1, 3, 5]
        await tester.tap(find.text('Rock'));
        await tester.pumpAndSettle();
        expect(find.text('+4 dB'), findsOneWidget);
        expect(find.text('-1 dB'), findsOneWidget);
        expect(find.text('+5 dB'), findsOneWidget);

        // Toggle EQ switch off -> Bypassed
        await tester.ensureVisible(find.byType(Switch));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(find.text('Bypassed'), findsOneWidget);

        // Reset via circular header icon
        await tester.tap(find.byTooltip('Reset to default'));
        await tester.pumpAndSettle();
        expect(find.text('+0 dB'), findsNWidgets(5));
      },
    );
  });

  group('QueueScreen Square Controls & Tiles Tests', () {
    testWidgets(
      'renders circular controls, track tiles, reorder handles, and clear dialog without overflow',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(800, 600),
          dpr: 1.0,
        );
        final songs = [
          createSampleSong('q1', title: 'Track Alpha', artist: 'Artist One'),
          createSampleSong('q2', title: 'Track Beta', artist: 'Artist Two'),
        ];

        await tester.pumpWidget(
          buildHarness(
            const QueueScreen(),
            overrides: [
              playerStateStreamProvider.overrideWith(
                (ref) => Stream.value(
                  PlayerStateModel(
                    queue: songs,
                    currentSong: songs.first,
                    currentIndex: 0,
                    isPlaying: true,
                  ),
                ),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Queue'), findsOneWidget);
        expect(find.text('2 tracks'), findsOneWidget);
        expect(find.text('Track Alpha'), findsOneWidget);
        expect(find.text('Track Beta'), findsOneWidget);
        expect(find.byTooltip('Shuffle Queue'), findsOneWidget);
        expect(find.byTooltip('Save as Playlist'), findsOneWidget);
        expect(find.byTooltip('Clear Queue'), findsOneWidget);
        expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(2));
      },
    );
  });
}
