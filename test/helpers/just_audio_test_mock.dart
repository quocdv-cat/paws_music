import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shared MethodChannel + EventChannel mock for `just_audio` & `audio_session`.
/// Registers per-instance player channels (`com.ryanheise.just_audio.methods.<id>`,
/// `.events.<id>`, `.data.<id>`) so tests calling `AudioPlayerService` never
/// emit swallowed `MissingPluginException` errors.
class JustAudioTestMock {
  JustAudioTestMock({
    this.defaultLoadDuration = const Duration(minutes: 3),
    this.respectInitialIndex = false,
  });

  final Duration defaultLoadDuration;
  final bool respectInitialIndex;
  int? defaultAndroidAudioSessionId = 1;
  bool holdPlayUntilPaused = false;
  final List<({String playerId, String method, dynamic args})> recordedCalls =
      [];
  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final Map<String, int> _currentIndices = {};
  final Map<String, Completer<void>> _pendingPlayCompleters = {};
  String? lastInitializedPlayerId;

  Completer<void>? pendingLoadCompleter;

  void _completePendingPlay(String playerId) {
    final completer = _pendingPlayCompleters.remove(playerId);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(
      const MethodChannel('com.ryanheise.just_audio.methods'),
      (call) async {
        if (call.method == 'init') {
          final args = call.arguments as Map<dynamic, dynamic>;
          final playerId = args['id'] as String;
          lastInitializedPlayerId = playerId;
          _currentIndices[playerId] = 0;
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
            final loadArgs = call.arguments as Map<dynamic, dynamic>?;
            final initialIdx = respectInitialIndex
                ? ((loadArgs?['initialIndex'] as int?) ?? 0)
                : 0;
            _currentIndices[playerId] = initialIdx;
            final completer = pendingLoadCompleter;
            if (completer != null) {
              await completer.future;
            }
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3, // ProcessingStateMessage.ready
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: initialIdx,
            );
            return {'duration': defaultLoadDuration.inMicroseconds};

          case 'play':
            emitDataEvent(playerId, playing: true);
            if (holdPlayUntilPaused) {
              _completePendingPlay(playerId);
              final completer = Completer<void>();
              _pendingPlayCompleters[playerId] = completer;
              await completer.future;
            }
            return {};

          case 'pause':
            emitDataEvent(playerId, playing: false);
            _completePendingPlay(playerId);
            return {};

          case 'stop':
            emitDataEvent(playerId, playing: false);
            _completePendingPlay(playerId);
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 0, // idle
              updatePositionMicros: 0,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: 0,
            );
            return {};

          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            final targetIdx = respectInitialIndex
                ? ((args?['index'] as int?) ?? (_currentIndices[playerId] ?? 0))
                : 0;
            _currentIndices[playerId] = targetIdx;
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: targetIdx,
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
            return {};

          case 'dispose':
            _completePendingPlay(playerId);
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
    int bufferedPositionMicros = 0,
    int? durationMicros,
    int? currentIndex,
    int? androidAudioSessionId,
    bool useDefaultAudioSessionId = true,
  }) {
    if (processingStateIndex == 4) {
      _completePendingPlay(playerId);
    }
    _eventSinks[playerId]?.success({
      'processingState': processingStateIndex,
      'updateTime': DateTime.now().millisecondsSinceEpoch,
      'updatePosition': updatePositionMicros,
      'bufferedPosition': bufferedPositionMicros,
      'duration': durationMicros,
      'icyMetadata': null,
      'currentIndex': currentIndex,
      'androidAudioSessionId': useDefaultAudioSessionId
          ? (androidAudioSessionId ?? defaultAndroidAudioSessionId)
          : androidAudioSessionId,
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
