import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/song.dart';
import '../youtube/youtube_backend.dart';
import '../youtube/youtube_music_service.dart';
import '../youtube/youtube_stream_proxy.dart';
import 'equalizer_service.dart';
import 'native_audio_effects_service.dart';

enum RepeatMode { off, all, one }

enum ShuffleMode { off, on }

/// Opt-in configuration for gentle volume fade-out / fade-in transitions
/// across track switches. Disabled by default to preserve deterministic
/// instant track switches unless explicitly enabled by the user.
@immutable
class AudioCrossfadeConfig {
  const AudioCrossfadeConfig({
    this.enabled = false,
    this.fadeOutDuration = const Duration(milliseconds: 450),
    this.fadeInDuration = const Duration(milliseconds: 600),
    this.steps = 8,
  });

  final bool enabled;
  final Duration fadeOutDuration;
  final Duration fadeInDuration;
  final int steps;

  Duration get clampedFadeOut => Duration(
        milliseconds: fadeOutDuration.inMilliseconds.clamp(0, 4000),
      );

  Duration get clampedFadeIn => Duration(
        milliseconds: fadeInDuration.inMilliseconds.clamp(0, 4000),
      );

  int get clampedSteps => steps.clamp(1, 30);

  factory AudioCrossfadeConfig.fromSeconds(int seconds) {
    final clamped = seconds.clamp(0, 12);
    if (clamped <= 0) {
      return const AudioCrossfadeConfig(enabled: false);
    }
    return AudioCrossfadeConfig(
      enabled: true,
      fadeOutDuration:
          Duration(milliseconds: (clamped * 350).clamp(180, 2500)),
      fadeInDuration:
          Duration(milliseconds: (clamped * 450).clamp(220, 3000)),
    );
  }

  AudioCrossfadeConfig copyWith({
    bool? enabled,
    Duration? fadeOutDuration,
    Duration? fadeInDuration,
    int? steps,
  }) {
    return AudioCrossfadeConfig(
      enabled: enabled ?? this.enabled,
      fadeOutDuration: fadeOutDuration ?? this.fadeOutDuration,
      fadeInDuration: fadeInDuration ?? this.fadeInDuration,
      steps: steps ?? this.steps,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is AudioCrossfadeConfig &&
        other.enabled == enabled &&
        other.fadeOutDuration == fadeOutDuration &&
        other.fadeInDuration == fadeInDuration &&
        other.steps == steps;
  }

  @override
  int get hashCode =>
      Object.hash(enabled, fadeOutDuration, fadeInDuration, steps);
}

class PlayerStateModel {
  const PlayerStateModel({
    this.currentSong,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.queue = const [],
    this.currentIndex = 0,
    this.shuffleMode = ShuffleMode.off,
    this.repeatMode = RepeatMode.off,
    this.volume = 1.0,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.processingState = ProcessingState.idle,
    this.lastError,
  });

  final Song? currentSong;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final List<Song> queue;
  final int currentIndex;
  final ShuffleMode shuffleMode;
  final RepeatMode repeatMode;
  final double volume;
  final double speed;
  final double pitch;
  final ProcessingState processingState;
  final String? lastError;

  PlayerStateModel copyWith({
    Song? currentSong,
    bool clearCurrentSong = false,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    List<Song>? queue,
    int? currentIndex,
    ShuffleMode? shuffleMode,
    RepeatMode? repeatMode,
    double? volume,
    double? speed,
    double? pitch,
    ProcessingState? processingState,
    String? lastError,
    bool clearError = false,
  }) {
    return PlayerStateModel(
      currentSong: clearCurrentSong ? null : (currentSong ?? this.currentSong),
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      shuffleMode: shuffleMode ?? this.shuffleMode,
      repeatMode: repeatMode ?? this.repeatMode,
      volume: volume ?? this.volume,
      speed: speed ?? this.speed,
      pitch: pitch ?? this.pitch,
      processingState: processingState ?? this.processingState,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

class AudioPlayerService {
  AudioPlayerService._internal() {
    _initAudioPlayer();
    _init();
  }

  static final AudioPlayerService instance = AudioPlayerService._internal();

  late final AudioPlayer _player;
  AndroidEqualizer? _androidEqualizer;
  AndroidLoudnessEnhancer? _androidLoudnessEnhancer;

  final _stateController =
      BehaviorSubject<PlayerStateModel>.seeded(const PlayerStateModel());
  Stream<PlayerStateModel> get stateStream => _stateController.stream;
  PlayerStateModel get currentState => _stateController.value;

  final _effectsStatusController =
      BehaviorSubject<AudioEffectsStatus>.seeded(const AudioEffectsStatus());
  Stream<AudioEffectsStatus> get effectsStatusStream =>
      _effectsStatusController.stream;
  AudioEffectsStatus get currentEffectsStatus => _effectsStatusController.value;

  final _equalizerDeviceParamsController =
      BehaviorSubject<EqualizerDeviceParams>.seeded(
    const EqualizerDeviceParams(),
  );
  Stream<EqualizerDeviceParams> get equalizerDeviceParamsStream =>
      _equalizerDeviceParamsController.stream;
  EqualizerDeviceParams get currentEqualizerDeviceParams =>
      _equalizerDeviceParamsController.value;

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _isDisposed = false;

  void _emitState(PlayerStateModel nextState) {
    if (_isDisposed || _stateController.isClosed) return;
    _stateController.add(nextState);
  }

  void _emitEffectsStatus(AudioEffectsStatus status) {
    if (_isDisposed || _effectsStatusController.isClosed) return;
    _effectsStatusController.add(status);
  }

  void _emitEqualizerDeviceParams(EqualizerDeviceParams params) {
    if (_isDisposed || _equalizerDeviceParamsController.isClosed) return;
    if (_equalizerDeviceParamsController.value != params) {
      _equalizerDeviceParamsController.add(params);
    }
  }

  @visibleForTesting
  void setEqualizerDeviceParamsForTest(EqualizerDeviceParams params) {
    _emitEqualizerDeviceParams(params);
  }

  // Keep internal queue and index-based shuffle order
  final List<Song> _queue = [];
  final List<Song> _shuffledOrder = [];
  final List<int> _shuffledIndices = [];
  final math.Random _random = math.Random();

  bool _rememberQueue = true;
  bool _resumePlayback = true;
  bool _autoPlay = true;
  bool _enableNotification = true;
  bool _gaplessPlayback = true;
  int _crossfadeSeconds = 0;
  AudioCrossfadeConfig _crossfadeConfig = const AudioCrossfadeConfig();
  bool _volumeNormalization = false;
  double _baseVolume = 1.0;
  StreamQuality _streamQuality = StreamQuality.high;
  bool _fadeCancelled = false;
  bool _isSleepFading = false;
  int _sleepFadeGeneration = 0;
  EqualizerState? _pendingEqualizerState;
  bool _isLoadingSource = false;
  bool _isUpdatingSource = false;
  bool _playRequestedWhileLoading = false;
  int _loadGeneration = 0;
  int _queueCallSeq = 0;

  // Startup race protection
  final Completer<void> _initCompleter = Completer<void>();
  bool _hasUserInteraction = false;
  bool _hasVolumeOverride = false;
  bool _hasShuffleOverride = false;
  bool _hasRepeatOverride = false;
  bool _hasSpeedOverride = false;
  bool _hasPitchOverride = false;
  bool _didRestoreQueueOnStartup = false;
  bool _didStartupResume = false;
  int? _pendingRestorePositionMs;

  // Audio session interruption / ducking state
  bool _isDucking = false;
  bool _wasPlayingBeforeInterruption = false;

  // Windowed ConcatenatingAudioSource tracking for just_audio_background
  static const int _maxGaplessWindowLength = 20;
  int _activeWindowSlot = 0;
  int _activeWindowLength = 0;
  List<int> _windowQueueIndices = const [];
  int _lastPositionPersistMs = -1;
  int _lastStreamRecoveryGen = -1;

  @visibleForTesting
  List<int> get windowQueueIndicesForTest =>
      List<int>.unmodifiable(_windowQueueIndices);

  static const _keySavedQueue = 'player_saved_queue';
  static const _keySavedIndex = 'player_saved_index';
  static const _keySavedPositionMs = 'player_saved_position_ms';
  static const _keyStreamQuality = 'player_stream_quality';

  // Keys shared with AdvancedPlaybackNotifier
  static const _keyAdvSpeed = 'adv_playback_speed';
  static const _keyAdvPitch = 'adv_playback_pitch';
  static const _keyAdvGapless = 'adv_gapless_playback';
  static const _keyAdvCrossfade = 'adv_crossfade_seconds';
  static const _keyAdvVolumeNorm = 'adv_volume_normalization';

  StreamQuality get streamQuality => _streamQuality;
  AudioCrossfadeConfig get crossfadeConfig => _crossfadeConfig;
  bool get isSleepFading => _isSleepFading;
  bool get autoPlay => _autoPlay;
  bool get resumePlayback => _resumePlayback;
  bool get enableNotification => _enableNotification;
  bool get gaplessPlayback => _gaplessPlayback;
  bool get hasUserInteraction => _hasUserInteraction;

  Future<void> ensureInitialized() => _initCompleter.future;

  static String _sanitizeError(Object error) {
    final text = error.toString();
    return text.replaceAllMapped(
      RegExp(r'([?&](?:sig|lsig|ip|expire|token|sapisid|key|auth)=)[^&\s]+',
          caseSensitive: false),
      (m) => '${m.group(1)}[REDACTED]',
    );
  }

  void setCrossfadeConfig(AudioCrossfadeConfig config) {
    _crossfadeConfig = config;
    if (!config.enabled) {
      _crossfadeSeconds = 0;
    } else if (_crossfadeSeconds == 0) {
      _crossfadeSeconds =
          (config.clampedFadeOut.inMilliseconds / 350).round().clamp(1, 12);
    }
  }

  Future<void> setStreamQuality(StreamQuality quality) async {
    _streamQuality = quality;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyStreamQuality, quality.name);
    } catch (_) {}
    _emitState(_stateController.value.copyWith());
  }

  void _initAudioPlayer() {
    if (!kIsWeb && Platform.isAndroid) {
      try {
        _androidEqualizer = AndroidEqualizer();
        _androidLoudnessEnhancer = AndroidLoudnessEnhancer();
        _player = AudioPlayer(
          audioPipeline: AudioPipeline(
            androidAudioEffects: [
              _androidEqualizer!,
              _androidLoudnessEnhancer!,
            ],
          ),
        );
        return;
      } catch (_) {
        _androidEqualizer = null;
        _androidLoudnessEnhancer = null;
      }
    }
    _player = AudioPlayer();
  }

  Future<void> _init() async {
    try {
      // Attach player stream listeners immediately before any async init so
      // playback state/position/duration updates are never blocked by Equalizer setup.
      _subscriptions.add(
        _player.positionStream.listen(
          (pos) {
            final s = _stateController.value;
            if (pos != s.position) {
              _emitState(s.copyWith(position: pos));
            }
            if (s.isPlaying &&
                _rememberQueue &&
                _resumePlayback &&
                s.currentSong != null &&
                pos.inMilliseconds > 0 &&
                (pos.inMilliseconds - _lastPositionPersistMs).abs() >= 5000) {
              _lastPositionPersistMs = pos.inMilliseconds;
              unawaited(_persistSavedPositionMs(pos.inMilliseconds));
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            debugPrint(
              '[AudioPlayerService] positionStream error: ${_sanitizeError(error)}',
            );
            _emitState(
              _stateController.value.copyWith(lastError: _sanitizeError(error)),
            );
          },
        ),
      );

      _subscriptions.add(
        _player.durationStream.listen(
          (dur) {
            final normalized = dur ?? Duration.zero;
            final s = _stateController.value;
            if (normalized == s.duration) return;
            _emitState(s.copyWith(duration: normalized));
          },
          onError: (Object error, StackTrace stackTrace) {
            debugPrint(
              '[AudioPlayerService] durationStream error: ${_sanitizeError(error)}',
            );
            _emitState(
              _stateController.value.copyWith(lastError: _sanitizeError(error)),
            );
          },
        ),
      );

      _subscriptions.add(
        _player.playerStateStream.listen(
          (ps) {
            final s = _stateController.value;
            if (ps.playing != s.isPlaying ||
                ps.processingState != s.processingState) {
              _emitState(
                s.copyWith(
                  isPlaying: ps.playing,
                  processingState: ps.processingState,
                ),
              );
            }

            if (ps.processingState == ProcessingState.completed &&
                !_isUpdatingSource &&
                !_isLoadingSource) {
              _handlePlaybackComplete();
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            debugPrint(
              '[AudioPlayerService] playerStateStream error: ${_sanitizeError(error)}',
            );
            _emitState(
              _stateController.value.copyWith(
                isPlaying: false,
                processingState: ProcessingState.idle,
                lastError: _sanitizeError(error),
              ),
            );
          },
        ),
      );

      _subscriptions.add(
        _player.playbackEventStream.listen(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            final sanitized = _sanitizeError(error);
            debugPrint('[AudioPlayerService] playbackEventStream error: $sanitized');
            _handlePlaybackStreamError(sanitized);
          },
        ),
      );

      _subscriptions.add(
        _player.currentIndexStream.listen(
          (newIdx) {
            if (_isUpdatingSource || _isLoadingSource || _isDisposed) return;
            if (newIdx == null ||
                _activeWindowLength <= 1 ||
                newIdx == _activeWindowSlot) {
              return;
            }
            if (_windowQueueIndices.isNotEmpty &&
                newIdx >= 0 &&
                newIdx < _windowQueueIndices.length) {
              final targetQueueIdx = _windowQueueIndices[newIdx];
              if (targetQueueIdx >= 0 && targetQueueIdx < _queue.length) {
                _activeWindowSlot = newIdx;
                final nextSong = _queue[targetQueueIdx];
                _lastPositionPersistMs = -1;
                _emitState(
                  _stateController.value.copyWith(
                    currentSong: nextSong,
                    currentIndex: targetQueueIdx,
                    position: Duration.zero,
                    duration: nextSong.duration > 0
                        ? Duration(milliseconds: nextSong.duration)
                        : (_player.duration ?? Duration.zero),
                    clearError: true,
                  ),
                );
                unawaited(_saveQueueState());
                return;
              }
            }
            if (newIdx > _activeWindowSlot) {
              unawaited(next());
            } else if (newIdx < _activeWindowSlot) {
              unawaited(previous());
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            debugPrint(
              '[AudioPlayerService] currentIndexStream error: ${_sanitizeError(error)}',
            );
          },
        ),
      );

      try {
        _subscriptions.add(
          _player.androidAudioSessionIdStream.listen(
            (sessionId) async {
              if (_isDisposed) return;
              if (sessionId != null && sessionId > 0) {
                await NativeAudioEffectsService.instance
                    .attachSession(sessionId);
                await _probeEqualizerDeviceParams();
                final pendingEq = _pendingEqualizerState;
                if (pendingEq != null && !_isDisposed) {
                  await applyEqualizerState(pendingEq);
                }
              }
            },
            onError: (Object error, StackTrace stackTrace) {
              debugPrint(
                '[AudioPlayerService] androidAudioSessionIdStream error: ${_sanitizeError(error)}',
              );
            },
          ),
        );
      } catch (_) {}

      try {
        final session = await AudioSession.instance;
        if (_isDisposed) return;
        await session.configure(const AudioSessionConfiguration.music());
        if (_isDisposed) return;

        // Auto pause on headphone/bluetooth disconnection
        _subscriptions.add(
          session.becomingNoisyEventStream.listen(
            (_) {
              unawaited(pause());
            },
            onError: (Object error, StackTrace stackTrace) {
              debugPrint(
                '[AudioPlayerService] becomingNoisyStream error: ${_sanitizeError(error)}',
              );
            },
          ),
        );

        // Handle incoming calls, ducking, and transient audio interruptions
        _subscriptions.add(
          session.interruptionEventStream.listen(
            _handleAudioInterruption,
            onError: (Object error, StackTrace stackTrace) {
              debugPrint(
                '[AudioPlayerService] interruptionStream error: ${_sanitizeError(error)}',
              );
            },
          ),
        );
      } catch (_) {
        // Ignore in test environments where AudioSession platform channel is unavailable
      }

      // Load persistent state & settings
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_isDisposed) return;

        final volume = prefs.getDouble('player_volume') ?? 1.0;
        if (!_hasVolumeOverride) {
          _baseVolume = volume.clamp(0.0, 1.0);
          try {
            await _player.setVolume(_baseVolume);
          } catch (_) {}
        }

        _rememberQueue = prefs.getBool('settings_remember_queue') ?? true;
        _resumePlayback = prefs.getBool('settings_resume_playback') ?? true;
        _autoPlay = prefs.getBool('settings_auto_play') ?? true;
        _enableNotification =
            prefs.getBool('settings_enable_notification') ?? true;

        _gaplessPlayback = prefs.getBool(_keyAdvGapless) ?? true;
        _volumeNormalization = prefs.getBool(_keyAdvVolumeNorm) ?? false;
        _crossfadeSeconds = (prefs.getInt(_keyAdvCrossfade) ?? 0).clamp(0, 12);
        _crossfadeConfig = AudioCrossfadeConfig.fromSeconds(_crossfadeSeconds);

        final savedSpeed = (prefs.getDouble(_keyAdvSpeed) ?? 1.0).clamp(0.25, 3.0);
        final savedPitch = (prefs.getDouble(_keyAdvPitch) ?? 1.0).clamp(0.5, 2.0);
        if (!_hasSpeedOverride && savedSpeed != 1.0) {
          try {
            await _player.setSpeed(savedSpeed);
          } catch (_) {}
        }
        if (!_hasPitchOverride && savedPitch != 1.0) {
          try {
            await _player.setPitch(savedPitch);
          } catch (_) {}
        }

        final qualityStr = prefs.getString(_keyStreamQuality) ?? 'high';
        _streamQuality = StreamQuality.values.firstWhere(
          (q) => q.name == qualityStr,
          orElse: () => StreamQuality.high,
        );
        final defaultShuffle = prefs.getBool('settings_default_shuffle') ?? false;
        final defaultRepeatStr =
            prefs.getString('settings_default_repeat') ?? 'off';
        final defaultRepeat = switch (defaultRepeatStr) {
          'all' => RepeatMode.all,
          'one' => RepeatMode.one,
          _ => RepeatMode.off,
        };

        final cur = _stateController.value;
        _emitState(
          cur.copyWith(
            volume: _hasVolumeOverride ? cur.volume : _baseVolume,
            speed: _hasSpeedOverride ? cur.speed : savedSpeed,
            pitch: _hasPitchOverride ? cur.pitch : savedPitch,
            shuffleMode: _hasShuffleOverride
                ? cur.shuffleMode
                : (defaultShuffle ? ShuffleMode.on : ShuffleMode.off),
            repeatMode: _hasRepeatOverride ? cur.repeatMode : defaultRepeat,
          ),
        );

        // Apply saved equalizer state asynchronously without blocking startup
        unawaited(_probeEqualizerDeviceParams());
        final eqState = await EqualizerService.instance.loadState();
        _pendingEqualizerState = eqState;
        unawaited(applyEqualizerState(eqState));

        // Restore remembered queue if enabled and user hasn't already interacted
        if (_rememberQueue && !_hasUserInteraction && _queue.isEmpty) {
          await _restoreQueueState(prefs);
        }
      } catch (_) {}
    } finally {
      if (!_initCompleter.isCompleted) {
        _initCompleter.complete();
      }
    }
  }

  void _handleAudioInterruption(AudioInterruptionEvent event) {
    if (_isDisposed) return;
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (!_isDucking) {
            _isDucking = true;
            unawaited(_setPlayerVolumeSafely((_baseVolume * 0.25).clamp(0.0, 1.0)));
          }
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          if (_stateController.value.isPlaying) {
            _wasPlayingBeforeInterruption = true;
            unawaited(_pauseForInterruption());
          } else {
            _wasPlayingBeforeInterruption = false;
          }
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_isDucking) {
            _isDucking = false;
            if (!_isSleepFading) {
              unawaited(_setPlayerVolumeSafely(_baseVolume));
            }
          }
        case AudioInterruptionType.pause:
          if (_wasPlayingBeforeInterruption) {
            _wasPlayingBeforeInterruption = false;
            unawaited(play());
          }
        case AudioInterruptionType.unknown:
          _wasPlayingBeforeInterruption = false;
      }
    }
  }

  Future<void> _pauseForInterruption() async {
    _playRequestedWhileLoading = false;
    try {
      await _player.pause();
    } catch (_) {}
  }

  void _handlePlaybackStreamError(String sanitizedError) {
    final s = _stateController.value;
    final currentSong = s.currentSong;
    final isYtm = currentSong != null && currentSong.filePath.startsWith('ytm://');
    final canRecoverYtm = isYtm &&
        _lastStreamRecoveryGen != _loadGeneration &&
        !_isLoadingSource &&
        _queue.isNotEmpty;

    if (canRecoverYtm) {
      _lastStreamRecoveryGen = _loadGeneration;
      unawaited(_recoverExpiredYtmStream(s.currentIndex, s.position, s.isPlaying));
      return;
    }

    _emitState(
      s.copyWith(
        isPlaying: false,
        lastError: sanitizedError,
      ),
    );
  }

  Future<void> _recoverExpiredYtmStream(
    int index,
    Duration resumePosition,
    bool wasPlaying,
  ) async {
    if (_isDisposed || index < 0 || index >= _queue.length) return;
    final song = _queue[index];
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null) return;

    try {
      await YouTubeBackend.instance.resolveStream(
        videoId,
        quality: _streamQuality,
        forceRefresh: true,
      );
      if (_isDisposed || index >= _queue.length || _queue[index].id != song.id) {
        return;
      }
      await _loadIndex(index);
      if (resumePosition > Duration.zero && !_isDisposed) {
        await seek(resumePosition);
      }
      if (wasPlaying && !_isDisposed && _stateController.value.lastError == null) {
        await play();
      }
    } catch (e) {
      _emitState(
        _stateController.value.copyWith(
          isPlaying: false,
          lastError: _sanitizeError(e),
        ),
      );
    }
  }

  // Public API
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    await _playQueueInternal(songs, startIndex: startIndex);
  }

  Future<void> playQueueForced(List<Song> songs, {int startIndex = 0}) async {
    await _playQueueInternal(songs, startIndex: startIndex, forcePlay: true);
  }

  Future<void> _playQueueInternal(
    List<Song> songs, {
    int startIndex = 0,
    bool? forcePlay,
  }) async {
    _hasUserInteraction = true;
    final callToken = ++_queueCallSeq;
    await setQueue(songs, startIndex: startIndex);
    if (callToken != _queueCallSeq || _queue.isEmpty || _isDisposed) return;

    final shouldPlay = forcePlay ?? _autoPlay;
    if (shouldPlay) {
      await play();
    }
  }

  Future<void> setQueue(List<Song> songs, {int startIndex = 0}) async {
    _hasUserInteraction = true;
    _pendingRestorePositionMs = null;
    if (songs.isEmpty) {
      await clearQueue();
      return;
    }
    _queue
      ..clear()
      ..addAll(songs);
    final clampedStart = startIndex.clamp(0, _queue.length - 1);
    _rebuildShuffledOrder(anchorIndex: clampedStart);

    _updateState();
    await _loadIndex(clampedStart);
  }

  Future<void> addToQueue(Song song) async {
    _hasUserInteraction = true;
    _queue.add(song);
    final newIdx = _queue.length - 1;
    if (_stateController.value.shuffleMode == ShuffleMode.on &&
        _shuffledIndices.isNotEmpty) {
      final curPos = _shuffledIndices.indexOf(_stateController.value.currentIndex);
      final minInsert = curPos >= 0 ? curPos + 1 : 0;
      final span = (_shuffledIndices.length - minInsert) + 1;
      final insertAt = minInsert + (span > 1 ? _random.nextInt(span) : 0);
      _shuffledIndices.insert(insertAt.clamp(0, _shuffledIndices.length), newIdx);
    } else {
      _shuffledIndices.add(newIdx);
    }
    _syncShuffledSongsList();
    _updateState();
  }

  Future<void> playIndex(int index) async {
    _hasUserInteraction = true;
    if (index < 0 || index >= _queue.length) return;
    final callToken = ++_queueCallSeq;
    await _loadIndex(index);
    if (callToken != _queueCallSeq || _queue.isEmpty || _isDisposed) return;
    await play();
  }

  Future<void> play() async {
    _hasUserInteraction = true;
    _wasPlayingBeforeInterruption = false;
    if (_isLoadingSource) {
      _playRequestedWhileLoading = true;
      return;
    }
    final s = _stateController.value;
    if (s.currentSong != null &&
        _player.processingState == ProcessingState.idle &&
        _queue.isNotEmpty) {
      final pendingPosMs = _pendingRestorePositionMs;
      _pendingRestorePositionMs = null;
      final retryIndex = s.currentIndex.clamp(0, _queue.length - 1);
      await _loadIndex(retryIndex);
      if (_isDisposed ||
          _queue.isEmpty ||
          _stateController.value.lastError != null) {
        return;
      }
      if (pendingPosMs != null && pendingPosMs > 0) {
        await seek(Duration(milliseconds: pendingPosMs));
        if (_isDisposed || _queue.isEmpty) return;
      }
    }
    try {
      await _player.play();
    } catch (e) {
      final sanitized = _sanitizeError(e);
      debugPrint('[AudioPlayerService] play() failed: $sanitized');
      _emitState(_stateController.value.copyWith(lastError: sanitized));
    }
  }

  Future<void> pause() async {
    _hasUserInteraction = true;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    try {
      await _player.pause();
    } catch (_) {}
    unawaited(
      _persistSavedPositionMs(_stateController.value.position.inMilliseconds),
    );
  }

  Future<void> stop() async {
    _hasUserInteraction = true;
    ++_loadGeneration;
    _isLoadingSource = false;
    _isUpdatingSource = false;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    _pendingRestorePositionMs = null;
    _isDucking = false;
    try {
      await _player.stop();
    } catch (_) {}
    _emitState(
      _stateController.value.copyWith(
        isPlaying: false,
        position: Duration.zero,
        processingState: ProcessingState.idle,
      ),
    );
    unawaited(_persistSavedPositionMs(0));
  }

  Future<void> seek(Duration position) async {
    try {
      await _player.seek(position);
    } catch (_) {}
    unawaited(_persistSavedPositionMs(position.inMilliseconds));
  }

  Future<void> setVolume(double volume) async {
    _hasUserInteraction = true;
    _hasVolumeOverride = true;
    _baseVolume = volume.isFinite ? volume.clamp(0.0, 1.0) : 1.0;
    if (!_isDucking) {
      try {
        await _player.setVolume(_baseVolume);
      } catch (_) {}
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('player_volume', _baseVolume);
    } catch (_) {}
    _emitState(_stateController.value.copyWith(volume: _baseVolume));
  }

  Future<AndroidEqualizerParameters?> _probeEqualizerDeviceParams({
    AndroidEqualizer? equalizer,
  }) async {
    final eq = equalizer ?? _androidEqualizer;
    if (eq == null) return null;
    try {
      final params = await eq.parameters.timeout(const Duration(seconds: 2));
      final deviceParams = EqualizerDeviceParams.fromHardware(
        minDecibels: params.minDecibels,
        maxDecibels: params.maxDecibels,
        centerFrequenciesHz: params.bands
            .map((b) => b.centerFrequency)
            .toList(growable: false),
      );
      _emitEqualizerDeviceParams(deviceParams);
      return params;
    } catch (_) {
      return null;
    }
  }

  Future<void> applyEqualizerState(EqualizerState eqState) async {
    _pendingEqualizerState = eqState;
    var eqSupported = true;
    final eq = _androidEqualizer;
    if (eq != null) {
      try {
        await eq.setEnabled(eqState.enabled);
        final params = await _probeEqualizerDeviceParams(equalizer: eq) ??
            await eq.parameters.timeout(const Duration(seconds: 2));
        final minDb = params.minDecibels.isFinite
            ? params.minDecibels
            : EqualizerState.minBandGainDb;
        final maxDb = (params.maxDecibels.isFinite && params.maxDecibels > minDb)
            ? params.maxDecibels
            : (minDb < EqualizerState.maxBandGainDb
                ? EqualizerState.maxBandGainDb
                : minDb + 1.0);
        final targetBands = eqState.bands.length == params.bands.length
            ? eqState.bands
            : interpolatePresetBands(eqState.bands, params.bands.length);
        for (var i = 0; i < params.bands.length; i++) {
          final rawGain = targetBands[i];
          final targetGain =
              rawGain.isFinite ? rawGain.clamp(minDb, maxDb).toDouble() : 0.0;
          await params.bands[i].setGain(targetGain);
        }
      } catch (e) {
        eqSupported = false;
        debugPrint(
          '[AudioPlayerService] AndroidEqualizer apply failed: ${_sanitizeError(e)}',
        );
      }
    }

    final reverbLevel = eqState.reverb.isFinite
        ? eqState.reverb.clamp(0.0, 1.0)
        : 0.0;
    final reverbPreset = (!eqState.enabled || reverbLevel <= 0.0)
        ? 0
        : (reverbLevel * 6.0).ceil().clamp(1, 6);

    final caps = await NativeAudioEffectsService.instance.setEffects(
      enabled: eqState.enabled,
      bassBoost: eqState.bassBoost,
      virtualizer: eqState.virtualizer,
      reverbPreset: reverbPreset,
    );

    _emitEffectsStatus(
      AudioEffectsStatus(
        equalizerSupported: eqSupported,
        bassBoostSupported:
            caps.hasProbedHardware ? caps.bassBoostSupported : true,
        virtualizerSupported:
            caps.hasProbedHardware ? caps.virtualizerSupported : true,
        reverbSupported: caps.hasProbedHardware ? caps.reverbSupported : true,
        isHardwareSupported: eqSupported &&
            (!caps.hasProbedHardware || caps.isHardwareSupported),
        hasProbedHardware: caps.hasProbedHardware,
      ),
    );

    // Reserve AndroidLoudnessEnhancer strictly for Volume Normalization (ReplayGain)
    final enhancer = _androidLoudnessEnhancer;
    if (enhancer != null) {
      try {
        await enhancer.setEnabled(_volumeNormalization);
        await enhancer.setTargetGain(_volumeNormalization ? 3.0 : 0.0);
      } catch (_) {}
    }
  }

  Future<void> applyAdvancedSettings({
    int? crossfadeSeconds,
    bool? volumeNormalization,
    double? playbackSpeed,
    double? pitch,
    bool? gaplessPlayback,
  }) async {
    if (gaplessPlayback != null) {
      _gaplessPlayback = gaplessPlayback;
      if (!gaplessPlayback) {
        _windowQueueIndices = const [];
      }
    }
    if (crossfadeSeconds != null) {
      _crossfadeSeconds = crossfadeSeconds.clamp(0, 12);
      _crossfadeConfig = AudioCrossfadeConfig.fromSeconds(_crossfadeSeconds);
    }
    if (volumeNormalization != null) {
      _volumeNormalization = volumeNormalization;
      final eqState =
          _pendingEqualizerState ?? await EqualizerService.instance.loadState();
      await applyEqualizerState(eqState);
    }
    if (playbackSpeed != null) {
      await setSpeed(playbackSpeed);
    }
    if (pitch != null) {
      await setPitch(pitch);
    }
  }

  Future<void> applyPlaybackSettings({
    bool? resumePlayback,
    bool? autoPlay,
    bool? rememberQueue,
    bool? defaultShuffle,
    String? defaultRepeat,
    bool? enableNotification,
  }) async {
    if (resumePlayback != null) {
      _resumePlayback = resumePlayback;
      if (!resumePlayback) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_keySavedPositionMs);
        } catch (_) {}
      }
    }
    if (autoPlay != null) {
      _autoPlay = autoPlay;
    }
    if (enableNotification != null) {
      _enableNotification = enableNotification;
    }
    if (rememberQueue != null) {
      _rememberQueue = rememberQueue;
      if (!rememberQueue) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_keySavedQueue);
          await prefs.remove(_keySavedIndex);
          await prefs.remove(_keySavedPositionMs);
        } catch (_) {}
      } else {
        await _saveQueueState();
      }
    }
    if (defaultShuffle != null) {
      final s = _stateController.value;
      if ((s.shuffleMode == ShuffleMode.on) != defaultShuffle) {
        await toggleShuffle();
      }
    }
    if (defaultRepeat != null) {
      final mode = switch (defaultRepeat) {
        'all' => RepeatMode.all,
        'one' => RepeatMode.one,
        _ => RepeatMode.off,
      };
      await setRepeatMode(mode);
    }
  }

  /// Resumes playback on cold startup if `rememberQueue` and `resumePlayback`
  /// restored a track and the user has not yet interacted with the player.
  Future<void> resumeOnStartup({int? fallbackPositionMs}) async {
    await ensureInitialized();
    if (_isDisposed ||
        _hasUserInteraction ||
        !_didRestoreQueueOnStartup ||
        _didStartupResume ||
        !_rememberQueue ||
        !_resumePlayback ||
        _queue.isEmpty) {
      return;
    }
    _didStartupResume = true;

    final s = _stateController.value;
    final current = s.currentSong;
    if (current == null) return;

    // Defer cold-start network stream resolution for online ytm:// tracks so
    // launching offline never triggers failed requests or spurious errors.
    if (current.filePath.startsWith('ytm://') &&
        _player.processingState == ProcessingState.idle) {
      if (_pendingRestorePositionMs == null &&
          s.position == Duration.zero &&
          fallbackPositionMs != null &&
          fallbackPositionMs > 0) {
        _pendingRestorePositionMs = fallbackPositionMs;
        _emitState(
          s.copyWith(position: Duration(milliseconds: fallbackPositionMs)),
        );
      }
      return;
    }

    if (s.position == Duration.zero &&
        fallbackPositionMs != null &&
        fallbackPositionMs > 0) {
      await seek(Duration(milliseconds: fallbackPositionMs));
    }

    if (_hasUserInteraction || _isDisposed || _queue.isEmpty) return;

    try {
      if (_player.processingState == ProcessingState.idle) {
        await _loadIndex(s.currentIndex.clamp(0, _queue.length - 1),
            silentError: true);
      }
      if (!_hasUserInteraction &&
          !_isDisposed &&
          _stateController.value.lastError == null &&
          _player.processingState != ProcessingState.idle) {
        await _player.play();
      }
    } catch (_) {}
  }

  Future<void> next() async {
    if (_queue.isEmpty) return;

    final s = _stateController.value;
    if (s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty) {
      final currentShufflePos = _shuffledIndices.indexOf(s.currentIndex);
      var nextShufflePos = currentShufflePos + 1;
      if (nextShufflePos >= _shuffledIndices.length) {
        if (s.repeatMode == RepeatMode.all) {
          nextShufflePos = 0;
        } else {
          await stop();
          return;
        }
      }
      final targetIndex = _shuffledIndices[nextShufflePos];
      await playIndex(targetIndex.clamp(0, _queue.length - 1));
      return;
    }

    var nextIndex = s.currentIndex + 1;
    if (nextIndex >= _queue.length) {
      if (s.repeatMode == RepeatMode.all) {
        nextIndex = 0;
      } else {
        await stop();
        return;
      }
    }
    await playIndex(nextIndex);
  }

  Future<void> previous() async {
    if (_queue.isEmpty) return;

    final s = _stateController.value;
    if (s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty) {
      final currentShufflePos = _shuffledIndices.indexOf(s.currentIndex);
      var prevShufflePos = currentShufflePos - 1;
      if (prevShufflePos < 0) {
        if (s.repeatMode == RepeatMode.all) {
          prevShufflePos = _shuffledIndices.length - 1;
        } else {
          await seek(Duration.zero);
          return;
        }
      }
      final targetIndex = _shuffledIndices[prevShufflePos];
      await playIndex(targetIndex.clamp(0, _queue.length - 1));
      return;
    }

    var prevIndex = s.currentIndex - 1;
    if (prevIndex < 0) {
      if (s.repeatMode == RepeatMode.all) {
        prevIndex = _queue.length - 1;
      } else {
        await seek(Duration.zero);
        return;
      }
    }
    await playIndex(prevIndex);
  }

  Future<void> toggleShuffle() async {
    _hasUserInteraction = true;
    _hasShuffleOverride = true;
    _windowQueueIndices = const [];
    final s = _stateController.value;
    if (s.shuffleMode == ShuffleMode.off) {
      _emitState(s.copyWith(shuffleMode: ShuffleMode.on));
      if (_queue.isNotEmpty) {
        _rebuildShuffledOrder(
          anchorIndex: s.currentIndex.clamp(0, _queue.length - 1),
        );
      }
    } else {
      _emitState(s.copyWith(shuffleMode: ShuffleMode.off));
      _rebuildShuffledOrder();
    }
  }

  Future<void> setRepeatMode(RepeatMode mode) async {
    _hasUserInteraction = true;
    _hasRepeatOverride = true;
    final s = _stateController.value;
    _emitState(s.copyWith(repeatMode: mode));
    try {
      await _player.setLoopMode(_resolveLoopMode(mode));
    } catch (_) {}
  }

  LoopMode _resolveLoopMode(RepeatMode mode) {
    if (mode == RepeatMode.one) return LoopMode.one;
    if (mode == RepeatMode.all && _queue.length <= 1) return LoopMode.all;
    return LoopMode.off;
  }

  Future<void> setSpeed(double speed) async {
    _hasUserInteraction = true;
    _hasSpeedOverride = true;
    final safeSpeed = speed.isFinite ? speed.clamp(0.25, 3.0) : 1.0;
    try {
      await _player.setSpeed(safeSpeed);
    } catch (_) {}
    _emitState(_stateController.value.copyWith(speed: safeSpeed));
  }

  Future<void> setPitch(double pitch) async {
    _hasUserInteraction = true;
    _hasPitchOverride = true;
    final safePitch = pitch.isFinite ? pitch.clamp(0.5, 2.0) : 1.0;
    try {
      await _player.setPitch(safePitch);
    } catch (_) {}
    _emitState(_stateController.value.copyWith(pitch: safePitch));
  }

  Future<void> addNext(Song song) async {
    _hasUserInteraction = true;
    _windowQueueIndices = const [];
    if (_queue.isEmpty) {
      await setQueue([song]);
      return;
    }
    final curIdx = _stateController.value.currentIndex.clamp(0, _queue.length - 1);
    final insertIdx = (curIdx + 1).clamp(0, _queue.length);
    _queue.insert(insertIdx, song);

    for (var i = 0; i < _shuffledIndices.length; i++) {
      if (_shuffledIndices[i] >= insertIdx) {
        _shuffledIndices[i] += 1;
      }
    }
    final shuffleCurPos = _shuffledIndices.indexOf(curIdx);
    final shuffleInsertPos =
        (shuffleCurPos + 1).clamp(0, _shuffledIndices.length);
    _shuffledIndices.insert(shuffleInsertPos, insertIdx);
    _syncShuffledSongsList();

    _updateState();
  }

  Future<void> removeFromQueueAt(int index) async {
    _hasUserInteraction = true;
    if (index < 0 || index >= _queue.length) return;
    _windowQueueIndices = const [];
    _queue.removeAt(index);

    _shuffledIndices.removeWhere((i) => i == index);
    for (var i = 0; i < _shuffledIndices.length; i++) {
      if (_shuffledIndices[i] > index) {
        _shuffledIndices[i] -= 1;
      }
    }
    _syncShuffledSongsList();

    if (_queue.isEmpty) {
      await clearQueue();
      return;
    }

    final currentIdx = _stateController.value.currentIndex;
    if (index < currentIdx) {
      _emitState(
        _stateController.value.copyWith(
          queue: List.unmodifiable(_queue),
          currentIndex: currentIdx - 1,
        ),
      );
      unawaited(_saveQueueState());
    } else if (index == currentIdx) {
      final nextIdx = currentIdx.clamp(0, _queue.length - 1);
      final wasPlaying = _stateController.value.isPlaying;
      await _loadIndex(nextIdx);
      if (wasPlaying && _queue.isNotEmpty) {
        await play();
      }
      _updateState();
    } else {
      _updateState();
    }
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    _hasUserInteraction = true;
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    final targetIndex = newIndex.clamp(0, _queue.length - 1);
    if (oldIndex == targetIndex) return;
    _windowQueueIndices = const [];

    final prevCurrentIdx = _stateController.value.currentIndex;
    final item = _queue.removeAt(oldIndex);
    _queue.insert(targetIndex, item);

    int remapIndex(int idx) {
      if (idx == oldIndex) return targetIndex;
      if (oldIndex < targetIndex && idx > oldIndex && idx <= targetIndex) {
        return idx - 1;
      }
      if (targetIndex < oldIndex && idx >= targetIndex && idx < oldIndex) {
        return idx + 1;
      }
      return idx;
    }

    for (var i = 0; i < _shuffledIndices.length; i++) {
      _shuffledIndices[i] = remapIndex(_shuffledIndices[i]);
    }
    _syncShuffledSongsList();

    final updatedCurrentIdx = remapIndex(prevCurrentIdx).clamp(0, _queue.length - 1);
    _emitState(
      _stateController.value.copyWith(
        queue: List.unmodifiable(_queue),
        currentIndex: updatedCurrentIdx,
      ),
    );
    unawaited(_saveQueueState());
  }

  Future<void> clearQueue() async {
    _hasUserInteraction = true;
    ++_queueCallSeq;
    ++_loadGeneration;
    _isLoadingSource = false;
    _isUpdatingSource = false;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    _pendingRestorePositionMs = null;
    _isDucking = false;
    _activeWindowSlot = 0;
    _activeWindowLength = 0;
    _windowQueueIndices = const [];
    _queue.clear();
    _shuffledIndices.clear();
    _shuffledOrder.clear();

    try {
      await _player.stop();
    } catch (_) {}
    try {
      await _player.clearAudioSources();
    } catch (_) {}

    _emitState(
      _stateController.value.copyWith(
        clearCurrentSong: true,
        queue: const [],
        currentIndex: 0,
        position: Duration.zero,
        duration: Duration.zero,
        isPlaying: false,
        processingState: ProcessingState.idle,
        clearError: true,
      ),
    );
    unawaited(_saveQueueState());
  }

  // Internal helpers
  void _rebuildShuffledOrder({int? anchorIndex}) {
    _shuffledIndices.clear();
    if (_queue.isEmpty) {
      _shuffledOrder.clear();
      return;
    }
    if (_stateController.value.shuffleMode == ShuffleMode.on) {
      final indices = List<int>.generate(_queue.length, (i) => i);
      if (anchorIndex != null &&
          anchorIndex >= 0 &&
          anchorIndex < _queue.length) {
        indices.remove(anchorIndex);
        indices.shuffle(_random);
        _shuffledIndices.add(anchorIndex);
        _shuffledIndices.addAll(indices);
      } else {
        indices.shuffle(_random);
        _shuffledIndices.addAll(indices);
      }
    } else {
      _shuffledIndices.addAll(List<int>.generate(_queue.length, (i) => i));
    }
    _syncShuffledSongsList();
  }

  void _syncShuffledSongsList() {
    _shuffledOrder
      ..clear()
      ..addAll(
        _shuffledIndices
            .where((i) => i >= 0 && i < _queue.length)
            .map((i) => _queue[i]),
      );
  }

  ({int? prevIndex, int? nextIndex}) _resolveNeighborIndices(int activeIndex) {
    if (_queue.length <= 1) {
      return (prevIndex: null, nextIndex: null);
    }
    final s = _stateController.value;
    final isRepeatAll = s.repeatMode == RepeatMode.all;

    if (s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty) {
      final pos = _shuffledIndices.indexOf(activeIndex);
      if (pos != -1) {
        final prevIdx = pos > 0
            ? _shuffledIndices[pos - 1]
            : (isRepeatAll ? _shuffledIndices.last : null);
        final nextIdx = pos + 1 < _shuffledIndices.length
            ? _shuffledIndices[pos + 1]
            : (isRepeatAll ? _shuffledIndices.first : null);
        return (
          prevIndex: prevIdx == activeIndex ? null : prevIdx,
          nextIndex: nextIdx == activeIndex ? null : nextIdx,
        );
      }
    }

    final prevIdx = activeIndex > 0
        ? activeIndex - 1
        : (isRepeatAll ? _queue.length - 1 : null);
    final nextIdx = activeIndex + 1 < _queue.length
        ? activeIndex + 1
        : (isRepeatAll ? 0 : null);
    return (
      prevIndex: prevIdx == activeIndex ? null : prevIdx,
      nextIndex: nextIdx == activeIndex ? null : nextIdx,
    );
  }

  Uri? _resolveArtUri(Song song) {
    final raw = song.artworkPath?.trim();
    if (raw == null || raw.isEmpty) return null;
    return (raw.startsWith('content://') ||
            raw.startsWith('http://') ||
            raw.startsWith('https://'))
        ? Uri.parse(raw)
        : Uri.file(raw);
  }

  Uri _resolveLocalOrDirectUri(Song song) {
    if (song.filePath.startsWith('content://') ||
        song.filePath.startsWith('http://') ||
        song.filePath.startsWith('https://')) {
      return Uri.parse(song.filePath);
    }
    return Uri.file(song.filePath);
  }

  MediaItem? _buildNotificationTag(Song song) {
    final duration =
        song.duration > 0 ? Duration(milliseconds: song.duration) : null;
    if (!_enableNotification) {
      if (Platform.environment.containsKey('FLUTTER_TEST')) {
        return null;
      }
      // just_audio_background casts every AudioSource.tag as MediaItem.
      // Provide a minimal redacted item on Android so metadata/art stay hidden
      // without triggering a TypeError inside just_audio_background.
      return MediaItem(
        id: song.id,
        title: 'Pawse',
        duration: duration,
      );
    }
    return MediaItem(
      id: song.id,
      album: song.album,
      title: song.title,
      artist: song.artist,
      duration: duration,
      artUri: _resolveArtUri(song),
    );
  }

  AudioSource _buildNeighborAudioSource(Song neighbor) {
    final tag = _buildNotificationTag(neighbor);
    if (neighbor.filePath.startsWith('ytm://')) {
      return SilenceAudioSource(
        duration: const Duration(milliseconds: 1),
        tag: tag,
      );
    }
    return AudioSource.uri(
      _resolveLocalOrDirectUri(neighbor),
      tag: tag,
    );
  }

  bool _isLocalOrDirectSong(Song song) => !song.filePath.startsWith('ytm://');

  Future<void> _setPlayerSourcesForWindow({
    required int index,
    required AudioSource activeSource,
    required int generation,
  }) async {
    final windowSources = <AudioSource>[];
    var windowQueueIndices = <int>[];
    var activeSlot = 0;

    final s = _stateController.value;
    final useShuffleOrder =
        s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty;
    final order = useShuffleOrder
        ? _shuffledIndices
        : List<int>.generate(_queue.length, (i) => i);
    final orderPos = useShuffleOrder ? _shuffledIndices.indexOf(index) : index;

    final canCheckContiguous = _gaplessPlayback &&
        _queue.length > 1 &&
        index >= 0 &&
        index < _queue.length &&
        _isLocalOrDirectSong(_queue[index]) &&
        orderPos >= 0 &&
        orderPos < order.length;

    var hasAdjacentYtm = false;
    if (canCheckContiguous) {
      final hasPrevYtm =
          orderPos > 0 && !_isLocalOrDirectSong(_queue[order[orderPos - 1]]);
      final hasNextYtm = orderPos + 1 < order.length &&
          !_isLocalOrDirectSong(_queue[order[orderPos + 1]]);
      hasAdjacentYtm = hasPrevYtm || hasNextYtm;
    }

    if (canCheckContiguous && !hasAdjacentYtm) {
      var runStart = orderPos;
      while (runStart > 0 && _isLocalOrDirectSong(_queue[order[runStart - 1]])) {
        runStart--;
      }
      var runEnd = orderPos;
      while (runEnd + 1 < order.length &&
          _isLocalOrDirectSong(_queue[order[runEnd + 1]])) {
        runEnd++;
      }

      final runLength = runEnd - runStart + 1;
      int winStart;
      int winEnd;
      if (runLength <= _maxGaplessWindowLength) {
        winStart = runStart;
        winEnd = runEnd;
      } else {
        winStart = orderPos - (_maxGaplessWindowLength ~/ 2);
        winEnd = winStart + _maxGaplessWindowLength - 1;
        if (winStart < runStart) {
          winStart = runStart;
          winEnd = winStart + _maxGaplessWindowLength - 1;
        } else if (winEnd > runEnd) {
          winEnd = runEnd;
          winStart = winEnd - _maxGaplessWindowLength + 1;
        }
      }

      for (var k = winStart; k <= winEnd; k++) {
        final queueIdx = order[k];
        windowQueueIndices.add(queueIdx);
        if (k == orderPos) {
          activeSlot = windowSources.length;
          windowSources.add(activeSource);
        } else {
          windowSources.add(_buildNeighborAudioSource(_queue[queueIdx]));
        }
      }
    } else {
      final neighbors = _resolveNeighborIndices(index);
      if (neighbors.prevIndex != null &&
          neighbors.prevIndex! >= 0 &&
          neighbors.prevIndex! < _queue.length) {
        windowSources
            .add(_buildNeighborAudioSource(_queue[neighbors.prevIndex!]));
        activeSlot = 1;
      }
      windowSources.add(activeSource);
      if (neighbors.nextIndex != null &&
          neighbors.nextIndex! >= 0 &&
          neighbors.nextIndex! < _queue.length) {
        windowSources
            .add(_buildNeighborAudioSource(_queue[neighbors.nextIndex!]));
      }
      windowQueueIndices = const [];
    }

    _activeWindowSlot = activeSlot;
    _activeWindowLength = windowSources.length;
    _windowQueueIndices = windowQueueIndices.length > 1
        ? List<int>.unmodifiable(windowQueueIndices)
        : const [];
    _isUpdatingSource = true;

    try {
      if (windowSources.length > 1) {
        try {
          await _player.setAudioSources(
            windowSources,
            initialIndex: activeSlot,
          );
        } catch (e) {
          // Guard fallback if a mocked player rejects multi-source loads
          if (e is PlayerInterruptedException ||
              e is PlayerException ||
              generation != _loadGeneration) {
            rethrow;
          }
          _activeWindowSlot = 0;
          _activeWindowLength = 1;
          _windowQueueIndices = const [];
          await _player.setAudioSource(activeSource);
        }
      } else {
        _windowQueueIndices = const [];
        await _player.setAudioSource(activeSource);
      }
      if (generation != _loadGeneration || _isDisposed) return;

      try {
        await _player.setLoopMode(_resolveLoopMode(_stateController.value.repeatMode));
      } catch (_) {}

      // Flush event loop while _isUpdatingSource is true so load-time
      // currentIndex emissions settle. If the underlying platform/mock ignored
      // initialIndex (e.g. unit-test mock hardcoding currentIndex: 0), disable
      // window-index auto-skip for this load to avoid spurious previous() calls.
      await Future<void>.delayed(Duration.zero);
      if (generation == _loadGeneration &&
          !_isDisposed &&
          windowSources.length > 1 &&
          _player.currentIndex != activeSlot) {
        _activeWindowLength = 1;
        _activeWindowSlot = 0;
        _windowQueueIndices = const [];
      }
    } finally {
      if (generation == _loadGeneration) {
        _isUpdatingSource = false;
      }
    }
  }

  Future<void> _loadIndex(int index, {bool silentError = false}) async {
    if (index < 0 || index >= _queue.length) return;
    var song = _queue[index];
    final gen = ++_loadGeneration;
    _isLoadingSource = true;
    _playRequestedWhileLoading = false;
    _lastPositionPersistMs = -1;

    // Reset position immediately on track switch (M-15)
    _emitState(
      _stateController.value.copyWith(
        currentSong: song,
        currentIndex: index,
        position: Duration.zero,
        duration: song.duration > 0
            ? Duration(milliseconds: song.duration)
            : Duration.zero,
        clearError: true,
      ),
    );

    // Opt-in gentle crossfade fade-out if enabled and currently playing
    if (_crossfadeConfig.enabled && _stateController.value.isPlaying) {
      await fadeOutForTrackSwitch(generation: gen);
      if (gen != _loadGeneration || _isDisposed) return;
    }

    try {
      Uri audioUri;
      Map<String, String> streamHeaders = const {};
      String? ytmVideoId;
      if (song.filePath.startsWith('ytm://')) {
        ytmVideoId = YouTubeMusicService.extractVideoId(song.filePath);
        if (ytmVideoId == null) {
          throw StateError('Invalid YouTube Music ID');
        }
        final resolved = await YouTubeBackend.instance.resolveStream(
          ytmVideoId,
          quality: _streamQuality,
        );
        if (gen != _loadGeneration || _isDisposed) return;
        if (!resolved.requiresProxy ||
            Platform.environment.containsKey('FLUTTER_TEST')) {
          audioUri = Uri.parse(resolved.url);
          streamHeaders = resolved.headers;
        } else {
          audioUri = await YouTubeStreamProxy.instance.registerStream(
            key: ytmVideoId,
            stream: resolved,
          );
          if (gen != _loadGeneration || _isDisposed) return;
          streamHeaders = const {};
        }
        song = song.copyWith(
          format: resolved.format,
          bitrate: resolved.bitrateKbps,
        );
        if (index < _queue.length) {
          _queue[index] = song;
        }
      } else {
        audioUri = _resolveLocalOrDirectUri(song);
      }

      final activeTag = _buildNotificationTag(song);
      final activeSource = AudioSource.uri(
        audioUri,
        headers: streamHeaders.isNotEmpty ? streamHeaders : null,
        tag: activeTag,
      );

      try {
        await _setPlayerSourcesForWindow(
          index: index,
          activeSource: activeSource,
          generation: gen,
        );
      } catch (e) {
        // Retry once with force-refreshed stream URL for expired YouTube streams
        if (ytmVideoId != null && gen == _loadGeneration && !_isDisposed) {
          final refreshed = await YouTubeBackend.instance.resolveStream(
            ytmVideoId,
            quality: _streamQuality,
            forceRefresh: true,
          );
          if (gen != _loadGeneration || _isDisposed) return;
          final Uri retryUri;
          final Map<String, String> retryHeaders;
          if (!refreshed.requiresProxy ||
              Platform.environment.containsKey('FLUTTER_TEST')) {
            retryUri = Uri.parse(refreshed.url);
            retryHeaders = refreshed.headers;
          } else {
            retryUri = await YouTubeStreamProxy.instance.registerStream(
              key: ytmVideoId,
              stream: refreshed,
            );
            if (gen != _loadGeneration || _isDisposed) return;
            retryHeaders = const {};
          }
          song = song.copyWith(
            format: refreshed.format,
            bitrate: refreshed.bitrateKbps,
          );
          if (index < _queue.length) {
            _queue[index] = song;
          }
          final retrySource = AudioSource.uri(
            retryUri,
            headers: retryHeaders.isNotEmpty ? retryHeaders : null,
            tag: _buildNotificationTag(song),
          );
          await _setPlayerSourcesForWindow(
            index: index,
            activeSource: retrySource,
            generation: gen,
          );
        } else {
          rethrow;
        }
      }

      if (gen != _loadGeneration || _isDisposed) return;
      _emitState(
        _stateController.value.copyWith(
          currentSong: song,
          currentIndex: index,
          position: Duration.zero,
          duration: _player.duration ??
              (song.duration > 0
                  ? Duration(milliseconds: song.duration)
                  : Duration.zero),
          clearError: true,
        ),
      );

      if (_crossfadeConfig.enabled) {
        unawaited(fadeInForTrackSwitch(generation: gen));
      }

      // Prefetch next track respecting _shuffledIndices & repeatMode
      final neighbors = _resolveNeighborIndices(index);
      if (neighbors.nextIndex != null &&
          neighbors.nextIndex! >= 0 &&
          neighbors.nextIndex! < _queue.length) {
        unawaited(
          YouTubeBackend.instance.prefetchStream(
            _queue[neighbors.nextIndex!],
            quality: _streamQuality,
          ),
        );
      }

      if (_playRequestedWhileLoading) {
        _playRequestedWhileLoading = false;
        try {
          await _player.play();
        } catch (e) {
          debugPrint(
            '[AudioPlayerService] Deferred play() failed: ${_sanitizeError(e)}',
          );
        }
      }
    } catch (e) {
      final sanitized = _sanitizeError(e);
      debugPrint(
        '[AudioPlayerService] Failed to load "${song.title}": $sanitized',
      );
      if (gen == _loadGeneration && !_isDisposed) {
        _playRequestedWhileLoading = false;
        try {
          await _player.stop();
        } catch (_) {}
        _emitState(
          _stateController.value.copyWith(
            currentSong: song,
            currentIndex: index,
            position: Duration.zero,
            isPlaying: false,
            processingState: ProcessingState.idle,
            lastError: silentError ? null : sanitized,
            clearError: silentError,
          ),
        );
      }
      try {
        await _player.setVolume(_baseVolume);
      } catch (_) {}
    } finally {
      if (gen == _loadGeneration) {
        _isUpdatingSource = false;
        _isLoadingSource = false;
      }
    }

    if (gen == _loadGeneration) {
      unawaited(_saveQueueState());
    }
  }

  Future<void> _setPlayerVolumeSafely(double volume) async {
    if (_isDisposed) return;
    final safeVolume = volume.isFinite ? volume.clamp(0.0, 1.0) : _baseVolume;
    try {
      await _player.setVolume(safeVolume);
    } catch (_) {}
  }

  Future<void> fadeOutForTrackSwitch({int? generation}) async {
    if (!_crossfadeConfig.enabled ||
        _isDisposed ||
        !_stateController.value.isPlaying) {
      return;
    }
    final dur = _crossfadeConfig.clampedFadeOut;
    if (dur <= Duration.zero) return;
    await fadeVolumeRange(
      from: _baseVolume,
      to: 0.0,
      duration: dur,
      steps: _crossfadeConfig.clampedSteps,
      generation: generation,
    );
  }

  Future<void> fadeInForTrackSwitch({int? generation}) async {
    if (!_crossfadeConfig.enabled || _isDisposed) {
      return;
    }
    final dur = _crossfadeConfig.clampedFadeIn;
    if (dur <= Duration.zero) {
      await _setPlayerVolumeSafely(_baseVolume);
      return;
    }
    await fadeVolumeRange(
      from: 0.0,
      to: _baseVolume,
      duration: dur,
      steps: _crossfadeConfig.clampedSteps,
      generation: generation,
    );
  }

  /// Smoothly interpolates player volume from [from] to [to] over [duration].
  /// Safe against disposal, zero-duration, concurrent loads, and non-finite inputs.
  Future<void> fadeVolumeRange({
    required double from,
    required double to,
    required Duration duration,
    int steps = 8,
    int? generation,
    bool smoothCurve = true,
  }) async {
    if (_isDisposed ||
        (generation != null && generation != _loadGeneration)) {
      return;
    }
    final safeFrom = from.isFinite ? from.clamp(0.0, 1.0) : _baseVolume;
    final safeTo = to.isFinite ? to.clamp(0.0, 1.0) : _baseVolume;
    if (duration <= Duration.zero) {
      await _setPlayerVolumeSafely(safeTo);
      return;
    }
    final safeSteps = steps.clamp(1, 30);
    final stepDuration = Duration(
      milliseconds: (duration.inMilliseconds / safeSteps).round().clamp(1, 250),
    );

    for (var i = 1; i <= safeSteps; i++) {
      if (_isDisposed ||
          _isSleepFading ||
          (generation != null && generation != _loadGeneration)) {
        break;
      }
      final t = i / safeSteps;
      final eased = smoothCurve ? 0.5 - 0.5 * math.cos(math.pi * t) : t;
      final vol = (safeFrom + (safeTo - safeFrom) * eased).clamp(0.0, 1.0);
      await _setPlayerVolumeSafely(vol);
      await Future<void>.delayed(stepDuration);
    }
  }

  Future<void> fadeOutAndPause({
    Duration duration = const Duration(seconds: 10),
  }) async {
    final fadeGen = ++_sleepFadeGeneration;
    _fadeCancelled = false;
    _isSleepFading = true;

    if (_isDisposed) {
      _isSleepFading = false;
      return;
    }

    if (duration <= Duration.zero) {
      if (!_fadeCancelled && fadeGen == _sleepFadeGeneration) {
        await pause();
      }
      if (fadeGen == _sleepFadeGeneration) {
        _isSleepFading = false;
      }
      await _setPlayerVolumeSafely(_baseVolume);
      return;
    }

    const steps = 20;
    final stepMs = (duration.inMilliseconds / steps).round().clamp(1, 1000);
    for (var i = 1; i <= steps; i++) {
      if (_isDisposed ||
          _fadeCancelled ||
          fadeGen != _sleepFadeGeneration ||
          !_stateController.value.isPlaying) {
        if (fadeGen == _sleepFadeGeneration) {
          _isSleepFading = false;
        }
        await _setPlayerVolumeSafely(_baseVolume);
        return;
      }
      final vol = (_baseVolume * (1.0 - (i / steps))).clamp(0.0, 1.0);
      await _setPlayerVolumeSafely(vol);
      await Future<void>.delayed(Duration(milliseconds: stepMs));
    }
    if (!_isDisposed && !_fadeCancelled && fadeGen == _sleepFadeGeneration) {
      await pause();
    }
    if (fadeGen == _sleepFadeGeneration) {
      _isSleepFading = false;
    }
    await _setPlayerVolumeSafely(_baseVolume);
  }

  void cancelSleepFade() {
    _fadeCancelled = true;
    _sleepFadeGeneration++;
    _isSleepFading = false;
    if (!_isDisposed) {
      unawaited(_setPlayerVolumeSafely(_baseVolume));
    }
  }

  Future<void> _persistSavedPositionMs(int positionMs) async {
    if (!_rememberQueue || !_resumePlayback) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_queue.isEmpty || positionMs <= 0) {
        await prefs.remove(_keySavedPositionMs);
      } else {
        await prefs.setInt(_keySavedPositionMs, positionMs);
      }
    } catch (_) {}
  }

  Future<void> _saveQueueState() async {
    if (!_rememberQueue) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_queue.isEmpty) {
        await prefs.remove(_keySavedQueue);
        await prefs.remove(_keySavedIndex);
        await prefs.remove(_keySavedPositionMs);
      } else {
        final encoded = jsonEncode(_queue.map((s) => s.toJson()).toList());
        await prefs.setString(_keySavedQueue, encoded);
        await prefs.setInt(_keySavedIndex, _stateController.value.currentIndex);
        if (_resumePlayback) {
          final posMs = _stateController.value.position.inMilliseconds;
          if (posMs > 0) {
            await prefs.setInt(_keySavedPositionMs, posMs);
          }
        }
      }
    } catch (_) {}
  }

  @visibleForTesting
  Future<void> restoreQueueStateForTest(
    SharedPreferences prefs, {
    bool resetUserInteraction = true,
  }) async {
    if (resetUserInteraction) {
      _hasUserInteraction = false;
    }
    await _restoreQueueState(prefs);
  }

  Future<void> _restoreQueueState(SharedPreferences prefs) async {
    try {
      if (_hasUserInteraction || _isDisposed || _queue.isNotEmpty) return;
      final raw = prefs.getString(_keySavedQueue);
      if (raw == null || raw.isEmpty) return;
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
      if (list.isEmpty || _hasUserInteraction || _isDisposed || _queue.isNotEmpty) {
        return;
      }
      final savedIdx =
          (prefs.getInt(_keySavedIndex) ?? 0).clamp(0, list.length - 1);
      final savedPosMs = prefs.getInt(_keySavedPositionMs) ?? 0;

      _queue
        ..clear()
        ..addAll(list);
      _rebuildShuffledOrder(anchorIndex: savedIdx);
      _didRestoreQueueOnStartup = true;

      final restoredSong = list[savedIdx];
      if (restoredSong.filePath.startsWith('ytm://')) {
        // Offline-first: do NOT eagerly resolve online YTM stream on cold start.
        _pendingRestorePositionMs =
            (_resumePlayback && savedPosMs > 0) ? savedPosMs : null;
        _emitState(
          _stateController.value.copyWith(
            queue: List.unmodifiable(_queue),
            currentSong: restoredSong,
            currentIndex: savedIdx,
            position: Duration(milliseconds: _pendingRestorePositionMs ?? 0),
            duration: restoredSong.duration > 0
                ? Duration(milliseconds: restoredSong.duration)
                : Duration.zero,
            isPlaying: false,
            processingState: ProcessingState.idle,
            clearError: true,
          ),
        );
        return;
      }

      await _loadIndex(savedIdx, silentError: true);
      if (_hasUserInteraction || _isDisposed) return;

      if (_resumePlayback && savedPosMs > 0) {
        await seek(Duration(milliseconds: savedPosMs));
      }
      _updateState();
    } catch (_) {}
  }

  void _updateState() {
    final s = _stateController.value;
    _emitState(
      s.copyWith(
        queue: List.unmodifiable(_queue),
        currentIndex:
            _queue.isEmpty ? 0 : s.currentIndex.clamp(0, _queue.length - 1),
      ),
    );
    unawaited(_saveQueueState());
  }

  void _handlePlaybackComplete() async {
    final s = _stateController.value;
    if (s.repeatMode == RepeatMode.one) {
      await seek(Duration.zero);
      await play();
      return;
    }
    await next();
  }

  void dispose() {
    _isDisposed = true;
    _fadeCancelled = true;
    _sleepFadeGeneration++;
    _isSleepFading = false;
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    unawaited(NativeAudioEffectsService.instance.release());
    _player.dispose();
    _stateController.close();
    _effectsStatusController.close();
    _equalizerDeviceParamsController.close();
  }
}
