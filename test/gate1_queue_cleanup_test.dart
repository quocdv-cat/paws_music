import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart'
    show AndroidEqualizer, AndroidEqualizerBand, AndroidEqualizerParameters;
import 'package:path/path.dart' as p;
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/audio/notification_artwork_resolver.dart';
import 'package:paws_music/core/services/audio/paws_audio_handler.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/just_audio_test_mock.dart';

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? filePath,
  int durationMs = 185000,
}) {
  final path = filePath ?? '/storage/emulated/0/Music/$id.mp3';
  return Song(
    id: id,
    title: title ?? 'Track $id',
    artist: artist ?? 'Artist $id',
    album: 'Album $id',
    albumArtist: artist ?? 'Artist $id',
    genre: 'Indie',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: durationMs,
    filePath: path,
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4200000,
    artworkPath: null,
    dateAdded: DateTime(2026, 6, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _FakeAndroidEqualizerBand implements AndroidEqualizerBand {
  _FakeAndroidEqualizerBand({
    required this.index,
    required this.centerFrequency,
  });

  @override
  final int index;

  @override
  final double centerFrequency;

  double appliedGain = 0.0;
  int setGainCalls = 0;

  @override
  Future<void> setGain(double gain) async {
    setGainCalls++;
    appliedGain = gain;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAndroidEqualizer extends AndroidEqualizer {
  bool attached = false;
  int setEnabledCalls = 0;
  int parametersGetterCalls = 0;
  bool? lastEnabled;
  final List<_FakeAndroidEqualizerBand> fakeBands = List.generate(
    5,
    (i) => _FakeAndroidEqualizerBand(
      index: i,
      centerFrequency: const [60.0, 230.0, 910.0, 3600.0, 14000.0][i],
    ),
  );

  @override
  Future<void> setEnabled(bool enabled) async {
    setEnabledCalls++;
    lastEnabled = enabled;
  }

  @override
  Future<AndroidEqualizerParameters> get parameters {
    parametersGetterCalls++;
    if (!attached) {
      // Mirror real Android just_audio behavior prior to audio session
      // attachment: AndroidEqualizer.parameters never completes until ready.
      return Completer<AndroidEqualizerParameters>().future;
    }
    return Future<AndroidEqualizerParameters>.value(
      AndroidEqualizerParameters(
        minDecibels: -10.0,
        maxDecibels: 10.0,
        bands: fakeBands,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = JustAudioTestMock(respectInitialIndex: true);

  setUpAll(() {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.example.paws_music/audio_effects'),
      (call) async => {'isHardwareSupported': true},
    );
  });

  group('G1-QUEUE: Cold-launch queue restoration & MediaSession sync', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late AudioPlayerService player;
    late PawsAudioHandler handler;
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('paws_g1_queue_');
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      player = AudioPlayerService.instance;
      player.queueSongHydrator = null;
      await player.ensureInitialized();
      await player.applyPlaybackSettings(
        resumePlayback: true,
        autoPlay: false,
        rememberQueue: true,
        defaultShuffle: false,
        defaultRepeat: 'off',
        enableNotification: true,
      );
      await player.clearQueue();
      justAudioMock.clearCalls();

      final fallbackFile = File(p.join(tempDir.path, 'fallback.png'));
      final resolver = NotificationArtworkResolver(
        fallbackFileProvider: () async => fallbackFile,
        assetBytesLoader: () async => Uint8List.fromList([137, 80, 78, 71]),
      );
      handler = PawsAudioHandler(
        playerService: player,
        artworkResolver: resolver,
      );
    });

    tearDown(() async {
      await handler.dispose();
      player.queueSongHydrator = null;
      await player.clearQueue();
      await db.close();
      if (await tempDir.exists()) {
        for (var attempt = 0; attempt < 5; attempt++) {
          try {
            await tempDir.delete(recursive: true);
            break;
          } on FileSystemException {
            if (attempt == 4) break;
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
        }
      }
    });

    test(
      'cold launch defers compact v2 hydration until hydrator is wired, preserves prefs during startup settings sync, restores queue/position, syncs MediaSession, and resumes',
      () async {
        final songs = [
          _makeSong('cold_0', title: 'Opening Track'),
          _makeSong('cold_1', title: 'Middle Track'),
          _makeSong('cold_2', title: 'Closing Track'),
        ];
        await songRepo.upsertSongs(songs);

        // Simulate saved state before `am force-stop` while actively playing:
        // compact v2 JSON (songIds only) + player_saved_was_playing = true.
        final savedPayload = jsonEncode(<String, dynamic>{
          'version': 2,
          'songIds': ['cold_0', 'cold_1', 'cold_2'],
        });
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedPayload,
          'player_saved_index': 1,
          'player_saved_position_ms': 25500,
          'player_saved_was_playing': true,
        });
        final prefs = await SharedPreferences.getInstance();

        // Step 1: Simulate early AudioPlayerService._init() during main() before
        // App._runStartupTasks() sets queueSongHydrator.
        player.queueSongHydrator = null;
        player.resetStartupFlagsForTest();
        await player.restoreQueueStateForTest(prefs);
        expect(player.currentState.queue, isEmpty);
        expect(prefs.getString('player_saved_queue'), equals(savedPayload));

        // Step 2: App._runStartupTasks() wires queueSongHydrator and syncs settings
        // with markUserInteraction: false.
        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };
        await player.applyPlaybackSettings(
          resumePlayback: true,
          autoPlay: true,
          rememberQueue: true,
          defaultShuffle: false,
          defaultRepeat: 'off',
          enableNotification: true,
          markUserInteraction: false,
        );

        // Startup settings sync MUST NOT mark user interaction or wipe saved prefs.
        expect(player.hasUserInteraction, isFalse);
        expect(prefs.getString('player_saved_queue'), equals(savedPayload));

        // Step 3: App._runStartupTasks() calls restorePersistedQueueIfNeeded().
        final restored = await player.restorePersistedQueueIfNeeded();
        expect(restored, isTrue);
        expect(
          player.currentState.queue.map((s) => s.id).toList(),
          ['cold_0', 'cold_1', 'cold_2'],
        );
        expect(player.currentState.currentIndex, equals(1));
        expect(player.currentState.currentSong?.id, equals('cold_1'));
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(25500, 100),
        );

        // MediaSession handler must immediately expose restored metadata, queue, and position.
        final mediaItem = await handler.mediaItem.stream
            .firstWhere((item) => item?.id == 'cold_1')
            .timeout(const Duration(seconds: 1));
        expect(mediaItem?.title, equals('Middle Track'));
        expect(handler.queue.value.map((m) => m.id).toList(), [
          'cold_0',
          'cold_1',
          'cold_2',
        ]);
        final pausedState = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.processingState == AudioProcessingState.ready &&
                  (st.updatePosition.inMilliseconds - 25500).abs() < 200,
            )
            .timeout(const Duration(seconds: 1));
        expect(pausedState.playing, isFalse);
        expect(pausedState.queueIndex, equals(1));

        // Step 4: resumeOnStartup() starts playback cleanly because startup settings
        // sync did not clobber hasUserInteraction.
        justAudioMock.clearCalls();
        await player.resumeOnStartup();
        expect(justAudioMock.callsFor('play'), isNotEmpty);

        final playingState = await handler.playbackState.stream
            .firstWhere((st) => st.playing)
            .timeout(const Duration(seconds: 1));
        expect(playingState.processingState, equals(AudioProcessingState.ready));
      },
    );

    test(
      'cold launch with resumePlayback=false still restores queue and publishes MediaSession mediaItem, queue, and paused playbackState',
      () async {
        final songs = [
          _makeSong('nr_0', title: 'No-Resume First'),
          _makeSong('nr_1', title: 'No-Resume Second'),
        ];
        await songRepo.upsertSongs(songs);

        SharedPreferences.setMockInitialValues({
          'player_saved_queue': jsonEncode(<String, dynamic>{
            'version': 2,
            'songIds': ['nr_0', 'nr_1'],
          }),
          'player_saved_index': 1,
          'player_saved_position_ms': 19000,
        });

        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };
        player.resetStartupFlagsForTest();

        await player.applyPlaybackSettings(
          resumePlayback: false,
          autoPlay: true,
          rememberQueue: true,
          defaultShuffle: false,
          defaultRepeat: 'off',
          enableNotification: true,
          markUserInteraction: false,
        );

        final restored = await player.restorePersistedQueueIfNeeded();
        expect(restored, isTrue);
        expect(player.currentState.currentSong?.id, equals('nr_1'));
        expect(player.currentState.position, equals(Duration.zero));
        expect(player.currentState.isPlaying, isFalse);

        final mediaItem = await handler.mediaItem.stream
            .firstWhere((item) => item?.id == 'nr_1')
            .timeout(const Duration(seconds: 1));
        expect(mediaItem?.title, equals('No-Resume Second'));
        expect(handler.queue.value.map((m) => m.id).toList(), ['nr_0', 'nr_1']);

        final st = await handler.playbackState.stream
            .firstWhere((s) => s.processingState == AudioProcessingState.ready)
            .timeout(const Duration(seconds: 1));
        expect(st.playing, isFalse);
        expect(st.controls.map((c) => c.action), contains(MediaAction.play));

        // resumeOnStartup must remain a no-op when resumePlayback is false.
        justAudioMock.clearCalls();
        await player.resumeOnStartup();
        expect(justAudioMock.callsFor('play'), isEmpty);
      },
    );

    test(
      'pause() and seek() flush queue/position immediately and missing earlier DB track remaps saved index accurately',
      () async {
        final songs = [
          _makeSong('fl_0', title: 'Removed Later'),
          _makeSong('fl_1', title: 'Active Track'),
          _makeSong('fl_2', title: 'Next Track'),
        ];
        await songRepo.upsertSongs(songs);
        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };

        await player.setQueue(songs, startIndex: 1);
        await player.seek(const Duration(milliseconds: 18800));
        await player.pause();

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('player_saved_queue'), isNotNull);
        expect(prefs.getInt('player_saved_index'), equals(1));
        expect(prefs.getInt('player_saved_position_ms'), equals(18800));

        // Remove fl_0 from DB before cold restart -> saved index 1 must stay on fl_1.
        await songRepo.deleteSong('fl_0');
        final savedQueue = prefs.getString('player_saved_queue')!;
        await player.clearQueue();
        await prefs.setString('player_saved_queue', savedQueue);
        await prefs.setInt('player_saved_index', 1);
        await prefs.setInt('player_saved_position_ms', 750);
        player.resetStartupFlagsForTest();

        final restored = await player.restorePersistedQueueIfNeeded();
        expect(restored, isTrue);
        expect(player.currentState.queue.map((s) => s.id).toList(), [
          'fl_1',
          'fl_2',
        ]);
        expect(player.currentState.currentIndex, equals(0));
        expect(player.currentState.currentSong?.id, equals('fl_1'));
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(750, 50),
        );

        // Even a <1200ms restored paused position propagates to MediaSession.
        final state = await handler.playbackState.stream
            .firstWhere(
              (s) =>
                  s.processingState == AudioProcessingState.ready &&
                  (s.updatePosition.inMilliseconds - 750).abs() < 100,
            )
            .timeout(const Duration(seconds: 1));
        expect(state.playing, isFalse);
      },
    );

    test(
      'pre-stop PAUSED (wasPlaying=false and absent default) with resumePlayback=true restores queue, track, and exact position in PAUSED state without auto-playing',
      () async {
        final songs = [
          _makeSong('p_0', title: 'Paused First'),
          _makeSong('p_1', title: 'Paused Active'),
          _makeSong('p_2', title: 'Paused Next'),
        ];
        await songRepo.upsertSongs(songs);
        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };

        // 1. Live lifecycle: play() -> seek() -> pause() persists wasPlaying=false.
        await player.setQueue(songs, startIndex: 1);
        await player.play();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('player_saved_was_playing'), isTrue);

        await player.seek(const Duration(milliseconds: 6825));
        await player.pause();
        expect(prefs.getBool('player_saved_was_playing'), isFalse);
        expect(prefs.getInt('player_saved_position_ms'), closeTo(6825, 100));

        final savedQueue = prefs.getString('player_saved_queue')!;
        final savedIdx = prefs.getInt('player_saved_index')!;
        final savedPosMs = prefs.getInt('player_saved_position_ms')!;
        final savedWasPlaying = prefs.getBool('player_saved_was_playing')!;

        // Simulate `am force-stop` + cold launch with resumePlayback=true.
        await player.clearQueue();
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedQueue,
          'player_saved_index': savedIdx,
          'player_saved_position_ms': savedPosMs,
          'player_saved_was_playing': savedWasPlaying,
        });
        player.resetStartupFlagsForTest();
        await player.applyPlaybackSettings(
          resumePlayback: true,
          autoPlay: true,
          rememberQueue: true,
          defaultShuffle: false,
          defaultRepeat: 'off',
          enableNotification: true,
          markUserInteraction: false,
        );

        final restored = await player.restorePersistedQueueIfNeeded();
        expect(restored, isTrue);
        expect(player.restoredWasPlayingOnStartup, isFalse);
        expect(player.currentState.queue.map((s) => s.id).toList(), [
          'p_0',
          'p_1',
          'p_2',
        ]);
        expect(player.currentState.currentIndex, equals(1));
        expect(player.currentState.currentSong?.id, equals('p_1'));
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(6825, 100),
        );
        expect(player.currentState.isPlaying, isFalse);

        justAudioMock.clearCalls();
        await player.resumeOnStartup();
        expect(justAudioMock.callsFor('play'), isEmpty);
        expect(player.currentState.isPlaying, isFalse);
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(6825, 100),
        );

        final pausedMediaState = await handler.playbackState.stream
            .firstWhere(
              (st) =>
                  st.processingState == AudioProcessingState.ready &&
                  (st.updatePosition.inMilliseconds - 6825).abs() < 150,
            )
            .timeout(const Duration(seconds: 1));
        expect(pausedMediaState.playing, isFalse);

        // 2. Absent player_saved_was_playing key must default to false (no auto-play).
        await player.clearQueue();
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedQueue,
          'player_saved_index': savedIdx,
          'player_saved_position_ms': 14200,
        });
        player.resetStartupFlagsForTest();
        expect(await player.restorePersistedQueueIfNeeded(), isTrue);
        expect(player.restoredWasPlayingOnStartup, isFalse);

        justAudioMock.clearCalls();
        await player.resumeOnStartup();
        expect(justAudioMock.callsFor('play'), isEmpty);
        expect(player.currentState.isPlaying, isFalse);
        expect(
          player.currentState.position.inMilliseconds,
          closeTo(14200, 100),
        );

        // 3. stop() also persists player_saved_was_playing = false.
        await player.play();
        final prefsAfterPlay = await SharedPreferences.getInstance();
        expect(prefsAfterPlay.getBool('player_saved_was_playing'), isTrue);
        await player.stop();
        expect(prefsAfterPlay.getBool('player_saved_was_playing'), isFalse);
      },
    );

    test(
      'pre-stop PLAYING (wasPlaying=true) resumes only when resumePlayback=true and stays PAUSED when resumePlayback=false',
      () async {
        final songs = [
          _makeSong('rp_0', title: 'Resume Track A'),
          _makeSong('rp_1', title: 'Resume Track B'),
        ];
        await songRepo.upsertSongs(songs);
        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };

        // Case A: wasPlaying=true + resumePlayback=true -> auto-resumes playback.
        await player.setQueue(songs, startIndex: 0);
        await player.seek(const Duration(milliseconds: 9500));
        await player.play();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool('player_saved_was_playing'), isTrue);
        final savedQueue = prefs.getString('player_saved_queue')!;

        await player.clearQueue();
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedQueue,
          'player_saved_index': 0,
          'player_saved_position_ms': 9500,
          'player_saved_was_playing': true,
        });
        player.resetStartupFlagsForTest();
        await player.applyPlaybackSettings(
          resumePlayback: true,
          autoPlay: true,
          rememberQueue: true,
          defaultShuffle: false,
          defaultRepeat: 'off',
          enableNotification: true,
          markUserInteraction: false,
        );

        expect(await player.restorePersistedQueueIfNeeded(), isTrue);
        expect(player.restoredWasPlayingOnStartup, isTrue);
        justAudioMock.clearCalls();
        await player.resumeOnStartup();
        expect(justAudioMock.callsFor('play'), isNotEmpty);

        final playingState = await handler.playbackState.stream
            .firstWhere((st) => st.playing)
            .timeout(const Duration(seconds: 1));
        expect(playingState.playing, isTrue);
        expect(player.currentState.isPlaying, isTrue);

        // Case B: wasPlaying=true + resumePlayback=false -> stays PAUSED.
        await player.clearQueue();
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedQueue,
          'player_saved_index': 0,
          'player_saved_position_ms': 9500,
          'player_saved_was_playing': true,
        });
        player.resetStartupFlagsForTest();
        await player.applyPlaybackSettings(
          resumePlayback: false,
          autoPlay: true,
          rememberQueue: true,
          defaultShuffle: false,
          defaultRepeat: 'off',
          enableNotification: true,
          markUserInteraction: false,
        );

        expect(await player.restorePersistedQueueIfNeeded(), isTrue);
        expect(player.restoredWasPlayingOnStartup, isTrue);
        justAudioMock.clearCalls();
        await player.resumeOnStartup();
        expect(justAudioMock.callsFor('play'), isEmpty);
        expect(player.currentState.isPlaying, isFalse);
      },
    );

    test(
      'startup hydration completes quickly without hanging on unattached AndroidEqualizer and applies deferred EQ once audio session is ready',
      () async {
        final songs = [
          _makeSong('eq_0', title: 'EQ Startup Track'),
          _makeSong('eq_1', title: 'EQ Next Track'),
        ];
        await songRepo.upsertSongs(songs);
        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };

        final fakeEq = _FakeAndroidEqualizer();
        final playerId = justAudioMock.lastInitializedPlayerId!;
        addTearDown(() {
          justAudioMock.defaultAndroidAudioSessionId = 1;
          player.configureAndroidEqualizerForTest(
            equalizer: null,
            clearAttachedSession: true,
            resetPending: true,
          );
        });

        // Simulate unattached Android audio session prior to source activation.
        justAudioMock.defaultAndroidAudioSessionId = null;
        justAudioMock.emitPlaybackEvent(
          playerId,
          processingStateIndex: 0,
          androidAudioSessionId: null,
          useDefaultAudioSessionId: false,
        );
        await Future<void>.delayed(Duration.zero);

        player.configureAndroidEqualizerForTest(
          equalizer: fakeEq,
          clearAttachedSession: true,
          resetPending: true,
        );
        expect(player.isAndroidEqualizerReadyForTest, isFalse);

        const rockEq = EqualizerState(
          enabled: true,
          currentPreset: 'Rock',
          bands: [4.0, 2.0, -1.0, 3.0, 5.0],
        );

        // Applying EQ before audio session attachment must NOT hang on
        // AndroidEqualizer.parameters (2s timeout) and must defer cleanly.
        final eqWatch = Stopwatch()..start();
        await player.applyEqualizerState(rockEq);
        eqWatch.stop();

        expect(eqWatch.elapsedMilliseconds, lessThan(500));
        expect(fakeEq.setEnabledCalls, equals(0));
        expect(fakeEq.parametersGetterCalls, equals(0));
        expect(player.hasDeferredEqualizerApplyForTest, isTrue);
        expect(player.currentEffectsStatus.equalizerSupported, isTrue);

        // Cold-start queue hydration must also complete rapidly without hanging.
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': jsonEncode(<String, dynamic>{
            'version': 2,
            'songIds': ['eq_0', 'eq_1'],
          }),
          'player_saved_index': 0,
          'player_saved_position_ms': 4200,
          'player_saved_was_playing': false,
        });
        player.resetStartupFlagsForTest();

        final hydrateWatch = Stopwatch()..start();
        final restored = await player.restorePersistedQueueIfNeeded();
        hydrateWatch.stop();

        expect(restored, isTrue);
        expect(hydrateWatch.elapsedMilliseconds, lessThan(500));
        expect(player.currentState.currentSong?.id, equals('eq_0'));
        expect(player.currentState.isPlaying, isFalse);
        expect(fakeEq.parametersGetterCalls, equals(0));

        // Once Android audio session attaches, deferred EQ applies automatically.
        fakeEq.attached = true;
        justAudioMock.defaultAndroidAudioSessionId = 42;
        final activePlayerId = justAudioMock.lastInitializedPlayerId!;
        justAudioMock.emitPlaybackEvent(
          activePlayerId,
          processingStateIndex: 3,
          updatePositionMicros: const Duration(milliseconds: 4200).inMicroseconds,
          currentIndex: 0,
          androidAudioSessionId: 42,
          useDefaultAudioSessionId: false,
        );

        final deadline = DateTime.now().add(const Duration(seconds: 1));
        while (player.hasDeferredEqualizerApplyForTest &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        expect(player.isAndroidEqualizerReadyForTest, isTrue);
        expect(player.hasDeferredEqualizerApplyForTest, isFalse);
        expect(fakeEq.setEnabledCalls, greaterThanOrEqualTo(1));
        expect(fakeEq.lastEnabled, isTrue);
        expect(fakeEq.parametersGetterCalls, greaterThanOrEqualTo(1));
        expect(
          fakeEq.fakeBands.map((b) => b.appliedGain).toList(),
          equals([4.0, 2.0, -1.0, 3.0, 5.0]),
        );
        expect(player.currentEqualizerDeviceParams.hasProbedHardware, isTrue);
        expect(player.currentEffectsStatus.equalizerSupported, isTrue);
      },
    );

    test(
      'pending Android just_audio play() persists wasPlaying=true immediately and pause() resolving play() never overwrites wasPlaying back to true',
      () async {
        final songs = [
          _makeSong('pend_0', title: 'Pending Play Track'),
          _makeSong('pend_1', title: 'Pending Play Next'),
        ];
        await songRepo.upsertSongs(songs);
        player.queueSongHydrator = (ids) async {
          final loaded = await songRepo.getSongsByIds(ids);
          return {for (final s in loaded) s.id: s};
        };

        justAudioMock.holdPlayUntilPaused = true;
        addTearDown(() {
          justAudioMock.holdPlayUntilPaused = false;
        });

        await player.setQueue(songs, startIndex: 0);
        final prefs = await SharedPreferences.getInstance();

        // 1. Direct play(): future stays open like Android AudioPlayer.java,
        //    yet player_saved_was_playing is ALREADY true while playing.
        var playCompleted = false;
        final playFuture = player.play().then((_) => playCompleted = true);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        expect(playCompleted, isFalse);
        expect(player.currentState.isPlaying, isTrue);
        expect(prefs.getBool('player_saved_was_playing'), isTrue);

        // Pausing completes the pending play() future and MUST keep
        // player_saved_was_playing == false after playFuture unwinds.
        await player.pause();
        await playFuture.timeout(const Duration(seconds: 1));
        expect(playCompleted, isTrue);
        expect(player.currentState.isPlaying, isFalse);
        expect(prefs.getBool('player_saved_was_playing'), isFalse);

        // 2. resumeOnStartup() with pending play(): same invariant holds.
        final savedQueue = prefs.getString('player_saved_queue')!;
        await player.clearQueue();
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': savedQueue,
          'player_saved_index': 0,
          'player_saved_position_ms': 5000,
          'player_saved_was_playing': true,
        });
        player.resetStartupFlagsForTest();
        await player.applyPlaybackSettings(
          resumePlayback: true,
          autoPlay: true,
          rememberQueue: true,
          defaultShuffle: false,
          defaultRepeat: 'off',
          enableNotification: true,
          markUserInteraction: false,
        );
        expect(await player.restorePersistedQueueIfNeeded(), isTrue);

        var resumeCompleted = false;
        final resumeFuture =
            player.resumeOnStartup().then((_) => resumeCompleted = true);
        await Future<void>.delayed(const Duration(milliseconds: 25));

        final resumePrefs = await SharedPreferences.getInstance();
        expect(resumeCompleted, isFalse);
        expect(player.currentState.isPlaying, isTrue);
        expect(resumePrefs.getBool('player_saved_was_playing'), isTrue);

        await player.pause();
        await resumeFuture.timeout(const Duration(seconds: 1));
        expect(resumeCompleted, isTrue);
        expect(player.currentState.isPlaying, isFalse);
        expect(resumePrefs.getBool('player_saved_was_playing'), isFalse);
      },
    );
  });

  group('G1-CLEANUP: Safe scan-gated pruning & playlist/history protection', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late PlaylistRepository playlistRepo;
    late HistoryRepository historyRepo;
    late Directory tempDir;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      playlistRepo = PlaylistRepository(db);
      historyRepo = HistoryRepository(db);
      tempDir = await Directory.systemTemp.createTemp('paws_g1_cleanup_');
    });

    tearDown(() async {
      await db.close();
      if (await tempDir.exists()) {
        for (var attempt = 0; attempt < 5; attempt++) {
          try {
            await tempDir.delete(recursive: true);
            break;
          } on FileSystemException {
            if (attempt == 4) break;
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
        }
      }
    });

    test(
      'classifies ENOENT vs EACCES/EPERM/EIO accurately on POSIX and Windows',
      () {
        expect(
          SongRepository.classifyFileSystemExceptionForTest(
            '/music/gone.mp3',
            const FileSystemException('missing', '/music/gone.mp3', OSError('ENOENT', 2)),
            isWindows: false,
            isAndroid: false,
          ),
          equals(FilePresenceStatus.definitelyMissing),
        );
        expect(
          SongRepository.classifyFileSystemExceptionForTest(
            '/storage/emulated/0/Music/locked.mp3',
            const FileSystemException(
              'denied',
              '/storage/emulated/0/Music/locked.mp3',
              OSError('EACCES', 13),
            ),
            isWindows: false,
            isAndroid: true,
          ),
          equals(FilePresenceStatus.inaccessible),
        );
        expect(
          SongRepository.classifyFileSystemExceptionForTest(
            '/storage/emulated/0/Music/perm.mp3',
            const FileSystemException('perm', '', OSError('EPERM', 1)),
            isWindows: false,
            isAndroid: true,
          ),
          equals(FilePresenceStatus.inaccessible),
        );
        expect(
          SongRepository.classifyFileSystemExceptionForTest(
            '/storage/emulated/0/Music/io.mp3',
            const FileSystemException('io', '', OSError('EIO', 5)),
            isWindows: false,
            isAndroid: true,
          ),
          equals(FilePresenceStatus.error),
        );
        expect(
          SongRepository.classifyFileSystemExceptionForTest(
            r'C:\Music\denied.mp3',
            const FileSystemException('denied', '', OSError('ACCESS_DENIED', 5)),
            isWindows: true,
            isAndroid: false,
          ),
          equals(FilePresenceStatus.inaccessible),
        );
        expect(
          SongRepository.classifyFileSystemExceptionForTest(
            r'C:\Music\gone.mp3',
            const FileSystemException('missing', '', OSError('FILE_NOT_FOUND', 2)),
            isWindows: true,
            isAndroid: false,
          ),
          equals(FilePresenceStatus.definitelyMissing),
        );
      },
    );

    test(
      'interrupted, cancelled, or errored scans never prune any database rows',
      () async {
        final missingPath = p.join(tempDir.path, 'deleted.mp3');
        await songRepo.upsertSongs([
          _makeSong('missing_1', filePath: missingPath),
        ]);

        // 1. Cancelled before completion in MusicLibraryService
        final cancelledService = MusicLibraryService(
          songRepo,
          checkPermission: () async => true,
          isAndroidOverride: true,
          nativeScanner: () async => [
            {
              'id': 1,
              'contentUri': 'content://media/external/audio/media/1',
              'data': p.join(tempDir.path, 'other.mp3'),
              'displayName': 'other.mp3',
              'title': 'Other',
              'artist': 'Artist',
              'album': 'Album',
              'duration': 180000,
              'size': 1000,
              'mimeType': 'audio/mpeg',
            },
          ],
        );

        var cancelNow = false;
        final cancelledReport = await cancelledService.scanDeviceWithReport(
          pruneMissing: true,
          isCancelled: () {
            final current = cancelNow;
            cancelNow = true;
            return current;
          },
        );
        expect(cancelledReport.scanCompleted, isFalse);
        expect(cancelledReport.cleanupReport, isNull);
        expect((await songRepo.getAllSongs()).map((s) => s.id), ['missing_1']);

        // 2. Errored scan propagates failure and never prunes
        final erroredService = MusicLibraryService(
          songRepo,
          checkPermission: () async => true,
          isAndroidOverride: true,
          nativeScanner: () async => throw PlatformException(code: 'SCAN_ERROR'),
          fallbackScanner: () async => throw StateError('MediaStore crashed'),
        );
        await expectLater(
          erroredService.scanDeviceWithReport(pruneMissing: true),
          throwsStateError,
        );
        expect((await songRepo.getAllSongs()).map((s) => s.id), ['missing_1']);

        // 3. Direct repository calls with scanCompleted: false abort safely
        final postScanAborted = await songRepo.pruneMissingSongsAfterScan(
          scanCompleted: false,
          scannedIds: const {},
          scannedPaths: const {},
          checkStoragePermission: () async => true,
        );
        expect(postScanAborted.abortedReason, equals('scan_incomplete'));
        expect(postScanAborted.prunedCount, equals(0));

        final directAborted = await songRepo.removeMissingSongsDetailed(
          scanCompleted: false,
          checkStoragePermission: () async => true,
        );
        expect(directAborted.abortedReason, equals('scan_incomplete'));
        expect(directAborted.prunedCount, equals(0));
        expect((await songRepo.getAllSongs()).map((s) => s.id), ['missing_1']);
      },
    );

    test(
      'revoked storage permission before or mid-scan prevents any pruning',
      () async {
        final existingFile = File(p.join(tempDir.path, 'alive.mp3'))
          ..writeAsBytesSync([1, 2, 3, 4]);
        final missingPath = p.join(tempDir.path, 'deleted.mp3');
        await songRepo.upsertSongs([
          _makeSong('alive_1', filePath: existingFile.path),
          _makeSong('missing_1', filePath: missingPath),
        ]);

        // Revoked on direct call
        final directReport = await songRepo.removeMissingSongsDetailed(
          checkStoragePermission: () async => false,
        );
        expect(directReport.abortedReason, equals('permission_denied'));
        expect(directReport.prunedCount, equals(0));

        // Granted at scan start, revoked before post-scan cleanup runs
        var permCalls = 0;
        final service = MusicLibraryService(
          songRepo,
          checkPermission: () async {
            permCalls++;
            return permCalls == 1;
          },
          isAndroidOverride: true,
          nativeScanner: () async => [
            {
              'id': 10,
              'contentUri': 'content://media/external/audio/media/10',
              'data': existingFile.path,
              'displayName': 'alive.mp3',
              'title': 'Alive',
              'artist': 'Artist',
              'album': 'Album',
              'duration': 180000,
              'size': 4,
              'mimeType': 'audio/mpeg',
            },
          ],
        );

        final scanReport = await service.scanDeviceWithReport(
          pruneMissing: true,
        );
        expect(scanReport.scanCompleted, isTrue);
        expect(
          scanReport.cleanupReport?.abortedReason,
          equals('permission_denied'),
        );
        expect(scanReport.cleanupReport?.prunedCount, equals(0));
        expect(
          (await songRepo.getAllSongs()).map((s) => s.id),
          containsAll(['alive_1', 'missing_1']),
        );
      },
    );

    test(
      'preserves EACCES/inaccessible, I/O error, and remote entries while pruning only confirmed missing files',
      () async {
        final presentPath = p.join(tempDir.path, 'present.mp3');
        final gonePath = p.join(tempDir.path, 'gone.mp3');
        final eaccesPath = p.join(tempDir.path, 'eacces.mp3');
        final ioErrPath = p.join(tempDir.path, 'ioerr.mp3');

        await songRepo.upsertSongs([
          _makeSong('s_present', filePath: presentPath),
          _makeSong('s_gone', filePath: gonePath),
          _makeSong('s_eacces', filePath: eaccesPath),
          _makeSong('s_ioerr', filePath: ioErrPath),
          _makeSong('s_ytm', filePath: 'ytm://abc123XYZ'),
          _makeSong('s_http', filePath: 'https://cdn.example.com/a.mp3'),
          _makeSong('s_content', filePath: 'content://media/external/audio/media/99'),
        ]);

        final report = await songRepo.pruneMissingSongsAfterScan(
          scanCompleted: true,
          scannedIds: const {'s_present'},
          scannedPaths: {presentPath},
          isAuthoritativeMediaStoreScan: false,
          checkStoragePermission: () async => true,
          fileStatusProber: (paths) async => {
            for (final path in paths)
              path: path == gonePath
                  ? FilePresenceStatus.definitelyMissing
                  : path == eaccesPath
                      ? FilePresenceStatus.inaccessible
                      : FilePresenceStatus.error,
          },
        );

        expect(report.wasAborted, isFalse);
        expect(report.prunedCount, equals(1));
        expect(report.skippedInaccessibleCount, equals(1));
        expect(report.skippedErrorCount, equals(1));

        final remainingIds =
            (await songRepo.getAllSongs()).map((s) => s.id).toSet();
        expect(
          remainingIds,
          equals({
            's_present',
            's_eacces',
            's_ioerr',
            's_ytm',
            's_http',
            's_content',
          }),
        );

        // Widespread EACCES (>= 50% of probed paths) aborts the entire cleanup pass.
        await songRepo.upsertSongs([_makeSong('s_gone2', filePath: gonePath)]);
        final abortedReport = await songRepo.removeMissingSongsDetailed(
          checkStoragePermission: () async => true,
          fileStatusProber: (paths) async => {
            for (final path in paths)
              path: path == gonePath
                  ? FilePresenceStatus.definitelyMissing
                  : FilePresenceStatus.inaccessible,
          },
        );
        expect(abortedReport.abortedReason, equals('storage_inaccessible'));
        expect(abortedReport.prunedCount, equals(0));
        expect(
          (await songRepo.getAllSongs()).map((s) => s.id),
          contains('s_gone2'),
        );
      },
    );

    test(
      'preserves playlist and listening-history references while pruning unreferenced deleted files',
      () async {
        final keptFile = File(p.join(tempDir.path, 'kept.mp3'))
          ..writeAsBytesSync([9, 8, 7, 6]);
        final missingInPlaylist = p.join(tempDir.path, 'missing_playlist.mp3');
        final missingInHistory = p.join(tempDir.path, 'missing_history.mp3');
        final missingInBoth = p.join(tempDir.path, 'missing_both.mp3');
        final missingUnreferenced = p.join(tempDir.path, 'missing_unref.mp3');

        await songRepo.upsertSongs([
          _makeSong('kept', filePath: keptFile.path),
          _makeSong('pl_only', filePath: missingInPlaylist),
          _makeSong('hist_only', filePath: missingInHistory),
          _makeSong('pl_and_hist', filePath: missingInBoth),
          _makeSong('unref_gone', filePath: missingUnreferenced),
        ]);

        final playlistId = await playlistRepo.createPlaylist(name: 'Favorites Mix');
        await playlistRepo.addSongToPlaylist(playlistId, 'pl_only');
        await playlistRepo.addSongToPlaylist(playlistId, 'pl_and_hist');
        await historyRepo.recordPlayedSong('hist_only');
        await historyRepo.recordPlayedSong('pl_and_hist');

        final service = MusicLibraryService(
          songRepo,
          checkPermission: () async => true,
          isAndroidOverride: true,
          nativeScanner: () async => [
            {
              'id': 77,
              'contentUri': 'content://media/external/audio/media/77',
              'data': keptFile.path,
              'displayName': 'kept.mp3',
              'title': 'Kept Song',
              'artist': 'Artist',
              'album': 'Album',
              'duration': 180000,
              'size': 4,
              'mimeType': 'audio/mpeg',
            },
          ],
        );

        final scanReport = await service.scanDeviceWithReport(
          pruneMissing: true,
        );
        expect(scanReport.scanCompleted, isTrue);
        expect(scanReport.cleanupReport?.wasAborted, isFalse);
        expect(scanReport.cleanupReport?.prunedCount, equals(1));
        expect(scanReport.cleanupReport?.skippedReferencedCount, equals(3));

        final remainingIds =
            (await songRepo.getAllSongs()).map((s) => s.id).toSet();
        expect(remainingIds, isNot(contains('unref_gone')));
        expect(
          remainingIds,
          containsAll(['pl_only', 'hist_only', 'pl_and_hist']),
        );

        // Verify playlist memberships and listening history survived intact!
        final loadedPlaylist = await playlistRepo.getPlaylistWithSongs(playlistId);
        expect(
          loadedPlaylist?.songs.map((s) => s.id).toSet(),
          equals({'pl_only', 'pl_and_hist'}),
        );
        final recentHistory = await historyRepo.getRecentlyPlayedSongs(limit: 10);
        expect(
          recentHistory.map((s) => s.id).toSet(),
          equals({'hist_only', 'pl_and_hist'}),
        );
      },
    );

    test(
      'authoritative native MediaStore scan prunes unreferenced absent content:// entries while preserving referenced content:// and remote URIs',
      () async {
        const keepUri = 'content://media/external/audio/media/101';
        const goneUri = 'content://media/external/audio/media/102';
        const playlistUri = 'content://media/external/audio/media/103';

        await songRepo.upsertSongs([
          _makeSong('c_keep', filePath: keepUri),
          _makeSong('c_gone', filePath: goneUri),
          _makeSong('c_pl', filePath: playlistUri),
          _makeSong('ytm_1', filePath: 'ytm://videoId123'),
          _makeSong('https_1', filePath: 'https://example.com/stream.mp3'),
        ]);
        final plId = await playlistRepo.createPlaylist(name: 'Scoped Mix');
        await playlistRepo.addSongToPlaylist(plId, 'c_pl');

        final report = await songRepo.pruneMissingSongsAfterScan(
          scanCompleted: true,
          scannedIds: const {'c_keep'},
          scannedPaths: const {keepUri},
          isAuthoritativeMediaStoreScan: true,
          checkStoragePermission: () async => true,
        );

        expect(report.wasAborted, isFalse);
        expect(report.prunedCount, equals(1));
        expect(report.skippedReferencedCount, equals(1));

        final remainingIds =
            (await songRepo.getAllSongs()).map((s) => s.id).toSet();
        expect(
          remainingIds,
          equals({'c_keep', 'c_pl', 'ytm_1', 'https_1'}),
        );
      },
    );
  });
}
