import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:paws_music/core/animation/app_motion.dart';
import 'package:paws_music/core/animation/smooth_playback_position.dart';
import 'package:paws_music/core/constants/app_constants.dart';
import 'package:paws_music/core/l10n/app_strings.dart';
import 'package:paws_music/core/routes/app_router.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/audio/sleep_timer_service.dart';
import 'package:paws_music/core/services/backup/backup_service.dart';
import 'package:paws_music/core/services/database/app_database.dart';
import 'package:paws_music/core/services/music/music_library_service.dart';
import 'package:paws_music/core/services/update/android_update_bridge.dart';
import 'package:paws_music/core/services/update/app_update_service.dart';
import 'package:paws_music/core/services/update/update_models.dart';
import 'package:paws_music/core/services/youtube/youtube_auth_service.dart';
import 'package:paws_music/core/services/youtube/youtube_backend.dart';
import 'package:paws_music/core/services/youtube/youtube_innertube_service.dart';
import 'package:paws_music/core/services/youtube/youtube_music_service.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/providers/database_provider.dart';
import 'package:paws_music/providers/lyrics_provider.dart';
import 'package:paws_music/providers/online_music_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/providers/settings_provider.dart';
import 'package:paws_music/providers/update_provider.dart';
import 'package:paws_music/repositories/album_repository.dart';
import 'package:paws_music/repositories/artist_repository.dart';
import 'package:paws_music/repositories/history_repository.dart';
import 'package:paws_music/repositories/lyrics_repository.dart';
import 'package:paws_music/repositories/playback_position_repository.dart';
import 'package:paws_music/repositories/playlist_repository.dart';
import 'package:paws_music/repositories/settings_repository.dart';
import 'package:paws_music/repositories/song_repository.dart';
import 'package:paws_music/screens/favorites/favorites_screen.dart';
import 'package:paws_music/screens/player/player_screen.dart';
import 'package:paws_music/screens/player/tabs/player_effects_tab.dart';
import 'package:paws_music/widgets/audio_visualizer_bars.dart';
import 'package:paws_music/widgets/glass_container.dart';
import 'package:paws_music/widgets/loading_skeletons.dart';
import 'package:paws_music/widgets/update_dialog.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ---------------------------------------------------------------------------
// Full MethodChannel + EventChannel Mock for just_audio & audio_session
// ---------------------------------------------------------------------------

class _JustAudioFullMock {
  final List<({String playerId, String method, dynamic args})> recordedCalls =
      [];
  final Map<String, MockStreamHandler> _eventHandlers = {};
  final Map<String, MockStreamHandler> _dataHandlers = {};
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};

  Completer<void>? pendingLoadCompleter;
  Duration defaultLoadDuration = const Duration(minutes: 3);

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          _registerPlayerChannels(playerId);
          return null;
        }
        return {};
      },
    );

    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.audio_session'),
      (call) async => null,
    );
  }

  void _registerPlayerChannels(String playerId) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(
      MethodChannel('com.ryanheise.just_audio.methods.$playerId'),
      (call) async {
        recordedCalls.add(
          (playerId: playerId, method: call.method, args: call.arguments),
        );

        switch (call.method) {
          case 'load':
            final completer = pendingLoadCompleter;
            if (completer != null) {
              await completer.future;
            }
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3, // ProcessingStateMessage.ready
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: 0,
            );
            return {'duration': defaultLoadDuration.inMicroseconds};

          case 'play':
            emitDataEvent(playerId, playing: true);
            return {};

          case 'pause':
            emitDataEvent(playerId, playing: false);
            return {};

          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: 0,
            );
            return {};

          case 'androidEqualizerGetParameters':
            return {
              'parameters': {
                'minDecibels': -10.0,
                'maxDecibels': 10.0,
                'bands': List.generate(
                  5,
                  (i) => {
                    'index': i,
                    'lowerFrequency': 60.0 * (i + 1),
                    'upperFrequency': 120.0 * (i + 1),
                    'centerFrequency': 90.0 * (i + 1),
                    'gain': 0.0,
                  },
                ),
              },
            };

          case 'setVolume':
          case 'setSpeed':
          case 'setPitch':
          case 'setSkipSilence':
          case 'setLoopMode':
          case 'setShuffleMode':
          case 'setShuffleOrder':
          case 'setAndroidAudioAttributes':
          case 'audioEffectSetEnabled':
          case 'androidLoudnessEnhancerSetTargetGain':
          case 'androidEqualizerBandSetGain':
          case 'dispose':
            return {};

          default:
            return {};
        }
      },
    );

    final eventHandler = MockStreamHandler.inline(
      onListen: (arguments, events) {
        _eventSinks[playerId] = events;
      },
      onCancel: (arguments) {
        _eventSinks.remove(playerId);
      },
    );
    _eventHandlers[playerId] = eventHandler;
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.events.$playerId'),
      eventHandler,
    );

    final dataHandler = MockStreamHandler.inline(
      onListen: (arguments, events) {
        _dataSinks[playerId] = events;
      },
      onCancel: (arguments) {
        _dataSinks.remove(playerId);
      },
    );
    _dataHandlers[playerId] = dataHandler;
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.data.$playerId'),
      dataHandler,
    );
  }

  void emitPlaybackEvent(
    String playerId, {
    int processingStateIndex = 3,
    int updatePositionMicros = 0,
    int bufferedPositionMicros = 0,
    int? durationMicros,
    int? currentIndex,
  }) {
    _eventSinks[playerId]?.success({
      'processingState': processingStateIndex,
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'updatePosition': updatePositionMicros,
      'bufferedPosition': bufferedPositionMicros,
      'duration': durationMicros,
      'icyMetadata': null,
      'currentIndex': currentIndex,
      'androidAudioSessionId': 1,
    });
  }

  void emitDataEvent(String playerId, {bool? playing}) {
    _dataSinks[playerId]?.success({
      'playing': ?playing,
    });
  }

  List<({String playerId, String method, dynamic args})> callsFor(
    String method,
  ) =>
      recordedCalls.where((c) => c.method == method).toList();

  void clearCalls() {
    recordedCalls.clear();
  }
}

// ---------------------------------------------------------------------------
// Test Helpers & Fakes
// ---------------------------------------------------------------------------

Song _makeSong(
  String id, {
  String? title,
  String? artist,
  String? album,
  String? filePath,
  String? artworkPath,
  int duration = 180000,
  int playCount = 0,
  bool isFavorite = false,
  DateTime? lastPlayed,
}) {
  return Song(
    id: id,
    title: title ?? 'Track $id',
    artist: artist ?? 'Artist $id',
    album: album ?? 'Album $id',
    albumArtist: artist ?? 'Artist $id',
    genre: 'Pop',
    year: 2026,
    trackNumber: 1,
    discNumber: 1,
    duration: duration,
    filePath: filePath ?? '/storage/music/$id.mp3',
    fileName: '$id.mp3',
    format: 'MP3',
    bitrate: 320,
    sampleRate: 44100,
    fileSize: 4096000,
    artworkPath: artworkPath,
    dateAdded: DateTime(2026, 1, 1),
    lastPlayed: lastPlayed,
    playCount: playCount,
    isFavorite: isFavorite,
  );
}

class _FixedAppearanceNotifier extends AppearanceSettingsNotifier {
  _FixedAppearanceNotifier(this._settings);

  final AppearanceSettings _settings;

  @override
  Future<AppearanceSettings> build() async => _settings;
}

class _FixedAppLanguageNotifier extends AppLanguageNotifier {
  _FixedAppLanguageNotifier(this._language);

  final AppLanguage _language;

  @override
  Future<AppLanguage> build() async => _language;
}

class _FakeLyricsRepository extends LyricsRepository {
  @override
  Future<int> getLyricsDelayMs() async => 0;

  @override
  Future<void> setLyricsDelayMs(int ms) async {}
}

class _FakeAndroidUpdateBridge implements AndroidUpdateBridge {
  _FakeAndroidUpdateBridge({
    this.availableBytes = 500 * 1024 * 1024,
    this.verificationResult,
  });

  final AppVersionInfo appInfo = const AppVersionInfo(
    packageName: 'com.example.paws_music',
    versionName: '1.6.0',
    versionCode: 10,
  );
  int? availableBytes;
  ApkVerificationResult? verificationResult;
  final bool installSucceeds = true;

  @override
  Future<AppVersionInfo> getAppInfo() async => appInfo;

  @override
  Future<bool> canRequestPackageInstalls() async => true;

  @override
  Future<bool> openUnknownSourcesSettings() async => true;

  @override
  Future<int?> getAvailableStorageBytes(String directoryPath) async =>
      availableBytes;

  @override
  Future<ApkVerificationResult> verifyApkPackage(String apkPath) async {
    return verificationResult ??
        const ApkVerificationResult(
          isValid: true,
          packageName: 'com.example.paws_music',
          versionCode: 11,
          versionName: '1.7.0',
          packageNameMatches: true,
          signatureCompatible: true,
        );
  }

  @override
  Future<bool> installApk(String apkPath) async => installSucceeds;
}

class _DummyUpdateNotifier extends UpdateNotifier {
  _DummyUpdateNotifier(this._initial);

  final UpdateState _initial;

  @override
  UpdateState build() => _initial;
}

class _FakePlayerService implements AudioPlayerService {
  _FakePlayerService([PlayerStateModel? initial])
      : _subject = BehaviorSubject<PlayerStateModel>.seeded(
          initial ?? const PlayerStateModel(),
        );

  final BehaviorSubject<PlayerStateModel> _subject;

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  void emit(PlayerStateModel next) => _subject.add(next);

  @override
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    if (songs.isEmpty) return;
    final idx = startIndex.clamp(0, songs.length - 1);
    _subject.add(
      _subject.value.copyWith(
        queue: List.unmodifiable(songs),
        currentSong: songs[idx],
        currentIndex: idx,
        isPlaying: true,
      ),
    );
  }

  @override
  Future<void> setSpeed(double speed) async {
    _subject.add(_subject.value.copyWith(speed: speed));
  }

  @override
  Future<void> setPitch(double pitch) async {
    _subject.add(_subject.value.copyWith(pitch: pitch));
  }

  @override
  Future<void> applyEqualizerState(EqualizerState eqState) async {}

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final justAudioMock = _JustAudioFullMock();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    justAudioMock.install();
    // Initialize singleton cleanly once the full per-instance channel mocks
    // are registered so _init() does not encounter MissingPluginException.
    AudioPlayerService.instance;
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  // =========================================================================
  // 1. AUDIO ENGINE (#49)
  // =========================================================================
  group('1. Audio Engine (#49)', () {
    late AudioPlayerService playerService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      justAudioMock.pendingLoadCompleter = null;
      justAudioMock.clearCalls();
      playerService = AudioPlayerService.instance;
      if (playerService.currentState.shuffleMode == ShuffleMode.on) {
        await playerService.toggleShuffle();
      }
      await playerService.setRepeatMode(RepeatMode.off);
      await playerService.clearQueue();
      await playerService.setVolume(1.0);
      justAudioMock.clearCalls();
    });

    test(
      'full MethodChannel mock handles setQueue/load/play/pause/seek without MissingPluginException',
      () async {
        final s1 = _makeSong('a1');
        await playerService.setQueue([s1]);

        expect(justAudioMock.callsFor('load'), hasLength(1));
        expect(playerService.currentState.currentSong?.id, 'a1');
        expect(playerService.currentState.duration, const Duration(minutes: 3));

        await playerService.play();
        expect(justAudioMock.callsFor('play'), hasLength(1));
        expect(playerService.currentState.isPlaying, isTrue);

        await playerService.seek(const Duration(seconds: 42));
        expect(justAudioMock.callsFor('seek'), hasLength(1));
        expect(
          playerService.currentState.position.inSeconds,
          42,
        );

        await playerService.pause();
        expect(justAudioMock.callsFor('pause'), hasLength(1));
        expect(playerService.currentState.isPlaying, isFalse);
      },
    );

    test(
      'BUG-PROOF: setQueue ignores active ShuffleMode.on and plays linearly',
      () async {
        final songs = [
          _makeSong('s0'),
          _makeSong('s1'),
          _makeSong('s2'),
          _makeSong('s3'),
        ];

        // Activate ShuffleMode.on first
        await playerService.toggleShuffle();
        expect(playerService.currentState.shuffleMode, ShuffleMode.on);

        // Expected: setQueue should randomize _shuffledOrder when ShuffleMode.on.
        // Actual bug (audio_player_service.dart:377-378): setQueue copies _queue
        // sequentially into _shuffledOrder without shuffling.
        await playerService.setQueue(songs);
        expect(playerService.currentState.shuffleMode, ShuffleMode.on);
        expect(playerService.currentState.currentSong?.id, 's0');

        await playerService.next();
        expect(playerService.currentState.currentSong?.id, 's1');
        await playerService.next();
        expect(playerService.currentState.currentSong?.id, 's2');
        await playerService.next();
        expect(playerService.currentState.currentSong?.id, 's3');
      },
    );

    test(
      'BUG-PROOF: pause() fails to cancel _playRequestedWhileLoading and stop() interrupts load without clearing it',
      () async {
        final loadCompleter = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadCompleter;

        final s1 = _makeSong('slow_track');
        final loadFuture = playerService.setQueue([s1]);
        await Future<void>.delayed(Duration.zero);

        // Request play while _isLoadingSource == true
        await playerService.play();
        expect(justAudioMock.callsFor('play'), isEmpty);

        // Expected: pause() while loading should cancel pending play.
        // Actual bug (audio_player_service.dart:409-413): pause() does not
        // clear _playRequestedWhileLoading, so play() fires once load completes.
        await playerService.pause();
        expect(justAudioMock.callsFor('play'), isEmpty);

        loadCompleter.complete();
        await loadFuture;

        expect(justAudioMock.callsFor('play'), hasLength(1));
        expect(playerService.currentState.isPlaying, isTrue);

        // Also verify stop() while loading triggers just_audio Loading interrupted
        // without clearing _playRequestedWhileLoading before _player.stop().
        final loadCompleter2 = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadCompleter2;
        final loadFuture2 = playerService.setQueue([_makeSong('slow_track_2')]);
        await Future<void>.delayed(Duration.zero);
        await playerService.play();
        await playerService.stop();
        loadCompleter2.complete();
        await loadFuture2;
        expect(playerService.currentState.lastError, contains('Loading interrupted'));
      },
    );

    test(
      'BUG-PROOF: clearQueue() fails to bump _loadGeneration so in-flight load repopulates currentSong',
      () async {
        final loadCompleter = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadCompleter;

        final s1 = _makeSong('stale_after_clear');
        final loadFuture = playerService.setQueue([s1]);
        await Future<void>.delayed(Duration.zero);

        // Clear queue while _loadIndex is still waiting on platform load.
        // Expected: clearQueue() increments _loadGeneration so stale load aborts.
        // Actual bug (audio_player_service.dart:708-723): _loadGeneration stays
        // unchanged, so completing load re-emits s1 as currentSong on an empty queue.
        await playerService.clearQueue();
        expect(playerService.currentState.queue, isEmpty);
        expect(playerService.currentState.currentSong, isNull);

        loadCompleter.complete();
        await loadFuture;

        expect(playerService.currentState.queue, isEmpty);
        expect(playerService.currentState.currentSong?.id, 'stale_after_clear');
      },
    );

    test(
      'SleepTimerService triggers fadeOutAndPause and pauses playback on expiry',
      () async {
        final s1 = _makeSong('sleep_track');
        await playerService.setQueue([s1]);
        await playerService.play();
        expect(playerService.currentState.isPlaying, isTrue);

        justAudioMock.clearCalls();
        final sleepTimer = SleepTimerService.instance;
        sleepTimer.setTimer(const Duration(seconds: 2));
        expect(sleepTimer.isActive, isTrue);

        // Wait for 1s periodic ticks + fadeOutAndPause steps to complete.
        await Future<void>.delayed(const Duration(milliseconds: 2600));

        final volumeCalls = justAudioMock.callsFor('setVolume');
        final pauseCalls = justAudioMock.callsFor('pause');
        expect(volumeCalls.length, greaterThanOrEqualTo(5));
        expect(pauseCalls, isNotEmpty);
        expect(playerService.currentState.isPlaying, isFalse);
        expect(sleepTimer.isActive, isFalse);

        sleepTimer.cancel();
      },
    );
  });

  // =========================================================================
  // 2. EQUALIZER & VIRTUALIZER (#49)
  // =========================================================================
  group('2. Equalizer & Virtualizer (#49)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      justAudioMock.clearCalls();
    });

    test(
      'EqualizerService persists JSON state and falls back cleanly on corrupt JSON',
      () async {
        final service = EqualizerService.instance;
        const custom = EqualizerState(
          enabled: false,
          currentPreset: 'Custom',
          bands: [4.5, -2.0, 1.5, 0.0, 6.0],
          bassBoost: 0.7,
          virtualizer: 0.35,
        );

        await service.saveState(custom);
        final loaded = await service.loadState();
        expect(loaded.enabled, isFalse);
        expect(loaded.currentPreset, 'Custom');
        expect(loaded.bands, [4.5, -2.0, 1.5, 0.0, 6.0]);
        expect(loaded.bassBoost, 0.7);
        expect(loaded.virtualizer, 0.35);

        // Corrupt JSON fallback
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('paws_equalizer_settings', '{corrupt-json');
        final fallback = await service.loadState();
        expect(fallback.enabled, isTrue);
        expect(fallback.currentPreset, 'Normal');
        expect(fallback.bands, [0.0, 0.0, 0.0, 0.0, 0.0]);
        expect(fallback.bassBoost, 0.0);
        expect(fallback.virtualizer, 0.0);
      },
    );

    test(
      'BUG-PROOF: EqualizerNotifier unclamped band gain + virtualizer updates state with zero AndroidVirtualizer DSP',
      () async {
        final fakePlayer = _FakePlayerService();
        EqualizerState? appliedEq;
        final spyPlayer = _EqualizerSpyPlayerService(
          onApply: (eq) => appliedEq = eq,
        );

        final container = ProviderContainer(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(spyPlayer),
          ],
        );
        addTearDown(() {
          container.dispose();
          fakePlayer.dispose();
          spyPlayer.dispose();
        });

        await container.read(equalizerStateProvider.future);
        final notifier = container.read(equalizerStateProvider.notifier);

        // setBassBoost / setVirtualizer clamp to [0.0, 1.0]
        await notifier.setBassBoost(2.5);
        await notifier.setVirtualizer(1.8);
        var state = container.read(equalizerStateProvider).requireValue;
        expect(state.bassBoost, 1.0);
        expect(state.virtualizer, 1.0);

        // BUG-PROOF: setBandGain does NOT clamp to [-10.0, 10.0] in EqualizerNotifier
        // (advanced_features_provider.dart:42-53)
        await notifier.setBandGain(0, 42.0);
        state = container.read(equalizerStateProvider).requireValue;
        expect(state.bands[0], 42.0);
        expect(appliedEq?.bands[0], 42.0);

        // BUG-PROOF: Virtualizer / 3D Audio saves to SharedPreferences and updates
        // state, but AudioPlayerService.applyEqualizerState never dispatches any
        // AndroidVirtualizer or PresetReverb effect (only AndroidEqualizer &
        // AndroidLoudnessEnhancer exist in the pipeline).
        await notifier.setVirtualizer(0.75);
        final prefs = await SharedPreferences.getInstance();
        final savedJson = jsonDecode(
          prefs.getString('paws_equalizer_settings')!,
        ) as Map<String, dynamic>;
        expect(savedJson['virtualizer'], 0.75);

        // Verify hardware pipeline effects directly using AudioPipeline channels
        final eq = AndroidEqualizer();
        final enhancer = AndroidLoudnessEnhancer();
        final pipelinePlayer = AudioPlayer(
          audioPipeline: AudioPipeline(androidAudioEffects: [eq, enhancer]),
        );
        addTearDown(pipelinePlayer.dispose);

        await pipelinePlayer.setAudioSource(
          AudioSource.uri(Uri.file('/storage/music/eq_probe.mp3')),
        );
        await eq.setEnabled(true);
        final params = await eq.parameters.timeout(const Duration(seconds: 2));
        final clampedBand0 = state.bands[0].clamp(
          params.minDecibels,
          params.maxDecibels,
        );
        await params.bands[0].setGain(clampedBand0);
        await enhancer.setEnabled(true);
        await enhancer.setTargetGain(state.bassBoost * 10.0);

        expect(
          justAudioMock
              .callsFor('androidEqualizerBandSetGain')
              .last
              .args['gain'],
          10.0,
        );
        expect(
          justAudioMock
              .callsFor('androidLoudnessEnhancerSetTargetGain')
              .last
              .args['targetGain'],
          10.0,
        );
        expect(
          justAudioMock.recordedCalls.where(
            (c) =>
                c.method.toLowerCase().contains('virtualizer') ||
                c.method.toLowerCase().contains('reverb'),
          ),
          isEmpty,
        );
      },
    );

    testWidgets(
      'BUG-PROOF: PlayerEffectsTab updates player speed/pitch while desyncing advancedPlaybackSettingsProvider',
      (tester) async {
        final fakePlayer = _FakePlayerService();
        addTearDown(fakePlayer.dispose);

        late WidgetRef capturedRef;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              audioPlayerServiceProvider.overrideWithValue(fakePlayer),
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
              lyricsRepositoryProvider.overrideWithValue(_FakeLyricsRepository()),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) {
                    capturedRef = ref;
                    return PlayerEffectsTab(
                      accentColor: Colors.orange,
                      onOpenEqualizer: () {},
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Tap "Slowed + Reverb" preset pill
        await tester.tap(find.text('Slowed + Reverb'));
        await tester.pumpAndSettle();

        // Player service speed & equalizer virtualizer changed
        expect(fakePlayer.currentState.speed, closeTo(0.85, 0.001));
        expect(fakePlayer.currentState.pitch, lessThan(1.0));
        expect(
          capturedRef.read(equalizerStateProvider).requireValue.virtualizer,
          closeTo(0.45, 0.001),
        );

        // BUG-PROOF: PlayerEffectsTab writes directly to audioPlayerServiceProvider
        // instead of advancedPlaybackSettingsProvider, leaving settings desynced at 1.0.
        final adv = capturedRef.read(advancedPlaybackSettingsProvider);
        expect(adv.playbackSpeed, 1.0);
        expect(adv.pitch, 1.0);
      },
    );
  });

  // =========================================================================
  // 3. PLAYBACK SETTINGS (#49)
  // =========================================================================
  group('3. Playback Settings (#49)', () {
    late AppDatabase db;
    late SettingsRepository settingsRepo;
    late AudioPlayerService playerService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      settingsRepo = SettingsRepository(
        database: db,
        albumRepository: AlbumRepository(db),
        artistRepository: ArtistRepository(db),
        playlistRepository: PlaylistRepository(db),
        songRepository: SongRepository(db),
      );
      playerService = AudioPlayerService.instance;
      if (playerService.currentState.shuffleMode == ShuffleMode.on) {
        await playerService.toggleShuffle();
      }
      await playerService.setRepeatMode(RepeatMode.off);
      await playerService.clearQueue();
      justAudioMock.clearCalls();
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'BUG-PROOF: resumePlayback/autoPlay/enableNotification persist only while rememberQueue/defaultShuffle/defaultRepeat apply to player',
      () async {
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
          ],
        );
        addTearDown(container.dispose);

        final initial = await container.read(playbackSettingsProvider.future);
        expect(initial.resumePlayback, isTrue);
        expect(initial.autoPlay, isTrue);
        expect(initial.rememberQueue, isTrue);
        expect(initial.defaultShuffle, isFalse);
        expect(initial.defaultRepeat, 'off');
        expect(initial.enableNotification, isTrue);

        final notifier = container.read(playbackSettingsProvider.notifier);

        // Save a queue in SharedPreferences so rememberQueue=false clearing can be verified
        await playerService.setQueue([_makeSong('q1'), _makeSong('q2')]);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('player_saved_queue'), isNotNull);

        // Toggle persistence-only flags (resumePlayback, autoPlay, enableNotification)
        await notifier.toggleResumePlayback();
        await notifier.toggleAutoPlay();
        await notifier.toggleEnableNotification();

        final persistedAfterDeadToggles =
            await settingsRepo.getPlaybackSettings();
        expect(persistedAfterDeadToggles.resumePlayback, isFalse);
        expect(persistedAfterDeadToggles.autoPlay, isFalse);
        expect(persistedAfterDeadToggles.enableNotification, isFalse);

        // BUG-PROOF: autoPlay == false does NOT prevent playQueue() from starting playback,
        // and resumePlayback/enableNotification have zero runtime bindings in AudioPlayerService.
        justAudioMock.clearCalls();
        await playerService.playQueue([_makeSong('auto_play_check')]);
        expect(justAudioMock.callsFor('play'), hasLength(1));

        // Enforced settings: rememberQueue=false clears saved queue; defaultShuffle & defaultRepeat mutate AudioPlayerService
        await notifier.toggleRememberQueue();
        expect(prefs.getString('player_saved_queue'), isNull);
        expect(prefs.getInt('player_saved_index'), isNull);

        await notifier.toggleDefaultShuffle();
        await notifier.setDefaultRepeat('one');
        expect(playerService.currentState.shuffleMode, ShuffleMode.on);
        expect(playerService.currentState.repeatMode, RepeatMode.one);
      },
    );
  });

  // =========================================================================
  // 4. MUSIC LIBRARY (#46)
  // =========================================================================
  group('4. Music Library (#46)', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late Directory tempDir;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      tempDir = await Directory.systemTemp.createTemp('paws_lib_test_');
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.example.paws_music/media_scanner'),
        null,
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.lucasjosino.on_audio_query'),
        null,
      );
      await db.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'BUG-PROOF: MusicLibraryService.scanDevice fallback behavior and Platform.isAndroid gate',
      () async {
        final validAudio = File('${tempDir.path}/valid_track.mp3')
          ..writeAsBytesSync([1, 2, 3, 4]);
        final unsupportedFile = File('${tempDir.path}/notes.txt')
          ..writeAsStringSync('ignore me');
        final missingAudioPath = '${tempDir.path}/deleted.mp3';

        var mediaScannerCalled = 0;
        var audioQueryCalled = 0;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.example.paws_music/media_scanner'),
          (call) async {
            mediaScannerCalled++;
            // On Android, returning [] causes early return at music_library_service.dart:87-93
            return <dynamic>[];
          },
        );

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.lucasjosino.on_audio_query'),
          (call) async {
            if (call.method == 'querySongs') {
              audioQueryCalled++;
              return <Map<String, dynamic>>[
                {
                  '_id': 1,
                  '_data': validAudio.path,
                  '_display_name': 'valid_track.mp3',
                  '_display_name_wo_ext': 'valid_track',
                  '_size': 4,
                  'title': '',
                  'artist': '<unknown>',
                  'album': '<unknown>',
                  'genre': '',
                  'track': 3,
                  'duration': 123000,
                  'file_extension': 'mp3',
                },
                {
                  '_id': 2,
                  '_data': unsupportedFile.path,
                  '_display_name': 'notes.txt',
                  '_display_name_wo_ext': 'notes',
                  '_size': 9,
                  'title': 'Notes',
                  'file_extension': 'txt',
                },
                {
                  '_id': 3,
                  '_data': missingAudioPath,
                  '_display_name': 'deleted.mp3',
                  '_display_name_wo_ext': 'deleted',
                  '_size': 0,
                  'title': 'Deleted',
                  'file_extension': 'mp3',
                },
              ];
            }
            return <dynamic>[];
          },
        );

        final service = MusicLibraryService(songRepo);
        final scanned = await service.scanDevice();

        if (Platform.isAndroid) {
          // BUG-PROOF (Android): native MediaStore returning [] skips on_audio_query fallback.
          expect(mediaScannerCalled, 1);
          expect(audioQueryCalled, 0);
          expect(scanned, isEmpty);
        } else {
          // On non-Android test hosts (Windows/Linux/macOS), Platform.isAndroid is false,
          // so scanDevice skips media_scanner and invokes on_audio_query directly.
          expect(mediaScannerCalled, 0);
          expect(audioQueryCalled, 1);
          expect(scanned, hasLength(1));
          expect(scanned.first.title, 'valid_track');
          expect(scanned.first.artist, 'Unknown Artist');
          expect(scanned.first.album, 'Unknown Album');
          expect(scanned.first.genre, 'Unknown Genre');
          final stored = await songRepo.getAllSongs();
          expect(stored, hasLength(1));
        }

        // Also verify MissingPluginException fallback contract on media_scanner channel
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.example.paws_music/media_scanner'),
          null,
        );
        await expectLater(
          const MethodChannel('com.example.paws_music/media_scanner')
              .invokeListMethod<dynamic>('scanDeviceAudio'),
          throwsA(isA<MissingPluginException>()),
        );
      },
    );

    test(
      'BUG-PROOF: SongRepository.upsertSongs overwrites user metadata (isFavorite, playCount, lastPlayed, custom tags)',
      () async {
        final initial = _makeSong(
          'rescan_1',
          title: 'Original Title',
          filePath: '${tempDir.path}/rescan_1.mp3',
        );
        await songRepo.upsertSongs([initial]);
        await songRepo.toggleFavorite('rescan_1', true);
        await songRepo.updateSongMetadata(
          id: 'rescan_1',
          title: 'User Edited Title',
          artist: 'User Edited Artist',
          album: 'User Edited Album',
        );
        final playedAt = DateTime(2026, 6, 1, 12, 0);
        await (db.update(db.musicSongs)..where((t) => t.id.equals('rescan_1')))
            .write(
          MusicSongsCompanion(
            playCount: const Value(7),
            lastPlayed: Value(playedAt),
          ),
        );

        final beforeRescan = await songRepo.getSongById('rescan_1');
        expect(beforeRescan!.isFavorite, isTrue);
        expect(beforeRescan.playCount, 7);
        expect(beforeRescan.lastPlayed, isNotNull);
        expect(beforeRescan.title, 'User Edited Title');

        // Expected: rescanning should preserve isFavorite, playCount, lastPlayed, and user edits.
        // Actual bug (song_repository.dart:65): InsertMode.insertOrReplace replaces the entire row.
        final rescanned = _makeSong(
          'rescan_1',
          title: 'Scanned Title',
          filePath: '${tempDir.path}/rescan_1.mp3',
          playCount: 0,
          isFavorite: false,
          lastPlayed: null,
        );
        await songRepo.upsertSongs([rescanned]);

        final afterRescan = await songRepo.getSongById('rescan_1');
        expect(afterRescan!.isFavorite, isFalse);
        expect(afterRescan.playCount, 0);
        expect(afterRescan.lastPlayed, isNull);
        expect(afterRescan.title, 'Scanned Title');
      },
    );

    test(
      'SongRepository.removeMissingSongs preserves ytm://, https://, content:// while pruning missing local files',
      () async {
        final existingFile = File('${tempDir.path}/present.mp3')
          ..writeAsBytesSync([0, 1, 2]);
        final songs = [
          _makeSong('ytm_1', filePath: 'ytm://dQw4w9WgXcQ'),
          _makeSong('http_1', filePath: 'https://cdn.example.com/track.mp3'),
          _makeSong(
            'content_1',
            filePath: 'content://media/external/audio/media/42',
          ),
          _makeSong('local_ok', filePath: existingFile.path),
          _makeSong('local_missing', filePath: '${tempDir.path}/gone.mp3'),
        ];
        await songRepo.upsertSongs(songs);

        final removedCount = await songRepo.removeMissingSongs();
        expect(removedCount, 1);

        final remainingIds =
            (await songRepo.getAllSongs()).map((s) => s.id).toSet();
        expect(
          remainingIds,
          {'ytm_1', 'http_1', 'content_1', 'local_ok'},
        );
      },
    );
  });

  // =========================================================================
  // 5. YOUTUBE INTEGRATION (#47)
  // =========================================================================
  group('5. YouTube Integration (#47)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
      'BUG-PROOF: YouTubeInnerTubeService sets isAuthExpired=true on 401/403 while backend/providers swallow it',
      () async {
        const syntheticSession = YouTubeAccountSession(
          cookie: 'SAPISID=synthetic_sapisid_value; SID=synthetic_sid_value',
          visitorData: 'synthetic_visitor_id',
        );

        for (final statusCode in [401, 403]) {
          final innerTube = YouTubeInnerTubeService(
            client: MockClient(
              (_) async => http.Response('{"error":"unauthorized"}', statusCode),
            ),
          );
          addTearDown(innerTube.close);

          await expectLater(
            innerTube.getAccountInfo(syntheticSession),
            throwsA(
              isA<YouTubeInnerTubeException>()
                  .having((e) => e.statusCode, 'statusCode', statusCode)
                  .having((e) => e.isAuthExpired, 'isAuthExpired', isTrue),
            ),
          );
        }

        // BUG-PROOF: YouTubeBackend.getHomeFeed(category: 'For You') and
        // YtmAccountNotifier._enrichAccountProfile swallow 401/403 exceptions
        // without invalidating the session.
        final authService = YouTubeAuthService();
        await authService.saveSession(syntheticSession);

        final failingInnerTube = YouTubeInnerTubeService(
          client: MockClient((_) async => http.Response('Unauthorized', 401)),
        );
        final musicService = YouTubeMusicService.forTesting(
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        );
        final backend = YouTubeBackend(
          authService: authService,
          innerTubeService: failingInnerTube,
          musicService: musicService,
        );

        final container = ProviderContainer(
          overrides: [
            youtubeBackendProvider.overrideWithValue(backend),
          ],
        );
        addTearDown(() {
          container.dispose();
          failingInnerTube.close();
          musicService.dispose();
        });

        final loadedSession = await container.read(ytmAccountProvider.future);
        expect(loadedSession?.isValid, isTrue);

        await container.read(ytmAccountProvider.notifier).refreshProfile();
        // Session remains marked valid despite 401 from InnerTube
        expect(
          container.read(ytmAccountProvider).asData?.value?.isValid,
          isTrue,
        );
      },
    );

    test(
      'BUG-PROOF: YouTubeAuthService.loadSession persists plaintext cookie and does not purge corrupt/invalid JSON',
      () async {
        final authService = YouTubeAuthService();
        const syntheticSession = YouTubeAccountSession(
          cookie: 'SAPISID=synthetic_cookie_token; SID=synthetic_sid',
          visitorData: 'synthetic_vd',
          accountName: 'Test User',
        );

        await authService.saveSession(syntheticSession);
        final prefs = await SharedPreferences.getInstance();
        final rawStored = prefs.getString('ytm_account_session_v1');
        // BUG-PROOF: cookie is stored in plaintext SharedPreferences JSON
        expect(rawStored, contains('SAPISID=synthetic_cookie_token'));

        final loaded = await authService.loadSession();
        expect(loaded, isNotNull);
        expect(loaded!.cookie, syntheticSession.cookie);

        // Corrupt JSON returns null without deleting key
        await prefs.setString('ytm_account_session_v1', '{invalid_json');
        expect(await authService.loadSession(), isNull);
        expect(prefs.getString('ytm_account_session_v1'), '{invalid_json');

        // Valid JSON missing SAPISID returns null without deleting key
        final missingSapisid = jsonEncode({'cookie': 'SID=only_sid'});
        await prefs.setString('ytm_account_session_v1', missingSapisid);
        expect(await authService.loadSession(), isNull);
        expect(prefs.getString('ytm_account_session_v1'), missingSapisid);
      },
    );

    test(
      'BUG-PROOF: Dual-cache TTL isolation causes YouTubeBackend.resolveStream(forceRefresh: true) to return stale 20m YouTubeMusicService cache',
      () async {
        var playerCalls = 0;
        final mockClient = MockClient((request) async {
          if (request.url.path.contains('visitor_id')) {
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'synthetic_visitor_123'},
              }),
              200,
            );
          }
          if (request.url.path.contains('player')) {
            playerCalls++;
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'OK'},
                'streamingData': {
                  'adaptiveFormats': [
                    {
                      'url': 'https://cdn.example.com/stream_v$playerCalls.m4a',
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'contentLength': '1024',
                    },
                  ],
                },
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final musicService = YouTubeMusicService.forTesting(
          httpClient: mockClient,
        );
        final backend = YouTubeBackend(musicService: musicService);
        addTearDown(musicService.dispose);

        final first = await backend.resolveStream('vid_dual_cache');
        expect(first.url, 'https://cdn.example.com/stream_v1.m4a');
        expect(playerCalls, 1);

        // Expected: forceRefresh: true should fetch a fresh stream URL (stream_v2.m4a).
        // Actual bug (youtube_backend.dart:125-156 & youtube_music_service.dart:190-198):
        // YouTubeBackend only clears its 15m cache, while YouTubeMusicService returns
        // the cached 20m entry without a forceRefresh parameter.
        final forced = await backend.resolveStream(
          'vid_dual_cache',
          forceRefresh: true,
        );
        expect(forced.url, 'https://cdn.example.com/stream_v1.m4a');
        expect(playerCalls, 1);
      },
    );
  });

  // =========================================================================
  // 6. APK UPDATE (#47)
  // =========================================================================
  group('6. APK Update (#47)', () {
    late Directory tempDir;
    final sampleBytes = utf8.encode(
      'SYNTHETIC_APK_BYTES_${List.filled(64, 'A').join()}',
    );
    final sampleSha256 = sha256.convert(sampleBytes).toString().toUpperCase();

    UpdateManifest makeManifest({
      int versionCode = 11,
      int minSupported = 1,
      int? fileSize,
      String? sha,
    }) {
      return UpdateManifest(
        versionCode: versionCode,
        versionName: '1.7.0',
        minimumSupportedVersionCode: minSupported,
        downloadUrl:
            'https://github.com/quocdv-cat/paws_music/releases/download/v1.7.0/app.apk',
        sha256: sha ?? sampleSha256,
        fileSize: fileSize ?? sampleBytes.length,
        releaseDate: '2026-12-01',
        changelog: const ['Audit test release'],
      );
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('paws_audit_upd_');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'downloadAndVerifyApk rejects HTTP 403/500, <90% truncated APK, and versionCode downgrade/mismatch',
      () async {
        final manifest = makeManifest();
        const currentVersion = AppVersionInfo(
          packageName: 'com.example.paws_music',
          versionName: '1.6.0',
          versionCode: 10,
        );

        // Non-200 status (403 & 500)
        for (final status in [403, 500]) {
          final svc = AppUpdateService(
            clientFactory: () => MockClient.streaming(
              (_, _) async => http.StreamedResponse(
                const Stream<List<int>>.empty(),
                status,
              ),
            ),
            bridge: _FakeAndroidUpdateBridge(),
            cacheDirProvider: () async => tempDir,
          );

          await expectLater(
            svc.downloadAndVerifyApk(
              manifest: manifest,
              currentVersion: currentVersion,
              onProgress: (_, _, _) {},
            ),
            throwsA(
              isA<AppUpdateException>().having(
                (e) => e.type,
                'type',
                UpdateErrorType.downloadFailed,
              ),
            ),
          );
        }

        // <90% truncated APK -> downloadInterrupted & .part deleted
        final truncated = sampleBytes.sublist(0, (sampleBytes.length * 0.5).floor());
        final truncatedSvc = AppUpdateService(
          clientFactory: () => MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(truncated),
              200,
              contentLength: sampleBytes.length,
            ),
          ),
          bridge: _FakeAndroidUpdateBridge(),
          cacheDirProvider: () async => tempDir,
        );

        await expectLater(
          truncatedSvc.downloadAndVerifyApk(
            manifest: manifest,
            currentVersion: currentVersion,
            onProgress: (_, _, _) {},
          ),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.type,
              'type',
              UpdateErrorType.downloadInterrupted,
            ),
          ),
        );
        expect(
          File('${tempDir.path}/updates/paws_music_v11.apk.part').existsSync(),
          isFalse,
        );

        // Downgrade versionCode <= currentVersion.versionCode -> incompatibleApk
        final downgradeSvc = AppUpdateService(
          clientFactory: () => MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(sampleBytes),
              200,
              contentLength: sampleBytes.length,
            ),
          ),
          bridge: _FakeAndroidUpdateBridge(
            verificationResult: const ApkVerificationResult(
              isValid: true,
              packageName: 'com.example.paws_music',
              versionCode: 9,
              versionName: '1.5.0',
              packageNameMatches: true,
              signatureCompatible: true,
            ),
          ),
          cacheDirProvider: () async => tempDir,
        );

        await expectLater(
          downgradeSvc.downloadAndVerifyApk(
            manifest: manifest,
            currentVersion: currentVersion,
            onProgress: (_, _, _) {},
          ),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.type,
              'type',
              UpdateErrorType.incompatibleApk,
            ),
          ),
        );
        expect(
          File('${tempDir.path}/updates/paws_music_v11.apk').existsSync(),
          isFalse,
        );
      },
    );

    test(
      'BUG-PROOF: null storage check and null verified versionCode fail open',
      () async {
        final manifest = makeManifest();
        const currentVersion = AppVersionInfo(
          packageName: 'com.example.paws_music',
          versionName: '1.6.0',
          versionCode: 10,
        );

        // BUG-PROOF: getAvailableStorageBytes returning null fails open
        // (app_update_service.dart:290), and pkgVerify.versionCode == null
        // also fails open (app_update_service.dart:410).
        final failOpenSvc = AppUpdateService(
          clientFactory: () => MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(sampleBytes),
              200,
              contentLength: sampleBytes.length,
            ),
          ),
          bridge: _FakeAndroidUpdateBridge(
            availableBytes: null,
            verificationResult: const ApkVerificationResult(
              isValid: true,
              packageName: 'com.example.paws_music',
              versionCode: null,
              versionName: '1.7.0',
              packageNameMatches: true,
              signatureCompatible: true,
            ),
          ),
          cacheDirProvider: () async => tempDir,
        );

        final path = await failOpenSvc.downloadAndVerifyApk(
          manifest: manifest,
          currentVersion: currentVersion,
          onProgress: (_, _, _) {},
        );
        expect(File(path).existsSync(), isTrue);
      },
    );

    testWidgets(
      'BUG-PROOF: AppUpdateDialog allows dismissing a mandatory update on UpdateStatus.error',
      (tester) async {
        final mandatoryState = UpdateState(
          status: UpdateStatus.error,
          availableUpdate: makeManifest(minSupported: 11),
          isMandatory: true,
          errorMessage: 'Network connection lost during download.',
          errorType: UpdateErrorType.downloadInterrupted,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
              updateStateProvider.overrideWith(
                () => _DummyUpdateNotifier(mandatoryState),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (context) => ElevatedButton(
                    onPressed: () => showAppUpdateDialog(context),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.byType(AppUpdateDialog), findsOneWidget);
        expect(find.text('Required Update'), findsOneWidget);

        // BUG-PROOF (update_dialog.dart:44, 322-327): Close button is rendered
        // even when isMandatory == true and pops the mandatory dialog.
        expect(find.text('Close'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        expect(find.byType(AppUpdateDialog), findsNothing);
      },
    );
  });

  // =========================================================================
  // 7. ANIMATION & REDUCE MOTION (#45)
  // =========================================================================
  group('7. Animation & Reduce Motion (#45)', () {
    testWidgets(
      'SmoothPlaybackPositionController advances on play, freezes on pause, snaps on backward seek, and resets cleanly',
      (tester) async {
        final controller = SmoothPlaybackPositionController(
          vsync: tester,
          initialPosition: const Duration(seconds: 5),
          initialDuration: const Duration(seconds: 60),
          initialSpeed: 1.0,
          initialIsPlaying: true,
          initialTrackId: 't1',
        );
        addTearDown(controller.dispose);

        expect(controller.isTicking, isTrue);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(controller.value.inMilliseconds, inInclusiveRange(5230, 5270));

        // Pause freezes ticker & position
        controller.sync(isPlaying: false);
        expect(controller.isTicking, isFalse);
        final frozen = controller.value;
        await tester.pump(const Duration(milliseconds: 300));
        expect(controller.value, frozen);

        // Backward seek snaps immediately
        controller.sync(position: const Duration(seconds: 2), isPlaying: true);
        expect(controller.value, const Duration(seconds: 2));

        // Reset clears trackId and stops ticker
        controller.reset();
        expect(controller.isTicking, isFalse);
        expect(controller.trackId, isNull);
        expect(controller.value, Duration.zero);
      },
    );

    testWidgets(
      'BUG-PROOF: SmoothPlaybackPositionScope carries over previous track non-zero position on track change',
      (tester) async {
        final songA = _makeSong('track_a', duration: 180000);
        final songB = _makeSong('track_b', duration: 200000);
        final fakePlayer = _FakePlayerService(
          PlayerStateModel(
            currentSong: songA,
            currentIndex: 0,
            queue: [songA, songB],
            position: const Duration(seconds: 45),
            duration: const Duration(seconds: 180),
            isPlaying: true,
          ),
        );
        addTearDown(fakePlayer.dispose);

        late SmoothPlaybackPositionController capturedController;
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              audioPlayerServiceProvider.overrideWithValue(fakePlayer),
            ],
            child: SmoothPlaybackPositionScope(
              builder: (_, controller) {
                capturedController = controller;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await tester.pump();
        expect(capturedController.value, const Duration(seconds: 45));

        // Emit track change to songB BEFORE position resets to Duration.zero
        // (matches AudioPlayerService._loadIndex line 846-853).
        fakePlayer.emit(
          fakePlayer.currentState.copyWith(
            currentSong: songB,
            currentIndex: 1,
          ),
        );
        await tester.pump();

        // BUG-PROOF (smooth_playback_position.dart:321-324):
        // SmoothPlaybackPositionScope reads stale 45s from playbackProgressProvider
        // and snaps Track B to 45s instead of Duration.zero.
        expect(capturedController.trackId, 'track_b');
        expect(capturedController.value, const Duration(seconds: 45));
      },
    );

    testWidgets(
      'BUG-PROOF: Duplicate Hero tag collision between SongListTile and MiniPlayer inside AppShell',
      (tester) async {
        final sharedSong = _makeSong('hero_dup_1', isFavorite: true);
        final fakePlayer = _FakePlayerService(
          PlayerStateModel(
            currentSong: sharedSong,
            queue: [sharedSong],
            currentIndex: 0,
          ),
        );
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final songRepo = SongRepository(db);
        await songRepo.upsertSongs([sharedSong]);
        addTearDown(() async {
          fakePlayer.dispose();
          await db.close();
        });

        final router = GoRouter(
          initialLocation: AppRoutes.favorites,
          routes: [
            ShellRoute(
              builder: (_, _, child) => AppShell(child: child),
              routes: [
                GoRoute(
                  path: AppRoutes.favorites,
                  builder: (_, _) => const FavoritesScreen(),
                ),
              ],
            ),
            GoRoute(
              path: AppRoutes.player,
              builder: (_, _) => const PlayerScreen(),
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appDatabaseProvider.overrideWithValue(db),
              songRepositoryProvider.overrideWithValue(songRepo),
              audioPlayerServiceProvider.overrideWithValue(fakePlayer),
              appLanguageProvider.overrideWith(
                () => _FixedAppLanguageNotifier(AppLanguage.en),
              ),
              lyricsRepositoryProvider.overrideWithValue(_FakeLyricsRepository()),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        );
        await tester.pumpAndSettle();

        // Both FavoritesScreen's SongListTile and AppShell's MiniPlayer declare
        // Hero(tag: 'artwork-hero_dup_1') in the same route subtree.
        final matchingHeroes = tester
            .widgetList<Hero>(find.byType(Hero))
            .where((h) => h.tag == 'artwork-hero_dup_1')
            .toList();
        expect(matchingHeroes, hasLength(2));

        // Pushing PlayerScreen triggers Flutter's duplicate Hero tag FlutterError.
        router.push(AppRoutes.player);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final err = tester.takeException();
        expect(err, isA<FlutterError>());
        expect(
          err.toString(),
          contains('multiple heroes that share the same tag'),
        );
      },
    );

    testWidgets(
      'Reduce Motion toggle drives AppMotion & GlassContainer while ShimmerSkeleton/AudioVisualizerBars ignore it (BUG-PROOF)',
      (tester) async {
        bool? shouldReduce;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appearanceSettingsProvider.overrideWith(
                () => _FixedAppearanceNotifier(
                  const AppearanceSettings(reduceMotion: true),
                ),
              ),
            ],
            child: MaterialApp(
              home: MediaQuery(
                data: const MediaQueryData(disableAnimations: false),
                child: Consumer(
                  builder: (context, ref, _) {
                    final appearance =
                        ref.watch(appearanceSettingsProvider).asData?.value;
                    shouldReduce =
                        AppMotion.shouldReduceMotion(context, appearance);
                    return const Column(
                      children: [
                        GlassContainer(child: Text('Glass')),
                        ShimmerSkeleton(child: SizedBox(width: 40, height: 12)),
                        AudioVisualizerBars(isPlaying: true, barCount: 4),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(shouldReduce, isTrue);

        // GlassContainer collapses animated container duration to Duration.zero
        final animatedContainer = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byType(GlassContainer),
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(animatedContainer.duration, Duration.zero);

        // BUG-PROOF: ShimmerSkeleton & AudioVisualizerBars ignore reduceMotion
        // and continue scheduling ticker frames unconditionally.
        expect(tester.binding.transientCallbackCount, greaterThan(0));
      },
    );
  });

  // =========================================================================
  // 8. DATABASE INTEGRITY (#46)
  // =========================================================================
  group('8. Database Integrity (#46)', () {
    late AppDatabase db;
    late SongRepository songRepo;
    late PlaylistRepository playlistRepo;
    late HistoryRepository historyRepo;
    late PlaybackPositionRepository positionRepo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      songRepo = SongRepository(db);
      playlistRepo = PlaylistRepository(db);
      historyRepo = HistoryRepository(db);
      positionRepo = PlaybackPositionRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test(
      'BUG-PROOF: Missing CASCADE deletes leave orphaned PlaylistEntries, RecentlyPlayedHistory, and PlaybackPositions rows',
      () async {
        // Confirm PRAGMA foreign_keys = ON is set on connection
        final fkRow =
            await db.customSelect('PRAGMA foreign_keys;').getSingle();
        expect(fkRow.data.values.first, 1);

        final s1 = _makeSong('db_s1');
        final s2 = _makeSong('db_s2');
        await songRepo.upsertSongs([s1, s2]);

        final playlistId = await playlistRepo.createPlaylist(name: 'Audit Mix');
        await playlistRepo.addSongToPlaylist(playlistId, 'db_s1');
        await playlistRepo.addSongToPlaylist(playlistId, 'db_s2');
        await historyRepo.recordPlayedSong('db_s1');
        await positionRepo.savePosition('db_s1', 35000);

        // Delete db_s1 from music_songs
        await songRepo.deleteSong('db_s1');

        // BUG-PROOF (app_database.dart:72-100): Tables lack .references(..., onDelete: KeyAction.cascade),
        // leaving orphaned rows in all 3 child tables and causing count mismatch.
        final orphanEntries = await (db.select(db.playlistEntries)
              ..where((t) => t.songId.equals('db_s1')))
            .get();
        final orphanHistory = await (db.select(db.recentlyPlayedHistory)
              ..where((t) => t.songId.equals('db_s1')))
            .get();
        final orphanPositions = await (db.select(db.playbackPositions)
              ..where((t) => t.songId.equals('db_s1')))
            .get();

        expect(orphanEntries, hasLength(1));
        expect(orphanHistory, hasLength(1));
        expect(orphanPositions, hasLength(1));

        // Visible UI discrepancy: raw count == 2 while resolved playlist songs == 1
        final rawCount = await playlistRepo.getPlaylistSongCount(playlistId);
        final withSongs = await playlistRepo.getPlaylistWithSongs(playlistId);
        expect(rawCount, 2);
        expect(withSongs!.songs, hasLength(1));
        expect(withSongs.songs.single.id, 'db_s2');
      },
    );

    test(
      'BUG-PROOF: HistoryRepository.getRecentlyPlayedSongs applies LIMIT before deduplication on repeated plays',
      () async {
        final s1 = _makeSong('hist_1');
        final s2 = _makeSong('hist_2');
        await songRepo.upsertSongs([s1, s2]);

        // Insert older play for hist_2, followed by 5 newer plays of hist_1
        await db.into(db.recentlyPlayedHistory).insert(
              RecentlyPlayedHistoryCompanion(
                songId: const Value('hist_2'),
                playedAt: Value(DateTime(2026, 1, 1, 10, 0)),
              ),
            );
        for (var i = 1; i <= 5; i++) {
          await db.into(db.recentlyPlayedHistory).insert(
                RecentlyPlayedHistoryCompanion(
                  songId: const Value('hist_1'),
                  playedAt: Value(DateTime(2026, 1, 1, 10, i)),
                ),
              );
        }

        // BUG-PROOF (history_repository.dart:55-74): LIMIT 5 runs on raw history
        // rows before deduplicating songId, returning only 1 song instead of 2.
        final recent = await historyRepo.getRecentlyPlayedSongs(limit: 5);
        expect(recent.map((s) => s.id).toList(), ['hist_1']);

        // By contrast, getUniqueRecentlyPlayedSongs fetches limit * 10 rows first
        final uniqueRecent = await historyRepo.getUniqueRecentlyPlayedSongs(
          limit: 5,
        );
        expect(uniqueRecent.map((s) => s.id).toList(), ['hist_1', 'hist_2']);
      },
    );

    test(
      'BUG-PROOF: BackupService.restoreFromJsonString collides on position 0 when restoring into pre-populated playlist',
      () async {
        final sA = _makeSong('bk_a', filePath: '/music/bk_a.mp3');
        final sB = _makeSong('bk_b', filePath: '/music/bk_b.mp3');
        await songRepo.upsertSongs([sA, sB]);

        await db.into(db.playlists).insert(
              const PlaylistsCompanion(
                id: Value('pl_existing'),
                name: Value('Existing Playlist'),
                description: Value('Original desc'),
              ),
            );
        await playlistRepo.addSongToPlaylist('pl_existing', 'bk_a');

        final backupJson = jsonEncode({
          'version': 1,
          'favorites': ['/music/bk_b.mp3'],
          'playlists': [
            {
              'id': 'pl_existing',
              'name': 'Renamed In Backup',
              'description': 'Backup desc',
              'songPaths': ['/music/bk_b.mp3'],
            },
          ],
        });

        final backupSvc = BackupService(db);
        final result = await backupSvc.restoreFromJsonString(backupJson);
        expect(result.favoritesRestored, 1);
        expect(result.playlistsRestored, 1);

        // BUG-PROOF (backup_service.dart:146-157): InsertMode.insertOrIgnore uses
        // pos = 0..n without offsetting existing max(position), resulting in two
        // entries both claiming position == 0 in pl_existing.
        final entries = await (db.select(db.playlistEntries)
              ..where((t) => t.playlistId.equals('pl_existing')))
            .get();
        expect(entries, hasLength(2));
        expect(entries.every((e) => e.position == 0), isTrue);
      },
    );
  });
}

class _EqualizerSpyPlayerService implements AudioPlayerService {
  _EqualizerSpyPlayerService({required this.onApply});

  final void Function(EqualizerState eqState) onApply;
  final BehaviorSubject<PlayerStateModel> _subject =
      BehaviorSubject<PlayerStateModel>.seeded(const PlayerStateModel());

  @override
  Stream<PlayerStateModel> get stateStream => _subject.stream;

  @override
  PlayerStateModel get currentState => _subject.value;

  @override
  Future<void> applyEqualizerState(EqualizerState eqState) async {
    onApply(eqState);
  }

  @override
  void dispose() {
    _subject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
