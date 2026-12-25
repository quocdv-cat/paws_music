import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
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
import 'package:paws_music/screens/player/tabs/player_credits_tab.dart';
import 'package:paws_music/screens/player/tabs/player_effects_tab.dart';
import 'package:paws_music/screens/player/tabs/player_lyrics_tab.dart';
import 'package:paws_music/screens/player/tabs/player_queue_tab.dart';
import 'package:paws_music/screens/queue/queue_screen.dart';
import 'package:paws_music/widgets/animated_play_pause_button.dart';
import 'package:paws_music/widgets/glass_container.dart';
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

  group('PlayerScreen Square OLED & 5-Tab Inline Shell Tests', () {
    const inlineSampleLrc = '''
[00:05.00]First inline lyric line
[00:12.00]Second active karaoke line
[00:20.00]Third trailing lyric line
''';

    testWidgets(
      'renders all 5 inline tabs cleanly on 1080x2400 (360x800dp) and 800x600 without overflow',
      (tester) async {
        final song = createSampleSong('p1');
        final nextSong = createSampleSong(
          'p1_next',
          title: 'Solar Echoes',
          artist: 'Pawse Collective',
        );
        await songRepo.upsertSongs([song, nextSong]);
        final fakeLyricsRepo = _FakeLyricsRepository(
          initialLyrics: LrcParser.parse(inlineSampleLrc),
        );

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
                lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
                currentSongProvider.overrideWith((ref) => Stream.value(song)),
                isPlayingProvider.overrideWith((ref) => Stream.value(true)),
                playerStateStreamProvider.overrideWith(
                  (ref) => Stream.value(
                    PlayerStateModel(
                      queue: [song, nextSong],
                      currentSong: song,
                      currentIndex: 0,
                      isPlaying: true,
                    ),
                  ),
                ),
                playbackProgressProvider.overrideWith(
                  (ref) => Stream.value((
                    position: const Duration(seconds: 13),
                    duration: const Duration(minutes: 3, seconds: 35),
                  )),
                ),
              ],
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));

          final logicalWidth = viewport.size.width / viewport.dpr;
          final isTwoColumn = logicalWidth >= 600;

          expect(tester.takeException(), isNull);
          expect(find.text('Midnight Horizon'), findsOneWidget);
          expect(find.text('Pawse Ensemble'), findsOneWidget);
          expect(find.text('OLED Sessions'), findsOneWidget);
          expect(find.byType(AnimatedPlayPauseButton), findsOneWidget);
          expect(find.byType(PlayerProgressBar), findsOneWidget);
          expect(find.text('Aa'), findsOneWidget);
          expect(
            find.byTooltip('Now Playing'),
            isTwoColumn ? findsNothing : findsOneWidget,
          );
          expect(find.byTooltip('Lyrics'), findsOneWidget);
          expect(find.byTooltip('Queue'), findsOneWidget);
          expect(find.byTooltip('Effects'), findsOneWidget);
          expect(find.byTooltip('Credits'), findsOneWidget);

          // Switch through all tabs on this viewport and confirm zero overflow
          await tester.tap(find.byTooltip('Lyrics'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 350));
          expect(tester.takeException(), isNull);
          expect(find.byType(PlayerLyricsTab), findsOneWidget);

          await tester.tap(find.byTooltip('Queue'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(PlayerQueueTab), findsOneWidget);

          await tester.tap(find.byTooltip('Effects'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(PlayerEffectsTab), findsOneWidget);

          await tester.tap(find.byTooltip('Credits'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(PlayerCreditsTab), findsOneWidget);

          if (!isTwoColumn) {
            await tester.tap(find.byTooltip('Now Playing'));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull);
            expect(find.text('OLED Sessions'), findsOneWidget);
          }
        }
      },
    );

    testWidgets(
      'switches inline tabs with header updates, active capsule highlight, Effects presets/sliders/timer, Credits (311synd., no Driving Mode), and Favorite toggle',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );
        final song = createSampleSong('p2');
        final nextSong = createSampleSong(
          'p2_next',
          title: 'Velvet Skyline',
          artist: 'Luna Drift',
        );
        await songRepo.upsertSongs([song, nextSong]);
        final fakeLyricsRepo = _FakeLyricsRepository(
          initialLyrics: LrcParser.parse(inlineSampleLrc),
        );

        await tester.pumpWidget(
          buildHarness(
            const PlayerScreen(),
            overrides: [
              lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              playerStateStreamProvider.overrideWith(
                (ref) => Stream.value(
                  PlayerStateModel(
                    queue: [song, nextSong],
                    currentSong: song,
                    currentIndex: 0,
                    isPlaying: false,
                  ),
                ),
              ),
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

        bool isTabPillActive(String tooltip) {
          final container = tester.widget<AnimatedContainer>(
            find
                .descendant(
                  of: find.byTooltip(tooltip),
                  matching: find.byType(AnimatedContainer),
                )
                .first,
          );
          final decoration = container.decoration as BoxDecoration?;
          return decoration?.color != Colors.transparent;
        }

        // Tab 0 active initially; tapping Tab 0 again is a no-op
        expect(find.text('OLED Sessions'), findsOneWidget);
        expect(isTabPillActive('Now Playing'), isTrue);
        expect(isTabPillActive('Lyrics'), isFalse);
        await tester.tap(find.byTooltip('Now Playing'));
        await tester.pumpAndSettle();
        expect(isTabPillActive('Now Playing'), isTrue);
        expect(find.text('OLED Sessions'), findsOneWidget);

        // Toggle Favorite via More options sheet
        expect(find.byIcon(Icons.more_horiz_rounded), findsOneWidget);
        expect(find.byIcon(Icons.smart_display_outlined), findsNothing);
        expect(find.byIcon(Icons.add_rounded), findsOneWidget);
        await tester.tap(find.byTooltip('More options'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Favorites'));
        await tester.pumpAndSettle();
        final updatedSong = await songRepo.getSongById('p2');
        expect(updatedSong?.isFavorite, isTrue);

        // Tab 1: Lyrics Aa
        await tester.tap(find.byTooltip('Lyrics'));
        await tester.pumpAndSettle();
        expect(isTabPillActive('Lyrics'), isTrue);
        expect(isTabPillActive('Now Playing'), isFalse);
        expect(find.text('Lyrics'), findsOneWidget);
        expect(find.byType(PlayerLyricsTab), findsOneWidget);
        expect(find.text('First inline lyric line'), findsOneWidget);
        expect(find.text('Second active karaoke line'), findsOneWidget);

        // Tab 2: Queue
        await tester.tap(find.byTooltip('Queue'));
        await tester.pumpAndSettle();
        expect(isTabPillActive('Queue'), isTrue);
        expect(find.text('Queue'), findsOneWidget);
        expect(find.byType(PlayerQueueTab), findsOneWidget);
        expect(find.text('Up next from: OLED Sessions'), findsOneWidget);
        expect(find.text('Velvet Skyline'), findsOneWidget);

        // Tab 3: Effects (presets, sliders, EQ pill, sleep timer)
        await tester.tap(find.byTooltip('Effects'));
        await tester.pumpAndSettle();
        expect(isTabPillActive('Effects'), isTrue);
        expect(find.text('Effects'), findsOneWidget);
        expect(find.byType(PlayerEffectsTab), findsOneWidget);
        expect(find.text('PRESETS'), findsOneWidget);
        expect(find.text('Slowed + Reverb'), findsOneWidget);
        expect(find.text('Nightcore'), findsOneWidget);
        expect(find.text('SPEED'), findsOneWidget);
        expect(find.text('PITCH'), findsOneWidget);
        expect(find.text('REVERB'), findsOneWidget);
        expect(find.text('LYRICS DELAY'), findsOneWidget);
        expect(find.text('5-Band EQ'), findsOneWidget);
        expect(find.text('Sleep Timer'), findsOneWidget);

        await tester.tap(find.text('Slowed + Reverb'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.scrollUntilVisible(
          find.text('15 min'),
          120,
          scrollable: find.descendant(
            of: find.byType(PlayerEffectsTab),
            matching: find.byType(Scrollable),
          ).first,
        );
        await tester.tap(find.text('15 min'));
        await tester.pumpAndSettle();
        expect(SleepTimerService.instance.isActive, isTrue);
        SleepTimerService.instance.cancel();
        await tester.pumpAndSettle();

        // Tab 4: Credits (only Artists, Songwriters, Producers, 311synd. — no Driving Mode)
        await tester.tap(find.byTooltip('Credits'));
        await tester.pumpAndSettle();
        expect(isTabPillActive('Credits'), isTrue);
        expect(find.text('Credits'), findsOneWidget);
        expect(find.byType(PlayerCreditsTab), findsOneWidget);
        expect(find.text('Artists:'), findsOneWidget);
        expect(find.text('Songwriters:'), findsOneWidget);
        expect(find.text('Producers:'), findsOneWidget);
        expect(find.text('Music data provider:'), findsOneWidget);
        expect(find.text('311synd.'), findsOneWidget);
        expect(find.text('Album:'), findsNothing);
        expect(find.text('Audio Quality:'), findsNothing);
        expect(find.text('Tag Editor'), findsNothing);
        expect(find.text('Driving Mode'), findsNothing);

        // Verify Driving Mode is also removed from More options bottom sheet
        await tester.tap(find.byTooltip('More options'));
        await tester.pumpAndSettle();
        expect(find.text('Song Details'), findsOneWidget);
        expect(find.text('Driving Mode'), findsNothing);
        await tester.tapAt(const Offset(50, 50));
        await tester.pumpAndSettle();

        // Return to Tab 0 (Now Playing)
        await tester.tap(find.byTooltip('Now Playing'));
        await tester.pumpAndSettle();
        expect(isTabPillActive('Now Playing'), isTrue);
        expect(find.text('OLED Sessions'), findsOneWidget);
      },
    );

    testWidgets(
      'localizes 5-tab titles in Vietnamese and wires GlassContainer blur & reduceMotion',
      (tester) async {
        await setViewport(
          tester,
          physicalSize: const Size(1080, 2400),
          dpr: 3.0,
        );
        final song = createSampleSong('p3');
        await songRepo.upsertSongs([song]);
        final fakeLyricsRepo = _FakeLyricsRepository(
          initialLyrics: LrcParser.parse(inlineSampleLrc),
        );
        await settingsRepo.setLanguage(AppLanguage.vi);
        await settingsRepo.saveAppearanceSettings(
          const AppearanceSettings(
            glassBlur: 16.0,
            backgroundBlurIntensity: 0.0,
            reduceMotion: true,
          ),
        );

        await tester.pumpWidget(
          buildHarness(
            const Column(
              children: [
                GlassContainer(child: Text('Zero Blur Glass')),
                Expanded(child: PlayerScreen()),
              ],
            ),
            overrides: [
              lyricsRepositoryProvider.overrideWithValue(fakeLyricsRepo),
              currentSongProvider.overrideWith((ref) => Stream.value(song)),
              isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              playbackProgressProvider.overrideWith(
                (ref) => Stream.value((
                  position: Duration.zero,
                  duration: const Duration(minutes: 3),
                )),
              ),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // GlassContainer honors backgroundBlurIntensity=0 (no BackdropFilter) and reduceMotion=true (Duration.zero)
        final glassAnimated = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byType(GlassContainer),
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(glassAnimated.duration, Duration.zero);
        expect(
          find.descendant(
            of: find.byType(GlassContainer),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );

        // Vietnamese tab tooltips and header updates
        await tester.tap(find.byTooltip('Lời bài hát'));
        await tester.pumpAndSettle();
        expect(find.text('Lời bài hát'), findsOneWidget);

        await tester.tap(find.byTooltip('Hàng đợi'));
        await tester.pumpAndSettle();
        expect(find.text('Hàng đợi'), findsOneWidget);

        await tester.tap(find.byTooltip('Hiệu ứng'));
        await tester.pumpAndSettle();
        expect(find.text('Hiệu ứng'), findsOneWidget);

        await tester.tap(find.byTooltip('Ghi công'));
        await tester.pumpAndSettle();
        expect(find.text('Ghi công'), findsOneWidget);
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
