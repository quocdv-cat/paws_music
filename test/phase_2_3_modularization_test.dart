import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/services/audio/audio_playback_helpers.dart';
import 'package:paws_music/core/services/audio/audio_player_models.dart';
import 'package:paws_music/core/services/audio/replay_gain_parser.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/screens/player/widgets/player_immersive_controls.dart';
import 'package:paws_music/screens/settings/widgets/settings_bento_widgets.dart';
import 'package:paws_music/screens/settings/widgets/settings_diagnostics_tiles.dart';

Song _makeSong(String id, {String? filePath}) {
  return Song(
    id: id,
    title: 'Track $id',
    artist: 'Artist $id',
    album: 'Album $id',
    albumArtist: 'Artist $id',
    genre: 'Indie',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: 180000,
    filePath: filePath ?? '/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'mp3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4096000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  group('AudioPlayerModels (extracted from AudioPlayerService)', () {
    test('ABLoopState tracks start, active window, copyWith & equality', () {
      const empty = ABLoopState();
      expect(empty.hasStart, isFalse);
      expect(empty.isActive, isFalse);

      final withStart = empty.copyWith(start: const Duration(seconds: 10));
      expect(withStart.hasStart, isTrue);
      expect(withStart.isActive, isFalse);

      final invalidEnd = withStart.copyWith(end: const Duration(seconds: 5));
      expect(invalidEnd.isActive, isFalse);

      final active = withStart.copyWith(end: const Duration(seconds: 30));
      expect(active.isActive, isTrue);
      expect(
        active,
        equals(
          const ABLoopState(
            start: Duration(seconds: 10),
            end: Duration(seconds: 30),
          ),
        ),
      );
      expect(active.copyWith(clearEnd: true).end, isNull);
    });

    test('AudioCrossfadeConfig clamps seconds, durations and steps', () {
      final disabled = AudioCrossfadeConfig.fromSeconds(0);
      expect(disabled.enabled, isFalse);
      expect(disabled.totalDuration, Duration.zero);

      final sixSec = AudioCrossfadeConfig.fromSeconds(6);
      expect(sixSec.enabled, isTrue);
      expect(sixSec.fadeOutDuration, const Duration(milliseconds: 3000));
      expect(sixSec.fadeInDuration, const Duration(milliseconds: 3000));
      expect(sixSec.totalDuration, const Duration(milliseconds: 6000));
      expect(sixSec.steps, 18);

      final clamped = AudioCrossfadeConfig.fromSeconds(99);
      expect(clamped.clampedFadeOut, const Duration(milliseconds: 6000));
      expect(clamped.clampedFadeIn, const Duration(milliseconds: 6000));
      expect(clamped.clampedSteps, 24);

      const extreme = AudioCrossfadeConfig(
        enabled: true,
        fadeOutDuration: Duration(seconds: 20),
        fadeInDuration: Duration(seconds: 20),
        steps: 99,
      );
      expect(extreme.clampedFadeOut, const Duration(milliseconds: 6000));
      expect(extreme.clampedSteps, 30);
      expect(extreme.copyWith(enabled: false).totalDuration, Duration.zero);
    });

    test('PlayerStateModel copyWith supports clearing song and error', () {
      final song = _makeSong('s1');
      final state = PlayerStateModel(
        currentSong: song,
        isPlaying: true,
        lastError: 'Temporary error',
      );
      final cleared = state.copyWith(clearCurrentSong: true, clearError: true);
      expect(cleared.currentSong, isNull);
      expect(cleared.lastError, isNull);
      expect(cleared.isPlaying, isTrue);
    });
  });

  group('AudioPlaybackHelpers (pure audio math, windowing & serialization)', () {
    test('sanitizeError redacts stream signatures, tokens and cookies', () {
      final sanitized = AudioPlaybackHelpers.sanitizeError(
        Exception(
          'HTTP 403 https://rr1.googlevideo.com/videoplayback?id=abc&sig=SECRET1&lsig=SECRET2&token=TOK99&ip=1.2.3.4&expire=1700000000',
        ),
      );
      expect(sanitized, contains('sig=[REDACTED]'));
      expect(sanitized, contains('lsig=[REDACTED]'));
      expect(sanitized, contains('token=[REDACTED]'));
      expect(sanitized, contains('ip=[REDACTED]'));
      expect(sanitized, contains('expire=[REDACTED]'));
      expect(sanitized, isNot(contains('SECRET1')));
      expect(sanitized, isNot(contains('TOK99')));
    });

    test('headroomDbToLinear converts negative dB and clamps floor at 0.1', () {
      expect(AudioPlaybackHelpers.headroomDbToLinear(0.0), 1.0);
      expect(AudioPlaybackHelpers.headroomDbToLinear(3.0), 1.0);
      expect(AudioPlaybackHelpers.headroomDbToLinear(double.nan), 1.0);
      expect(AudioPlaybackHelpers.headroomDbToLinear(double.infinity), 1.0);
      expect(
        AudioPlaybackHelpers.headroomDbToLinear(-6.0),
        closeTo(0.501187, 0.001),
      );
      expect(AudioPlaybackHelpers.headroomDbToLinear(-40.0), 0.1);
    });

    test('computeEffectivePlayerVolume & computeLoudnessEnhancerGain combine envelopes', () {
      final volOff = AudioPlaybackHelpers.computeEffectivePlayerVolume(
        baseVolume: 0.8,
        replayGainMode: ReplayGainMode.off,
        replayGainMultiplier: 2.0,
        dspHeadroomLinear: 0.5,
        crossfadeEnvelope: 1.0,
        sleepFadeEnvelope: 0.5,
        duckEnvelope: 1.0,
      );
      expect(volOff, closeTo(0.2, 1e-6));

      final gainOff = AudioPlaybackHelpers.computeLoudnessEnhancerGain(
        baseVolume: 1.0,
        replayGainMode: ReplayGainMode.off,
        replayGainMultiplier: 2.0,
        dspHeadroomLinear: 1.0,
        crossfadeEnvelope: 1.0,
        sleepFadeEnvelope: 1.0,
        duckEnvelope: 1.0,
      );
      expect(gainOff.shouldBoost, isFalse);
      expect(gainOff.targetGainDb, 0.0);

      final gainBoost = AudioPlaybackHelpers.computeLoudnessEnhancerGain(
        baseVolume: 1.0,
        replayGainMode: ReplayGainMode.track,
        replayGainMultiplier: 1.5,
        dspHeadroomLinear: 1.0,
        crossfadeEnvelope: 0.5,
        sleepFadeEnvelope: 1.0,
        duckEnvelope: 1.0,
      );
      expect(gainBoost.shouldBoost, isTrue);
      // 20 * log10(1.5) ~= 3.5218 dB (< maxGainDb 6.0), scaled by 0.5 ~= 1.7609 dB
      expect(gainBoost.targetGainDb, closeTo(1.7609, 0.01));

      final clampedScaledBoost = AudioPlaybackHelpers.computeLoudnessEnhancerGain(
        baseVolume: 1.0,
        replayGainMode: ReplayGainMode.track,
        replayGainMultiplier: 2.0,
        dspHeadroomLinear: 1.0,
        crossfadeEnvelope: 0.5,
        sleepFadeEnvelope: 1.0,
        duckEnvelope: 1.0,
      );
      expect(clampedScaledBoost.shouldBoost, isTrue);
      // 20 * log10(2.0) ~= 6.0206 dB -> clamped to maxGainDb (6.0), then * 0.5 = 3.0 dB
      expect(clampedScaledBoost.targetGainDb, closeTo(3.0, 0.01));

      final cappedBoost = AudioPlaybackHelpers.computeLoudnessEnhancerGain(
        baseVolume: 1.0,
        replayGainMode: ReplayGainMode.track,
        replayGainMultiplier: 100.0,
        dspHeadroomLinear: 1.0,
        crossfadeEnvelope: 1.0,
        sleepFadeEnvelope: 1.0,
        duckEnvelope: 1.0,
      );
      expect(cappedBoost.targetGainDb, ReplayGainParser.maxGainDb);
    });

    test('resolveNeighborIndices handles linear, repeat-all & shuffle orders', () {
      expect(
        AudioPlaybackHelpers.resolveNeighborIndices(
          queueLength: 1,
          activeIndex: 0,
          repeatMode: RepeatMode.all,
          shuffleMode: ShuffleMode.off,
          shuffledIndices: const [],
        ),
        (prevIndex: null, nextIndex: null),
      );

      expect(
        AudioPlaybackHelpers.resolveNeighborIndices(
          queueLength: 3,
          activeIndex: 0,
          repeatMode: RepeatMode.off,
          shuffleMode: ShuffleMode.off,
          shuffledIndices: const [],
        ),
        (prevIndex: null, nextIndex: 1),
      );

      expect(
        AudioPlaybackHelpers.resolveNeighborIndices(
          queueLength: 3,
          activeIndex: 0,
          repeatMode: RepeatMode.all,
          shuffleMode: ShuffleMode.off,
          shuffledIndices: const [],
        ),
        (prevIndex: 2, nextIndex: 1),
      );

      expect(
        AudioPlaybackHelpers.resolveNeighborIndices(
          queueLength: 4,
          activeIndex: 2,
          repeatMode: RepeatMode.all,
          shuffleMode: ShuffleMode.on,
          shuffledIndices: const [2, 0, 3, 1],
        ),
        (prevIndex: 1, nextIndex: 0),
      );
    });

    test('computeGaplessWindowPlan builds contiguous window & falls back near streams', () {
      final localQueue = List.generate(25, (i) => _makeSong('l$i'));
      final fullPlan = AudioPlaybackHelpers.computeGaplessWindowPlan(
        queue: localQueue,
        index: 12,
        repeatMode: RepeatMode.off,
        shuffleMode: ShuffleMode.off,
        shuffledIndices: const [],
        gaplessPlayback: true,
        crossfadeEnabled: false,
        isGaplessEligible: (s) => !s.filePath.startsWith('ytm://'),
        maxWindowLength: 10,
      );
      expect(fullPlan.isContiguousLocal, isTrue);
      expect(fullPlan.windowQueueIndices.length, 10);
      expect(fullPlan.windowQueueIndices[fullPlan.activeSlot], 12);

      // Adjacent ineligible track falls back to 3-slot neighbor plan.
      final mixedQueue = [
        _makeSong('l0'),
        _makeSong('y1', filePath: 'ytm://abc'),
        _makeSong('l2'),
      ];
      final fallbackPlan = AudioPlaybackHelpers.computeGaplessWindowPlan(
        queue: mixedQueue,
        index: 0,
        repeatMode: RepeatMode.off,
        shuffleMode: ShuffleMode.off,
        shuffledIndices: const [],
        gaplessPlayback: true,
        crossfadeEnabled: false,
        isGaplessEligible: (s) => !s.filePath.startsWith('ytm://'),
      );
      expect(fallbackPlan.isContiguousLocal, isFalse);
      expect(fallbackPlan.windowQueueIndices, [0, 1]);
      expect(fallbackPlan.activeSlot, 0);

      // Crossfade enabled also uses 3-slot plan.
      final crossfadePlan = AudioPlaybackHelpers.computeGaplessWindowPlan(
        queue: localQueue.take(4).toList(),
        index: 1,
        repeatMode: RepeatMode.off,
        shuffleMode: ShuffleMode.off,
        shuffledIndices: const [],
        gaplessPlayback: true,
        crossfadeEnabled: true,
        isGaplessEligible: (_) => true,
      );
      expect(crossfadePlan.isContiguousLocal, isFalse);
      expect(crossfadePlan.windowQueueIndices, [0, 1, 2]);
      expect(crossfadePlan.activeSlot, 1);
    });

    test('resolveLocalOrDirectUri preserves content/http URIs and wraps files', () {
      expect(
        AudioPlaybackHelpers.resolveLocalOrDirectUri(
          _makeSong('c1', filePath: 'content://media/external/audio/1'),
        ).scheme,
        'content',
      );
      expect(
        AudioPlaybackHelpers.resolveLocalOrDirectUri(
          _makeSong('h1', filePath: 'https://example.com/song.mp3'),
        ).scheme,
        'https',
      );
      expect(
        AudioPlaybackHelpers.resolveLocalOrDirectUri(
          _makeSong('f1', filePath: '/storage/emulated/0/song.mp3'),
        ).scheme,
        'file',
      );
    });

    test('encodeQueuePayload & decodeQueuePayload handle v2 deferred hydration and v1 lists', () async {
      final local1 = _makeSong('loc_1');
      final local2 = _makeSong('loc_2');
      final online = _makeSong('ytm_abc', filePath: 'ytm://abc');

      final encoded = AudioPlaybackHelpers.encodeQueuePayload(
        [local1, online, local2],
        requiresInlineEntry: (s) => s.filePath.startsWith('ytm://'),
      );
      final parsed = jsonDecode(encoded) as Map<String, dynamic>;
      expect(parsed['version'], 2);
      expect(parsed['songIds'], ['loc_1', 'ytm_abc', 'loc_2']);
      expect((parsed['inlineSongs'] as Map).keys, ['ytm_abc']);

      // Without hydrator, compact v2 with missing library IDs defers (returns null).
      final deferred = await AudioPlaybackHelpers.decodeQueuePayload(
        encoded,
        rawSavedIndex: 2,
      );
      expect(deferred, isNull);

      // With hydrator returning only loc_2 (loc_1 deleted), savedIndex remaps cleanly.
      final hydrated = await AudioPlaybackHelpers.decodeQueuePayload(
        encoded,
        rawSavedIndex: 2,
        hydrator: (ids) async {
          expect(ids, containsAll(['loc_1', 'loc_2']));
          return {'loc_2': local2};
        },
      );
      expect(hydrated, isNotNull);
      expect(hydrated!.songs.map((s) => s.id).toList(), ['ytm_abc', 'loc_2']);
      expect(hydrated.savedIndex, 1);

      // Legacy v1 inline list still decodes.
      final v1Json = jsonEncode([local1.toJson(), online.toJson()]);
      final v1Decoded = await AudioPlaybackHelpers.decodeQueuePayload(
        v1Json,
        rawSavedIndex: 1,
      );
      expect(v1Decoded, isNotNull);
      expect(v1Decoded!.songs.length, 2);
      expect(v1Decoded.savedIndex, 1);
    });
  });

  group('Extracted Settings & Player widgets', () {
    testWidgets('SettingsHeader, AccountBentoCard, SettingsBentoCard & UpdateBanner', (
      tester,
    ) async {
      var backTapped = false;
      var accountTapped = false;
      var cardTapped = false;
      var bannerLongPressed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                SettingsHeader(
                  title: 'Settings',
                  onBack: () => backTapped = true,
                ),
                AccountBentoCard(
                  title: 'Alex',
                  subtitle: 'alex@example.com',
                  avatarUrl: null,
                  initials: 'AX',
                  onTap: () => accountTapped = true,
                ),
                SettingsBentoCard(
                  item: SettingsBentoItem(
                    icon: Icons.graphic_eq_rounded,
                    title: 'Playback',
                    subtitle: 'Speed & audio',
                    onTap: () => cardTapped = true,
                  ),
                ),
                SettingsUpdateBannerCard(
                  item: SettingsBentoItem(
                    icon: Icons.system_update_rounded,
                    title: 'Updates',
                    subtitle: 'Up to date',
                    highlightBadge: true,
                    onTap: () {},
                    onLongPress: () => bannerLongPressed = true,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('AX'), findsOneWidget);
      expect(find.byKey(const ValueKey('settings_update_banner')), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.tap(find.text('Alex'));
      await tester.tap(find.text('Playback'));
      await tester.longPress(find.byKey(const ValueKey('settings_update_banner')));
      await tester.pump();

      expect(backTapped, isTrue);
      expect(accountTapped, isTrue);
      expect(cardTapped, isTrue);
      expect(bannerLongPressed, isTrue);
    });

    testWidgets('DiagnosticLogsTile counts lines & LogFileInspectorTile displays/clears logs', (
      tester,
    ) async {
      expect(DiagnosticLogsTile.countDiagnosticLines(''), 0);
      expect(
        DiagnosticLogsTile.countDiagnosticLines('[I] one\ncontinuation\n[W] two'),
        2,
      );

      var storedLogs = '[I] startup ok\n[W] minor warning';
      var cleared = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LogFileInspectorTile(
              tileKey: const ValueKey('test_log_tile'),
              icon: Icons.article_outlined,
              title: 'Test Logs',
              emptyText: 'No logs',
              clearedText: 'Logs cleared',
              shareSubject: 'Subject',
              strings: AppStrings.of(AppLanguage.en),
              readLogs: () async => storedLogs,
              getSizeBytes: () async => storedLogs.length,
              getLogFile: () async => File('unused.log'),
              clearLogs: () async {
                cleared = true;
                storedLogs = '';
              },
              countEntries: DiagnosticLogsTile.countDiagnosticLines,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('test_log_tile')), findsOneWidget);
      expect(find.textContaining('2'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('test_log_tile')));
      await tester.pumpAndSettle();
      expect(find.text(storedLogs), findsOneWidget);

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(cleared, isTrue);
      expect(find.text('No logs'), findsOneWidget);
    });

    testWidgets('Player immersive controls render with accessible hit targets & callbacks', (
      tester,
    ) async {
      var circleTapped = false;
      var accessoryTapped = false;
      var tabTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: Colors.black,
            body: Column(
              children: [
                ImmersiveFrostedSurface(
                  borderRadius: BorderRadius.circular(20),
                  padding: const EdgeInsets.all(8),
                  accentTint: Colors.teal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ImmersiveCircleButton(
                        icon: Icons.skip_next_rounded,
                        tooltip: 'Next',
                        onPressed: () => circleTapped = true,
                      ),
                      TransportAccessoryButton(
                        icon: Icons.shuffle_rounded,
                        tooltip: 'Shuffle',
                        isActive: true,
                        onPressed: () => accessoryTapped = true,
                      ),
                      BottomModeTab(
                        tooltip: 'Lyrics',
                        isActive: true,
                        onTap: () => tabTapped = true,
                        child: const Icon(Icons.lyrics_rounded, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final circleSize = tester.getSize(find.byType(ImmersiveCircleButton));
      expect(circleSize.width, greaterThanOrEqualTo(48.0));
      expect(circleSize.height, greaterThanOrEqualTo(48.0));

      await tester.tap(find.byTooltip('Next'));
      await tester.tap(find.byTooltip('Shuffle'));
      await tester.tap(find.byTooltip('Lyrics'));
      await tester.pump();

      expect(circleTapped, isTrue);
      expect(accessoryTapped, isTrue);
      expect(tabTapped, isTrue);
    });
  });
}
