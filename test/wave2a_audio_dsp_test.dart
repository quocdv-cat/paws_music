import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/audio/replay_gain_parser.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _localSong(int idx, {String? filePath, int durationMs = 180000}) {
  final path = filePath ?? '/storage/emulated/0/Music/wave2a_$idx.flac';
  return Song(
    id: 'w2a_$idx',
    title: 'Wave 2A Track $idx',
    artist: 'Artist $idx',
    album: 'Album $idx',
    albumArtist: 'Artist $idx',
    genre: 'Electronic',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: path,
    fileName: path.split(Platform.pathSeparator).last,
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 12000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock(respectInitialIndex: true);
  late AudioPlayerService player;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.example.paws_music/audio_effects'),
      (call) async {
        if (call.method == 'attachSession' || call.method == 'setEffects') {
          return {
            'bassBoostSupported': true,
            'virtualizerSupported': true,
            'reverbSupported': true,
            'isHardwareSupported': true,
          };
        }
        return true;
      },
    );
    player = AudioPlayerService.instance;
    await pumpEventQueue(times: 10);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.pendingLoadCompleter = null;
    justAudioMock.clearCalls();
    player.clearReplayGainCachesForTest();
    await player.setReplayGainMode(ReplayGainMode.off);
    await player.setVolume(1.0);
    await player.applyEqualizerState(const EqualizerState());
    await player.applyAdvancedSettings(
      crossfadeSeconds: 0,
      gaplessPlayback: true,
    );
    await player.setRepeatMode(RepeatMode.off);
    if (player.currentState.shuffleMode == ShuffleMode.on) {
      await player.toggleShuffle();
    }
    await player.clearQueue();
  });

  group('Wave 2A P1-1 & P2-1 — Crossfade Completion Race & Fade-In Timing', () {
    test(
      'P1-1: ProcessingState.completed mid-crossfade advances strictly 1 track without double-skip',
      () async {
        final songs = List.generate(4, (i) => _localSong(i, durationMs: 10000));
        await player.applyAdvancedSettings(
          crossfadeSeconds: 4,
          gaplessPlayback: false,
        );
        await player.setQueue(songs, startIndex: 0);
        await player.play();
        await waitUntil(
          () => player.currentState.isPlaying,
          reason: 'Playback did not start before crossfade check',
        );

        final playerId = justAudioMock.lastInitializedPlayerId!;
        // Trigger end-of-track crossfade near 9.0s of 10.0s track
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 3, // ready
          updatePositionMicros: const Duration(milliseconds: 9000).inMicroseconds,
          durationMicros: const Duration(milliseconds: 10000).inMicroseconds,
          currentIndex: 0,
        );
        await waitUntil(
          () => player.isEndOfTrackCrossfading,
          reason: 'End-of-track crossfade did not start',
        );
        expect(player.isEndOfTrackCrossfading, isTrue);

        // Track ends slightly early while fade-out is still running -> should
        // wake crossfade handoff once (to index 1) and NOT double-skip to 2.
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 4, // completed
          updatePositionMicros:
              const Duration(milliseconds: 10000).inMicroseconds,
          durationMicros: const Duration(milliseconds: 10000).inMicroseconds,
          currentIndex: 0,
        );
        await waitUntil(
          () =>
              player.currentState.currentIndex == 1 &&
              player.currentState.currentSong?.id == 'w2a_1' &&
              !player.isEndOfTrackCrossfading,
          reason: 'Early completion mid-crossfade did not advance cleanly to w2a_1',
        );

        expect(player.currentState.currentIndex, 1);
        expect(player.currentState.currentSong?.id, 'w2a_1');
        expect(player.isEndOfTrackCrossfading, isFalse);
      },
    );

    test(
      'P2-1: fadeInForTrackSwitch holds envelope at 0.0 while paused/loading and ramps only once playing starts',
      () async {
        final songs = List.generate(2, (i) => _localSong(i));
        player.setCrossfadeConfig(
          const AudioCrossfadeConfig(
            enabled: true,
            fadeOutDuration: Duration(milliseconds: 80),
            fadeInDuration: Duration(milliseconds: 80),
            steps: 4,
          ),
        );

        await player.setQueue(songs, startIndex: 0);
        // Paused load: must hold fade-in until playback actually starts.
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(player.hasPendingFadeInForTest, isTrue);
        expect(player.crossfadeEnvelopeForTest, equals(0.0));

        await player.play();
        expect(player.hasPendingFadeInForTest, isFalse);

        // Fade steps are driven by real periodic timers. Wait for the ramp's
        // observable completion instead of assuming all steps fit in 140ms;
        // the full test suite can delay timer delivery under parallel load.
        await waitUntil(
          () => player.crossfadeEnvelopeForTest >= 0.99,
          timeout: const Duration(seconds: 2),
          reason: 'Crossfade envelope did not ramp back to 1.0',
        );
        expect(player.crossfadeEnvelopeForTest, closeTo(1.0, 0.01));
      },
    );
  });

  group('Wave 2A P1-2, P2-2 & P2-3 — Gapless Window Sync & Queue Guards', () {
    test(
      'P1-2 & P2-2: mutating queue/shuffle syncs ExoPlayer gapless window around active item & enables LoopMode.all when full queue fits',
      () async {
        final songs = List.generate(3, (i) => _localSong(i));
        await player.applyAdvancedSettings(
          crossfadeSeconds: 0,
          gaplessPlayback: true,
        );
        await player.setQueue(songs, startIndex: 0);
        expect(player.windowQueueIndicesForTest, [0, 1, 2]);
        expect(player.activeWindowSlotForTest, 0);

        await player.setRepeatMode(RepeatMode.all);
        final loopCalls = justAudioMock.callsFor('setLoopMode');
        expect(loopCalls, isNotEmpty);
        // LoopMode.all maps to index 2 in just_audio protocol
        expect(loopCalls.last.args['loopMode'], 2);

        justAudioMock.clearCalls();
        final inserted = _localSong(99);
        await player.addNext(inserted);

        expect(
          justAudioMock.callsFor('concatenatingRemoveRange').length +
              justAudioMock.callsFor('concatenatingInsertAll').length,
          greaterThan(0),
        );
        expect(player.windowQueueIndicesForTest, [0, 1, 2, 3]);
        expect(player.currentState.queue[1].id, 'w2a_99');

        justAudioMock.clearCalls();
        await player.reorderQueue(3, 1);
        expect(player.windowQueueIndicesForTest, [0, 1, 2, 3]);
        expect(player.currentState.queue[1].id, 'w2a_2');

        justAudioMock.clearCalls();
        await player.removeFromQueueAt(2);
        expect(player.windowQueueIndicesForTest, [0, 1, 2]);

        justAudioMock.clearCalls();
        await player.toggleShuffle();
        expect(player.windowQueueIndicesForTest.length, 3);
        expect(player.windowQueueIndicesForTest.first, 0);
      },
    );

    test(
      'P2-3: concurrent playIndex supersedes stalled removeFromQueueAt(currentIdx) cleanly via _queueCallSeq',
      () async {
        final songs = List.generate(4, (i) => _localSong(i));
        await player.setQueue(songs, startIndex: 0);
        await player.play();

        final blocker = Completer<void>();
        justAudioMock.pendingLoadCompleter = blocker;

        final removeFuture = player.removeFromQueueAt(0);
        await pumpEventQueue(times: 10);

        // User concurrently selects track index 2 (formerly index 3) before
        // removeFromQueueAt completes _loadIndex(0) + play().
        final playFuture = player.playIndex(2);
        await pumpEventQueue(times: 10);

        justAudioMock.pendingLoadCompleter = null;
        blocker.complete();
        await Future.wait([removeFuture, playFuture]);

        expect(player.currentState.currentIndex, 2);
        expect(player.currentState.currentSong?.id, 'w2a_3');
      },
    );
  });

  group('Wave 2A P1-4, P1-5 & P2-6 — DSP Headroom, Smooth Fade & Gapless ReplayGain', () {
    test(
      'P1-4: EqualizerState computes deterministic negative headroom when boosted and preserves 0 dB when disabled/flat/cut',
      () async {
        expect(const EqualizerState().computeAutoHeadroomDb(), 0.0);
        expect(
          const EqualizerState(
            enabled: false,
            bands: [10.0, 10.0, 10.0, 10.0, 10.0],
            bassBoost: 1.0,
          ).computeAutoHeadroomDb(),
          0.0,
        );
        expect(
          const EqualizerState(
            enabled: true,
            bands: [-6.0, -3.0, 0.0, -2.0, -4.0],
            bassBoost: 0.0,
          ).computeAutoHeadroomDb(),
          0.0,
        );

        final boosted = const EqualizerState(
          enabled: true,
          bands: [10.0, 4.0, 0.0, 2.0, 5.0],
          bassBoost: 1.0, // equivalent 6 dB
        );
        expect(boosted.computeAutoHeadroomDb(), equals(-12.0));

        await player.applyEqualizerState(boosted);
        expect(player.activeDspHeadroomDbForTest, equals(-12.0));
        expect(player.currentAppliedVolumeForTest, lessThan(0.30));

        await player.applyEqualizerState(const EqualizerState());
        expect(player.activeDspHeadroomDbForTest, equals(0.0));
        expect(player.currentAppliedVolumeForTest, closeTo(1.0, 0.001));
      },
    );

    test(
      'P1-5: AndroidLoudnessEnhancer target gain ramps smoothly without step discontinuity at 0.05 during sleep/fade',
      () async {
        final song = _localSong(0);
        player.setReplayGainCacheForTest(
          song.filePath,
          const ReplayGainData(trackGainDb: 6.0, trackPeak: 0.4),
        );
        await player.setReplayGainMode(ReplayGainMode.track);
        await player.setQueue([song], startIndex: 0);

        expect(player.lastLoudnessEnhancerDbForTest, closeTo(6.0, 0.05));

        final samples = <double>[player.lastLoudnessEnhancerDbForTest];
        await player.play();
        final fadeFuture = player.fadeOutAndPause(
          duration: const Duration(milliseconds: 300),
        );
        for (var i = 0; i < 20 && player.isSleepFading; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          if (player.isSleepFading) {
            samples.add(player.lastLoudnessEnhancerDbForTest);
          }
        }
        await fadeFuture;

        // Intermediate values strictly smoothly bridged between 6 dB and 0 dB
        final nonExtreme = samples.where((v) => v > 0.3 && v < 5.7).toList();
        expect(nonExtreme, isNotEmpty);
        // No step jump larger than 1.5 dB between successive 20ms samples
        for (var i = 1; i < samples.length; i++) {
          expect(samples[i] - samples[i - 1], lessThanOrEqualTo(0.25));
        }
      },
    );

    test(
      'P2-6: cached ReplayGain applies synchronously upon gapless currentIndexStream transition',
      () async {
        final songs = [_localSong(0), _localSong(1)];
        player.setReplayGainCacheForTest(
          songs[0].filePath,
          const ReplayGainData(trackGainDb: -4.0, trackPeak: 0.9),
        );
        player.setReplayGainCacheForTest(
          songs[1].filePath,
          const ReplayGainData(trackGainDb: 3.0, trackPeak: 0.5),
        );
        await player.setReplayGainMode(ReplayGainMode.track);
        await player.applyAdvancedSettings(
          gaplessPlayback: true,
          crossfadeSeconds: 0,
        );
        await player.setQueue(songs, startIndex: 0);
        expect(player.currentReplayGainDb, closeTo(-4.0, 0.01));

        final playerId = justAudioMock.lastInitializedPlayerId!;
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 3,
          currentIndex: 1,
        );
        await waitUntil(
          () => player.currentState.currentIndex == 1,
          reason: 'Gapless currentIndex change did not propagate',
        );

        expect(player.currentState.currentIndex, 1);
        // Applied immediately from cache without async file read delay
        expect(player.currentReplayGainDb, closeTo(3.0, 0.01));
      },
    );
  });

  group('Wave 2A P1-3 — Supported Formats Alignment', () {
    test(
        'supportedFormats exposes only ExoPlayer-backed formats and rejects aiff/alac',
        () {
      expect(
        MusicLibraryService.supportedFormats,
        equals({'mp3', 'aac', 'm4a', 'ogg', 'opus', 'flac', 'wav'}),
      );
      expect(MusicLibraryService.supportedFormats.contains('aiff'), isFalse);
      expect(MusicLibraryService.supportedFormats.contains('alac'), isFalse);
    });
  });
}
