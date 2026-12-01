import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/animation/smooth_playback_position.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/lyrics/lrc_parser.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/screens/lyrics/widgets/lyrics_motion_engine.dart';
import 'package:paws_music/screens/player/tabs/player_lyrics_tab.dart';

class _TestLyricsRepository extends LyricsRepository {
  _TestLyricsRepository({ParsedLyrics? initialLyrics})
      : _stored = initialLyrics;

  ParsedLyrics? _stored;
  int fetchCount = 0;

  @override
  Future<int> getLyricsDelayMs() async => 0;

  @override
  Future<void> setLyricsDelayMs(int ms) async {}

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
[00:01.00]Refetched line one
[00:05.00]Refetched line two
''';
    _stored = LrcParser.parse(fetched);
    return _stored;
  }
}

Song _sampleSong({String id = 's1', int durationMs = 180000}) {
  return Song(
    id: id,
    title: 'Sao Em Vô Tình',
    artist: 'ICM, Jack',
    album: 'Single',
    albumArtist: 'ICM, Jack',
    genre: 'V-Pop',
    year: 2024,
    trackNumber: 1,
    discNumber: 1,
    duration: durationMs,
    filePath: '/music/$id.flac',
    fileName: '$id.flac',
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 24000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: null,
    playCount: 1,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          return {'id': 'test_lyrics_engine_player'};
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

  group('SmoothPlaybackPositionController', () {
    testWidgets(
      'interpolates smoothly at playback speed, freezes on pause/buffering, and snaps on seek/track change',
      (tester) async {
        final controller = SmoothPlaybackPositionController(
          vsync: tester,
          initialPosition: const Duration(seconds: 10),
          initialDuration: const Duration(seconds: 60),
          initialSpeed: 1.0,
          initialIsPlaying: true,
          initialTrackId: 'track_a',
        );

        try {
          expect(controller.isTicking, isTrue);
        expect(controller.value, const Duration(seconds: 10));

        // Advance 200ms at 1.0x speed
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.value.inMilliseconds, inInclusiveRange(10180, 10220));

        // Change speed to 1.5x and advance another 200ms (~300ms playback advance)
        controller.sync(speed: 1.5);
        final beforeSpeedUp = controller.value.inMilliseconds;
        await tester.pump(const Duration(milliseconds: 200));
        final deltaAt15x = controller.value.inMilliseconds - beforeSpeedUp;
        expect(deltaAt15x, inInclusiveRange(270, 330));

        // Pause freezes ticker immediately
        controller.sync(isPlaying: false);
        expect(controller.isTicking, isFalse);
        final pausedAt = controller.value;
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.value, pausedAt);

        // Resume, then buffer -> freezes again
        controller.sync(isPlaying: true);
        expect(controller.isTicking, isTrue);
        controller.sync(isBuffering: true);
        expect(controller.isTicking, isFalse);
        final bufferedAt = controller.value;
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.value, bufferedAt);

        // Unbuffer and forward seek snaps immediately
        controller.sync(
          isBuffering: false,
          position: const Duration(seconds: 32),
        );
        expect(controller.value, const Duration(seconds: 32));

        // Backward seek snaps immediately
        controller.sync(position: const Duration(seconds: 18));
        expect(controller.value, const Duration(seconds: 18));

        // Track change resets/snaps cleanly
        controller.sync(
          trackId: 'track_b',
          position: const Duration(seconds: 2),
          duration: const Duration(seconds: 90),
        );
        expect(controller.trackId, 'track_b');
        expect(controller.value, const Duration(seconds: 2));
        } finally {
          controller.dispose();
        }
      },
    );
  });

  group('LrcParser enhanced & proportional helpers', () {
    test('captures explicit trailing word timestamp and computes proportional ranges', () {
      const lrc = '''
[00:05.00]<00:05.00>Hi <00:05.20>lung <00:06.00>linh <00:07.00>
[00:08.00]Standard line words
''';
      final parsed = LrcParser.parse(lrc);
      expect(parsed.lines.length, 2);

      final enhanced = parsed.lines[0];
      expect(enhanced.hasWordTimings, isTrue);
      expect(enhanced.endTimestamp, const Duration(seconds: 7));
      final resolved = enhanced.resolveWordsForRange(parsed.lineEndTimestamp(0));
      expect(resolved.length, 3);
      expect(resolved[1].endTimestamp, const Duration(seconds: 6));
      expect(resolved[2].endTimestamp, const Duration(seconds: 7));

      final standard = parsed.lines[1];
      expect(standard.hasWordTimings, isFalse);
      final propWords = standard.resolveWordsForRange(
        parsed.lineEndTimestamp(1, trackDuration: const Duration(seconds: 14)),
      );
      expect(propWords.length, 3);
      expect(propWords.first.timestamp, const Duration(seconds: 8));
      expect(propWords.last.endTimestamp, const Duration(seconds: 14));
    });
  });

  group('LyricsMotionEngine', () {
    testWidgets(
      'renders word-by-word standard LRC, letter-by-letter long enhanced words, and respects Reduce Motion',
      (tester) async {
        const lrc = '''
[00:02.00]Distant past line one
[00:05.00]Nearby past line two
[00:08.00]<00:08.00>Hi <00:08.20>luminous <00:09.20>world
[00:12.00]Nearby next line four
[00:16.00]Distant future line five
[00:20.00]Far future line six
''';
        final parsed = LrcParser.parse(lrc);
        final controller = SmoothPlaybackPositionController(
          vsync: tester,
          initialPosition: const Duration(milliseconds: 8550),
          initialDuration: const Duration(seconds: 40),
          initialIsPlaying: false,
        );
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.oledDarkTheme,
            home: Scaffold(
              body: LyricsMotionEngine(
                lyrics: parsed,
                positionController: controller,
                enableAnimation: true,
                reduceMotion: false,
                glowIntensity: 0.85,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Only 1 ValueListenableBuilder<Duration> is mounted (strictly on active line)
        expect(find.byType(ValueListenableBuilder<Duration>), findsOneWidget);

        // Long word "luminous" (>=4 chars, 1000ms >= 380ms) is in progress -> letter widgets with Transform & Shadow
        final letterText = tester.widget<Text>(find.text('l').first);
        expect(letterText.style?.shadows, isNotNull);
        expect(letterText.style?.shadows, isNotEmpty);

        // Each line is wrapped in a RepaintBoundary for render isolation
        expect(find.byType(RepaintBoundary), findsWidgets);

        // Standard [mm:ss.xx] line still preserves full plain text for word-by-word highlight
        controller.snapTo(const Duration(seconds: 13));
        await tester.pumpAndSettle();
        expect(find.text('Nearby next line four'), findsOneWidget);
        final activeRich = tester.widget<Text>(find.text('Nearby next line four'));
        expect(activeRich.textSpan, isNotNull);

        // Verify focus opacity hierarchy on nearby & distant lines
        final opacities = tester
            .widgetList<AnimatedOpacity>(find.byType(AnimatedOpacity))
            .map((w) => w.opacity)
            .toList();
        expect(opacities, contains(1.0));
        expect(opacities, contains(0.50));
        expect(opacities, contains(0.34));

        // Now render with reduceMotion: true -> disables letter transforms, blur, and glow shadows
        controller.snapTo(const Duration(milliseconds: 8550));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.oledDarkTheme,
            home: Scaffold(
              body: LyricsMotionEngine(
                lyrics: parsed,
                positionController: controller,
                enableAnimation: true,
                reduceMotion: true,
                glowIntensity: 0.85,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Hi luminous world'), findsOneWidget);
        final staticActive = tester.widget<Text>(find.text('Hi luminous world'));
        expect(staticActive.style?.shadows, isNull);
        expect(find.byType(ImageFiltered), findsNothing);
      },
    );

    testWidgets(
      'pauses auto-scroll during manual drag, shows Sync pill, and glides back when Sync is tapped',
      (tester) async {
        final lines = List.generate(
          24,
          (i) => '[00:${(i * 3).toString().padLeft(2, '0')}.00]Lyric line number $i',
        ).join('\n');
        final parsed = LrcParser.parse(lines);

        final controller = SmoothPlaybackPositionController(
          vsync: tester,
          initialPosition: const Duration(seconds: 6),
          initialDuration: const Duration(seconds: 90),
          initialIsPlaying: false,
        );
        addTearDown(controller.dispose);
        final scrollController = ScrollController();
        addTearDown(scrollController.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.oledDarkTheme,
            home: Scaffold(
              body: SizedBox(
                height: 400,
                width: 360,
                child: LyricsMotionEngine(
                  lyrics: parsed,
                  positionController: controller,
                  scrollController: scrollController,
                  syncPillLabel: 'Sync',
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Manual scroll drag triggers Sync pill
        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();
        final scrolledManually = scrollController.offset;
        expect(scrolledManually, greaterThan(50));
        expect(find.text('Sync'), findsOneWidget);

        // Advancing to next active line while user scrolled should NOT force-scroll
        controller.snapTo(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        expect(scrollController.offset, closeTo(scrolledManually, 1.0));

        // Tapping Sync glides back and hides pill
        await tester.tap(find.text('Sync'));
        await tester.pumpAndSettle();
        expect(scrollController.offset, lessThan(scrolledManually));
      },
    );
  });

  group('PlayerLyricsTab', () {
    testWidgets(
      'renders vertical fade, synced lyrics, and 3 circular frosted quick buttons without overflow',
      (tester) async {
        const sampleLrc = '''
[00:02.00]Hoa bàng rơi, mây mù giăng
[00:06.00]Cô bé năm xưa yêu anh giờ đây
[00:12.00]Em dịu dàng biết mấy
''';
        final song = _sampleSong();
        final fakeRepo = _TestLyricsRepository(
          initialLyrics: LrcParser.parse(sampleLrc),
        );
        var fullLyricsOpened = false;

        for (final size in [const Size(1080, 2400), const Size(800, 600)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = size.width > 900 ? 3.0 : 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey(size),
              overrides: [
                appStringsProvider.overrideWithValue(AppStrings.of(AppLanguage.en)),
                lyricsRepositoryProvider.overrideWithValue(fakeRepo),
                currentSongProvider.overrideWith((ref) => Stream.value(song)),
                playbackProgressProvider.overrideWith(
                  (ref) => Stream.value((
                    position: const Duration(seconds: 7),
                    duration: const Duration(minutes: 3),
                  )),
                ),
                isPlayingProvider.overrideWith((ref) => Stream.value(false)),
              ],
              child: MaterialApp(
                theme: AppTheme.oledDarkTheme,
                home: Scaffold(
                  backgroundColor: Colors.black,
                  body: PlayerLyricsTab(
                    song: song,
                    accentColor: Colors.amber,
                    onOpenFullLyrics: () => fullLyricsOpened = true,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          expect(find.byType(ShaderMask), findsOneWidget);
          expect(find.text('Cô bé năm xưa yêu anh giờ đây'), findsOneWidget);
          expect(find.byType(ValueListenableBuilder<Duration>), findsOneWidget);
          expect(find.byIcon(Icons.format_quote_rounded), findsOneWidget);
          expect(find.byIcon(Icons.translate_rounded), findsOneWidget);
          expect(find.byIcon(Icons.mic_none_rounded), findsOneWidget);
        }

        // Toggle karaoke focus / plain view via translate_rounded button
        await tester.tap(find.byIcon(Icons.translate_rounded));
        await tester.pumpAndSettle();
        // In plain mode, standard ValueListenableBuilder<Duration> is not mounted
        expect(find.byType(ValueListenableBuilder<Duration>), findsNothing);

        // Toggle back to karaoke focus mode
        await tester.tap(find.byIcon(Icons.translate_rounded));
        await tester.pumpAndSettle();
        expect(find.byType(ValueListenableBuilder<Duration>), findsOneWidget);

        // Tap mic_none_rounded -> calls onOpenFullLyrics
        await tester.tap(find.byIcon(Icons.mic_none_rounded));
        await tester.pump();
        expect(fullLyricsOpened, isTrue);

        // Tap format_quote_rounded -> refetches from LrcLib
        await tester.tap(find.byIcon(Icons.format_quote_rounded));
        await tester.pumpAndSettle();
        expect(fakeRepo.fetchCount, 1);
        expect(find.text('Refetched line one'), findsOneWidget);
      },
    );
  });
}
