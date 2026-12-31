import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/screens/statistics/listening_recap_screen.dart';
import 'package:paws_music/screens/statistics/statistics_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _makeLocalSong(int idx, {int playCount = 12, int durationMs = 180000}) {
  final path = '/storage/emulated/0/Music/stage4_local_$idx.flac';
  return Song(
    id: 'local_$idx',
    title: 'Midnight Echo $idx',
    artist: 'Luna Drift',
    album: 'Quiet Harbor',
    albumArtist: 'Luna Drift',
    genre: 'Ambient',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: path,
    fileName: path.split(Platform.pathSeparator).last,
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 18000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 2, 1),
    playCount: playCount,
    isFavorite: idx == 0,
  );
}

Song _makeYtmSong(String videoId, {int durationMs = 180000}) {
  return Song(
    id: 'ytm_$videoId',
    title: 'Stream Horizon $videoId',
    artist: 'Solaris',
    album: 'Cloud Sessions',
    albumArtist: 'Solaris',
    genre: 'Electronic',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: durationMs,
    filePath: 'ytm://$videoId',
    fileName: '$videoId.m4a',
    format: 'M4A',
    bitrate: 256,
    sampleRate: 48000,
    fileSize: 0,
    artworkPath: null,
    dateAdded: DateTime(2026, 3, 1),
    playCount: 5,
    isFavorite: false,
  );
}

DetailedStatistics _sampleStats() {
  final topSong = _makeLocalSong(0, playCount: 42, durationMs: 215000);
  final secondSong = _makeLocalSong(1, playCount: 18, durationMs: 195000);
  return DetailedStatistics(
    totalSongs: 28,
    totalAlbums: 6,
    totalArtists: 9,
    totalListeningTimeMs: 4 * 60 * 60 * 1000 + 30 * 60 * 1000, // 4.5 hrs
    mostPlayedSong: topSong,
    mostPlayedArtist: const MapEntry('Luna Drift', 60),
    mostPlayedAlbum: const MapEntry('Quiet Harbor', 48),
    rankedSongs: [topSong, secondSong],
    rankedArtists: const [MapEntry('Luna Drift', 60), MapEntry('Solaris', 21)],
    rankedAlbums: const [MapEntry('Quiet Harbor', 48)],
  );
}

ListeningInsights _sampleInsights() {
  final today = DateTime(2026, 12, 24);
  return ListeningInsights(
    currentStreakDays: 6,
    longestStreakDays: 11,
    totalPlaysInPeriod: 60,
    totalTimeMsInPeriod: 4 * 60 * 60 * 1000,
    peakListeningHour: 21,
    peakHourPlayCount: 14,
    activeDaysCount: 12,
    dailyActivity: List.generate(
      14,
      (i) => DailyListeningActivity(
        date: today.subtract(Duration(days: 13 - i)),
        playCount: (i % 5) + 1,
        listeningTimeMs: ((i % 5) + 1) * 180000,
      ),
    ),
  );
}

DetailedStatistics _emptyStats() {
  return const DetailedStatistics(
    totalSongs: 0,
    totalAlbums: 0,
    totalArtists: 0,
    totalListeningTimeMs: 0,
  );
}

ListeningInsights _emptyInsights() {
  return const ListeningInsights(
    currentStreakDays: 0,
    longestStreakDays: 0,
    dailyActivity: [],
    totalPlaysInPeriod: 0,
    totalTimeMsInPeriod: 0,
  );
}

Widget _wrapRecap({
  required DetailedStatistics stats,
  required ListeningInsights insights,
  AppLanguage language = AppLanguage.en,
  double textScale = 1.0,
  ThemeMode themeMode = ThemeMode.dark,
  Size surfaceSize = const Size(390, 844),
}) {
  return ProviderScope(
    overrides: [
      detailedStatisticsProvider.overrideWith((ref) async => stats),
      listeningInsightsProvider.overrideWith((ref) async => insights),
      appStringsProvider.overrideWith((ref) => AppStrings.of(language)),
    ],
    child: MaterialApp(
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      home: MediaQuery(
        data: MediaQueryData(
          size: surfaceSize,
          textScaler: TextScaler.linear(textScale),
          disableAnimations: true,
        ),
        child: const ListeningRecapScreen(),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Stage 4A: Offline Listening Recap Stories UI', () {
    testWidgets(
      'renders all 5 story cards in EN with tap navigation forward and backward',
      (tester) async {
        const strings = AppStrings.en();
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapRecap(stats: _sampleStats(), insights: _sampleInsights()),
        );
        await tester.pumpAndSettle();

        // Card 1: Intro / total listening time
        expect(find.byKey(const ValueKey('recap_card_intro')), findsOneWidget);
        expect(find.text(strings.recapStoryIntroHeadline), findsOneWidget);
        expect(find.text('4.5'), findsOneWidget);
        expect(find.text(strings.recapTotalHoursUnit), findsOneWidget);
        expect(find.text(strings.recapPrivateBadge), findsOneWidget);
        expect(find.byKey(const ValueKey('recap_close_button')), findsOneWidget);
        final closeSize =
            tester.getSize(find.byKey(const ValueKey('recap_close_button')));
        expect(closeSize.width, greaterThanOrEqualTo(48));
        expect(closeSize.height, greaterThanOrEqualTo(48));

        // Tap right side to advance to Card 2: Top Artist
        await tester.tapAt(const Offset(320, 420));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('recap_card_artist')), findsOneWidget);
        expect(find.text('Luna Drift'), findsOneWidget);
        expect(find.text('60 plays'), findsOneWidget);

        // Tap right side to advance to Card 3: Top Track
        await tester.tapAt(const Offset(320, 420));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('recap_card_track')), findsOneWidget);
        expect(find.text('Midnight Echo 0'), findsOneWidget);
        expect(find.text('42 plays'), findsOneWidget);

        // Tap right side to advance to Card 4: Listening Rhythm
        await tester.tapAt(const Offset(320, 420));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('recap_card_rhythm')), findsOneWidget);
        expect(find.text('9 PM'), findsOneWidget);
        expect(find.text('12 days'), findsOneWidget);
        expect(find.text('6 days'), findsOneWidget);

        // Tap right side to advance to Card 5: Shareable Summary Card
        await tester.tapAt(const Offset(320, 420));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('recap_card_summary')),
          findsOneWidget,
        );
        expect(find.text(strings.recapStorySummaryTitle), findsOneWidget);
        expect(find.text('Pawse'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('recap_share_button')),
          findsOneWidget,
        );

        // Tap left side to go back to Card 4
        await tester.tapAt(const Offset(40, 420));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('recap_card_rhythm')), findsOneWidget);
      },
    );

    testWidgets(
      'renders Vietnamese copy cleanly and handles textScaler 1.5 with zero overflow across all 5 cards',
      (tester) async {
        const vi = AppStrings.vi();
        await tester.binding.setSurfaceSize(const Size(360, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapRecap(
            stats: _sampleStats(),
            insights: _sampleInsights(),
            language: AppLanguage.vi,
            textScale: 1.5,
            themeMode: ThemeMode.light,
            surfaceSize: const Size(360, 720),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(vi.recapStoryIntroHeadline), findsOneWidget);
        expect(tester.takeException(), isNull);

        for (var i = 1; i < ListeningRecapScreen.totalCards; i++) {
          await tester.tapAt(const Offset(310, 360));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }

        expect(find.text(vi.recapShareButton), findsOneWidget);
        expect(find.text(vi.recapStorySummaryTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('shows friendly empty state in EN and VI when no history exists',
        (tester) async {
      await tester.pumpWidget(
        _wrapRecap(stats: _emptyStats(), insights: _emptyInsights()),
      );
      await tester.pumpAndSettle();
      expect(find.text(const AppStrings.en().recapEmptyTitle), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        _wrapRecap(
          stats: _emptyStats(),
          insights: _emptyInsights(),
          language: AppLanguage.vi,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(const AppStrings.vi().recapEmptyTitle), findsOneWidget);
    });

    testWidgets('StatisticsScreen Recap banner navigates to /recap',
        (tester) async {
      final router = GoRouter(
        initialLocation: AppRoutes.statistics,
        routes: [
          GoRoute(
            path: AppRoutes.statistics,
            builder: (_, _) => const StatisticsScreen(),
          ),
          GoRoute(
            path: AppRoutes.recap,
            builder: (_, _) => const ListeningRecapScreen(),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            detailedStatisticsProvider.overrideWith((_) async => _sampleStats()),
            listeningInsightsProvider
                .overrideWith((_) async => _sampleInsights()),
            appStringsProvider.overrideWith((_) => const AppStrings.en()),
          ],
          child: MaterialApp.router(
            theme: AppTheme.darkTheme,
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      final banner = find.byKey(const ValueKey('statistics_recap_banner'));
      expect(banner, findsOneWidget);
      await tester.tap(banner);
      await tester.pumpAndSettle();

      expect(find.byType(ListeningRecapScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('recap_card_intro')), findsOneWidget);
    });
  });

  group('Stage 4A: Unified Local ↔ Stream Crossfade Hardening', () {
    final justAudioMock = JustAudioTestMock(respectInitialIndex: true);
    late AudioPlayerService player;
    StreamResolverFn? originalResolver;

    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      justAudioMock.install();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.example.paws_music/audio_effects'),
        (call) async => {
          'bassBoostSupported': true,
          'virtualizerSupported': true,
          'reverbSupported': true,
          'isHardwareSupported': true,
        },
      );
      player = AudioPlayerService.instance;
      originalResolver = YouTubeBackend.instance.streamResolverOverride;
      await pumpEventQueue(times: 10);
    });

    tearDownAll(() {
      YouTubeBackend.instance.streamResolverOverride = originalResolver;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      justAudioMock.pendingLoadCompleter = null;
      justAudioMock.clearCalls();
      YouTubeBackend.instance.invalidateStreamCache();
      YouTubeBackend.instance.streamResolverOverride =
          (videoId, {quality = StreamQuality.high}) async {
        return ResolvedAudioStream(
          url: 'https://example.com/audio/$videoId.m4a',
          format: 'M4A',
          bitrateKbps: 256,
        );
      };
      player.clearReplayGainCachesForTest();
      await player.setReplayGainMode(ReplayGainMode.off);
      await player.setVolume(1.0);
      await player.applyEqualizerState(const EqualizerState());
      await player.applyAdvancedSettings(
        crossfadeSeconds: 0,
        gaplessPlayback: false,
      );
      await player.setRepeatMode(RepeatMode.off);
      if (player.currentState.shuffleMode == ShuffleMode.on) {
        await player.toggleShuffle();
      }
      await player.clearQueue();
    });

    Future<void> waitForEnvelopeCloseTo(double target, {double eps = 0.05}) =>
        waitUntil(
          () => (player.crossfadeEnvelopeForTest - target).abs() <= eps,
          timeout: const Duration(seconds: 2),
          reason: 'Crossfade envelope did not reach $target',
        );

    test(
      'local -> stream crossfade completes fade-out before switching and preserves shuffleMode',
      () async {
        final localTrack = _makeLocalSong(0, durationMs: 10000);
        final streamTrack = _makeYtmSong('abc123def45', durationMs: 10000);

        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 90),
            fadeInDuration: Duration(milliseconds: 90),
            steps: 4,
          ),
        );
        await player.setQueue([localTrack, streamTrack], startIndex: 0);
        await player.toggleShuffle();
        expect(player.currentState.shuffleMode, ShuffleMode.on);
        await player.play();
        await waitUntil(
          () => player.currentState.isPlaying,
          reason: 'local -> stream playback did not start',
        );

        player.triggerEndOfTrackCrossfadeCheckForTest(
          const Duration(milliseconds: 9930),
          const Duration(milliseconds: 10000),
        );
        await waitUntil(
          () => player.isEndOfTrackCrossfading,
          reason: 'local -> stream crossfade did not start',
        );
        expect(player.isEndOfTrackCrossfading, isTrue);

        // Wait until crossfade handoff finishes loading the stream track and
        // fade-in ramps envelope back toward 1.0.
        await waitUntil(
          () => player.currentState.currentSong?.id == streamTrack.id,
          timeout: const Duration(seconds: 2),
          reason: 'Crossfade did not advance to streamTrack',
        );

        expect(player.currentState.currentSong?.id, streamTrack.id);
        expect(player.currentState.shuffleMode, ShuffleMode.on);
        await waitForEnvelopeCloseTo(1.0);
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.05));
        expect(player.isEndOfTrackCrossfading, isFalse);
      },
    );

    test(
      'stream -> local crossfade completes cleanly and preserves shuffleMode',
      () async {
        final streamTrack = _makeYtmSong('xyz987uvw65', durationMs: 10000);
        final localTrack = _makeLocalSong(1, durationMs: 10000);

        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 90),
            fadeInDuration: Duration(milliseconds: 90),
            steps: 4,
          ),
        );
        await player.setQueue([streamTrack, localTrack], startIndex: 0);
        await player.toggleShuffle();
        expect(player.currentState.shuffleMode, ShuffleMode.on);
        await player.play();
        await waitUntil(
          () => player.currentState.isPlaying,
          reason: 'stream -> local playback did not start',
        );

        player.triggerEndOfTrackCrossfadeCheckForTest(
          const Duration(milliseconds: 9930),
          const Duration(milliseconds: 10000),
        );
        await waitUntil(
          () => player.isEndOfTrackCrossfading,
          reason: 'stream -> local crossfade did not start',
        );
        expect(player.isEndOfTrackCrossfading, isTrue);

        await waitUntil(
          () => player.currentState.currentSong?.id == localTrack.id,
          timeout: const Duration(seconds: 2),
          reason: 'Crossfade did not advance to localTrack',
        );

        expect(player.currentState.currentSong?.id, localTrack.id);
        expect(player.currentState.shuffleMode, ShuffleMode.on);
        await waitForEnvelopeCloseTo(1.0);
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.05));
        expect(player.isEndOfTrackCrossfading, isFalse);
      },
    );

    test(
      'pause mid-crossfade resets envelope to 1.0 and clears active crossfade flag',
      () async {
        final localTrack = _makeLocalSong(2, durationMs: 10000);
        final streamTrack = _makeYtmSong('pause123456', durationMs: 10000);

        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 400),
            fadeInDuration: Duration(milliseconds: 200),
            steps: 10,
          ),
        );
        await player.setQueue([localTrack, streamTrack], startIndex: 0);
        await player.play();
        await waitUntil(
          () => player.currentState.isPlaying,
          reason: 'Playback did not start before pause mid-crossfade test',
        );

        player.triggerEndOfTrackCrossfadeCheckForTest(
          const Duration(milliseconds: 9700),
          const Duration(milliseconds: 10000),
        );
        await waitUntil(
          () =>
              player.isEndOfTrackCrossfading &&
              player.crossfadeEnvelopeForTest < 1.0,
          reason: 'Crossfade fade-out did not reduce envelope before pause',
        );
        expect(player.isEndOfTrackCrossfading, isTrue);
        expect(player.crossfadeEnvelopeForTest, lessThan(1.0));

        await player.pause();
        expect(player.isEndOfTrackCrossfading, isFalse);
        expect(player.crossfadeEnvelopeForTest, equals(1.0));
        expect(player.isCrossfadeTimerActiveForTest, isFalse);
      },
    );

    test(
      'incoming stream error and playback stream error reset crossfade envelope to 1.0',
      () async {
        final localTrack = _makeLocalSong(3, durationMs: 10000);
        final failingStream = _makeYtmSong('fail0000001', durationMs: 10000);

        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {quality = StreamQuality.high}) async {
          throw StateError('Network timeout resolving $videoId');
        };

        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 80),
            fadeInDuration: Duration(milliseconds: 80),
            steps: 4,
          ),
        );
        await player.setQueue([localTrack, failingStream], startIndex: 0);
        await player.play();
        await waitUntil(
          () => player.currentState.isPlaying,
          reason: 'Playback did not start before failingStream crossfade',
        );

        player.triggerEndOfTrackCrossfadeCheckForTest(
          const Duration(milliseconds: 9930),
          const Duration(milliseconds: 10000),
        );

        await waitUntil(
          () => player.currentState.lastError != null,
          timeout: const Duration(seconds: 2),
          reason: 'Incoming stream failure did not report lastError',
        );

        expect(player.currentState.lastError, isNotNull);
        expect(player.isEndOfTrackCrossfading, isFalse);
        expect(player.crossfadeEnvelopeForTest, equals(1.0));
        expect(player.isCrossfadeTimerActiveForTest, isFalse);

        // Also verify mid-crossfade playback stream error resets envelope cleanly.
        YouTubeBackend.instance.streamResolverOverride =
            (videoId, {quality = StreamQuality.high}) async =>
                ResolvedAudioStream(
                  url: 'https://example.com/audio/$videoId.m4a',
                  format: 'M4A',
                  bitrateKbps: 256,
                );
        await player.setQueue([localTrack, _makeLocalSong(4, durationMs: 10000)],
            startIndex: 0);
        await player.play();
        await waitUntil(
          () => player.currentState.isPlaying,
          reason: 'Playback did not start before simulated stream error',
        );

        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 400),
            fadeInDuration: Duration(milliseconds: 200),
            steps: 10,
          ),
        );
        player.triggerEndOfTrackCrossfadeCheckForTest(
          const Duration(milliseconds: 9700),
          const Duration(milliseconds: 10000),
        );
        await waitUntil(
          () => player.isEndOfTrackCrossfading,
          reason: 'Crossfade did not activate before simulated stream error',
        );
        expect(player.isEndOfTrackCrossfading, isTrue);

        player.simulatePlaybackStreamErrorForTest('Decoder error');
        expect(player.isEndOfTrackCrossfading, isFalse);
        expect(player.crossfadeEnvelopeForTest, equals(1.0));
        expect(player.isCrossfadeTimerActiveForTest, isFalse);
      },
    );
  });
}
