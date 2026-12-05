import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paws_music/core/services/audio/audio_player_service.dart';
import 'package:paws_music/core/services/audio/equalizer_service.dart';
import 'package:paws_music/core/services/audio/native_audio_effects_service.dart';
import 'package:paws_music/core/theme/app_theme.dart';
import 'package:paws_music/models/song.dart';
import 'package:paws_music/providers/advanced_features_provider.dart';
import 'package:paws_music/providers/player_provider.dart';
import 'package:paws_music/screens/equalizer/equalizer_screen.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeLocalSong(int idx, {int durationMs = 180000}) {
  return Song(
    id: 'local_$idx',
    title: 'Local Track $idx',
    artist: 'Artist $idx',
    album: 'Album',
    albumArtist: 'Artist $idx',
    genre: 'Electronic',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: durationMs,
    filePath: '/storage/emulated/0/Music/track_$idx.flac',
    fileName: 'track_$idx.flac',
    format: 'FLAC',
    bitrate: 1411,
    sampleRate: 44100,
    fileSize: 20000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

Song _makeYtmSong(int idx) {
  return Song(
    id: 'ytm_$idx',
    title: 'YTM Track $idx',
    artist: 'YTM Artist',
    album: 'YTM Album',
    albumArtist: 'YTM Artist',
    genre: 'Pop',
    year: 2026,
    trackNumber: idx + 1,
    discNumber: 1,
    duration: 210000,
    filePath: 'ytm://vid_$idx',
    fileName: 'vid_$idx',
    format: 'OPUS',
    bitrate: 160,
    sampleRate: 48000,
    fileSize: 4000000,
    artworkPath: null,
    dateAdded: DateTime(2026, 1, 1),
    playCount: 0,
    isFavorite: false,
  );
}

class _GaplessAwareJustAudioMock {
  final List<({String playerId, String method, dynamic args})> calls = [];
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final List<String> playerIds = [];
  int currentPlayerIndex = 0;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          playerIds.add(playerId);
          _registerPlayer(playerId);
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

  void _registerPlayer(String playerId) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      MethodChannel('com.ryanheise.just_audio.methods.$playerId'),
      (call) async {
        calls.add((playerId: playerId, method: call.method, args: call.arguments));
        switch (call.method) {
          case 'load':
            final args = call.arguments as Map<dynamic, dynamic>?;
            currentPlayerIndex = (args?['initialIndex'] as int?) ?? 0;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              durationMicros: const Duration(minutes: 3).inMicroseconds,
              currentIndex: currentPlayerIndex,
            );
            return {'duration': const Duration(minutes: 3).inMicroseconds};
          case 'play':
            _dataSinks[playerId]?.success({'playing': true});
            return {};
          case 'pause':
            _dataSinks[playerId]?.success({'playing': false});
            return {};
          case 'stop':
            _dataSinks[playerId]?.success({'playing': false});
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 0,
              updatePositionMicros: 0,
              currentIndex: currentPlayerIndex,
            );
            return {};
          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            final idx = (args?['index'] as int?) ?? currentPlayerIndex;
            currentPlayerIndex = idx;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: const Duration(minutes: 3).inMicroseconds,
              currentIndex: idx,
            );
            return {};
          default:
            return {};
        }
      },
    );

    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.events.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _eventSinks[playerId] = events,
        onCancel: (_) => _eventSinks.remove(playerId),
      ),
    );
    messenger.setMockStreamHandler(
      EventChannel('com.ryanheise.just_audio.data.$playerId'),
      MockStreamHandler.inline(
        onListen: (_, events) => _dataSinks[playerId] = events,
        onCancel: (_) => _dataSinks.remove(playerId),
      ),
    );
  }

  void emitPlaybackEvent(
    String playerId, {
    int processingStateIndex = 3,
    int updatePositionMicros = 0,
    int? durationMicros,
    int? currentIndex,
  }) {
    if (currentIndex != null) {
      currentPlayerIndex = currentIndex;
    }
    _eventSinks[playerId]?.success({
      'processingState': processingStateIndex,
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'updatePosition': updatePositionMicros,
      'bufferedPosition': 0,
      'duration': durationMicros,
      'icyMetadata': null,
      'currentIndex': currentIndex,
      'androidAudioSessionId': 1,
    });
  }

  List<({String playerId, String method, dynamic args})> callsFor(String m) =>
      calls.where((c) => c.method == m).toList();

  void clear() => calls.clear();
}

class _CountingEqualizerService extends EqualizerService {
  _CountingEqualizerService() : super.forTesting();

  int saveCalls = 0;
  final List<EqualizerState> savedStates = [];

  @override
  Future<void> saveState(EqualizerState state) async {
    saveCalls++;
    savedStates.add(state);
    await super.saveState(state);
  }
}

class _TestAudioPlayerService implements AudioPlayerService {
  _TestAudioPlayerService({EqualizerDeviceParams? initialParams})
      : _deviceParamsSubject = BehaviorSubject<EqualizerDeviceParams>.seeded(
          initialParams ?? const EqualizerDeviceParams(),
        );

  final BehaviorSubject<PlayerStateModel> _stateSubject =
      BehaviorSubject<PlayerStateModel>.seeded(const PlayerStateModel());
  final BehaviorSubject<AudioEffectsStatus> _effectsSubject =
      BehaviorSubject<AudioEffectsStatus>.seeded(const AudioEffectsStatus());
  final BehaviorSubject<EqualizerDeviceParams> _deviceParamsSubject;

  final List<EqualizerState> appliedStates = [];

  @override
  Stream<PlayerStateModel> get stateStream => _stateSubject.stream;

  @override
  PlayerStateModel get currentState => _stateSubject.value;

  @override
  Stream<AudioEffectsStatus> get effectsStatusStream => _effectsSubject.stream;

  @override
  AudioEffectsStatus get currentEffectsStatus => _effectsSubject.value;

  @override
  Stream<EqualizerDeviceParams> get equalizerDeviceParamsStream =>
      _deviceParamsSubject.stream;

  @override
  EqualizerDeviceParams get currentEqualizerDeviceParams =>
      _deviceParamsSubject.value;

  void emitDeviceParams(EqualizerDeviceParams params) {
    _deviceParamsSubject.add(params);
  }

  @override
  Future<void> applyEqualizerState(EqualizerState eqState) async {
    appliedStates.add(eqState);
  }

  @override
  void dispose() {
    _stateSubject.close();
    _effectsSubject.close();
    _deviceParamsSubject.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockJustAudio = _GaplessAwareJustAudioMock();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    mockJustAudio.install();
    AudioPlayerService.instance;
    await AudioPlayerService.instance.ensureInitialized();
  });

  group('P1 #1: Full Local Gapless Playback', () {
    late AudioPlayerService playerService;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      playerService = AudioPlayerService.instance;
      if (playerService.currentState.shuffleMode == ShuffleMode.on) {
        await playerService.toggleShuffle();
      }
      await playerService.setRepeatMode(RepeatMode.off);
      await playerService.applyAdvancedSettings(gaplessPlayback: true);
      await playerService.clearQueue();
      mockJustAudio.clear();
    });

    test(
      'loads full contiguous local queue (<= 20) and syncs gapless slot transitions without calling load again',
      () async {
        final songs = List.generate(8, (i) => _makeLocalSong(i));
        await playerService.setQueue(songs, startIndex: 2);

        final loadCalls = mockJustAudio.callsFor('load');
        expect(loadCalls, hasLength(1));
        final loadArgs = loadCalls.single.args as Map<dynamic, dynamic>;
        final audioSource = loadArgs['audioSource'] as Map<dynamic, dynamic>;
        expect(audioSource['type'], 'concatenating');
        expect((audioSource['children'] as List<dynamic>), hasLength(8));
        expect(loadArgs['initialIndex'], 2);
        expect(
          playerService.windowQueueIndicesForTest,
          equals([0, 1, 2, 3, 4, 5, 6, 7]),
        );

        // Simulate natural ExoPlayer gapless transition to slot 3 and slot 4
        final playerId = mockJustAudio.playerIds.single;
        await playerService.seek(const Duration(seconds: 45));
        expect(playerService.currentState.position.inSeconds, 45);

        mockJustAudio.clear();
        mockJustAudio.emitPlaybackEvent(
          playerId,
          currentIndex: 3,
          updatePositionMicros: 0,
          durationMicros: const Duration(minutes: 4).inMicroseconds,
        );
        await Future<void>.delayed(Duration.zero);

        expect(mockJustAudio.callsFor('load'), isEmpty);
        expect(playerService.currentState.currentIndex, 3);
        expect(playerService.currentState.currentSong?.id, 'local_3');
        expect(playerService.currentState.position, Duration.zero);

        mockJustAudio.emitPlaybackEvent(
          playerId,
          currentIndex: 4,
          updatePositionMicros: 0,
          durationMicros: const Duration(minutes: 4).inMicroseconds,
        );
        await Future<void>.delayed(Duration.zero);

        expect(mockJustAudio.callsFor('load'), isEmpty);
        expect(playerService.currentState.currentIndex, 4);
        expect(playerService.currentState.currentSong?.id, 'local_4');
        expect(playerService.currentState.position, Duration.zero);
      },
    );

    test(
      'caps contiguous local gapless window at 20 tracks centered on index for >20 queues',
      () async {
        final songs = List.generate(30, (i) => _makeLocalSong(i));
        await playerService.setQueue(songs, startIndex: 15);

        final loadArgs =
            mockJustAudio.callsFor('load').single.args as Map<dynamic, dynamic>;
        final audioSource = loadArgs['audioSource'] as Map<dynamic, dynamic>;
        final children = audioSource['children'] as List<dynamic>;
        expect(children, hasLength(20));
        expect(loadArgs['initialIndex'], 10);
        expect(
          playerService.windowQueueIndicesForTest,
          equals(List.generate(20, (i) => i + 5)),
        );
      },
    );

    test(
      'falls back to 3-slot neighbor window when ytm:// track is adjacent or gapless is disabled',
      () async {
        final mixed = [
          _makeYtmSong(0),
          _makeLocalSong(1),
          _makeLocalSong(2),
          _makeLocalSong(3),
          _makeYtmSong(4),
        ];

        // Index 1 has adjacent ytm:// at index 0 -> 3-slot fallback
        await playerService.setQueue(mixed, startIndex: 1);
        var loadArgs =
            mockJustAudio.callsFor('load').last.args as Map<dynamic, dynamic>;
        var children =
            (loadArgs['audioSource'] as Map<dynamic, dynamic>)['children']
                as List<dynamic>;
        expect(children, hasLength(3));
        expect(playerService.windowQueueIndicesForTest, isEmpty);

        // Index 2 is surrounded by local1 and local3 -> contiguous local run [1, 2, 3]
        await playerService.playIndex(2);
        expect(playerService.windowQueueIndicesForTest, equals([1, 2, 3]));

        // Disabling gapless falls back to 3-slot neighbor window even on all-local queue
        await playerService.applyAdvancedSettings(gaplessPlayback: false);
        final allLocal = List.generate(6, (i) => _makeLocalSong(i));
        await playerService.setQueue(allLocal, startIndex: 2);
        loadArgs =
            mockJustAudio.callsFor('load').last.args as Map<dynamic, dynamic>;
        children =
            (loadArgs['audioSource'] as Map<dynamic, dynamic>)['children']
                as List<dynamic>;
        expect(children, hasLength(3));
        expect(playerService.windowQueueIndicesForTest, isEmpty);
      },
    );
  });

  group('P1 #6: EqualizerDeviceParams & N-band Preset Interpolation', () {
    test('formats hardware center frequencies and builds EqualizerDeviceParams', () {
      final params = EqualizerDeviceParams.fromHardware(
        minDecibels: -15.0,
        maxDecibels: 15.0,
        centerFrequenciesHz: [60.0, 230.0, 910.0, 1200.0, 3600.0, 14000.0],
      );

      expect(params.hasProbedHardware, isTrue);
      expect(params.bandCount, 6);
      expect(params.minDecibels, -15.0);
      expect(params.maxDecibels, 15.0);
      expect(
        params.bandLabels,
        equals(['60 Hz', '230 Hz', '910 Hz', '1.2 kHz', '3.6 kHz', '14 kHz']),
      );
      expect(params.defaultBands, equals([0.0, 0.0, 0.0, 0.0, 0.0, 0.0]));
    });

    test('interpolates 5-band preset smoothly to 10 bands via linear interpolation', () {
      final rock5 = EqualizerState.presets['Rock']!; // [4, 2, -1, 3, 5]
      final rock10 = interpolatePresetBands(rock5, 10);

      expect(rock10, hasLength(10));
      expect(rock10.first, closeTo(4.0, 1e-6));
      expect(rock10.last, closeTo(5.0, 1e-6));
      // Verify monotonic linear segment from index 0 (4.0) to pos 1 (2.0):
      // i=1 -> pos=4/9 -> 4.0 + (2.0 - 4.0) * (4/9) = 3.1111...
      expect(rock10[1], closeTo(4.0 + (2.0 - 4.0) * (4 / 9), 1e-6));
      // i=6 -> pos=24/9=2+2/3 -> -1.0 + (3.0 - (-1.0)) * (2/3) = 1.6667...
      expect(rock10[6], closeTo(-1.0 + 4.0 * (2 / 3), 1e-6));

      // Identity when targetCount == 5
      expect(interpolatePresetBands(rock5, 5), equals(rock5));
    });

    test('EqualizerState.fromJson preserves arbitrary N bands and extended dB bounds', () {
      final original = EqualizerState(
        enabled: true,
        currentPreset: 'Custom',
        bands: [12.5, -14.0, 0.0, 3.5, -2.0, 6.0, 8.0, 11.0, -5.0, 15.0],
        bassBoost: 0.4,
        virtualizer: 0.6,
        reverb: 0.2,
      );

      final decoded = EqualizerState.fromJson(original.toJson());
      expect(decoded.bands, hasLength(10));
      expect(
        decoded.bands,
        equals([12.5, -14.0, 0.0, 3.5, -2.0, 6.0, 8.0, 11.0, -5.0, 15.0]),
      );
    });
  });

  group('P1 #6: EqualizerNotifier Debounced Persistence & Dynamic Screen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      NativeAudioEffectsService.instance.setDelegateForTesting(null);
    });

    test(
      'debounces multiple slider drags into 1 SharedPreferences write after 300ms while applying DSP immediately',
      () async {
        final countingService = _CountingEqualizerService();
        final spyPlayer = _TestAudioPlayerService();
        final container = ProviderContainer(
          overrides: [
            equalizerServiceProvider.overrideWithValue(countingService),
            audioPlayerServiceProvider.overrideWithValue(spyPlayer),
          ],
        );
        addTearDown(() {
          container.dispose();
          spyPlayer.dispose();
        });

        await container.read(equalizerStateProvider.future);
        final notifier = container.read(equalizerStateProvider.notifier);

        // Rapid continuous slider drags
        await notifier.setBandGain(0, 1.0);
        await notifier.setBandGain(0, 2.5);
        await notifier.setBandGain(0, 4.0);
        await notifier.setBassBoost(0.5);
        await notifier.setVirtualizer(0.75);
        await notifier.setReverb(0.35);

        // DSP applied immediately on every drag, zero SharedPreferences writes yet
        expect(spyPlayer.appliedStates, hasLength(6));
        expect(spyPlayer.appliedStates.last.bands[0], 4.0);
        expect(spyPlayer.appliedStates.last.bassBoost, 0.5);
        expect(spyPlayer.appliedStates.last.virtualizer, 0.75);
        expect(spyPlayer.appliedStates.last.reverb, 0.35);
        expect(countingService.saveCalls, 0);

        // After 350ms, all 6 drags coalesce into a single persisted write
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(countingService.saveCalls, 1);
        expect(countingService.savedStates.single.bands[0], 4.0);
        expect(countingService.savedStates.single.bassBoost, 0.5);
        expect(countingService.savedStates.single.virtualizer, 0.75);
        expect(countingService.savedStates.single.reverb, 0.35);

        final prefs = await SharedPreferences.getInstance();
        final stored = prefs.getString('paws_equalizer_settings');
        expect(stored, isNotNull);

        // Immediate flush on setPreset cancels pending debounce and writes at once
        await notifier.setBandGain(1, 3.0);
        expect(countingService.saveCalls, 1);
        await notifier.setPreset('Rock');
        expect(countingService.saveCalls, 2);

        // Wait past 300ms to confirm cancelled timer does not trigger a duplicate save
        await Future<void>.delayed(const Duration(milliseconds: 350));
        expect(countingService.saveCalls, 2);
      },
    );

    test('resizeBandsIfNeeded interpolates active bands to hardware band count', () async {
      final countingService = _CountingEqualizerService();
      final spyPlayer = _TestAudioPlayerService(
        initialParams: EqualizerDeviceParams.fromHardware(
          minDecibels: -15.0,
          maxDecibels: 15.0,
          centerFrequenciesHz: [
            31,
            62,
            125,
            250,
            500,
            1000,
            2000,
            4000,
            8000,
            16000,
          ],
        ),
      );
      final container = ProviderContainer(
        overrides: [
          equalizerServiceProvider.overrideWithValue(countingService),
          audioPlayerServiceProvider.overrideWithValue(spyPlayer),
        ],
      );
      addTearDown(() {
        container.dispose();
        spyPlayer.dispose();
      });

      final initial = await container.read(equalizerStateProvider.future);
      expect(initial.bands, hasLength(10));

      final notifier = container.read(equalizerStateProvider.notifier);
      await notifier.setPreset('Rock');
      final rockState = container.read(equalizerStateProvider).requireValue;
      expect(rockState.bands, hasLength(10));
      expect(rockState.bands.first, closeTo(4.0, 1e-6));
      expect(rockState.bands.last, closeTo(5.0, 1e-6));

      await notifier.setBandGain(9, 14.0);
      expect(container.read(equalizerStateProvider).requireValue.bands[9], 14.0);
    });

    testWidgets(
      'EqualizerScreen renders dynamic 10 bands, real labels, and [-15, 15] dB slider bounds without overflow',
      (tester) async {
        final device10 = EqualizerDeviceParams.fromHardware(
          minDecibels: -15.0,
          maxDecibels: 15.0,
          centerFrequenciesHz: [
            31,
            62,
            125,
            250,
            500,
            1000,
            2000,
            4000,
            8000,
            16000,
          ],
        );
        final spyPlayer = _TestAudioPlayerService(initialParams: device10);
        addTearDown(spyPlayer.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              audioPlayerServiceProvider.overrideWithValue(spyPlayer),
              equalizerDeviceParamsProvider.overrideWith(
                (ref) => Stream.value(device10),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.oledDarkTheme,
              home: const EqualizerScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Normal · 10-band active'), findsOneWidget);
        expect(find.text('+15 dB · 0 · -15 dB'), findsOneWidget);
        expect(find.text('31 Hz'), findsOneWidget);
        expect(find.text('1 kHz'), findsOneWidget);
        expect(find.text('16 kHz'), findsOneWidget);

        // 10 EQ band sliders + 2 enhancement sliders (Bass Boost + Virtualizer)
        final bandSliders = tester
            .widgetList<Slider>(find.byType(Slider))
            .where((s) => s.min == -15.0 && s.max == 15.0)
            .toList();
        expect(bandSliders, hasLength(10));
      },
    );
  });
}
