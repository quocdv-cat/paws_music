import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Deterministic async condition waiter to replace brittle fixed
/// `Future.delayed(...)` sleeps under parallel (`-j 2`) test execution.
Future<void> waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
  Duration poll = const Duration(milliseconds: 5),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(
        reason ?? 'Timed out waiting for async test condition after $timeout',
      );
    }
    await pumpEventQueue(times: 5);
    if (predicate()) break;
    await Future<void>.delayed(poll);
  }
}

/// Async variant of [waitUntil] for conditions that query Drift / SQLite or
/// other asynchronous state.
Future<void> waitUntilAsync(
  Future<bool> Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
  Duration poll = const Duration(milliseconds: 5),
  String? reason,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!await predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(
        reason ?? 'Timed out waiting for async test condition after $timeout',
      );
    }
    await pumpEventQueue(times: 5);
    if (await predicate()) break;
    await Future<void>.delayed(poll);
  }
}

/// Safely deletes a temporary test directory, retrying briefly on Windows
/// `PathAccessException` (`errno = 32`) when background async file writes are
/// still releasing their OS handle during teardown.
Future<void> deleteTempDirSafely(Directory dir) async {
  for (var attempt = 0; attempt < 10; attempt++) {
    if (!await dir.exists()) return;
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt == 9) rethrow;
      await pumpEventQueue(times: 10);
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
  }
}

/// Shared MethodChannel + EventChannel mock for `just_audio` & `audio_session`.
/// Registers per-instance player channels (`com.ryanheise.just_audio.methods.<id>`,
/// `.events.<id>`, `.data.<id>`) so tests calling `AudioPlayerService` never
/// emit swallowed `MissingPluginException` errors.
class JustAudioTestMock {
  JustAudioTestMock({
    this.defaultLoadDuration = const Duration(minutes: 3),
    this.respectInitialIndex = false,
    this.defaultBufferedPositionMicros = 0,
  });

  Duration defaultLoadDuration;
  final bool respectInitialIndex;
  final int defaultBufferedPositionMicros;
  int? defaultAndroidAudioSessionId = 1;
  bool holdPlayUntilPaused = false;
  bool emitLoadingOnLoad = false;
  bool emitEventChannelErrorOnLoadFailure = false;

  Completer<void>? pendingLoadCompleter;
  void Function()? onLoadStarted;

  Completer<void>? pendingSeekCompleter;
  void Function(Duration position)? onSeekStarted;

  void Function()? onPlayCalled;
  void Function()? onPauseCalled;

  bool Function(String uri)? shouldFailLoadUri;

  final List<({String playerId, String method, dynamic args})> recordedCalls =
      [];
  final List<String> playerIds = [];
  final List<String> loadedUris = [];
  final List<double> volumeHistory = [];
  final List<Duration> recordedSeeks = [];

  final Map<String, MockStreamHandlerEventSink> _eventSinks = {};
  final Map<String, MockStreamHandlerEventSink> _dataSinks = {};
  final Map<String, int> _currentIndices = {};
  final Map<String, Completer<void>> _pendingPlayCompleters = {};

  String? lastInitializedPlayerId;
  int currentPlayerIndex = 0;

  int currentIndexFor(String playerId) => _currentIndices[playerId] ?? 0;

  void resetHooks() {
    defaultLoadDuration = const Duration(minutes: 3);
    holdPlayUntilPaused = false;
    emitLoadingOnLoad = false;
    emitEventChannelErrorOnLoadFailure = false;
    pendingLoadCompleter = null;
    onLoadStarted = null;
    pendingSeekCompleter = null;
    onSeekStarted = null;
    onPlayCalled = null;
    onPauseCalled = null;
    shouldFailLoadUri = null;
    recordedCalls.clear();
    loadedUris.clear();
    volumeHistory.clear();
    recordedSeeks.clear();
  }

  void completeAllPendingPlays() {
    final completers = _pendingPlayCompleters.values.toList(growable: false);
    _pendingPlayCompleters.clear();
    for (final c in completers) {
      if (!c.isCompleted) {
        c.complete();
      }
    }
  }

  void _completePendingPlay(String playerId) {
    final completer = _pendingPlayCompleters.remove(playerId);
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  static String _extractActiveUri(Map<dynamic, dynamic>? args) {
    final msg = args?['audioSource'] ?? args?['audioSourceMessage'];
    final initialIdx = (args?['initialIndex'] as int?) ?? 0;
    if (msg is Map) {
      if (msg['type'] == 'concatenating') {
        final children =
            (msg['children'] ?? msg['audioSources']) as List<dynamic>?;
        if (children != null &&
            initialIdx >= 0 &&
            initialIdx < children.length) {
          final active = children[initialIdx];
          if (active is Map && active['uri'] is String) {
            return active['uri'] as String;
          }
        }
      }
      if (msg['uri'] is String) {
        return msg['uri'] as String;
      }
    }
    return '';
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
          playerIds.add(playerId);
          _currentIndices[playerId] = 0;
          _registerPlayerChannels(playerId);
          return null;
        }
        if (call.method == 'disposePlayer') {
          final args = call.arguments as Map<dynamic, dynamic>?;
          final playerId = args?['id'] as String?;
          if (playerId != null) {
            _completePendingPlay(playerId);
          }
          return {};
        }
        if (call.method == 'disposeAllPlayers') {
          completeAllPendingPlays();
          return {};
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
            final activeUri = _extractActiveUri(loadArgs);
            loadedUris.add(activeUri);
            if (shouldFailLoadUri?.call(activeUri) == true) {
              if (emitEventChannelErrorOnLoadFailure) {
                emitPlaybackError(
                  playerId,
                  errorCode: 2005,
                  message:
                      'Source error: FileNotFoundException ENOENT ($activeUri)',
                  currentIndex: initialIdx,
                );
              }
              throw PlatformException(
                code: '0',
                message:
                    'Source error: FileNotFoundException ENOENT ($activeUri)',
              );
            }
            _currentIndices[playerId] = initialIdx;
            currentPlayerIndex = initialIdx;
            if (emitLoadingOnLoad) {
              emitPlaybackEvent(
                playerId,
                processingStateIndex: 1, // ProcessingStateMessage.loading
                currentIndex: initialIdx,
              );
            }
            onLoadStarted?.call();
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
            onPlayCalled?.call();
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
            onPauseCalled?.call();
            return {};

          case 'stop':
            emitDataEvent(playerId, playing: false);
            _completePendingPlay(playerId);
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 0, // idle
              updatePositionMicros: 0,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: respectInitialIndex
                  ? (_currentIndices[playerId] ?? 0)
                  : 0,
            );
            return {};

          case 'seek':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final posMicros = (args?['position'] as int?) ?? 0;
            final targetIdx = respectInitialIndex
                ? ((args?['index'] as int?) ?? (_currentIndices[playerId] ?? 0))
                : 0;
            _currentIndices[playerId] = targetIdx;
            currentPlayerIndex = targetIdx;
            final seekDuration = Duration(microseconds: posMicros);
            recordedSeeks.add(seekDuration);
            onSeekStarted?.call(seekDuration);
            final seekGate = pendingSeekCompleter;
            if (seekGate != null) {
              await seekGate.future;
            }
            emitPlaybackEvent(
              playerId,
              processingStateIndex: 3,
              updatePositionMicros: posMicros,
              durationMicros: defaultLoadDuration.inMicroseconds,
              currentIndex: targetIdx,
            );
            return {};

          case 'setVolume':
            final args = call.arguments as Map<dynamic, dynamic>?;
            final vol = (args?['volume'] as num?)?.toDouble();
            if (vol != null) volumeHistory.add(vol);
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

  void emitPosition(
    Duration pos, {
    String? playerId,
    int processingStateIndex = 3,
    int? bufferedPositionMicros,
  }) {
    final targetId =
        playerId ?? (playerIds.isNotEmpty ? playerIds.last : lastInitializedPlayerId);
    if (targetId == null) return;
    emitPlaybackEvent(
      targetId,
      processingStateIndex: processingStateIndex,
      updatePositionMicros: pos.inMicroseconds,
      bufferedPositionMicros: bufferedPositionMicros ?? defaultBufferedPositionMicros,
      durationMicros: defaultLoadDuration.inMicroseconds,
      currentIndex: currentIndexFor(targetId),
    );
  }

  void emitPlaybackEvent(
    String playerId, {
    int processingStateIndex = 3,
    int updatePositionMicros = 0,
    int? bufferedPositionMicros,
    int? durationMicros,
    int? currentIndex,
    int? androidAudioSessionId,
    bool useDefaultAudioSessionId = true,
  }) {
    if (currentIndex != null) {
      _currentIndices[playerId] = currentIndex;
      currentPlayerIndex = currentIndex;
    }
    if (processingStateIndex == 4) {
      _completePendingPlay(playerId);
    }
    try {
      _eventSinks[playerId]?.success({
        'processingState': processingStateIndex,
        'updateTime': DateTime.now().millisecondsSinceEpoch,
        'updatePosition': updatePositionMicros,
        'bufferedPosition':
            bufferedPositionMicros ?? defaultBufferedPositionMicros,
        'duration': durationMicros,
        'icyMetadata': null,
        'currentIndex': currentIndex,
        'androidAudioSessionId': useDefaultAudioSessionId
            ? (androidAudioSessionId ?? defaultAndroidAudioSessionId)
            : androidAudioSessionId,
      });
    } catch (_) {}
  }

  void emitPlaybackError(
    String playerId, {
    int errorCode = 2005,
    String message = 'Source error: FileNotFoundException ENOENT',
    int? currentIndex,
  }) {
    emitDataEvent(playerId, playing: false);
    try {
      _eventSinks[playerId]?.success({
        'processingState': 0, // idle
        'updateTime': DateTime.now().millisecondsSinceEpoch,
        'updatePosition': 0,
        'bufferedPosition': 0,
        'duration': null,
        'icyMetadata': null,
        'currentIndex': currentIndex ?? _currentIndices[playerId],
        'androidAudioSessionId': defaultAndroidAudioSessionId,
        'errorCode': errorCode,
        'errorMessage': message,
      });
    } catch (_) {}
  }

  void emitDataEvent(String playerId, {bool? playing, double? volume}) {
    try {
      _dataSinks[playerId]?.success({
        'playing': ?playing,
        'volume': ?volume,
      });
    } catch (_) {}
  }

  List<({String playerId, String method, dynamic args})> callsFor(
    String method,
  ) =>
      recordedCalls.where((c) => c.method == method).toList();

  void clearCalls() {
    recordedCalls.clear();
    volumeHistory.clear();
    recordedSeeks.clear();
  }
}
