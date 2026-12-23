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
import 'package:paws_music/core/services/audio/native_audio_effects_service.dart';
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
import 'package:paws_music/providers/discovery_provider.dart';
import 'package:paws_music/providers/library_provider.dart';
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
import 'package:paws_music/repositories/smart_playlist_repository.dart';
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
  Future<void> applyAdvancedSettings({
    int? crossfadeSeconds,
    bool? volumeNormalization,
    double? playbackSpeed,
    double? pitch,
    bool? gaplessPlayback,
    bool? skipSilence,
  }) async {
    var next = _subject.value;
    if (playbackSpeed != null) next = next.copyWith(speed: playbackSpeed);
    if (pitch != null) next = next.copyWith(pitch: pitch);
    _subject.add(next);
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
      'REGRESSION-FIX: setQueue respects active ShuffleMode.on keeping startIndex first and shuffling next order',
      () async {
        final songs = List.generate(10, (i) => _makeSong('s$i'));

        await playerService.toggleShuffle();
        expect(playerService.currentState.shuffleMode, ShuffleMode.on);

        await playerService.setQueue(songs, startIndex: 0);
        expect(playerService.currentState.shuffleMode, ShuffleMode.on);
        expect(playerService.currentState.currentSong?.id, 's0');

        final visited = <String>['s0'];
        for (var i = 0; i < 9; i++) {
          await playerService.next();
          visited.add(playerService.currentState.currentSong!.id);
        }

        expect(visited.toSet(), songs.map((s) => s.id).toSet());
        expect(
          visited,
          isNot(equals(List.generate(10, (i) => 's$i'))),
        );
      },
    );

    test(
      'REGRESSION-FIX (C-01): setQueue loads multi-item windowed audio source when queue has >1 tracks',
      () async {
        final songs = [_makeSong('m0'), _makeSong('m1'), _makeSong('m2')];
        await playerService.setQueue(songs, startIndex: 1);

        final loadCalls = justAudioMock.callsFor('load');
        expect(loadCalls, hasLength(1));
        final args = loadCalls.last.args as Map<dynamic, dynamic>;
        final audioSource = args['audioSource'] as Map<dynamic, dynamic>;
        expect(audioSource['type'], 'concatenating');
        final children = audioSource['children'] as List<dynamic>;
        expect(children, hasLength(3));
      },
    );

    test(
      'REGRESSION-FIX: pause() and stop() cancel _playRequestedWhileLoading cleanly',
      () async {
        final loadCompleter = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadCompleter;

        final s1 = _makeSong('slow_track');
        final loadFuture = playerService.setQueue([s1]);
        await Future<void>.delayed(Duration.zero);

        await playerService.play();
        expect(justAudioMock.callsFor('play'), isEmpty);

        // pause() cancels pending play request
        await playerService.pause();
        expect(justAudioMock.callsFor('play'), isEmpty);

        loadCompleter.complete();
        await loadFuture;

        expect(justAudioMock.callsFor('play'), isEmpty);
        expect(playerService.currentState.isPlaying, isFalse);

        // stop() clears _playRequestedWhileLoading and bumps _loadGeneration
        final loadCompleter2 = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadCompleter2;
        final loadFuture2 = playerService.setQueue([_makeSong('slow_track_2')]);
        await Future<void>.delayed(Duration.zero);
        await playerService.play();
        await playerService.stop();
        loadCompleter2.complete();
        await loadFuture2;
        expect(playerService.currentState.isPlaying, isFalse);
        expect(playerService.currentState.lastError, isNull);
      },
    );

    test(
      'REGRESSION-FIX: clearQueue() bumps _loadGeneration so in-flight load cannot repopulate currentSong',
      () async {
        final loadCompleter = Completer<void>();
        justAudioMock.pendingLoadCompleter = loadCompleter;

        final s1 = _makeSong('stale_after_clear');
        final loadFuture = playerService.setQueue([s1]);
        await Future<void>.delayed(Duration.zero);

        await playerService.clearQueue();
        expect(playerService.currentState.queue, isEmpty);
        expect(playerService.currentState.currentSong, isNull);

        loadCompleter.complete();
        await loadFuture;

        expect(playerService.currentState.queue, isEmpty);
        expect(playerService.currentState.currentSong, isNull);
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
      'REGRESSION-FIX: EqualizerNotifier clamps band gains to [-10, 10] and dispatches native BassBoost/Virtualizer/Reverb DSP',
      () async {
        EqualizerState? appliedEq;
        final spyPlayer = _EqualizerSpyPlayerService(
          onApply: (eq) => appliedEq = eq,
        );
        final spyEffects = _SpyAudioEffectsDelegate();
        NativeAudioEffectsService.instance.setDelegateForTesting(spyEffects);

        final container = ProviderContainer(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(spyPlayer),
          ],
        );
        addTearDown(() {
          NativeAudioEffectsService.instance.setDelegateForTesting(null);
          container.dispose();
          spyPlayer.dispose();
        });

        await container.read(equalizerStateProvider.future);
        final notifier = container.read(equalizerStateProvider.notifier);

        await notifier.setBassBoost(2.5);
        await notifier.setVirtualizer(1.8);
        await notifier.setReverb(1.5);
        var state = container.read(equalizerStateProvider).requireValue;
        expect(state.bassBoost, 1.0);
        expect(state.virtualizer, 1.0);
        expect(state.reverb, 1.0);

        await notifier.setBandGain(0, 42.0);
        await notifier.setBandGain(1, -99.0);
        state = container.read(equalizerStateProvider).requireValue;
        expect(state.bands[0], 10.0);
        expect(state.bands[1], -10.0);
        expect(appliedEq?.bands[0], 10.0);
        expect(appliedEq?.bands[1], -10.0);

        // Verify real AudioPlayerService dispatches BassBoost/Virtualizer/Reverb to native AudioEffectsManager
        // rather than misusing AndroidLoudnessEnhancer for BassBoost.
        justAudioMock.clearCalls();
        await AudioPlayerService.instance.applyEqualizerState(
          const EqualizerState(
            enabled: true,
            bands: [10.0, 0.0, 0.0, 0.0, 0.0],
            bassBoost: 0.8,
            virtualizer: 0.75,
            reverb: 0.5,
          ),
        );

        expect(spyEffects.calls, hasLength(1));
        expect(spyEffects.calls.single.enabled, isTrue);
        expect(spyEffects.calls.single.bassBoost, closeTo(0.8, 0.001));
        expect(spyEffects.calls.single.virtualizer, closeTo(0.75, 0.001));
        expect(spyEffects.calls.single.reverbPreset, greaterThan(0));
        expect(
          justAudioMock.callsFor('androidLoudnessEnhancerSetTargetGain').lastOrNull?.args['targetGain'] ?? 0.0,
          0.0,
        );
      },
    );

    testWidgets(
      'REGRESSION-FIX: PlayerEffectsTab syncs speed/pitch through advancedPlaybackSettingsProvider and updates reverb',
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

        await tester.tap(find.text('Slowed + Reverb'));
        await tester.pumpAndSettle();

        expect(fakePlayer.currentState.speed, closeTo(0.85, 0.001));
        expect(fakePlayer.currentState.pitch, lessThan(1.0));
        expect(
          capturedRef.read(equalizerStateProvider).requireValue.reverb,
          closeTo(0.45, 0.001),
        );

        final adv = capturedRef.read(advancedPlaybackSettingsProvider);
        expect(adv.playbackSpeed, closeTo(0.85, 0.001));
        expect(adv.pitch, lessThan(1.0));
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
      'REGRESSION-FIX: autoPlay=false suppresses auto-play in playQueue and rememberQueue/defaultShuffle/defaultRepeat/enableNotification sync cleanly',
      () async {
        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            settingsRepositoryProvider.overrideWithValue(settingsRepo),
          ],
        );
        addTearDown(() async {
          container.dispose();
          await playerService.applyPlaybackSettings(
            resumePlayback: true,
            rememberQueue: true,
            defaultShuffle: false,
            defaultRepeat: 'off',
            autoPlay: true,
            enableNotification: true,
          );
        });

        final initial = await container.read(playbackSettingsProvider.future);
        expect(initial.resumePlayback, isTrue);
        expect(initial.autoPlay, isTrue);
        expect(initial.rememberQueue, isTrue);
        expect(initial.defaultShuffle, isFalse);
        expect(initial.defaultRepeat, 'off');
        expect(initial.enableNotification, isTrue);

        final notifier = container.read(playbackSettingsProvider.notifier);

        await playerService.setQueue([_makeSong('q1'), _makeSong('q2')]);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('player_saved_queue'), isNotNull);

        await notifier.toggleResumePlayback();
        await notifier.toggleAutoPlay();
        await notifier.toggleEnableNotification();

        final persisted = await settingsRepo.getPlaybackSettings();
        expect(persisted.resumePlayback, isFalse);
        expect(persisted.autoPlay, isFalse);
        expect(persisted.enableNotification, isFalse);

        // autoPlay == false prevents playQueue() from starting playback automatically
        justAudioMock.clearCalls();
        await playerService.playQueue([_makeSong('auto_play_check')]);
        expect(justAudioMock.callsFor('play'), isEmpty);

        // rememberQueue=false clears saved queue; defaultShuffle & defaultRepeat mutate player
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
      'REGRESSION-FIX: MusicLibraryService.scanDevice falls back to on_audio_query on empty [] or SCAN_ERROR',
      () async {
        final validAudio = File('${tempDir.path}/valid_track.mp3')
          ..writeAsBytesSync([1, 2, 3, 4]);
        final unsupportedFile = File('${tempDir.path}/notes.txt')
          ..writeAsStringSync('ignore me');
        final missingAudioPath = '${tempDir.path}/deleted.mp3';

        var mediaScannerCalled = 0;
        var audioQueryCalled = 0;
        var throwScanError = false;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.example.paws_music/media_scanner'),
          (call) async {
            mediaScannerCalled++;
            if (throwScanError) {
              throw PlatformException(code: 'SCAN_ERROR', message: 'boom');
            }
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

        // Case 1: Native MediaStore returns empty [] -> falls back to on_audio_query
        final service = MusicLibraryService(
          songRepo,
          checkPermission: () async => true,
          isAndroidOverride: true,
        );
        final scanned = await service.scanDevice();

        expect(mediaScannerCalled, 1);
        expect(audioQueryCalled, 1);
        expect(scanned, hasLength(1));
        expect(scanned.first.title, 'valid_track');
        expect(scanned.first.artist, 'Unknown Artist');
        expect(scanned.first.album, 'Unknown Album');
        expect(scanned.first.genre, 'Unknown Genre');
        final stored = await songRepo.getAllSongs();
        expect(stored, hasLength(1));

        // Case 2: Native MediaStore throws SCAN_ERROR -> also falls back to on_audio_query
        throwScanError = true;
        final scannedAfterError = await service.scanDevice();
        expect(mediaScannerCalled, 2);
        expect(audioQueryCalled, 2);
        expect(scannedAfterError, hasLength(1));
      },
    );

    test(
      'REGRESSION-FIX: SongRepository.upsertSongs preserves user metadata (isFavorite, playCount, lastPlayed, custom tags)',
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
        expect(afterRescan!.isFavorite, isTrue);
        expect(afterRescan.playCount, 7);
        expect(afterRescan.lastPlayed, playedAt);
        expect(afterRescan.title, 'User Edited Title');
        expect(afterRescan.artist, 'User Edited Artist');
        expect(afterRescan.album, 'User Edited Album');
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
      'REGRESSION-FIX: YouTubeInnerTubeService 401/403 emits authExpired, marks ytmAuthExpiredProvider, and clears invalid session',
      () async {
        const syntheticSession = YouTubeAccountSession(
          cookie: 'SAPISID=synthetic_sapisid_value; SID=synthetic_sid_value',
          visitorData: 'synthetic_visitor_id',
        );

        // HTTP 401 expires auth immediately; HTTP 403 retries without expiring auth.
        final innerTube401 = YouTubeInnerTubeService(
          client: MockClient(
            (_) async => http.Response('{"error":"unauthorized"}', 401),
          ),
        );
        addTearDown(innerTube401.close);

        await expectLater(
          innerTube401.getAccountInfo(syntheticSession),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.statusCode, 'statusCode', 401)
                .having((e) => e.isAuthExpired, 'isAuthExpired', isTrue),
          ),
        );

        final innerTube403 = YouTubeInnerTubeService(
          client: MockClient(
            (_) async => http.Response('{"error":"forbidden"}', 403),
          ),
          delayFn: (_) async {},
        );
        addTearDown(innerTube403.close);

        await expectLater(
          innerTube403.getAccountInfo(syntheticSession),
          throwsA(
            isA<YouTubeInnerTubeException>()
                .having((e) => e.statusCode, 'statusCode', 403)
                .having((e) => e.isAuthExpired, 'isAuthExpired', isFalse),
          ),
        );

        final authService = YouTubeAuthService(
          secureStorage: InMemoryYouTubeSecureStorage(),
        );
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
        expect(container.read(ytmAuthExpiredProvider), isFalse);

        await container.read(ytmAccountProvider.notifier).refreshProfile();
        await Future<void>.delayed(Duration.zero);

        expect(container.read(ytmAuthExpiredProvider), isTrue);
        expect(container.read(ytmAccountProvider).asData?.value, isNull);
      },
    );

    test(
      'REGRESSION-FIX: YouTubeAuthService stores cookies in secure storage (not SharedPreferences), migrates legacy plaintext, and purges corrupt JSON',
      () async {
        final secureStorage = InMemoryYouTubeSecureStorage();
        final authService = YouTubeAuthService(secureStorage: secureStorage);
        const syntheticSession = YouTubeAccountSession(
          cookie: 'SAPISID=synthetic_cookie_token; SID=synthetic_sid',
          visitorData: 'synthetic_vd',
          accountName: 'Test User',
        );

        await authService.saveSession(syntheticSession);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('ytm_account_session_v1'), isNull);
        expect(
          await secureStorage.read('ytm_account_session_v1'),
          contains('SAPISID=synthetic_cookie_token'),
        );

        final loaded = await authService.loadSession();
        expect(loaded, isNotNull);
        expect(loaded!.cookie, syntheticSession.cookie);

        // Migrate legacy plaintext SharedPreferences entry & remove plaintext key
        await authService.clearSession();
        await prefs.setString(
          'ytm_account_session_v1',
          jsonEncode(syntheticSession.toJson()),
        );
        final migrated = await authService.loadSession();
        expect(migrated?.cookie, syntheticSession.cookie);
        expect(prefs.getString('ytm_account_session_v1'), isNull);
        expect(
          await secureStorage.read('ytm_account_session_v1'),
          isNotNull,
        );

        // Corrupt JSON is purged cleanly
        await secureStorage.write('ytm_account_session_v1', '{invalid_json');
        expect(await authService.loadSession(), isNull);
        expect(await secureStorage.read('ytm_account_session_v1'), isNull);

        // Valid JSON missing SAPISID is purged cleanly
        final missingSapisid = jsonEncode({'cookie': 'SID=only_sid'});
        await secureStorage.write('ytm_account_session_v1', missingSapisid);
        expect(await authService.loadSession(), isNull);
        expect(await secureStorage.read('ytm_account_session_v1'), isNull);
      },
    );

    test(
      'REGRESSION-FIX: YouTubeBackend.resolveStream(forceRefresh: true) bypasses YouTubeMusicService cache and fetches fresh URL',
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

        final forced = await backend.resolveStream(
          'vid_dual_cache',
          forceRefresh: true,
        );
        expect(forced.url, 'https://cdn.example.com/stream_v2.m4a');
        expect(playerCalls, 2);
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
      'REGRESSION-FIX: AppUpdateService fails closed on null storage check and null verified versionCode, and pins GitHub URLs',
      () async {
        final manifest = makeManifest();
        const currentVersion = AppVersionInfo(
          packageName: 'com.example.paws_music',
          versionName: '1.6.0',
          versionCode: 10,
        );

        // GitHub host pinning
        expect(
          UpdateManifest.isValidUpdateUrl(
            'https://github.com/quocdv-cat/paws_music/releases/download/v1.7.0/app.apk',
          ),
          isTrue,
        );
        expect(
          UpdateManifest.isValidUpdateUrl('https://evil.example.com/app.apk'),
          isFalse,
        );

        // Case 1: availableBytes == null fails closed -> insufficientStorage
        final nullStorageSvc = AppUpdateService(
          clientFactory: () => MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(sampleBytes),
              200,
              contentLength: sampleBytes.length,
            ),
          ),
          bridge: _FakeAndroidUpdateBridge(
            availableBytes: null,
          ),
          cacheDirProvider: () async => tempDir,
        );

        await expectLater(
          nullStorageSvc.downloadAndVerifyApk(
            manifest: manifest,
            currentVersion: currentVersion,
            onProgress: (_, _, _) {},
          ),
          throwsA(
            isA<AppUpdateException>().having(
              (e) => e.type,
              'type',
              UpdateErrorType.insufficientStorage,
            ),
          ),
        );

        // Case 2: pkgVerify.versionCode == null fails closed -> incompatibleApk
        final nullVersionSvc = AppUpdateService(
          clientFactory: () => MockClient.streaming(
            (_, _) async => http.StreamedResponse(
              Stream.value(sampleBytes),
              200,
              contentLength: sampleBytes.length,
            ),
          ),
          bridge: _FakeAndroidUpdateBridge(
            availableBytes: 500 * 1024 * 1024,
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

        await expectLater(
          nullVersionSvc.downloadAndVerifyApk(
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

    testWidgets(
      'REGRESSION-FIX: AppUpdateDialog blocks dismissing a mandatory update on UpdateStatus.error',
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
        expect(find.text('Close'), findsNothing);
        expect(find.text('Retry'), findsOneWidget);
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
      'REGRESSION-FIX: SmoothPlaybackPositionScope resets position to Duration.zero on track change',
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

        fakePlayer.emit(
          fakePlayer.currentState.copyWith(
            currentSong: songB,
            currentIndex: 1,
          ),
        );
        await tester.pump();

        expect(capturedController.trackId, 'track_b');
        expect(capturedController.value, Duration.zero);
      },
    );

    testWidgets(
      'REGRESSION-FIX: Zero duplicate Hero tag collision between SongListTile and MiniPlayer inside AppShell',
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

        // Only MiniPlayer holds Hero(tag: 'artwork-hero_dup_1')
        final matchingHeroes = tester
            .widgetList<Hero>(find.byType(Hero))
            .where((h) => h.tag == 'artwork-hero_dup_1')
            .toList();
        expect(matchingHeroes, hasLength(1));

        // Pushing PlayerScreen succeeds with zero Hero collisions
        router.push(AppRoutes.player);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'REGRESSION-FIX: Reduce Motion toggle drives AppMotion, GlassContainer, ShimmerSkeleton, and AudioVisualizerBars',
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

        final animatedContainer = tester.widget<AnimatedContainer>(
          find.descendant(
            of: find.byType(GlassContainer),
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(animatedContainer.duration, Duration.zero);
        expect(tester.binding.transientCallbackCount, 0);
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
      'REGRESSION-FIX: Deleting song cascades across PlaylistEntries, RecentlyPlayedHistory, and PlaybackPositions',
      () async {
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

        await songRepo.deleteSong('db_s1');

        final orphanEntries = await (db.select(db.playlistEntries)
              ..where((t) => t.songId.equals('db_s1')))
            .get();
        final orphanHistory = await (db.select(db.recentlyPlayedHistory)
              ..where((t) => t.songId.equals('db_s1')))
            .get();
        final orphanPositions = await (db.select(db.playbackPositions)
              ..where((t) => t.songId.equals('db_s1')))
            .get();

        expect(orphanEntries, isEmpty);
        expect(orphanHistory, isEmpty);
        expect(orphanPositions, isEmpty);

        final rawCount = await playlistRepo.getPlaylistSongCount(playlistId);
        final withSongs = await playlistRepo.getPlaylistWithSongs(playlistId);
        expect(rawCount, 1);
        expect(withSongs!.songs, hasLength(1));
        expect(withSongs.songs.single.id, 'db_s2');
      },
    );

    test(
      'REGRESSION-FIX (H-19): AppDatabase v2->v3 migration cleans orphaned child rows and enables CASCADE delete',
      () async {
        final migratedDb = AppDatabase.forTesting(
          NativeDatabase.memory(
            setup: (rawDb) {
              rawDb.execute('''
                CREATE TABLE music_songs (
                  id TEXT NOT NULL PRIMARY KEY,
                  title TEXT NOT NULL,
                  artist TEXT NOT NULL DEFAULT 'Unknown Artist',
                  album TEXT NOT NULL DEFAULT 'Unknown Album',
                  album_artist TEXT NOT NULL DEFAULT 'Unknown Artist',
                  genre TEXT NOT NULL DEFAULT 'Unknown Genre',
                  year INTEGER NOT NULL DEFAULT 0,
                  track_number INTEGER NOT NULL DEFAULT 0,
                  disc_number INTEGER NOT NULL DEFAULT 0,
                  duration INTEGER NOT NULL DEFAULT 0,
                  file_path TEXT NOT NULL,
                  file_name TEXT NOT NULL,
                  format TEXT NOT NULL DEFAULT 'UNKNOWN',
                  bitrate INTEGER NOT NULL DEFAULT 0,
                  sample_rate INTEGER NOT NULL DEFAULT 0,
                  file_size INTEGER NOT NULL DEFAULT 0,
                  artwork_path TEXT,
                  date_added INTEGER NOT NULL DEFAULT 0,
                  last_played INTEGER,
                  play_count INTEGER NOT NULL DEFAULT 0,
                  is_favorite INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE playlists (
                  id TEXT NOT NULL PRIMARY KEY,
                  name TEXT NOT NULL,
                  description TEXT NOT NULL DEFAULT '',
                  cover TEXT,
                  created_at INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE playlist_entries (
                  playlist_id TEXT NOT NULL,
                  song_id TEXT NOT NULL,
                  position INTEGER NOT NULL DEFAULT 0,
                  PRIMARY KEY (playlist_id, song_id)
                );
                CREATE TABLE recently_played_history (
                  id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
                  song_id TEXT NOT NULL,
                  played_at INTEGER NOT NULL DEFAULT 0
                );
                CREATE TABLE playback_positions (
                  song_id TEXT NOT NULL PRIMARY KEY,
                  position_ms INTEGER NOT NULL DEFAULT 0,
                  last_updated INTEGER NOT NULL DEFAULT 0
                );
                INSERT INTO music_songs (id, title, file_path, file_name)
                  VALUES ('valid_v2', 'Valid V2', '/v2.mp3', 'v2.mp3');
                INSERT INTO playlists (id, name) VALUES ('pl_v2', 'V2 Mix');
                INSERT INTO playlist_entries (playlist_id, song_id, position)
                  VALUES ('pl_v2', 'valid_v2', 0), ('pl_v2', 'orphan_v2', 1);
                INSERT INTO recently_played_history (song_id, played_at)
                  VALUES ('valid_v2', 100), ('orphan_v2', 200);
                INSERT INTO playback_positions (song_id, position_ms, last_updated)
                  VALUES ('valid_v2', 5000, 100), ('orphan_v2', 9000, 200);
                PRAGMA user_version = 2;
              ''');
            },
          ),
        );
        addTearDown(migratedDb.close);

        // Trigger migration & check valid vs orphaned rows
        final entriesAfter = await migratedDb.select(migratedDb.playlistEntries).get();
        final historyAfter = await migratedDb.select(migratedDb.recentlyPlayedHistory).get();
        final positionsAfter = await migratedDb.select(migratedDb.playbackPositions).get();

        expect(entriesAfter.map((e) => e.songId).toList(), ['valid_v2']);
        expect(historyAfter.map((e) => e.songId).toList(), ['valid_v2']);
        expect(positionsAfter.map((e) => e.songId).toList(), ['valid_v2']);

        // Confirm ON DELETE CASCADE works on upgraded v3 tables
        await (migratedDb.delete(migratedDb.musicSongs)
              ..where((t) => t.id.equals('valid_v2')))
            .go();
        expect(await migratedDb.select(migratedDb.playlistEntries).get(), isEmpty);
        expect(await migratedDb.select(migratedDb.recentlyPlayedHistory).get(), isEmpty);
        expect(await migratedDb.select(migratedDb.playbackPositions).get(), isEmpty);
      },
    );

    test(
      'REGRESSION-FIX: HistoryRepository.getRecentlyPlayedSongs deduplicates before applying LIMIT',
      () async {
        final s1 = _makeSong('hist_1');
        final s2 = _makeSong('hist_2');
        await songRepo.upsertSongs([s1, s2]);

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

        final recent = await historyRepo.getRecentlyPlayedSongs(limit: 5);
        expect(recent.map((s) => s.id).toList(), ['hist_1', 'hist_2']);

        final uniqueRecent = await historyRepo.getUniqueRecentlyPlayedSongs(
          limit: 5,
        );
        expect(uniqueRecent.map((s) => s.id).toList(), ['hist_1', 'hist_2']);
      },
    );

    test(
      'REGRESSION-FIX: BackupService.restoreFromJsonString offsets positions cleanly on pre-populated playlist',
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

        final entries = await (db.select(db.playlistEntries)
              ..where((t) => t.playlistId.equals('pl_existing')))
            .get();
        entries.sort((a, b) => a.position.compareTo(b.position));
        expect(entries, hasLength(2));
        expect(entries.map((e) => e.songId).toList(), ['bk_a', 'bk_b']);
        expect(entries.map((e) => e.position).toList(), [0, 1]);
      },
    );

    test(
      'REGRESSION-FIX (P0 #22): SQL aggregations accurately compute albums, artists, smart playlists, listening time, and detailedStatisticsProvider',
      () async {
        await songRepo.upsertSongs([
          _makeSong(
            'sql_1',
            title: 'Alpha',
            artist: '  Artist A  ',
            album: ' Album X ',
            duration: 180000,
            playCount: 5,
            isFavorite: true,
          ),
          _makeSong(
            'sql_2',
            title: 'Beta',
            artist: 'Artist A',
            album: 'Album Y',
            duration: 360000,
            playCount: 2,
          ),
          _makeSong(
            'sql_3',
            title: 'Gamma',
            artist: '',
            album: '',
            duration: 120000,
            playCount: 0,
          ),
        ]);

        final albums = await AlbumRepository(db).getAlbums();
        expect(albums.map((a) => a.name).toSet(), {'Album X', 'Album Y', 'Unknown Album'});
        expect(albums.firstWhere((a) => a.name == 'Album Y').totalDurationMs, 360000);

        final artists = await ArtistRepository(db).getArtists();
        final artistA = artists.firstWhere((a) => a.name == 'Artist A');
        expect(artistA.songCount, 2);
        expect(artistA.albumCount, 2);

        final totalMs = await historyRepo.getTotalListeningTimeMs();
        expect(totalMs, 5 * 180000 + 2 * 360000);

        final smartLists = await SmartPlaylistRepository(songRepo).getSmartPlaylists();
        final mostPlayed = smartLists.firstWhere((p) => p.type == SmartPlaylistType.mostPlayed);
        expect(mostPlayed.songs.map((s) => s.id).toList(), ['sql_1', 'sql_2']);
        final longTracks = smartLists.firstWhere((p) => p.type == SmartPlaylistType.longTracks);
        expect(longTracks.songs.map((s) => s.id).toList(), ['sql_2']);

        final container = ProviderContainer(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            songRepositoryProvider.overrideWithValue(songRepo),
            albumRepositoryProvider.overrideWithValue(AlbumRepository(db)),
            artistRepositoryProvider.overrideWithValue(ArtistRepository(db)),
            historyRepositoryProvider.overrideWithValue(historyRepo),
          ],
        );
        addTearDown(container.dispose);

        final stats = await container.read(detailedStatisticsProvider.future);
        expect(stats.totalSongs, 3);
        expect(stats.totalAlbums, 3);
        expect(stats.totalArtists, 2);
        expect(stats.totalListeningTimeMs, totalMs);
        expect(stats.mostPlayedSong?.id, 'sql_1');
        expect(stats.mostPlayedArtist?.key, 'Artist A');
        expect(stats.mostPlayedArtist?.value, 7);
        expect(stats.mostPlayedAlbum?.key, 'Album X');
        expect(stats.mostPlayedAlbum?.value, 5);
      },
    );

    test(
      'REGRESSION-FIX (P0 #30): _restoreQueueState defers online ytm:// stream resolution until explicit play()',
      () async {
        final playerSvc = AudioPlayerService.instance;
        await playerSvc.applyPlaybackSettings(
          resumePlayback: true,
          rememberQueue: true,
        );
        await playerSvc.clearQueue();
        await Future<void>.delayed(const Duration(milliseconds: 20));
        justAudioMock.clearCalls();

        final ytmSong = _makeSong(
          'ytm_cold_1',
          filePath: 'ytm://dQw4w9WgXcQ',
          duration: 213000,
        );
        SharedPreferences.setMockInitialValues({
          'player_saved_queue': jsonEncode([ytmSong.toJson()]),
          'player_saved_index': 0,
          'player_saved_position_ms': 42000,
        });
        final prefs = await SharedPreferences.getInstance();

        await playerSvc.restoreQueueStateForTest(prefs);

        // Must NOT trigger just_audio load or network resolution during startup restore
        expect(justAudioMock.callsFor('load'), isEmpty);
        expect(playerSvc.currentState.currentSong?.id, 'ytm_cold_1');
        expect(playerSvc.currentState.position, const Duration(seconds: 42));
        expect(playerSvc.currentState.processingState, ProcessingState.idle);

        await playerSvc.clearQueue();
      },
    );
  });
}

class _SpyAudioEffectsDelegate implements NativeAudioEffectsDelegate {
  final List<
      ({
        bool enabled,
        double bassBoost,
        double virtualizer,
        int reverbPreset,
      })> calls = [];

  @override
  Future<AudioEffectsCapabilities> attachSession(int audioSessionId) async {
    return const AudioEffectsCapabilities(
      bassBoostSupported: true,
      virtualizerSupported: true,
      reverbSupported: true,
      isHardwareSupported: true,
      hasProbedHardware: true,
    );
  }

  @override
  Future<AudioEffectsCapabilities> setEffects({
    required bool enabled,
    required double bassBoost,
    required double virtualizer,
    required int reverbPreset,
  }) async {
    calls.add((
      enabled: enabled,
      bassBoost: bassBoost,
      virtualizer: virtualizer,
      reverbPreset: reverbPreset,
    ));
    return const AudioEffectsCapabilities(
      bassBoostSupported: true,
      virtualizerSupported: true,
      reverbSupported: true,
      isHardwareSupported: true,
      hasProbedHardware: true,
    );
  }

  @override
  Future<void> release() async {}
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
