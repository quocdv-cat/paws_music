import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../models/song.dart';
import '../diagnostics/app_logger.dart';
import '../diagnostics/crash_reporter.dart';
import '../youtube/sponsorblock_service.dart';
import '../youtube/youtube_backend.dart';
import '../youtube/youtube_music_service.dart';
import '../youtube/youtube_stream_proxy.dart';
import 'equalizer_service.dart';
import 'native_audio_effects_service.dart';
import 'notification_artwork_resolver.dart';
import 'replay_gain_parser.dart';
import 'sleep_timer_service.dart';

enum RepeatMode { off, all, one }

enum ShuffleMode { off, on }

class _MissingLocalAudioFileException implements Exception {
  const _MissingLocalAudioFileException(this.filePath);

  final String filePath;

  @override
  String toString() => 'FileNotFoundException: Audio file not found ($filePath)';
}

/// Immutable state for A-B section looping on the current track.
@immutable
class ABLoopState {
  const ABLoopState({this.start, this.end});

  final Duration? start;
  final Duration? end;

  bool get hasStart => start != null;
  bool get isActive => start != null && end != null && end! > start!;

  ABLoopState copyWith({
    Duration? start,
    Duration? end,
    bool clearEnd = false,
  }) {
    return ABLoopState(
      start: start ?? this.start,
      end: clearEnd ? null : (end ?? this.end),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ABLoopState &&
          runtimeType == other.runtimeType &&
          start == other.start &&
          end == other.end;

  @override
  int get hashCode => Object.hash(start, end);
}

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

  Duration get clampedFadeOut =>
      Duration(milliseconds: fadeOutDuration.inMilliseconds.clamp(0, 6000));

  Duration get clampedFadeIn =>
      Duration(milliseconds: fadeInDuration.inMilliseconds.clamp(0, 6000));

  Duration get totalDuration =>
      enabled ? clampedFadeOut + clampedFadeIn : Duration.zero;

  int get clampedSteps => steps.clamp(1, 30);

  factory AudioCrossfadeConfig.fromSeconds(int seconds) {
    final clamped = seconds.clamp(0, 12);
    if (clamped <= 0) {
      return const AudioCrossfadeConfig(enabled: false);
    }
    return AudioCrossfadeConfig(
      enabled: true,
      fadeOutDuration: Duration(milliseconds: (clamped * 500).clamp(200, 6000)),
      fadeInDuration: Duration(milliseconds: (clamped * 500).clamp(200, 6000)),
      steps: (clamped * 3).clamp(6, 24),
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
    this.bufferedPosition = Duration.zero,
    this.queue = const [],
    this.currentIndex = 0,
    this.shuffleMode = ShuffleMode.off,
    this.repeatMode = RepeatMode.off,
    this.volume = 1.0,
    this.speed = 1.0,
    this.pitch = 1.0,
    this.processingState = ProcessingState.idle,
    this.isTransitioningTrack = false,
    this.lastError,
  });

  final Song? currentSong;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;
  final List<Song> queue;
  final int currentIndex;
  final ShuffleMode shuffleMode;
  final RepeatMode repeatMode;
  final double volume;
  final double speed;
  final double pitch;
  final ProcessingState processingState;
  final bool isTransitioningTrack;
  final String? lastError;

  PlayerStateModel copyWith({
    Song? currentSong,
    bool clearCurrentSong = false,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    Duration? bufferedPosition,
    List<Song>? queue,
    int? currentIndex,
    ShuffleMode? shuffleMode,
    RepeatMode? repeatMode,
    double? volume,
    double? speed,
    double? pitch,
    ProcessingState? processingState,
    bool? isTransitioningTrack,
    String? lastError,
    bool clearError = false,
  }) {
    return PlayerStateModel(
      currentSong: clearCurrentSong ? null : (currentSong ?? this.currentSong),
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      shuffleMode: shuffleMode ?? this.shuffleMode,
      repeatMode: repeatMode ?? this.repeatMode,
      volume: volume ?? this.volume,
      speed: speed ?? this.speed,
      pitch: pitch ?? this.pitch,
      processingState: processingState ?? this.processingState,
      isTransitioningTrack: isTransitioningTrack ?? this.isTransitioningTrack,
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

  final _stateController = BehaviorSubject<PlayerStateModel>.seeded(
    const PlayerStateModel(),
  );
  Stream<PlayerStateModel> get stateStream => _stateController.stream;
  PlayerStateModel get currentState => _stateController.value;

  final _effectsStatusController = BehaviorSubject<AudioEffectsStatus>.seeded(
    const AudioEffectsStatus(),
  );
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

  final _enableNotificationController = BehaviorSubject<bool>.seeded(true);
  Stream<bool> get enableNotificationStream =>
      _enableNotificationController.stream.distinct();

  final _abLoopController = BehaviorSubject<ABLoopState>.seeded(
    const ABLoopState(),
  );
  Stream<ABLoopState> get abLoopStream => _abLoopController.stream.distinct();
  ABLoopState get abLoopState => _abLoopController.value;

  final _sponsorSegmentsController =
      BehaviorSubject<List<SponsorSegment>>.seeded(const []);
  Stream<List<SponsorSegment>> get sponsorSegmentsStream =>
      _sponsorSegmentsController.stream;
  List<SponsorSegment> get currentSponsorSegments =>
      _sponsorSegmentsController.value;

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
  bool _skipSilenceEnabled = false;
  bool _sponsorBlockEnabled = false;
  DateTime? _lastAbLoopSeekAt;
  SponsorBlockService? _ownedSponsorBlockService;
  @visibleForTesting
  SponsorBlockService? sponsorBlockServiceOverride;
  String? _sponsorSegmentsSongId;
  final Set<String> _skippedSponsorUuids = {};
  int _crossfadeSeconds = 0;
  AudioCrossfadeConfig _crossfadeConfig = const AudioCrossfadeConfig();
  bool _volumeNormalization = false;
  ReplayGainMode _replayGainMode = ReplayGainMode.off;
  double _currentReplayGainDb = 0.0;
  double _currentReplayGainMultiplier = 1.0;
  final Map<String, ReplayGainData> _replayGainCache = {};
  final Map<String, double> _ytmLoudnessCache = {};
  static const int _maxReplayGainCacheEntries = 128;

  double _baseVolume = 1.0;
  double _crossfadeEnvelope = 1.0;
  double _sleepFadeEnvelope = 1.0;
  double _lastAppliedPlayerVolume = 1.0;
  double _lastLoudnessEnhancerDb = 0.0;
  int _crossfadeGeneration = 0;
  int? _pendingFadeInGeneration;
  bool _endOfTrackCrossfadeActive = false;
  bool _crossfadeEarlyCompleted = false;
  bool _hasCrossfadeTriggeredForCurrentLoad = false;
  Timer? _crossfadeTimer;
  Completer<void>? _crossfadeTimerCompleter;

  /// Optional resolver invoked when Smart Queue is enabled and playback
  /// approaches or reaches the end of a non-repeating queue.
  Future<List<Song>> Function(Song currentSong, List<Song> currentQueue)?
  smartQueueResolver;
  bool _smartQueueEnabled = false;
  Future<int>? _inflightSmartQueueFuture;
  int _smartQueueGeneration = 0;
  final List<String> _recentSmartQueueKeys = [];
  bool _proactiveSmartQueueAttemptedForLoad = false;

  StreamQuality _streamQuality = StreamQuality.high;
  bool _fadeCancelled = false;
  bool _isSleepFading = false;
  int _sleepFadeGeneration = 0;
  EqualizerState? _pendingEqualizerState;
  int? _attachedAndroidAudioSessionId;
  bool _hasDeferredEqualizerApply = false;
  bool _isLoadingSource = false;
  bool _isUpdatingSource = false;
  bool _isTransitioningTrack = false;
  int _transitionGeneration = 0;
  int _playbackInterruptGeneration = 0;
  bool _playRequestedWhileLoading = false;
  int _loadGeneration = 0;
  int _queueCallSeq = 0;
  YouTubeCancelToken? _activeYtmResolveToken;
  String? _activeProxyStreamKey;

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
  bool _restoredWasPlaying = false;
  int? _pendingRestorePositionMs;

  // Missing local file bounded auto-skip state
  static const int maxConsecutiveMissingSkips = 5;
  int _consecutiveLocalLoadErrors = 0;
  bool _autoSkipInFlight = false;
  bool _playbackIntentActive = false;
  final Set<String> _recentlyAutoSkippedSongIds = <String>{};

  /// Optional test hook overriding filesystem existence checks for local
  /// tracks. Under `FLUTTER_TEST`, defaults to `true` unless overridden so
  /// existing unit tests using synthetic paths keep working deterministically.
  @visibleForTesting
  bool Function(String filePath)? localFileExistsOverride;

  @visibleForTesting
  int get consecutiveLocalLoadErrorsForTest => _consecutiveLocalLoadErrors;

  @visibleForTesting
  bool get autoSkipInFlightForTest => _autoSkipInFlight;

  @visibleForTesting
  void handlePlaybackStreamErrorForTest(
    String rawError, {
    Object? originalError,
  }) => _handlePlaybackStreamError(rawError, originalError: originalError);

  // Audio session interruption / ducking state
  static const double duckedEnvelopeTarget = 0.25;
  static const Duration duckRampDuration = Duration(milliseconds: 250);
  static const int _duckRampSteps = 10;
  bool _isDucking = false;
  double _duckEnvelope = 1.0;
  int _duckRampGeneration = 0;
  Timer? _duckRampTimer;
  Completer<void>? _duckRampCompleter;
  bool _wasPlayingBeforeInterruption = false;
  bool _idleRestoreLoadInFlight = false;

  @visibleForTesting
  bool get isDuckingForTest => _isDucking;

  @visibleForTesting
  double get duckEnvelopeForTest => _duckEnvelope;

  @visibleForTesting
  bool get hasActiveDuckTimerForTest => _duckRampTimer != null;

  @visibleForTesting
  void handleAudioInterruptionForTest(AudioInterruptionEvent event) =>
      _handleAudioInterruption(event);

  @visibleForTesting
  Future<void> handleBecomingNoisyForTest() => _handleBecomingNoisy();

  @visibleForTesting
  bool get wasPlayingBeforeInterruptionForTest => _wasPlayingBeforeInterruption;

  @visibleForTesting
  bool get isLoadingSourceForTest => _isLoadingSource;

  @visibleForTesting
  bool get idleRestoreLoadInFlightForTest => _idleRestoreLoadInFlight;

  @visibleForTesting
  bool get playRequestedWhileLoadingForTest => _playRequestedWhileLoading;

  @visibleForTesting
  int? get pendingRestorePositionMsForTest => _pendingRestorePositionMs;

  @visibleForTesting
  Future<void> waitForDuckRampForTest() async {
    final pending = _duckRampCompleter;
    if (pending != null) {
      await pending.future;
    }
  }

  @visibleForTesting
  Future<void> waitForCrossfadeForTest() async {
    final pending = _crossfadeTimerCompleter;
    if (pending != null) {
      await pending.future;
    }
  }

  @visibleForTesting
  Future<bool> rampDuckEnvelopeForTest({
    required double target,
    Duration duration = duckRampDuration,
    int steps = _duckRampSteps,
  }) => _rampDuckEnvelope(target: target, duration: duration, steps: steps);

  @visibleForTesting
  void resetDuckForTest() => _cancelDuckRamp(resetEnvelope: true);

  // Windowed ConcatenatingAudioSource tracking for just_audio_background
  static const int _maxGaplessWindowLength = 20;
  int _activeWindowSlot = 0;
  int _activeWindowLength = 0;
  List<int> _windowQueueIndices = const [];
  static const Duration queueSaveDebounceDuration = Duration(milliseconds: 350);

  /// Optional hydrator resolving song IDs from the local repository during v2
  /// compact queue restoration.
  Future<Map<String, Song>> Function(List<String> ids)? queueSongHydrator;

  Timer? _saveQueueDebounceTimer;
  int _lastPositionPersistMs = -1;
  static const int maxYtmRecoveriesPerTrack = 3;
  static const Duration ytmRecoveryCooldown = Duration(seconds: 15);
  String? _ytmRecoverySongId;
  int _ytmRecoveryCount = 0;
  DateTime? _lastYtmRecoveryAt;

  @visibleForTesting
  List<int> get windowQueueIndicesForTest =>
      List<int>.unmodifiable(_windowQueueIndices);

  @visibleForTesting
  double get activeDspHeadroomDbForTest => _activeDspHeadroomDb;

  @visibleForTesting
  double get lastLoudnessEnhancerDbForTest => _lastLoudnessEnhancerDb;

  @visibleForTesting
  bool get hasPendingFadeInForTest => _pendingFadeInGeneration != null;

  @visibleForTesting
  int get activeWindowSlotForTest => _activeWindowSlot;

  @visibleForTesting
  int get activeWindowLengthForTest => _activeWindowLength;

  static const _keySavedQueue = 'player_saved_queue';
  static const _keySavedIndex = 'player_saved_index';
  static const _keySavedPositionMs = 'player_saved_position_ms';
  static const _keySavedWasPlaying = 'player_saved_was_playing';
  static const _keyStreamQuality = 'player_stream_quality';
  static const keyYtmLastLocalPlaybackAtMs =
      'settings_ytm_last_local_playback_at_ms';
  static const Duration _lastLocalPlaybackPersistThrottle = Duration(
    seconds: 15,
  );

  DateTime? _lastLocalPlaybackAt;
  DateTime? _lastLocalPlaybackPersistAt;

  /// Optional callback invoked when local playback timestamp is persisted.
  Future<void> Function(DateTime timestamp)? onLocalPlaybackTimestampUpdated;

  /// Latest UTC timestamp when playback actively played/progressed on this
  /// device. Persisted to SharedPreferences across app restarts for the
  /// cross-device ServerQueue 60-second anti-self-pull guard.
  DateTime? get lastLocalPlaybackAt => _lastLocalPlaybackAt;

  @visibleForTesting
  void setLastLocalPlaybackAtForTest(DateTime? timestamp) {
    _lastLocalPlaybackAt = timestamp?.toUtc();
    _lastLocalPlaybackPersistAt = timestamp?.toUtc();
  }

  void _recordLocalPlaybackActivity({bool forcePersist = false}) {
    if (_isDisposed) return;
    final now = DateTime.now().toUtc();
    _lastLocalPlaybackAt = now;
    final shouldPersist =
        forcePersist ||
        _lastLocalPlaybackPersistAt == null ||
        now.difference(_lastLocalPlaybackPersistAt!) >=
            _lastLocalPlaybackPersistThrottle;
    if (!shouldPersist) return;
    _lastLocalPlaybackPersistAt = now;
    final callback = onLocalPlaybackTimestampUpdated;
    if (callback != null) {
      unawaited(callback(now));
      return;
    }
    unawaited(_persistLastLocalPlaybackAt(now));
  }

  Future<void> _persistLastLocalPlaybackAt(DateTime timestamp) async {
    if (_isDisposed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        keyYtmLastLocalPlaybackAtMs,
        timestamp.toUtc().millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  // Keys shared with AdvancedPlaybackNotifier
  static const _keyAdvSpeed = 'adv_playback_speed';
  static const _keyAdvPitch = 'adv_playback_pitch';
  static const _keyAdvGapless = 'adv_gapless_playback';
  static const _keyAdvSkipSilence = 'adv_skip_silence';
  static const _keyAdvSponsorBlock = 'adv_sponsor_block';
  static const _keyAdvCrossfade = 'adv_crossfade_seconds';
  static const _keyAdvVolumeNorm = 'adv_volume_normalization';
  static const _keyAdvReplayGainMode = 'adv_replay_gain_mode';
  static const _keyAdvSmartQueue = 'adv_smart_queue_enabled';

  StreamQuality get streamQuality => _streamQuality;
  AudioCrossfadeConfig get crossfadeConfig => _crossfadeConfig;
  bool get isSleepFading => _isSleepFading;
  bool get autoPlay => _autoPlay;
  bool get resumePlayback => _resumePlayback;
  bool get enableNotification => _enableNotification;
  bool get gaplessPlayback => _gaplessPlayback;
  bool get skipSilenceEnabled => _skipSilenceEnabled;
  bool get sponsorBlockEnabled => _sponsorBlockEnabled;
  bool get hasUserInteraction => _hasUserInteraction;
  bool get restoredWasPlayingOnStartup => _restoredWasPlaying;
  ReplayGainMode get replayGainMode => _effectiveReplayGainMode;
  bool get smartQueueEnabled => _smartQueueEnabled;
  double get currentReplayGainDb => _currentReplayGainDb;
  double get currentReplayGainMultiplier => _currentReplayGainMultiplier;
  bool get isEndOfTrackCrossfading => _endOfTrackCrossfadeActive;
  bool get isTransitioningTrack => _isTransitioningTrack;

  int _beginTrackTransition() {
    final token = ++_transitionGeneration;
    _isTransitioningTrack = true;
    final s = _stateController.value;
    if (!s.isTransitioningTrack) {
      _emitState(s.copyWith(isTransitioningTrack: true));
    }
    return token;
  }

  void _endTrackTransition(int token) {
    if (token != _transitionGeneration) return;
    _clearTrackTransition();
  }

  void _clearTrackTransition() {
    ++_transitionGeneration;
    if (!_isTransitioningTrack &&
        !_stateController.value.isTransitioningTrack) {
      return;
    }
    _isTransitioningTrack = false;
    final s = _stateController.value;
    if (s.isTransitioningTrack) {
      _emitState(s.copyWith(isTransitioningTrack: false));
    }
  }

  bool _willAutoAdvanceOnComplete(PlayerStateModel s) {
    if (_queue.isEmpty) return false;
    if (s.repeatMode == RepeatMode.one || s.repeatMode == RepeatMode.all) {
      return true;
    }
    if (s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty) {
      final pos = _shuffledIndices.indexOf(s.currentIndex);
      if (pos >= 0 && pos + 1 < _shuffledIndices.length) return true;
    } else if (s.currentIndex + 1 < _queue.length) {
      return true;
    }
    return _smartQueueEnabled &&
        smartQueueResolver != null &&
        s.currentSong != null;
  }

  /// Returns true when advancing to a next track is available (either later in
  /// the queue/shuffled order, when Repeat All wraps, or when Smart Queue is
  /// enabled).
  bool get hasNextTrack {
    if (_queue.isEmpty) return false;
    final s = _stateController.value;
    if (s.repeatMode == RepeatMode.all || _smartQueueEnabled) return true;
    if (s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty) {
      final pos = _shuffledIndices.indexOf(s.currentIndex);
      return pos >= 0 && pos + 1 < _shuffledIndices.length;
    }
    return s.currentIndex + 1 < _queue.length;
  }

  @visibleForTesting
  double get currentAppliedVolumeForTest => _lastAppliedPlayerVolume;

  @visibleForTesting
  double get crossfadeEnvelopeForTest => _crossfadeEnvelope;

  @visibleForTesting
  bool get isCrossfadeTimerActiveForTest => _crossfadeTimer != null;

  @visibleForTesting
  void triggerEndOfTrackCrossfadeCheckForTest(
    Duration position,
    Duration duration,
  ) {
    _maybeTriggerEndOfTrackCrossfade(position, duration);
  }

  @visibleForTesting
  void simulatePlaybackStreamErrorForTest(String error) {
    _handlePlaybackStreamError(error);
  }

  @visibleForTesting
  static String sanitizeErrorForTest(Object error) => _sanitizeError(error);

  @visibleForTesting
  YouTubeCancelToken? get activeYtmResolveTokenForTest =>
      _activeYtmResolveToken;

  @visibleForTesting
  void resetYtmRecoveryStateForTest() {
    _ytmRecoverySongId = null;
    _ytmRecoveryCount = 0;
    _lastYtmRecoveryAt = null;
  }

  @visibleForTesting
  bool allowProxyInTest = false;

  @visibleForTesting
  void setReplayGainCacheForTest(String filePath, ReplayGainData data) {
    _putBoundedReplayGainCache(filePath, data);
  }

  @visibleForTesting
  void setYtmLoudnessCacheForTest(String videoId, double loudnessDb) {
    _cacheYtmLoudness(videoId, loudnessDb);
  }

  @visibleForTesting
  bool get hasDeferredEqualizerApplyForTest => _hasDeferredEqualizerApply;

  @visibleForTesting
  bool get isAndroidEqualizerReadyForTest => _isAndroidEqualizerReady;

  @visibleForTesting
  void configureAndroidEqualizerForTest({
    AndroidEqualizer? equalizer,
    int? attachedSessionId,
    bool clearAttachedSession = false,
    bool resetPending = false,
  }) {
    _androidEqualizer = equalizer;
    if (clearAttachedSession) {
      _attachedAndroidAudioSessionId = null;
    } else if (attachedSessionId != null) {
      _attachedAndroidAudioSessionId = attachedSessionId;
    }
    if (resetPending) {
      _pendingEqualizerState = null;
      _hasDeferredEqualizerApply = false;
    }
  }

  @visibleForTesting
  void handlePositionUpdateForTest(Duration pos) {
    _onPlaybackPositionUpdate(pos);
  }

  @visibleForTesting
  void clearReplayGainCachesForTest() {
    _replayGainCache.clear();
    _ytmLoudnessCache.clear();
  }

  ReplayGainMode get _effectiveReplayGainMode {
    if (!_volumeNormalization && _replayGainMode == ReplayGainMode.off) {
      return ReplayGainMode.off;
    }
    if (_volumeNormalization && _replayGainMode == ReplayGainMode.off) {
      return ReplayGainMode.track;
    }
    return _replayGainMode;
  }

  Future<void> ensureInitialized() => _initCompleter.future;

  static String _sanitizeError(Object error) {
    final text = error.toString();
    final scrubbed = CrashReporter.scrubSensitiveData(text);
    return scrubbed.replaceAllMapped(
      RegExp(
        r'([?&](?:sig|lsig|ip|expire|token|sapisid|key|auth)=)[^&\s]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}[REDACTED]',
    );
  }

  void setCrossfadeConfig(AudioCrossfadeConfig config) {
    _crossfadeConfig = config;
    if (!config.enabled) {
      _crossfadeSeconds = 0;
      _cancelCrossfade(resetEnvelope: true);
    } else if (_crossfadeSeconds == 0) {
      _crossfadeSeconds = (config.clampedFadeOut.inMilliseconds / 500)
          .round()
          .clamp(1, 12);
    }
  }

  Future<void> setReplayGainMode(ReplayGainMode mode) async {
    _replayGainMode = mode;
    _volumeNormalization = mode != ReplayGainMode.off;
    final currentSong = _stateController.value.currentSong;
    if (currentSong != null) {
      await _resolveAndApplyReplayGainForSong(
        currentSong,
        songId: currentSong.id,
      );
    } else {
      _currentReplayGainDb = 0.0;
      _currentReplayGainMultiplier = 1.0;
      await _applyEffectiveVolumeAndLoudness();
    }
  }

  Future<void> setSmartQueueEnabled(bool enabled) async {
    _smartQueueEnabled = enabled;
    if (!enabled) {
      ++_smartQueueGeneration;
      _proactiveSmartQueueAttemptedForLoad = false;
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
    // Use a plain AudioPlayer without attaching AndroidEqualizer /
    // AndroidLoudnessEnhancer via just_audio's AudioPipeline. In just_audio
    // 0.10.6, setAudioSource() can call Equalizer.getNumberOfBands() on a null
    // reference when ExoPlayer's initial audioSessionId is unset. Native DSP
    // effects are safely attached via AudioEffectsManager on
    // androidAudioSessionIdStream instead.
    _androidEqualizer = null;
    _androidLoudnessEnhancer = null;
    _player = AudioPlayer(
      handleInterruptions: false,
      androidApplyAudioAttributes: true,
      handleAudioSessionActivation: true,
    );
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
            if (s.isPlaying && s.currentSong != null && pos > Duration.zero) {
              _recordLocalPlaybackActivity();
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
            _onPlaybackPositionUpdate(pos);
          },
          onError: (Object error, StackTrace stackTrace) {
            final sanitized = _sanitizeError(error);
            unawaited(
              AppLogger.w(
                'positionStream error: $sanitized',
                tag: 'AudioPlayerService',
              ),
            );
            _emitState(_stateController.value.copyWith(lastError: sanitized));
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
            final sanitized = _sanitizeError(error);
            unawaited(
              AppLogger.w(
                'durationStream error: $sanitized',
                tag: 'AudioPlayerService',
              ),
            );
            _emitState(_stateController.value.copyWith(lastError: sanitized));
          },
        ),
      );

      _subscriptions.add(
        _player.bufferedPositionStream.listen((buffered) {
          final s = _stateController.value;
          if (buffered == s.bufferedPosition) return;
          final deltaMs =
              (buffered.inMilliseconds - s.bufferedPosition.inMilliseconds)
                  .abs();
          if (buffered != Duration.zero && deltaMs < 250) return;
          _emitState(s.copyWith(bufferedPosition: buffered));
        }, onError: (Object error, StackTrace stackTrace) {}),
      );

      _subscriptions.add(
        _player.playerStateStream.listen(
          (ps) {
            final s = _stateController.value;
            final willAutoAdvanceOnComplete =
                ps.processingState == ProcessingState.completed &&
                !_isUpdatingSource &&
                !_isLoadingSource &&
                (_endOfTrackCrossfadeActive || _willAutoAdvanceOnComplete(s));
            if (willAutoAdvanceOnComplete && !_isTransitioningTrack) {
              ++_transitionGeneration;
              _isTransitioningTrack = true;
            } else if (_isTransitioningTrack &&
                ps.playing &&
                ps.processingState == ProcessingState.ready &&
                !_isLoadingSource &&
                !_isUpdatingSource) {
              ++_transitionGeneration;
              _isTransitioningTrack = false;
            }

            if (ps.playing != s.isPlaying ||
                ps.processingState != s.processingState ||
                _isTransitioningTrack != s.isTransitioningTrack) {
              if (ps.playing && !s.isPlaying && s.currentSong != null) {
                _recordLocalPlaybackActivity(forcePersist: true);
              }
              _emitState(
                s.copyWith(
                  isPlaying: ps.playing,
                  processingState: ps.processingState,
                  isTransitioningTrack: _isTransitioningTrack,
                ),
              );
            }

            if (ps.playing &&
                ps.processingState == ProcessingState.ready &&
                !_isLoadingSource &&
                !_isUpdatingSource) {
              _consecutiveLocalLoadErrors = 0;
              _playbackIntentActive = true;
              _maybeStartPendingFadeIn();
            }

            if (ps.processingState == ProcessingState.completed &&
                !_isUpdatingSource &&
                !_isLoadingSource) {
              if (_endOfTrackCrossfadeActive) {
                _crossfadeEarlyCompleted = true;
                _completeCrossfadeRampEarly();
              } else {
                unawaited(_handlePlaybackComplete());
              }
            }
          },
          onError: (Object error, StackTrace stackTrace) {
            final sanitized = _sanitizeError(error);
            unawaited(
              AppLogger.w(
                'playerStateStream error: $sanitized',
                tag: 'AudioPlayerService',
              ),
            );
            if (_tryHandleLocalStreamError(error, sanitized)) {
              return;
            }
            _clearTrackTransition();
            _cancelCrossfade(resetEnvelope: true);
            unawaited(_persistSavedWasPlaying(false));
            _emitState(
              _stateController.value.copyWith(
                isPlaying: false,
                processingState: ProcessingState.idle,
                isTransitioningTrack: false,
                lastError: sanitized,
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
            unawaited(
              AppLogger.w(
                'playbackEventStream error: $sanitized',
                tag: 'AudioPlayerService',
              ),
            );
            _handlePlaybackStreamError(sanitized, originalError: error);
          },
        ),
      );

      // just_audio 0.10.x delivers Android ExoPlayer runtime errors via
      // PlaybackEvent(errorCode, errorMessage) -> errorStream rather than
      // playbackEventStream.onError. Subscribe directly so mid-playback
      // missing/corrupted local files trigger bounded auto-skip instead of
      // stranding MediaSession permanently in ProcessingState.idle / NONE(0).
      _subscriptions.add(
        _player.errorStream.listen((PlayerException error) {
          final sanitized = _sanitizeError(error);
          unawaited(
            AppLogger.w(
              'errorStream PlayerException (code=${error.code}, index=${error.index}): $sanitized',
              tag: 'AudioPlayerService',
            ),
          );
          // While _loadIndex / _setPlayerSourcesForWindow is actively loading,
          // the load Future owns error handling & bounded auto-skip; ignore
          // concurrent event-channel errors to prevent double-skip or premature
          // state clobbering.
          if (_isLoadingSource || _isUpdatingSource) {
            return;
          }
          _handlePlaybackStreamError(
            sanitized,
            originalError: error,
            failedWindowSlot: error.index,
          );
        }),
      );

      _subscriptions.add(
        _player.currentIndexStream.listen(
          (newIdx) {
            if (_isUpdatingSource || _isLoadingSource || _isDisposed) return;
            if (_player.processingState == ProcessingState.idle ||
                _player.playbackEvent.errorCode != null) {
              return;
            }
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
                final nextSong = _queue[targetQueueIdx];
                if (_recentlyAutoSkippedSongIds.contains(nextSong.id)) {
                  return;
                }
                _activeWindowSlot = newIdx;
                _consecutiveLocalLoadErrors = 0;
                _lastPositionPersistMs = -1;
                _hasCrossfadeTriggeredForCurrentLoad = false;
                _proactiveSmartQueueAttemptedForLoad = false;
                clearABLoop();
                unawaited(_loadSponsorSegmentsForSong(nextSong));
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
                _currentReplayGainDb = 0.0;
                _currentReplayGainMultiplier = 1.0;
                if (_applyCachedReplayGainSync(nextSong)) {
                  unawaited(_applyEffectiveVolumeAndLoudness());
                } else {
                  unawaited(
                    _resolveAndApplyReplayGainForSong(
                      nextSong,
                      songId: nextSong.id,
                    ),
                  );
                }
                unawaited(_prefetchReplayGainForNeighbors(targetQueueIdx));
                unawaited(_saveQueueState());
                if (_windowQueueIndices.length >= _maxGaplessWindowLength &&
                    (newIdx <= 1 || newIdx >= _windowQueueIndices.length - 2)) {
                  unawaited(_syncGaplessWindowAfterQueueMutation());
                }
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
            unawaited(
              AppLogger.w(
                'currentIndexStream error: ${_sanitizeError(error)}',
                tag: 'AudioPlayerService',
              ),
            );
          },
        ),
      );

      try {
        _subscriptions.add(
          _player.androidAudioSessionIdStream.listen(
            (sessionId) async {
              if (_isDisposed) return;
              final validSession = (sessionId != null && sessionId > 0)
                  ? sessionId
                  : null;
              _attachedAndroidAudioSessionId = validSession;
              if (validSession != null) {
                final caps = await NativeAudioEffectsService.instance
                    .attachSession(validSession);
                if (_isDisposed) return;
                if (caps.eqCenterFrequenciesHz.isNotEmpty) {
                  _emitEqualizerDeviceParams(
                    EqualizerDeviceParams.fromHardware(
                      minDecibels:
                          caps.eqMinDecibels ?? EqualizerState.minBandGainDb,
                      maxDecibels:
                          caps.eqMaxDecibels ?? EqualizerState.maxBandGainDb,
                      centerFrequenciesHz: caps.eqCenterFrequenciesHz,
                    ),
                  );
                }
                final pendingEq = _pendingEqualizerState;
                if (pendingEq != null) {
                  await applyEqualizerState(pendingEq);
                } else {
                  await _probeEqualizerDeviceParams();
                }
                await _syncLoudnessEnhancer();
              }
            },
            onError: (Object error, StackTrace stackTrace) {
              unawaited(
                AppLogger.w(
                  'androidAudioSessionIdStream error: ${_sanitizeError(error)}',
                  tag: 'AudioPlayerService',
                ),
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
              unawaited(_handleBecomingNoisy());
            },
            onError: (Object error, StackTrace stackTrace) {
              unawaited(
                AppLogger.w(
                  'becomingNoisyStream error: ${_sanitizeError(error)}',
                  tag: 'AudioPlayerService',
                ),
              );
            },
          ),
        );

        // Handle incoming calls, ducking, and transient audio interruptions
        _subscriptions.add(
          session.interruptionEventStream.listen(
            _handleAudioInterruption,
            onError: (Object error, StackTrace stackTrace) {
              unawaited(
                AppLogger.w(
                  'interruptionStream error: ${_sanitizeError(error)}',
                  tag: 'AudioPlayerService',
                ),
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
        if (!_enableNotificationController.isClosed) {
          _enableNotificationController.add(_enableNotification);
        }

        _gaplessPlayback = prefs.getBool(_keyAdvGapless) ?? true;
        _skipSilenceEnabled = prefs.getBool(_keyAdvSkipSilence) ?? false;
        _sponsorBlockEnabled = prefs.getBool(_keyAdvSponsorBlock) ?? false;
        if (_skipSilenceEnabled) {
          try {
            await _player.setSkipSilenceEnabled(true);
          } catch (_) {}
        }
        _volumeNormalization = prefs.getBool(_keyAdvVolumeNorm) ?? false;
        final rgStr = prefs.getString(_keyAdvReplayGainMode);
        if (rgStr != null) {
          _replayGainMode = ReplayGainMode.values.firstWhere(
            (m) => m.name == rgStr,
            orElse: () => _volumeNormalization
                ? ReplayGainMode.track
                : ReplayGainMode.off,
          );
          _volumeNormalization = _replayGainMode != ReplayGainMode.off;
        } else {
          _replayGainMode = _volumeNormalization
              ? ReplayGainMode.track
              : ReplayGainMode.off;
        }
        _smartQueueEnabled = prefs.getBool(_keyAdvSmartQueue) ?? false;
        _crossfadeSeconds = (prefs.getInt(_keyAdvCrossfade) ?? 0).clamp(0, 12);
        _crossfadeConfig = AudioCrossfadeConfig.fromSeconds(_crossfadeSeconds);

        final savedSpeed = (prefs.getDouble(_keyAdvSpeed) ?? 1.0).clamp(
          0.25,
          3.0,
        );
        final savedPitch = (prefs.getDouble(_keyAdvPitch) ?? 1.0).clamp(
          0.5,
          2.0,
        );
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
        final savedLastLocalMs = prefs.getInt(keyYtmLastLocalPlaybackAtMs);
        if (savedLastLocalMs != null && savedLastLocalMs > 0) {
          final restoredTs = DateTime.fromMillisecondsSinceEpoch(
            savedLastLocalMs,
            isUtc: true,
          );
          if (_lastLocalPlaybackAt == null ||
              restoredTs.isAfter(_lastLocalPlaybackAt!)) {
            _lastLocalPlaybackAt = restoredTs;
          }
        }
        final defaultShuffle =
            prefs.getBool('settings_default_shuffle') ?? false;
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

        // Restore remembered queue first so cold-start hydration is never
        // delayed by EqualizerService or AndroidEqualizer setup.
        if (_rememberQueue && !_hasUserInteraction && _queue.isEmpty) {
          await _restoreQueueState(prefs);
        }

        // Load saved equalizer state asynchronously without blocking startup;
        // AndroidEqualizer platform calls are deferred until an audio session
        // or source is active.
        unawaited(_loadAndApplyInitialEqualizerState());
      } catch (_) {}
    } finally {
      if (!_initCompleter.isCompleted) {
        _initCompleter.complete();
      }
    }
  }

  void _cancelDuckRamp({bool resetEnvelope = false}) {
    ++_duckRampGeneration;
    _duckRampTimer?.cancel();
    _duckRampTimer = null;
    final pending = _duckRampCompleter;
    _duckRampCompleter = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete();
    }
    if (resetEnvelope) {
      _isDucking = false;
      _duckEnvelope = 1.0;
    }
  }

  Future<bool> _rampDuckEnvelope({
    required double target,
    Duration duration = duckRampDuration,
    int steps = _duckRampSteps,
  }) async {
    if (_isDisposed) return false;
    _cancelDuckRamp(resetEnvelope: false);
    final gen = _duckRampGeneration;
    final safeFrom = _duckEnvelope.isFinite
        ? _duckEnvelope.clamp(0.0, 1.0)
        : 1.0;
    final safeTo = target.isFinite ? target.clamp(0.0, 1.0) : 1.0;

    if ((safeFrom - safeTo).abs() < 0.001 || duration <= Duration.zero) {
      _duckEnvelope = safeTo;
      if (!_isSleepFading) {
        await _applyEffectiveVolumeAndLoudness();
      }
      return !_isDisposed && gen == _duckRampGeneration;
    }

    final safeSteps = steps.clamp(1, 20);
    final stepMs = (duration.inMilliseconds / safeSteps).round().clamp(1, 100);
    final completer = Completer<void>();
    _duckRampCompleter = completer;

    var step = 0;
    _duckRampTimer = Timer.periodic(Duration(milliseconds: stepMs), (timer) {
      if (_isDisposed || gen != _duckRampGeneration) {
        timer.cancel();
        if (identical(_duckRampTimer, timer)) {
          _duckRampTimer = null;
        }
        if (identical(_duckRampCompleter, completer)) {
          _duckRampCompleter = null;
        }
        if (!completer.isCompleted) {
          completer.complete();
        }
        return;
      }

      step++;
      final t = (step / safeSteps).clamp(0.0, 1.0);
      final eased = 0.5 - 0.5 * math.cos(math.pi * t);
      _duckEnvelope = (safeFrom + (safeTo - safeFrom) * eased).clamp(0.0, 1.0);

      if (step >= safeSteps) {
        _duckEnvelope = safeTo;
        timer.cancel();
        if (identical(_duckRampTimer, timer)) {
          _duckRampTimer = null;
        }
        if (identical(_duckRampCompleter, completer)) {
          _duckRampCompleter = null;
        }
        unawaited(() async {
          if (!_isSleepFading && !_isDisposed && gen == _duckRampGeneration) {
            await _applyEffectiveVolumeAndLoudness();
          }
          if (!completer.isCompleted) {
            completer.complete();
          }
        }());
        return;
      }

      if (!_isSleepFading) {
        unawaited(_applyEffectiveVolumeAndLoudness());
      }
    });

    await completer.future;
    return !_isDisposed && gen == _duckRampGeneration;
  }

  Future<void> _handleBecomingNoisy() async {
    if (_isDisposed) return;
    await pause();
  }

  void _handleAudioInterruption(AudioInterruptionEvent event) {
    if (_isDisposed) return;
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (!_isDucking || _duckEnvelope > duckedEnvelopeTarget + 0.001) {
            _isDucking = true;
            unawaited(_rampDuckEnvelope(target: duckedEnvelopeTarget));
          }
        case AudioInterruptionType.pause:
          if (_stateController.value.isPlaying ||
              _isTransitioningTrack ||
              _playRequestedWhileLoading) {
            _wasPlayingBeforeInterruption = true;
            unawaited(_pauseForInterruption());
          }
        case AudioInterruptionType.unknown:
          // Permanent audio focus loss (Android AUDIOFOCUS_LOSS): pause
          // cleanly and never auto-resume if AUDIOFOCUS_GAIN later arrives.
          _wasPlayingBeforeInterruption = false;
          if (_stateController.value.isPlaying ||
              _isTransitioningTrack ||
              _playRequestedWhileLoading ||
              _isDucking) {
            unawaited(_pauseForInterruption());
          }
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_isDucking || _duckEnvelope < 0.999) {
            _isDucking = false;
            if (!_isSleepFading) {
              unawaited(_rampDuckEnvelope(target: 1.0));
            } else {
              _cancelDuckRamp(resetEnvelope: true);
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
    ++_playbackInterruptGeneration;
    _playRequestedWhileLoading = false;
    _cancelDuckRamp(resetEnvelope: true);
    if (!_isSleepFading) {
      unawaited(_applyEffectiveVolumeAndLoudness());
    }
    _clearTrackTransition();
    _cancelCrossfade(resetEnvelope: true);
    try {
      await _player.pause();
    } catch (_) {}
    final s = _stateController.value;
    if (s.isPlaying || s.isTransitioningTrack) {
      _emitState(s.copyWith(isPlaying: false, isTransitioningTrack: false));
    }
    unawaited(_persistSavedWasPlaying(false));
  }

  bool _isLocalFilesystemPath(String filePath) {
    final trimmed = filePath.trim();
    if (trimmed.isEmpty) return false;
    final lower = trimmed.toLowerCase();
    return !lower.startsWith('ytm://') &&
        !lower.startsWith('content://') &&
        !lower.startsWith('http://') &&
        !lower.startsWith('https://') &&
        !lower.startsWith('asset://');
  }

  bool _localFilesystemFileExists(String filePath) {
    final override = localFileExistsOverride;
    if (override != null) {
      return override(filePath);
    }
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      return true;
    }
    try {
      return File(filePath).existsSync();
    } catch (_) {
      return true;
    }
  }

  bool _isMissingLocalFilesystemTrack(Song song) {
    return _isLocalFilesystemPath(song.filePath) &&
        !_localFilesystemFileExists(song.filePath);
  }

  bool _isAutoSkippableLocalSourceError(Object error) {
    if (error is _MissingLocalAudioFileException) return true;
    if (error is PlayerInterruptedException ||
        error is YouTubeCancelledException) {
      return false;
    }
    if (error is FileSystemException || error is PlayerException) {
      return true;
    }
    final lower = error.toString().toLowerCase();
    if (lower.contains('loading interrupted') ||
        lower.contains('connection aborted')) {
      return false;
    }
    return lower.contains('filenotfound') ||
        lower.contains('enoent') ||
        lower.contains('source error') ||
        lower.contains('no such file') ||
        lower.contains('does not exist') ||
        lower.contains('unable to open') ||
        lower.contains('error_code_io') ||
        lower.contains('unrecognizedinputformat');
  }

  int? _resolveNextAutoSkipIndex(int failedIndex, Set<int> visited) {
    if (_queue.length <= 1) return null;
    final s = _stateController.value;
    final useShuffleOrder =
        s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty;
    final order = useShuffleOrder
        ? _shuffledIndices
        : List<int>.generate(_queue.length, (i) => i);
    final pos = useShuffleOrder
        ? _shuffledIndices.indexOf(failedIndex)
        : failedIndex;
    if (pos < 0 || pos >= order.length) return null;

    var nextPos = pos + 1;
    if (nextPos >= order.length) {
      if (s.repeatMode == RepeatMode.all) {
        nextPos = 0;
      } else {
        return null;
      }
    }
    final candidate = order[nextPos];
    if (candidate < 0 ||
        candidate >= _queue.length ||
        visited.contains(candidate)) {
      return null;
    }
    return candidate;
  }

  bool _tryHandleLocalStreamError(
    Object error,
    String sanitizedError, {
    int? failedWindowSlot,
  }) {
    if (_autoSkipInFlight) {
      return true;
    }
    if (_isDisposed || _queue.isEmpty) {
      return false;
    }
    // Defer to _loadIndex's own catch/auto-skip loop while a source load is in
    // flight so concurrent stream errors never double-increment or clobber state.
    if (_isLoadingSource || _isUpdatingSource) {
      return true;
    }
    final s = _stateController.value;
    var fromIndex = s.currentIndex.clamp(0, _queue.length - 1);
    if (failedWindowSlot != null &&
        _windowQueueIndices.isNotEmpty &&
        failedWindowSlot >= 0 &&
        failedWindowSlot < _windowQueueIndices.length) {
      final mapped = _windowQueueIndices[failedWindowSlot];
      if (mapped >= 0 && mapped < _queue.length) {
        fromIndex = mapped;
      }
    }
    final failingSong = _queue[fromIndex];
    if (failingSong.filePath.startsWith('ytm://')) {
      return false;
    }
    // Guard against stale delayed errorStream events from a track already
    // skipped by _loadIndex (or a non-active slot while the active track is
    // already healthy/ready and playing), preventing double-skip past the next
    // valid track.
    if (_recentlyAutoSkippedSongIds.contains(failingSong.id) &&
        fromIndex != s.currentIndex) {
      return true;
    }
    if (failedWindowSlot != null &&
        failedWindowSlot != _activeWindowSlot &&
        _player.processingState == ProcessingState.ready &&
        _player.playing) {
      return true;
    }
    final wasActivePlayback =
        _playbackIntentActive ||
        s.isPlaying ||
        s.isTransitioningTrack ||
        _isTransitioningTrack ||
        _player.playing;
    if (!wasActivePlayback || !_isAutoSkippableLocalSourceError(error)) {
      return false;
    }
    if (_consecutiveLocalLoadErrors >= maxConsecutiveMissingSkips) {
      return false;
    }
    final nextCandidate = _resolveNextAutoSkipIndex(
      fromIndex,
      <int>{fromIndex},
    );
    if (nextCandidate == null) {
      return false;
    }

    _autoSkipInFlight = true;
    _consecutiveLocalLoadErrors++;
    _recentlyAutoSkippedSongIds.add(failingSong.id);
    final interruptGen = _playbackInterruptGeneration;
    final queueSeq = _queueCallSeq;
    unawaited(
      AppLogger.w(
        'Auto-skipping missing/unplayable local track "${failingSong.title}" '
        'after stream error (skip $_consecutiveLocalLoadErrors/$maxConsecutiveMissingSkips): '
        '$sanitizedError',
        tag: 'AudioPlayerService',
      ),
    );
    unawaited(
      _autoSkipAfterStreamError(
        fromIndex: fromIndex,
        targetIndex: nextCandidate,
        interruptGen: interruptGen,
        queueSeq: queueSeq,
      ),
    );
    return true;
  }

  Future<void> _autoSkipAfterStreamError({
    required int fromIndex,
    required int targetIndex,
    required int interruptGen,
    required int queueSeq,
  }) async {
    final transitionToken = _beginTrackTransition();
    try {
      if (_isDisposed ||
          interruptGen != _playbackInterruptGeneration ||
          queueSeq != _queueCallSeq ||
          _queue.isEmpty) {
        return;
      }
      await _loadIndex(
        targetIndex,
        autoSkipOnMissing: true,
        initialVisited: <int>{fromIndex},
      );
      if (_isDisposed ||
          interruptGen != _playbackInterruptGeneration ||
          queueSeq != _queueCallSeq ||
          _queue.isEmpty ||
          _stateController.value.lastError != null) {
        return;
      }
      // Clear BEFORE play(): on Android, just_audio keeps play()'s Future
      // pending until pause()/stop()/completion, so leaving _autoSkipInFlight
      // true until finally would block auto-skip on a subsequent missing track.
      _autoSkipInFlight = false;
      await play();
    } finally {
      _autoSkipInFlight = false;
      _endTrackTransition(transitionToken);
    }
  }

  void _handlePlaybackStreamError(
    String rawError, {
    Object? originalError,
    int? failedWindowSlot,
  }) {
    final sanitizedError = _sanitizeError(rawError);
    final s = _stateController.value;
    final currentSong = s.currentSong;
    final isYtm =
        currentSong != null && currentSong.filePath.startsWith('ytm://');
    if (currentSong != null && _ytmRecoverySongId != currentSong.id) {
      _ytmRecoverySongId = currentSong.id;
      _ytmRecoveryCount = 0;
      _lastYtmRecoveryAt = null;
    }

    final now = DateTime.now();
    final cooldownElapsed =
        _lastYtmRecoveryAt == null ||
        now.difference(_lastYtmRecoveryAt!) >= ytmRecoveryCooldown;
    final canRecoverYtm =
        isYtm &&
        !_isLoadingSource &&
        _queue.isNotEmpty &&
        _ytmRecoveryCount < maxYtmRecoveriesPerTrack &&
        cooldownElapsed;

    if (canRecoverYtm) {
      _ytmRecoveryCount++;
      _lastYtmRecoveryAt = now;
      unawaited(
        _recoverExpiredYtmStream(s.currentIndex, s.position, s.isPlaying),
      );
      return;
    }

    if (_tryHandleLocalStreamError(
      originalError ?? rawError,
      sanitizedError,
      failedWindowSlot: failedWindowSlot,
    )) {
      return;
    }

    _playbackIntentActive = false;
    _clearTrackTransition();
    _cancelCrossfade(resetEnvelope: true);
    unawaited(_persistSavedWasPlaying(false));
    _emitState(
      s.copyWith(
        isPlaying: false,
        processingState: ProcessingState.idle,
        isTransitioningTrack: false,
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

    final gen = _loadGeneration;
    _activeYtmResolveToken?.cancel();
    final resolveToken = YouTubeCancelToken();
    _activeYtmResolveToken = resolveToken;

    bool isPreLoadStale() =>
        _isDisposed ||
        resolveToken.isCancelled ||
        gen != _loadGeneration ||
        _stateController.value.currentIndex != index ||
        index < 0 ||
        index >= _queue.length ||
        _queue[index].id != song.id;

    try {
      await YouTubeBackend.instance.resolveStream(
        videoId,
        quality: _streamQuality,
        forceRefresh: true,
        cancelToken: resolveToken,
      );
      if (isPreLoadStale()) return;

      await _loadIndex(index);
      final expectedPostLoadGen = gen + 1;
      bool isPostLoadStale() =>
          _isDisposed ||
          expectedPostLoadGen != _loadGeneration ||
          _stateController.value.currentIndex != index ||
          index < 0 ||
          index >= _queue.length ||
          _queue[index].id != song.id;

      if (isPostLoadStale()) return;
      if (resumePosition > Duration.zero) {
        await seek(resumePosition);
      }
      if (isPostLoadStale()) return;
      if (wasPlaying && _stateController.value.lastError == null) {
        await play();
      }
    } on YouTubeCancelledException {
      return;
    } catch (e) {
      if (isPreLoadStale()) return;
      unawaited(_persistSavedWasPlaying(false));
      _emitState(
        _stateController.value.copyWith(
          isPlaying: false,
          lastError: _sanitizeError(e),
        ),
      );
    } finally {
      if (identical(_activeYtmResolveToken, resolveToken)) {
        _activeYtmResolveToken = null;
      }
    }
  }

  // Public API
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    await _playQueueInternal(songs, startIndex: startIndex);
  }

  Future<void> playQueueForced(List<Song> songs, {int startIndex = 0}) async {
    await _playQueueInternal(songs, startIndex: startIndex, forcePlay: true);
  }

  /// Loads [songs] into the queue positioned at [startIndex] (position 0) in a
  /// strictly PAUSED state without auto-starting audio output.
  ///
  /// Designed for cross-device YouTube Music `ServerQueue` handoff so the user
  /// can inspect or tap Play without sudden audio playback.
  Future<void> loadQueuePaused(
    List<Song> songs, {
    int startIndex = 0,
    bool markUserInteraction = true,
  }) async {
    if (_isDisposed) return;
    if (markUserInteraction) {
      _hasUserInteraction = true;
    }
    ++_playbackInterruptGeneration;
    final callToken = ++_queueCallSeq;
    ++_loadGeneration;
    ++_smartQueueGeneration;
    _activeYtmResolveToken?.cancel();
    _activeYtmResolveToken = null;
    _clearTrackTransition();
    _cancelCrossfade(resetEnvelope: true);
    _pendingFadeInGeneration = null;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    _pendingRestorePositionMs = null;
    _isLoadingSource = false;
    _isUpdatingSource = false;
    _recentSmartQueueKeys.clear();
    _proactiveSmartQueueAttemptedForLoad = false;

    if (songs.isEmpty) {
      await clearQueue();
      return;
    }

    try {
      await _player.pause();
    } catch (_) {}
    try {
      await _player.stop();
    } catch (_) {}

    if (callToken != _queueCallSeq || _isDisposed) return;

    _queue
      ..clear()
      ..addAll(songs);
    for (final s in songs) {
      _recordRecentSmartQueueSong(s);
    }
    final clampedStart = startIndex.clamp(0, _queue.length - 1);
    _rebuildShuffledOrder(anchorIndex: clampedStart);
    final targetSong = _queue[clampedStart];

    if (targetSong.filePath.startsWith('ytm://')) {
      // Keep ytm:// handoff offline-safe & silent until user explicitly taps Play.
      _activeWindowSlot = 0;
      _activeWindowLength = 0;
      _windowQueueIndices = const [];
      _emitState(
        _stateController.value.copyWith(
          queue: List.unmodifiable(_queue),
          currentSong: targetSong,
          currentIndex: clampedStart,
          position: Duration.zero,
          duration: targetSong.duration > 0
              ? Duration(milliseconds: targetSong.duration)
              : Duration.zero,
          isPlaying: false,
          processingState: ProcessingState.idle,
          isTransitioningTrack: false,
          clearError: true,
        ),
      );
      await _saveQueueState(immediate: true);
      await _persistSavedWasPlaying(false);
      await _persistSavedPositionMs(0);
      return;
    }

    _updateState();
    await _loadIndex(clampedStart, silentError: true);
    if (callToken != _queueCallSeq || _isDisposed) return;
    _playRequestedWhileLoading = false;
    try {
      await _player.pause();
    } catch (_) {}
    _emitState(
      _stateController.value.copyWith(
        position: Duration.zero,
        isPlaying: false,
        isTransitioningTrack: false,
      ),
    );
    await _saveQueueState(immediate: true);
    await _persistSavedWasPlaying(false);
    await _persistSavedPositionMs(0);
  }

  Future<void> _playQueueInternal(
    List<Song> songs, {
    int startIndex = 0,
    bool? forcePlay,
  }) async {
    _hasUserInteraction = true;
    final callToken = ++_queueCallSeq;
    final shouldPlay = forcePlay ?? _autoPlay;
    await setQueue(
      songs,
      startIndex: startIndex,
      autoSkipOnMissing: shouldPlay,
    );
    if (callToken != _queueCallSeq || _queue.isEmpty || _isDisposed) return;

    if (shouldPlay && _stateController.value.lastError == null) {
      await play();
    }
  }

  Future<void> setQueue(
    List<Song> songs, {
    int startIndex = 0,
    bool autoSkipOnMissing = false,
  }) async {
    _hasUserInteraction = true;
    _pendingRestorePositionMs = null;
    _consecutiveLocalLoadErrors = 0;
    _autoSkipInFlight = false;
    _recentlyAutoSkippedSongIds.clear();
    ++_smartQueueGeneration;
    _recentSmartQueueKeys.clear();
    _proactiveSmartQueueAttemptedForLoad = false;
    if (songs.isEmpty) {
      await clearQueue();
      return;
    }
    _queue
      ..clear()
      ..addAll(songs);
    for (final s in songs) {
      _recordRecentSmartQueueSong(s);
    }
    final clampedStart = startIndex.clamp(0, _queue.length - 1);
    _rebuildShuffledOrder(anchorIndex: clampedStart);

    _updateState();
    await _loadIndex(clampedStart, autoSkipOnMissing: autoSkipOnMissing);
    await _saveQueueState(immediate: true);
    await _persistSavedWasPlaying(_stateController.value.isPlaying);
  }

  Future<void> addToQueue(Song song) async {
    _hasUserInteraction = true;
    _queue.add(song);
    final newIdx = _queue.length - 1;
    if (_stateController.value.shuffleMode == ShuffleMode.on &&
        _shuffledIndices.isNotEmpty) {
      final curPos = _shuffledIndices.indexOf(
        _stateController.value.currentIndex,
      );
      final minInsert = curPos >= 0 ? curPos + 1 : 0;
      final span = (_shuffledIndices.length - minInsert) + 1;
      final insertAt = minInsert + (span > 1 ? _random.nextInt(span) : 0);
      _shuffledIndices.insert(
        insertAt.clamp(0, _shuffledIndices.length),
        newIdx,
      );
    } else {
      _shuffledIndices.add(newIdx);
    }
    _syncShuffledSongsList();
    _updateState();
    unawaited(_syncGaplessWindowAfterQueueMutation());
  }

  Future<void> playIndex(int index) async {
    _hasUserInteraction = true;
    if (index < 0 || index >= _queue.length) return;
    _consecutiveLocalLoadErrors = 0;
    _autoSkipInFlight = false;
    _recentlyAutoSkippedSongIds.clear();
    final callToken = ++_queueCallSeq;
    final interruptGen = _playbackInterruptGeneration;
    final keepForeground =
        _isTransitioningTrack || _stateController.value.isPlaying;
    final transitionToken = keepForeground ? _beginTrackTransition() : null;
    try {
      await _loadIndex(index, autoSkipOnMissing: true);
      if (callToken != _queueCallSeq ||
          interruptGen != _playbackInterruptGeneration ||
          _queue.isEmpty ||
          _isDisposed ||
          _stateController.value.lastError != null) {
        return;
      }
      await play();
    } finally {
      if (transitionToken != null) {
        _endTrackTransition(transitionToken);
      }
    }
  }

  Future<void> play() async {
    _hasUserInteraction = true;
    _playbackIntentActive = true;
    _wasPlayingBeforeInterruption = false;
    final interruptGen = _playbackInterruptGeneration;
    if (_isLoadingSource) {
      if (!_idleRestoreLoadInFlight) _playRequestedWhileLoading = true;
      return;
    }
    if (_idleRestoreLoadInFlight) return;
    final s = _stateController.value;
    if (s.isPlaying && _player.playing) return;
    if (s.currentSong != null &&
        _player.processingState == ProcessingState.idle &&
        _queue.isNotEmpty) {
      final pendingPosMs = _pendingRestorePositionMs;
      _pendingRestorePositionMs = null;
      final retryIndex = s.currentIndex.clamp(0, _queue.length - 1);
      final targetSongId = _queue[retryIndex].id;
      _idleRestoreLoadInFlight = true;
      try {
        await _loadIndex(retryIndex);
        if (interruptGen != _playbackInterruptGeneration ||
            _isDisposed ||
            _queue.isEmpty ||
            _stateController.value.lastError != null) {
          if (!_isDisposed &&
              pendingPosMs != null &&
              pendingPosMs > 0 &&
              _pendingRestorePositionMs == null &&
              _player.processingState == ProcessingState.idle &&
              _stateController.value.currentSong?.id == targetSongId) {
            _pendingRestorePositionMs = pendingPosMs;
          }
          return;
        }
        if (pendingPosMs != null && pendingPosMs > 0) {
          await seek(Duration(milliseconds: pendingPosMs));
          if (interruptGen != _playbackInterruptGeneration ||
              _isDisposed ||
              _queue.isEmpty) {
            return;
          }
        }
      } finally {
        _idleRestoreLoadInFlight = false;
      }
    } else if (s.currentSong != null &&
        _player.processingState == ProcessingState.completed &&
        _queue.isNotEmpty) {
      await seek(Duration.zero);
      if (interruptGen != _playbackInterruptGeneration ||
          _isDisposed ||
          _queue.isEmpty) {
        return;
      }
    }
    try {
      if (interruptGen != _playbackInterruptGeneration ||
          _isDisposed ||
          _queue.isEmpty) {
        return;
      }
      // Persist BEFORE calling _player.play(): on Android, just_audio keeps
      // AudioPlayer.play() pending until pause()/stop()/completion, so writing
      // afterwards would miss active playback and overwrite pause()'s `false`.
      await _persistSavedWasPlaying(true);
      if (interruptGen != _playbackInterruptGeneration ||
          _isDisposed ||
          _queue.isEmpty) {
        await _persistSavedWasPlaying(false);
        return;
      }
      if (_player.playing && _stateController.value.isPlaying) {
        return;
      }
      _recordLocalPlaybackActivity(forcePersist: true);
      await _player.play();
      if (!_isDisposed &&
          !_isLoadingSource &&
          !_isUpdatingSource &&
          (_player.playing || _stateController.value.isPlaying) &&
          (_player.processingState == ProcessingState.ready ||
              _stateController.value.processingState ==
                  ProcessingState.ready)) {
        _maybeStartPendingFadeIn();
      }
    } catch (e) {
      final sanitized = _sanitizeError(e);
      _cancelCrossfade(resetEnvelope: true);
      unawaited(_persistSavedWasPlaying(false));
      unawaited(
        AppLogger.e('play() failed: $sanitized', tag: 'AudioPlayerService'),
      );
      _emitState(_stateController.value.copyWith(lastError: sanitized));
    }
  }

  Future<void> pause() async {
    _hasUserInteraction = true;
    _playbackIntentActive = false;
    ++_playbackInterruptGeneration;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    _cancelDuckRamp(resetEnvelope: true);
    if (!_isSleepFading) {
      unawaited(_applyEffectiveVolumeAndLoudness());
    }
    _clearTrackTransition();
    _cancelCrossfade(resetEnvelope: true);
    try {
      await _player.pause();
    } catch (_) {}
    final s = _stateController.value;
    if (s.isPlaying && s.currentSong != null) {
      _recordLocalPlaybackActivity(forcePersist: true);
    }
    if (s.isPlaying || s.isTransitioningTrack) {
      _emitState(s.copyWith(isPlaying: false, isTransitioningTrack: false));
    }
    if (_saveQueueDebounceTimer != null) {
      await _saveQueueState(immediate: true);
    } else {
      await _persistSavedPositionMs(
        _stateController.value.position.inMilliseconds,
      );
    }
    await _persistSavedWasPlaying(false);
  }

  Future<void> stop() async {
    _hasUserInteraction = true;
    _playbackIntentActive = false;
    _consecutiveLocalLoadErrors = 0;
    _autoSkipInFlight = false;
    _recentlyAutoSkippedSongIds.clear();
    ++_playbackInterruptGeneration;
    ++_loadGeneration;
    _activeYtmResolveToken?.cancel();
    _activeYtmResolveToken = null;
    _clearTrackTransition();
    _cancelCrossfade(resetEnvelope: true);
    _pendingFadeInGeneration = null;
    _crossfadeEarlyCompleted = false;
    _hasCrossfadeTriggeredForCurrentLoad = false;
    _isLoadingSource = false;
    _isUpdatingSource = false;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    _pendingRestorePositionMs = null;
    _cancelDuckRamp(resetEnvelope: true);
    if (!_isSleepFading) {
      unawaited(_applyEffectiveVolumeAndLoudness());
    }
    clearABLoop();
    _clearSponsorSegments();
    try {
      await _player.stop();
    } catch (_) {}
    unawaited(_saveQueueState(immediate: true));
    _emitState(
      _stateController.value.copyWith(
        isPlaying: false,
        position: Duration.zero,
        processingState: ProcessingState.idle,
        isTransitioningTrack: false,
      ),
    );
    await _persistSavedWasPlaying(false);
    unawaited(_persistSavedPositionMs(0));
  }

  Future<void> seek(Duration position) async {
    final playerDur = _player.duration;
    final dur = (playerDur != null && playerDur > Duration.zero)
        ? playerDur
        : _stateController.value.duration;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (dur > Duration.zero && position > dur ? dur : position);
    if (_player.processingState == ProcessingState.idle &&
        _stateController.value.currentSong != null) {
      _pendingRestorePositionMs = clamped.inMilliseconds;
      _emitState(_stateController.value.copyWith(position: clamped));
      await _persistSavedPositionMs(clamped.inMilliseconds);
      return;
    }
    _cancelCrossfade(resetEnvelope: true);
    _pendingFadeInGeneration = null;
    _hasCrossfadeTriggeredForCurrentLoad = false;
    try {
      await _player.seek(clamped);
    } catch (_) {}
    await _persistSavedPositionMs(clamped.inMilliseconds);
  }

  Future<void> setVolume(double volume) async {
    _hasUserInteraction = true;
    _hasVolumeOverride = true;
    _baseVolume = volume.isFinite ? volume.clamp(0.0, 1.0) : 1.0;
    await _applyEffectiveVolumeAndLoudness();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('player_volume', _baseVolume);
    } catch (_) {}
    _emitState(_stateController.value.copyWith(volume: _baseVolume));
  }

  bool get _isAndroidEqualizerReady {
    final sessionId = _attachedAndroidAudioSessionId;
    if (sessionId != null && sessionId > 0) {
      return true;
    }
    try {
      final playerSessionId = _player.androidAudioSessionId;
      return playerSessionId != null && playerSessionId > 0;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadAndApplyInitialEqualizerState() async {
    try {
      final eqState = await EqualizerService.instance.loadState();
      if (_isDisposed) return;
      _pendingEqualizerState ??= eqState;
      final targetEq = _pendingEqualizerState!;
      if (_androidEqualizer != null && !_isAndroidEqualizerReady) {
        _hasDeferredEqualizerApply = true;
        await _applyEffectiveVolumeAndLoudness();
        return;
      }
      await applyEqualizerState(targetEq);
    } catch (_) {}
  }

  Future<AndroidEqualizerParameters?> _probeEqualizerDeviceParams({
    AndroidEqualizer? equalizer,
  }) async {
    final eq = equalizer ?? _androidEqualizer;
    if (eq == null || !_isAndroidEqualizerReady) return null;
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
      if (!_isAndroidEqualizerReady) {
        // Defer AndroidEqualizer platform calls until just_audio attaches an
        // Android audio session / audio source so cold start never hangs on
        // AndroidEqualizer.parameters or emits a spurious TimeoutException.
        _hasDeferredEqualizerApply = true;
      } else {
        _hasDeferredEqualizerApply = false;
        try {
          await eq.setEnabled(eqState.enabled);
          final params = await eq.parameters.timeout(
            const Duration(seconds: 2),
          );
          _emitEqualizerDeviceParams(
            EqualizerDeviceParams.fromHardware(
              minDecibels: params.minDecibels,
              maxDecibels: params.maxDecibels,
              centerFrequenciesHz: params.bands
                  .map((b) => b.centerFrequency)
                  .toList(growable: false),
            ),
          );
          final minDb = params.minDecibels.isFinite
              ? params.minDecibels
              : EqualizerState.minBandGainDb;
          final maxDb =
              (params.maxDecibels.isFinite && params.maxDecibels > minDb)
              ? params.maxDecibels
              : (minDb < EqualizerState.maxBandGainDb
                    ? EqualizerState.maxBandGainDb
                    : minDb + 1.0);
          final targetBands = eqState.bands.length == params.bands.length
              ? eqState.bands
              : interpolatePresetBands(eqState.bands, params.bands.length);
          for (var i = 0; i < params.bands.length; i++) {
            final rawGain = targetBands[i];
            final targetGain = rawGain.isFinite
                ? rawGain.clamp(minDb, maxDb).toDouble()
                : 0.0;
            await params.bands[i].setGain(targetGain);
          }
        } catch (e) {
          eqSupported = false;
          unawaited(
            AppLogger.w(
              'AndroidEqualizer apply failed: ${_sanitizeError(e)}',
              tag: 'AudioPlayerService',
            ),
          );
        }
      }
    } else {
      final eqCaps = await NativeAudioEffectsService.instance.setEqualizer(
        enabled: eqState.enabled,
        bands: eqState.bands,
      );
      if (eqCaps.hasProbedHardware) {
        eqSupported = eqCaps.equalizerSupported;
        if (eqCaps.eqCenterFrequenciesHz.isNotEmpty) {
          _emitEqualizerDeviceParams(
            EqualizerDeviceParams.fromHardware(
              minDecibels: eqCaps.eqMinDecibels ?? EqualizerState.minBandGainDb,
              maxDecibels: eqCaps.eqMaxDecibels ?? EqualizerState.maxBandGainDb,
              centerFrequenciesHz: eqCaps.eqCenterFrequenciesHz,
            ),
          );
        }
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
        bassBoostSupported: caps.hasProbedHardware
            ? caps.bassBoostSupported
            : true,
        virtualizerSupported: caps.hasProbedHardware
            ? caps.virtualizerSupported
            : true,
        reverbSupported: caps.hasProbedHardware ? caps.reverbSupported : true,
        isHardwareSupported:
            eqSupported &&
            (!caps.hasProbedHardware || caps.isHardwareSupported),
        hasProbedHardware: caps.hasProbedHardware,
      ),
    );

    // Reserve AndroidLoudnessEnhancer strictly for ReplayGain positive headroom
    // and recalculate combined player volume with active DSP headroom.
    await _applyEffectiveVolumeAndLoudness();
  }

  Future<void> setSkipSilenceEnabled(bool enabled) async {
    _skipSilenceEnabled = enabled;
    try {
      await _player.setSkipSilenceEnabled(enabled);
    } catch (_) {
      // Ignored on platforms where native skip-silence isn't supported.
    }
  }

  Future<void> setSponsorBlockEnabled(bool enabled) async {
    _sponsorBlockEnabled = enabled;
    if (!enabled) {
      _clearSponsorSegments();
      return;
    }
    final currentSong = _stateController.value.currentSong;
    if (currentSong != null) {
      await _loadSponsorSegmentsForSong(currentSong);
    }
  }

  void _clearSponsorSegments() {
    _sponsorSegmentsSongId = null;
    _skippedSponsorUuids.clear();
    if (!_isDisposed &&
        !_sponsorSegmentsController.isClosed &&
        _sponsorSegmentsController.value.isNotEmpty) {
      _sponsorSegmentsController.add(const []);
    }
  }

  SponsorBlockService _effectiveSponsorBlockService() {
    final override = sponsorBlockServiceOverride;
    if (override != null) return override;
    return _ownedSponsorBlockService ??= SponsorBlockService();
  }

  Future<void> _loadSponsorSegmentsForSong(Song song) async {
    _clearSponsorSegments();
    _sponsorSegmentsSongId = song.id;
    if (!_sponsorBlockEnabled || _isDisposed) return;

    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId == null || videoId.isEmpty) return;

    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        sponsorBlockServiceOverride == null) {
      return;
    }

    final segments = await _effectiveSponsorBlockService().fetchSegments(
      videoId,
    );
    if (_isDisposed ||
        !_sponsorBlockEnabled ||
        _sponsorSegmentsSongId != song.id ||
        _sponsorSegmentsController.isClosed) {
      return;
    }
    _sponsorSegmentsController.add(segments);
  }

  void setABLoopStart([Duration? position]) {
    final rawPos = position ?? _stateController.value.position;
    final start = rawPos.isNegative ? Duration.zero : rawPos;
    final currentEnd = _abLoopController.value.end;
    final next = ABLoopState(
      start: start,
      end: (currentEnd != null && currentEnd > start) ? currentEnd : null,
    );
    _lastAbLoopSeekAt = null;
    if (!_isDisposed && !_abLoopController.isClosed) {
      _abLoopController.add(next);
    }
  }

  void setABLoopEnd([Duration? position]) {
    final start = _abLoopController.value.start;
    if (start == null) return;
    final rawPos = position ?? _stateController.value.position;
    final minEnd = start + const Duration(milliseconds: 500);
    if (rawPos < minEnd) return;
    final next = ABLoopState(start: start, end: rawPos);
    _lastAbLoopSeekAt = null;
    if (!_isDisposed && !_abLoopController.isClosed) {
      _abLoopController.add(next);
    }
    if (_stateController.value.position >= rawPos) {
      _lastAbLoopSeekAt = DateTime.now();
      unawaited(seek(start));
    }
  }

  void toggleABLoopStep([Duration? position]) {
    final current = _abLoopController.value;
    final pos = position ?? _stateController.value.position;
    if (!current.hasStart) {
      setABLoopStart(pos);
      return;
    }
    if (!current.isActive) {
      if (pos >= current.start! + const Duration(milliseconds: 500)) {
        setABLoopEnd(pos);
      } else {
        clearABLoop();
      }
      return;
    }
    clearABLoop();
  }

  void clearABLoop() {
    _lastAbLoopSeekAt = null;
    if (!_isDisposed &&
        !_abLoopController.isClosed &&
        (_abLoopController.value.start != null ||
            _abLoopController.value.end != null)) {
      _abLoopController.add(const ABLoopState());
    }
  }

  Future<void> applyAdvancedSettings({
    int? crossfadeSeconds,
    bool? volumeNormalization,
    double? playbackSpeed,
    double? pitch,
    bool? gaplessPlayback,
    bool? skipSilence,
  }) async {
    var shouldSyncWindow = false;
    if (gaplessPlayback != null) {
      shouldSyncWindow =
          shouldSyncWindow || (_gaplessPlayback != gaplessPlayback);
      _gaplessPlayback = gaplessPlayback;
      if (!gaplessPlayback) {
        _windowQueueIndices = const [];
      }
    }
    if (crossfadeSeconds != null) {
      final clamped = crossfadeSeconds.clamp(0, 12);
      final wasCrossfadeEnabled = _crossfadeConfig.enabled;
      _crossfadeSeconds = clamped;
      _crossfadeConfig = AudioCrossfadeConfig.fromSeconds(_crossfadeSeconds);
      if (!_crossfadeConfig.enabled) {
        _cancelCrossfade(resetEnvelope: true);
      }
      if (wasCrossfadeEnabled != _crossfadeConfig.enabled) {
        shouldSyncWindow = true;
      }
    }
    if (shouldSyncWindow) {
      await _syncGaplessWindowAfterQueueMutation();
    }
    if (volumeNormalization != null) {
      _volumeNormalization = volumeNormalization;
      if (!volumeNormalization) {
        _replayGainMode = ReplayGainMode.off;
      } else if (_replayGainMode == ReplayGainMode.off) {
        _replayGainMode = ReplayGainMode.track;
      }
      final currentSong = _stateController.value.currentSong;
      if (currentSong != null) {
        await _resolveAndApplyReplayGainForSong(
          currentSong,
          songId: currentSong.id,
        );
      } else {
        await _applyEffectiveVolumeAndLoudness();
      }
    }
    if (playbackSpeed != null) {
      await setSpeed(playbackSpeed);
    }
    if (pitch != null) {
      await setPitch(pitch);
    }
    if (skipSilence != null) {
      await setSkipSilenceEnabled(skipSilence);
    }
  }

  Future<void> applyPlaybackSettings({
    bool? resumePlayback,
    bool? autoPlay,
    bool? rememberQueue,
    bool? defaultShuffle,
    String? defaultRepeat,
    bool? enableNotification,
    bool markUserInteraction = true,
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
      if (!_enableNotificationController.isClosed) {
        _enableNotificationController.add(enableNotification);
      }
    }
    if (rememberQueue != null) {
      _rememberQueue = rememberQueue;
      if (!rememberQueue) {
        _saveQueueDebounceTimer?.cancel();
        _saveQueueDebounceTimer = null;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_keySavedQueue);
          await prefs.remove(_keySavedIndex);
          await prefs.remove(_keySavedPositionMs);
          await prefs.remove(_keySavedWasPlaying);
        } catch (_) {}
      } else if (_queue.isNotEmpty) {
        // Only flush when an active queue exists; never wipe persisted prefs
        // during cold startup before queueSongHydrator restores the queue.
        await _saveQueueState(immediate: true);
      }
    }
    if (defaultShuffle != null) {
      final s = _stateController.value;
      final wantMode = defaultShuffle ? ShuffleMode.on : ShuffleMode.off;
      if (markUserInteraction) {
        if (s.shuffleMode != wantMode) {
          await toggleShuffle();
        }
      } else if (!_hasShuffleOverride && s.shuffleMode != wantMode) {
        _emitState(s.copyWith(shuffleMode: wantMode));
        if (_queue.isNotEmpty) {
          _rebuildShuffledOrder(
            anchorIndex: wantMode == ShuffleMode.on
                ? s.currentIndex.clamp(0, _queue.length - 1)
                : null,
          );
          await _syncGaplessWindowAfterQueueMutation();
        }
      }
    }
    if (defaultRepeat != null) {
      final mode = switch (defaultRepeat) {
        'all' => RepeatMode.all,
        'one' => RepeatMode.one,
        _ => RepeatMode.off,
      };
      if (markUserInteraction) {
        await setRepeatMode(mode);
      } else if (!_hasRepeatOverride &&
          _stateController.value.repeatMode != mode) {
        if (mode == RepeatMode.one) {
          _cancelCrossfade(resetEnvelope: true);
        }
        _emitState(_stateController.value.copyWith(repeatMode: mode));
        try {
          await _player.setLoopMode(_resolveLoopMode(mode));
        } catch (_) {}
      }
    }
  }

  /// Restores a previously saved queue after [queueSongHydrator] is wired
  /// (cold launches initialize [AudioPlayerService] during `main()` via
  /// `PawsMediaSessionService.init()` before `App._runStartupTasks()` runs).
  Future<bool> restorePersistedQueueIfNeeded() async {
    await ensureInitialized();
    if (_isDisposed ||
        !_rememberQueue ||
        _hasUserInteraction ||
        _queue.isNotEmpty ||
        _didRestoreQueueOnStartup) {
      return _didRestoreQueueOnStartup;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_isDisposed || _hasUserInteraction || _queue.isNotEmpty) {
        return _didRestoreQueueOnStartup;
      }
      await _restoreQueueState(prefs);
    } catch (_) {}
    return _didRestoreQueueOnStartup;
  }

  @visibleForTesting
  void resetStartupFlagsForTest() {
    _hasUserInteraction = false;
    _hasShuffleOverride = false;
    _hasRepeatOverride = false;
    _didRestoreQueueOnStartup = false;
    _didStartupResume = false;
    _restoredWasPlaying = false;
  }

  /// Resumes playback on cold startup ONLY if `rememberQueue`,
  /// `resumePlayback`, AND the persisted pre-stop playback state
  /// (`player_saved_was_playing`) were all `true` and the user has not yet
  /// interacted with the player.
  ///
  /// When playback was paused/stopped before app termination
  /// (`wasPlaying == false`, or key absent), any fallback position is still
  /// restored while keeping the player in PAUSED state (`isPlaying == false`).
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
    final interruptGen = _playbackInterruptGeneration;

    final s = _stateController.value;
    final current = s.currentSong;
    if (current == null) return;

    final shouldAutoPlay = _resumePlayback && _restoredWasPlaying;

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

    if (_hasUserInteraction || _isDisposed || _queue.isEmpty) return;

    try {
      final needsFallbackSeek =
          _stateController.value.position == Duration.zero &&
          fallbackPositionMs != null &&
          fallbackPositionMs > 0;

      if (!shouldAutoPlay && !needsFallbackSeek) {
        return;
      }

      if (_player.processingState == ProcessingState.idle) {
        await _loadIndex(
          s.currentIndex.clamp(0, _queue.length - 1),
          silentError: true,
        );
      }
      if (_hasUserInteraction || _isDisposed || _queue.isEmpty) return;

      if (needsFallbackSeek &&
          _stateController.value.position == Duration.zero &&
          _player.processingState != ProcessingState.idle) {
        await seek(Duration(milliseconds: fallbackPositionMs));
      }

      if (shouldAutoPlay &&
          interruptGen == _playbackInterruptGeneration &&
          !_hasUserInteraction &&
          !_isDisposed &&
          _queue.isNotEmpty &&
          _stateController.value.lastError == null &&
          _player.processingState != ProcessingState.idle) {
        // Persist BEFORE _player.play() because Android just_audio holds the
        // play() future open until pause()/stop()/completion.
        await _persistSavedWasPlaying(true);
        if (interruptGen != _playbackInterruptGeneration ||
            _hasUserInteraction ||
            _isDisposed ||
            _queue.isEmpty) {
          await _persistSavedWasPlaying(false);
          return;
        }
        _recordLocalPlaybackActivity(forcePersist: true);
        await _player.play();
      }
    } catch (_) {
      unawaited(_persistSavedWasPlaying(false));
    }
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
        } else if (_smartQueueEnabled &&
            smartQueueResolver != null &&
            s.currentSong != null) {
          final appended = await _fetchAndAppendSmartQueue(
            forSong: s.currentSong!,
          );
          if (_isDisposed) return;
          if (appended > 0 && nextShufflePos < _shuffledIndices.length) {
            final targetIndex = _shuffledIndices[nextShufflePos];
            await playIndex(targetIndex.clamp(0, _queue.length - 1));
            return;
          }
          await stop();
          return;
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
      } else if (_smartQueueEnabled &&
          smartQueueResolver != null &&
          s.currentSong != null) {
        final appended = await _fetchAndAppendSmartQueue(
          forSong: s.currentSong!,
        );
        if (_isDisposed) return;
        if (appended > 0 && nextIndex < _queue.length) {
          await playIndex(nextIndex);
          return;
        }
        await stop();
        return;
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
    await _syncGaplessWindowAfterQueueMutation();
  }

  Future<void> setRepeatMode(RepeatMode mode) async {
    _hasUserInteraction = true;
    _hasRepeatOverride = true;
    if (mode == RepeatMode.one) {
      _cancelCrossfade(resetEnvelope: true);
    }
    final s = _stateController.value;
    _emitState(s.copyWith(repeatMode: mode));
    try {
      await _player.setLoopMode(_resolveLoopMode(mode));
    } catch (_) {}
  }

  LoopMode _resolveLoopMode(RepeatMode mode) {
    if (mode == RepeatMode.one) return LoopMode.one;
    if (mode == RepeatMode.all &&
        (_queue.length <= 1 ||
            (_windowQueueIndices.isNotEmpty &&
                _windowQueueIndices.length == _queue.length))) {
      return LoopMode.all;
    }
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
    if (_queue.isEmpty) {
      await setQueue([song]);
      return;
    }
    final curIdx = _stateController.value.currentIndex.clamp(
      0,
      _queue.length - 1,
    );
    final insertIdx = (curIdx + 1).clamp(0, _queue.length);
    _queue.insert(insertIdx, song);

    for (var i = 0; i < _shuffledIndices.length; i++) {
      if (_shuffledIndices[i] >= insertIdx) {
        _shuffledIndices[i] += 1;
      }
    }
    final shuffleCurPos = _shuffledIndices.indexOf(curIdx);
    final shuffleInsertPos = (shuffleCurPos + 1).clamp(
      0,
      _shuffledIndices.length,
    );
    _shuffledIndices.insert(shuffleInsertPos, insertIdx);
    _syncShuffledSongsList();

    _updateState();
    await _syncGaplessWindowAfterQueueMutation();
  }

  Future<void> removeFromQueueAt(int index) async {
    _hasUserInteraction = true;
    if (index < 0 || index >= _queue.length) return;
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
      await _syncGaplessWindowAfterQueueMutation();
    } else if (index == currentIdx) {
      final callToken = ++_queueCallSeq;
      final nextIdx = currentIdx.clamp(0, _queue.length - 1);
      final wasPlaying = _stateController.value.isPlaying;
      final transitionToken = wasPlaying ? _beginTrackTransition() : null;
      _emitState(
        _stateController.value.copyWith(
          queue: List.unmodifiable(_queue),
          currentIndex: nextIdx,
          currentSong: _queue[nextIdx],
        ),
      );
      await _saveQueueState(immediate: true);
      try {
        await _loadIndex(nextIdx);
        if (callToken != _queueCallSeq || _queue.isEmpty || _isDisposed) return;
        if (wasPlaying) unawaited(play());
      } finally {
        if (transitionToken != null) _endTrackTransition(transitionToken);
      }
    } else {
      _updateState();
      await _syncGaplessWindowAfterQueueMutation();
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

    final updatedCurrentIdx = remapIndex(
      prevCurrentIdx,
    ).clamp(0, _queue.length - 1);
    _emitState(
      _stateController.value.copyWith(
        queue: List.unmodifiable(_queue),
        currentIndex: updatedCurrentIdx,
      ),
    );
    unawaited(_saveQueueState());
    await _syncGaplessWindowAfterQueueMutation();
  }

  Future<void> clearQueue() async {
    _hasUserInteraction = true;
    _playbackIntentActive = false;
    _consecutiveLocalLoadErrors = 0;
    _autoSkipInFlight = false;
    _recentlyAutoSkippedSongIds.clear();
    ++_playbackInterruptGeneration;
    ++_queueCallSeq;
    ++_loadGeneration;
    ++_smartQueueGeneration;
    _activeYtmResolveToken?.cancel();
    _activeYtmResolveToken = null;
    final prevProxyKey = _activeProxyStreamKey;
    if (prevProxyKey != null) {
      _activeProxyStreamKey = null;
      YouTubeStreamProxy.instance.unregisterStream(prevProxyKey);
    }
    _clearTrackTransition();
    _cancelCrossfade(resetEnvelope: true);
    _pendingFadeInGeneration = null;
    _crossfadeEarlyCompleted = false;
    _hasCrossfadeTriggeredForCurrentLoad = false;
    _proactiveSmartQueueAttemptedForLoad = false;
    _ytmRecoverySongId = null;
    _ytmRecoveryCount = 0;
    _lastYtmRecoveryAt = null;
    _recentSmartQueueKeys.clear();
    _currentReplayGainDb = 0.0;
    _currentReplayGainMultiplier = 1.0;
    _isLoadingSource = false;
    _isUpdatingSource = false;
    _playRequestedWhileLoading = false;
    _wasPlayingBeforeInterruption = false;
    _pendingRestorePositionMs = null;
    _cancelDuckRamp(resetEnvelope: true);
    if (!_isSleepFading) {
      unawaited(_applyEffectiveVolumeAndLoudness());
    }
    clearABLoop();
    _clearSponsorSegments();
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
        isTransitioningTrack: false,
        clearError: true,
      ),
    );
    await _saveQueueState(immediate: true);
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

  Uri _resolveLocalOrDirectUri(Song song) {
    if (song.filePath.startsWith('content://') ||
        song.filePath.startsWith('http://') ||
        song.filePath.startsWith('https://')) {
      return Uri.parse(song.filePath);
    }
    return Uri.file(song.filePath);
  }

  AudioSource _buildNeighborAudioSource(Song neighbor) {
    if (neighbor.filePath.startsWith('ytm://')) {
      return SilenceAudioSource(duration: const Duration(milliseconds: 1));
    }
    return AudioSource.uri(_resolveLocalOrDirectUri(neighbor));
  }

  bool _isLocalOrDirectSong(Song song) => !song.filePath.startsWith('ytm://');

  bool _isGaplessEligibleLocalSong(Song song) =>
      _isLocalOrDirectSong(song) && !_isMissingLocalFilesystemTrack(song);

  ({List<int> windowQueueIndices, int activeSlot, bool isContiguousLocal})
  _computeGaplessWindowPlan(int index) {
    final s = _stateController.value;
    final useShuffleOrder =
        s.shuffleMode == ShuffleMode.on && _shuffledIndices.isNotEmpty;
    final order = useShuffleOrder
        ? _shuffledIndices
        : List<int>.generate(_queue.length, (i) => i);
    final orderPos = useShuffleOrder ? _shuffledIndices.indexOf(index) : index;

    final canCheckContiguous =
        _gaplessPlayback &&
        !_crossfadeConfig.enabled &&
        _queue.length > 1 &&
        index >= 0 &&
        index < _queue.length &&
        _isGaplessEligibleLocalSong(_queue[index]) &&
        orderPos >= 0 &&
        orderPos < order.length;

    var hasAdjacentIneligible = false;
    if (canCheckContiguous) {
      final hasPrevIneligible =
          orderPos > 0 &&
          !_isGaplessEligibleLocalSong(_queue[order[orderPos - 1]]);
      final hasNextIneligible =
          orderPos + 1 < order.length &&
          !_isGaplessEligibleLocalSong(_queue[order[orderPos + 1]]);
      hasAdjacentIneligible = hasPrevIneligible || hasNextIneligible;
    }

    if (canCheckContiguous && !hasAdjacentIneligible) {
      var runStart = orderPos;
      while (runStart > 0 &&
          _isGaplessEligibleLocalSong(_queue[order[runStart - 1]])) {
        runStart--;
      }
      var runEnd = orderPos;
      while (runEnd + 1 < order.length &&
          _isGaplessEligibleLocalSong(_queue[order[runEnd + 1]])) {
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

      final indices = <int>[];
      var activeSlot = 0;
      for (var k = winStart; k <= winEnd; k++) {
        if (k == orderPos) {
          activeSlot = indices.length;
        }
        indices.add(order[k]);
      }
      return (
        windowQueueIndices: indices,
        activeSlot: activeSlot,
        isContiguousLocal: true,
      );
    }

    final neighbors = _resolveNeighborIndices(index);
    final slotIndices = <int>[];
    if (neighbors.prevIndex != null &&
        neighbors.prevIndex! >= 0 &&
        neighbors.prevIndex! < _queue.length) {
      slotIndices.add(neighbors.prevIndex!);
    }
    final activeSlot = slotIndices.length;
    slotIndices.add(index);
    if (neighbors.nextIndex != null &&
        neighbors.nextIndex! >= 0 &&
        neighbors.nextIndex! < _queue.length) {
      slotIndices.add(neighbors.nextIndex!);
    }
    return (
      windowQueueIndices: slotIndices,
      activeSlot: activeSlot,
      isContiguousLocal: false,
    );
  }

  /// Incrementally updates neighbor tracks in ExoPlayer's loaded
  /// `ConcatenatingAudioSource` around the active item whenever queue/shuffle
  /// or gapless settings mutate, avoiding stale pre-mutation transitions.
  Future<void> _syncGaplessWindowAfterQueueMutation() async {
    if (_isDisposed ||
        _isLoadingSource ||
        _isUpdatingSource ||
        _queue.isEmpty ||
        _activeWindowLength <= 0) {
      return;
    }

    final activeIdx = _stateController.value.currentIndex;
    if (activeIdx < 0 || activeIdx >= _queue.length) return;

    final plan = _computeGaplessWindowPlan(activeIdx);
    final desiredExposedIndices =
        (plan.isContiguousLocal && plan.windowQueueIndices.length > 1)
        ? List<int>.unmodifiable(plan.windowQueueIndices)
        : const <int>[];

    final playerSources = _player.audioSources;
    if (playerSources.length != _activeWindowLength ||
        _activeWindowSlot < 0 ||
        _activeWindowSlot >= playerSources.length) {
      _windowQueueIndices = const [];
      try {
        await _player.setLoopMode(
          _resolveLoopMode(_stateController.value.repeatMode),
        );
      } catch (_) {}
      return;
    }

    if (plan.isContiguousLocal &&
        listEquals(_windowQueueIndices, desiredExposedIndices) &&
        _activeWindowSlot == plan.activeSlot &&
        _activeWindowLength == plan.windowQueueIndices.length) {
      try {
        await _player.setLoopMode(
          _resolveLoopMode(_stateController.value.repeatMode),
        );
      } catch (_) {}
      return;
    }

    _isUpdatingSource = true;
    try {
      final curLen = _activeWindowLength;
      final curSlot = _activeWindowSlot;

      if (curSlot + 1 < curLen) {
        await _player.removeAudioSourceRange(curSlot + 1, curLen);
      }
      if (curSlot > 0) {
        await _player.removeAudioSourceRange(0, curSlot);
      }

      final desiredSlot = plan.activeSlot;
      final beforeSources = <AudioSource>[
        for (var i = 0; i < desiredSlot; i++)
          _buildNeighborAudioSource(_queue[plan.windowQueueIndices[i]]),
      ];
      final afterSources = <AudioSource>[
        for (var i = desiredSlot + 1; i < plan.windowQueueIndices.length; i++)
          _buildNeighborAudioSource(_queue[plan.windowQueueIndices[i]]),
      ];

      if (beforeSources.isNotEmpty) {
        await _player.insertAudioSources(0, beforeSources);
      }
      if (afterSources.isNotEmpty) {
        await _player.addAudioSources(afterSources);
      }

      _activeWindowSlot = desiredSlot;
      _activeWindowLength = plan.windowQueueIndices.length;
      _windowQueueIndices = desiredExposedIndices;

      try {
        await _player.setLoopMode(
          _resolveLoopMode(_stateController.value.repeatMode),
        );
      } catch (_) {}

      await Future<void>.delayed(Duration.zero);
    } catch (_) {
      _windowQueueIndices = const [];
    } finally {
      _isUpdatingSource = false;
    }
  }

  Future<void> _setPlayerSourcesForWindow({
    required int index,
    required AudioSource activeSource,
    required int generation,
  }) async {
    final plan = _computeGaplessWindowPlan(index);
    final activeSlot = plan.activeSlot;
    final windowSources = <AudioSource>[
      for (var slot = 0; slot < plan.windowQueueIndices.length; slot++)
        slot == activeSlot
            ? activeSource
            : _buildNeighborAudioSource(_queue[plan.windowQueueIndices[slot]]),
    ];
    final windowQueueIndices =
        (plan.isContiguousLocal && plan.windowQueueIndices.length > 1)
        ? plan.windowQueueIndices
        : const <int>[];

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
        await _player.setLoopMode(
          _resolveLoopMode(_stateController.value.repeatMode),
        );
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

  Future<void> _loadIndex(
    int index, {
    bool silentError = false,
    bool skipFadeOut = false,
    bool autoSkipOnMissing = false,
    Set<int>? initialVisited,
  }) async {
    if (index < 0 || index >= _queue.length) return;
    final gen = ++_loadGeneration;
    final visited = <int>{...?initialVisited};
    var targetIndex = index;
    var effectiveSkipFadeOut = skipFadeOut;

    _isLoadingSource = true;
    _pendingFadeInGeneration = null;
    _playRequestedWhileLoading = false;

    var startDeferredPlay = false;
    try {
      while (true) {
        if (targetIndex < 0 ||
            targetIndex >= _queue.length ||
            gen != _loadGeneration ||
            _isDisposed) {
          return;
        }
        visited.add(targetIndex);
        var song = _queue[targetIndex];
        _activeYtmResolveToken?.cancel();
        final incomingVideoId = song.filePath.startsWith('ytm://')
            ? YouTubeMusicService.extractVideoId(song.filePath)
            : null;
        final prevProxyKey = _activeProxyStreamKey;
        if (prevProxyKey != null && prevProxyKey != incomingVideoId) {
          _activeProxyStreamKey = null;
          YouTubeStreamProxy.instance.unregisterStream(prevProxyKey);
        }
        final resolveToken = song.filePath.startsWith('ytm://')
            ? (_activeYtmResolveToken = YouTubeCancelToken())
            : null;
        if (resolveToken == null) {
          _activeYtmResolveToken = null;
        }
        _pendingFadeInGeneration = null;
        _lastPositionPersistMs = -1;
        _hasCrossfadeTriggeredForCurrentLoad = false;
        _proactiveSmartQueueAttemptedForLoad = false;
        if (_ytmRecoverySongId != song.id) {
          _ytmRecoverySongId = song.id;
          _ytmRecoveryCount = 0;
          _lastYtmRecoveryAt = null;
        }

        if (!effectiveSkipFadeOut) {
          _cancelCrossfade(resetEnvelope: true);
        } else {
          // End-of-track crossfade already ramped envelope down; cancel any lingering
          // timer while preserving the 0.0 envelope until fade-in begins.
          ++_crossfadeGeneration;
          _endOfTrackCrossfadeActive = false;
          _crossfadeTimer?.cancel();
          _crossfadeTimer = null;
          final completer = _crossfadeTimerCompleter;
          _crossfadeTimerCompleter = null;
          if (completer != null && !completer.isCompleted) {
            completer.complete();
          }
        }

        // Reset ReplayGain state for incoming track until resolved asynchronously.
        _currentReplayGainDb = 0.0;
        _currentReplayGainMultiplier = 1.0;
        clearABLoop();
        unawaited(_loadSponsorSegmentsForSong(song));

        // Reset position immediately on track switch (M-15)
        _emitState(
          _stateController.value.copyWith(
            currentSong: song,
            currentIndex: targetIndex,
            position: Duration.zero,
            duration: song.duration > 0
                ? Duration(milliseconds: song.duration)
                : Duration.zero,
            clearError: true,
          ),
        );

        // Opt-in gentle crossfade fade-out if enabled and currently playing
        if (!effectiveSkipFadeOut &&
            _crossfadeConfig.enabled &&
            _stateController.value.isPlaying) {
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
              cancelToken: resolveToken,
            );
            if (gen != _loadGeneration || _isDisposed) return;
            if (resolved.loudnessDb != null) {
              _cacheYtmLoudness(ytmVideoId, resolved.loudnessDb!);
            }
            if (!resolved.requiresProxy ||
                (Platform.environment.containsKey('FLUTTER_TEST') &&
                    !allowProxyInTest)) {
              audioUri = Uri.parse(resolved.url);
              streamHeaders = resolved.headers;
            } else {
              final targetVideoId = ytmVideoId;
              audioUri = await YouTubeStreamProxy.instance.registerStream(
                key: targetVideoId,
                stream: resolved,
                onRefreshStream: (key) async {
                  if (gen != _loadGeneration || _isDisposed) return null;
                  final refreshed = await YouTubeBackend.instance.resolveStream(
                    key,
                    quality: _streamQuality,
                    forceRefresh: true,
                  );
                  if (gen != _loadGeneration || _isDisposed) return null;
                  return refreshed;
                },
              );
              if (gen != _loadGeneration || _isDisposed) {
                YouTubeStreamProxy.instance.unregisterStream(targetVideoId);
                return;
              }
              _activeProxyStreamKey = targetVideoId;
              streamHeaders = const {};
            }
            song = song.copyWith(
              format: resolved.format,
              bitrate: resolved.bitrateKbps,
            );
            if (targetIndex < _queue.length) {
              _queue[targetIndex] = song;
            }
          } else {
            if (_isMissingLocalFilesystemTrack(song)) {
              throw _MissingLocalAudioFileException(song.filePath);
            }
            audioUri = _resolveLocalOrDirectUri(song);
          }

          final activeSource = AudioSource.uri(
            audioUri,
            headers: streamHeaders.isNotEmpty ? streamHeaders : null,
          );

          try {
            await _setPlayerSourcesForWindow(
              index: targetIndex,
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
                cancelToken: resolveToken,
              );
              if (gen != _loadGeneration || _isDisposed) return;
              if (refreshed.loudnessDb != null) {
                _cacheYtmLoudness(ytmVideoId, refreshed.loudnessDb!);
              }
              final Uri retryUri;
              final Map<String, String> retryHeaders;
              if (!refreshed.requiresProxy ||
                  (Platform.environment.containsKey('FLUTTER_TEST') &&
                      !allowProxyInTest)) {
                retryUri = Uri.parse(refreshed.url);
                retryHeaders = refreshed.headers;
              } else {
                final targetVideoId = ytmVideoId;
                retryUri = await YouTubeStreamProxy.instance.registerStream(
                  key: targetVideoId,
                  stream: refreshed,
                  onRefreshStream: (key) async {
                    if (gen != _loadGeneration || _isDisposed) return null;
                    final next = await YouTubeBackend.instance.resolveStream(
                      key,
                      quality: _streamQuality,
                      forceRefresh: true,
                    );
                    if (gen != _loadGeneration || _isDisposed) return null;
                    return next;
                  },
                );
                if (gen != _loadGeneration || _isDisposed) {
                  YouTubeStreamProxy.instance.unregisterStream(targetVideoId);
                  return;
                }
                _activeProxyStreamKey = targetVideoId;
                retryHeaders = const {};
              }
              song = song.copyWith(
                format: refreshed.format,
                bitrate: refreshed.bitrateKbps,
              );
              if (targetIndex < _queue.length) {
                _queue[targetIndex] = song;
              }
              final retrySource = AudioSource.uri(
                retryUri,
                headers: retryHeaders.isNotEmpty ? retryHeaders : null,
              );
              await _setPlayerSourcesForWindow(
                index: targetIndex,
                activeSource: retrySource,
                generation: gen,
              );
            } else {
              rethrow;
            }
          }

          if (gen != _loadGeneration || _isDisposed) return;
          _consecutiveLocalLoadErrors = 0;
          if (_hasDeferredEqualizerApply && _isAndroidEqualizerReady) {
            final pendingEq = _pendingEqualizerState;
            if (pendingEq != null) {
              unawaited(applyEqualizerState(pendingEq));
            }
          }
          _emitState(
            _stateController.value.copyWith(
              currentSong: song,
              currentIndex: targetIndex,
              position: Duration.zero,
              duration:
                  _player.duration ??
                  (song.duration > 0
                      ? Duration(milliseconds: song.duration)
                      : Duration.zero),
              clearError: true,
            ),
          );

          if (_applyCachedReplayGainSync(song)) {
            await _applyEffectiveVolumeAndLoudness();
          } else {
            await _resolveAndApplyReplayGainForSong(song, songId: song.id);
          }
          if (gen != _loadGeneration || _isDisposed) return;

          if (_crossfadeConfig.enabled) {
            _pendingFadeInGeneration = gen;
            _crossfadeEnvelope = 0.0;
            await _applyEffectiveVolumeAndLoudness();
          } else {
            _pendingFadeInGeneration = null;
          }

          // Prefetch next track stream + local ReplayGain tags respecting queue/shuffle
          final neighbors = _resolveNeighborIndices(targetIndex);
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
          unawaited(_prefetchReplayGainForNeighbors(targetIndex));

          if (_playRequestedWhileLoading) {
            _playRequestedWhileLoading = false;
            final playInterruptGen = _playbackInterruptGeneration;
            await _persistSavedWasPlaying(true);
            if (gen != _loadGeneration ||
                playInterruptGen != _playbackInterruptGeneration ||
                _isDisposed ||
                _queue.isEmpty) {
              await _persistSavedWasPlaying(false);
              return;
            }
            _recordLocalPlaybackActivity(forcePersist: true);
            startDeferredPlay = true;
          }
          break;
        } on YouTubeCancelledException {
          if (gen == _loadGeneration && !_isDisposed) {
            _playbackIntentActive = false;
            _playRequestedWhileLoading = false;
            _clearTrackTransition();
            _cancelCrossfade(resetEnvelope: true);
          }
          return;
        } catch (e) {
          final sanitized = _sanitizeError(e);
          final canAutoSkip =
              gen == _loadGeneration &&
              !_isDisposed &&
              autoSkipOnMissing &&
              !silentError &&
              !song.filePath.startsWith('ytm://') &&
              _isAutoSkippableLocalSourceError(e);
          if (canAutoSkip &&
              _consecutiveLocalLoadErrors < maxConsecutiveMissingSkips) {
            final nextCandidate = _resolveNextAutoSkipIndex(
              targetIndex,
              visited,
            );
            if (nextCandidate != null) {
              _consecutiveLocalLoadErrors++;
              _recentlyAutoSkippedSongIds.add(song.id);
              unawaited(
                AppLogger.w(
                  'Auto-skipping missing/unplayable local track "${song.title}" '
                  '(skip $_consecutiveLocalLoadErrors/$maxConsecutiveMissingSkips): $sanitized',
                  tag: 'AudioPlayerService',
                ),
              );
              targetIndex = nextCandidate;
              effectiveSkipFadeOut = true;
              continue;
            }
          }

          unawaited(_persistSavedWasPlaying(false));
          unawaited(
            AppLogger.e(
              'Failed to load "${song.title}": $sanitized',
              tag: 'AudioPlayerService',
            ),
          );
          if (gen == _loadGeneration && !_isDisposed) {
            _playbackIntentActive = false;
            _playRequestedWhileLoading = false;
            _pendingFadeInGeneration = null;
            _clearTrackTransition();
            try {
              await _player.stop();
            } catch (_) {}
            _emitState(
              _stateController.value.copyWith(
                currentSong: song,
                currentIndex: targetIndex,
                position: Duration.zero,
                isPlaying: false,
                processingState: ProcessingState.idle,
                isTransitioningTrack: false,
                lastError: silentError ? null : sanitized,
                clearError: silentError,
              ),
            );
          }
          _crossfadeEnvelope = 1.0;
          await _applyEffectiveVolumeAndLoudness();
          break;
        }
      }
    } finally {
      if (gen == _loadGeneration) {
        _isUpdatingSource = false;
        _isLoadingSource = false;
      }
    }

    if (gen == _loadGeneration && !_isDisposed) {
      if (startDeferredPlay) {
        unawaited(_startDeferredPlayerPlayback(gen));
      }
      if ((_player.playing || _stateController.value.isPlaying) &&
          (_player.processingState == ProcessingState.ready ||
              _stateController.value.processingState ==
                  ProcessingState.ready)) {
        _maybeStartPendingFadeIn();
      }
      unawaited(_saveQueueState());
    }
  }

  Future<void> _startDeferredPlayerPlayback(int generation) async {
    if (_isDisposed || generation != _loadGeneration || _queue.isEmpty) return;
    try {
      await _player.play();
    } catch (e) {
      if (generation != _loadGeneration || _isDisposed) return;
      _cancelCrossfade(resetEnvelope: true);
      unawaited(_persistSavedWasPlaying(false));
      unawaited(
        AppLogger.w(
          'Deferred play() failed: ${_sanitizeError(e)}',
          tag: 'AudioPlayerService',
        ),
      );
    }
  }

  Future<void> _setPlayerVolumeSafely(double volume) async {
    if (_isDisposed) return;
    final safeVolume = volume.isFinite ? volume.clamp(0.0, 1.0) : _baseVolume;
    _lastAppliedPlayerVolume = safeVolume;
    try {
      await _player.setVolume(safeVolume);
    } catch (_) {}
  }

  double get _activeDspHeadroomDb =>
      _pendingEqualizerState?.computeAutoHeadroomDb() ?? 0.0;

  double get _activeDspHeadroomLinear {
    final db = _activeDspHeadroomDb;
    if (db >= 0.0 || !db.isFinite) return 1.0;
    return math.pow(10.0, db / 20.0).toDouble().clamp(0.1, 1.0);
  }

  double get _effectiveTargetPlayerVolume {
    final rgMultiplier = _effectiveReplayGainMode == ReplayGainMode.off
        ? 1.0
        : _currentReplayGainMultiplier;
    final rawCombined = _baseVolume * rgMultiplier * _activeDspHeadroomLinear;
    final envelope = (_crossfadeEnvelope * _sleepFadeEnvelope * _duckEnvelope)
        .clamp(0.0, 1.0);
    return (rawCombined * envelope).clamp(0.0, 1.0);
  }

  Future<void> _applyEffectiveVolumeAndLoudness() async {
    if (_isDisposed) return;
    await _setPlayerVolumeSafely(_effectiveTargetPlayerVolume);
    await _syncLoudnessEnhancer();
  }

  Future<void> _syncLoudnessEnhancer() async {
    if (_isDisposed) return;
    final mode = _effectiveReplayGainMode;
    final rawCombined =
        _baseVolume *
        (mode == ReplayGainMode.off ? 1.0 : _currentReplayGainMultiplier) *
        _activeDspHeadroomLinear;
    final baseExcessDb = (mode != ReplayGainMode.off && rawCombined > 1.005)
        ? (20.0 * math.log(rawCombined) / math.ln10)
              .clamp(0.0, ReplayGainParser.maxGainDb)
              .toDouble()
        : 0.0;
    final fadeFactor = (_crossfadeEnvelope * _sleepFadeEnvelope * _duckEnvelope)
        .clamp(0.0, 1.0);
    final effectiveExcessDb = (baseExcessDb * fadeFactor)
        .clamp(0.0, ReplayGainParser.maxGainDb)
        .toDouble();
    final shouldBoost = effectiveExcessDb > 0.05;
    _lastLoudnessEnhancerDb = shouldBoost ? effectiveExcessDb : 0.0;
    final enhancer = _androidLoudnessEnhancer;
    if (enhancer != null) {
      try {
        await enhancer.setEnabled(shouldBoost);
        await enhancer.setTargetGain(_lastLoudnessEnhancerDb);
      } catch (_) {}
      return;
    }
    try {
      await NativeAudioEffectsService.instance.setLoudnessGain(
        enabled: shouldBoost,
        targetGainDb: _lastLoudnessEnhancerDb,
      );
    } catch (_) {}
  }

  bool _applyCachedReplayGainSync(Song song) {
    final mode = _effectiveReplayGainMode;
    if (mode == ReplayGainMode.off) {
      _currentReplayGainDb = 0.0;
      _currentReplayGainMultiplier = 1.0;
      return true;
    }

    double? gainDb;
    double? peak;
    if (song.filePath.startsWith('ytm://')) {
      final videoId = YouTubeMusicService.extractVideoId(song.filePath);
      if (videoId == null) return false;
      final loudnessDb = _ytmLoudnessCache[videoId];
      if (loudnessDb == null) return false;
      gainDb = ReplayGainParser.gainFromYouTubeLoudnessDb(loudnessDb);
    } else {
      final data = _replayGainCache[song.filePath];
      if (data == null) return false;
      gainDb = data.selectGainDb(mode);
      peak = data.selectPeak(mode);
    }

    if (gainDb == null) {
      _currentReplayGainDb = 0.0;
      _currentReplayGainMultiplier = 1.0;
    } else {
      final clampedDb = ReplayGainParser.clampGainDb(gainDb);
      _currentReplayGainDb = clampedDb;
      _currentReplayGainMultiplier = ReplayGainParser.dbToLinearMultiplier(
        clampedDb,
        peak: peak,
      );
    }
    return true;
  }

  Future<void> _prefetchReplayGainForNeighbors(int activeIndex) async {
    if (_isDisposed ||
        _effectiveReplayGainMode == ReplayGainMode.off ||
        _queue.length <= 1) {
      return;
    }
    final candidates = <Song>[];
    final neighbors = _resolveNeighborIndices(activeIndex);
    if (neighbors.nextIndex != null &&
        neighbors.nextIndex! >= 0 &&
        neighbors.nextIndex! < _queue.length) {
      candidates.add(_queue[neighbors.nextIndex!]);
    }
    if (_windowQueueIndices.isNotEmpty) {
      final slot = _windowQueueIndices.indexOf(activeIndex);
      if (slot >= 0 && slot + 2 < _windowQueueIndices.length) {
        final idx2 = _windowQueueIndices[slot + 2];
        if (idx2 >= 0 && idx2 < _queue.length) {
          candidates.add(_queue[idx2]);
        }
      }
    }
    for (final song in candidates) {
      if (_isDisposed) return;
      if (song.filePath.startsWith('ytm://') ||
          _replayGainCache.containsKey(song.filePath)) {
        continue;
      }
      try {
        final data = await ReplayGainParser.parseFile(song.filePath);
        if (_isDisposed) return;
        _putBoundedReplayGainCache(song.filePath, data);
      } catch (_) {}
    }
  }

  void _putBoundedReplayGainCache(String key, ReplayGainData data) {
    _replayGainCache.remove(key);
    _replayGainCache[key] = data;
    while (_replayGainCache.length > _maxReplayGainCacheEntries) {
      _replayGainCache.remove(_replayGainCache.keys.first);
    }
  }

  void _cacheYtmLoudness(String videoId, double loudnessDb) {
    if (!loudnessDb.isFinite) return;
    _ytmLoudnessCache.remove(videoId);
    _ytmLoudnessCache[videoId] = loudnessDb;
    while (_ytmLoudnessCache.length > _maxReplayGainCacheEntries) {
      _ytmLoudnessCache.remove(_ytmLoudnessCache.keys.first);
    }
  }

  Future<void> _resolveAndApplyReplayGainForSong(
    Song song, {
    required String songId,
  }) async {
    final mode = _effectiveReplayGainMode;
    if (mode == ReplayGainMode.off) {
      _currentReplayGainDb = 0.0;
      _currentReplayGainMultiplier = 1.0;
      await _applyEffectiveVolumeAndLoudness();
      return;
    }

    double? gainDb;
    double? peak;

    if (song.filePath.startsWith('ytm://')) {
      final videoId = YouTubeMusicService.extractVideoId(song.filePath);
      if (videoId != null) {
        final loudnessDb = _ytmLoudnessCache[videoId];
        if (loudnessDb != null) {
          gainDb = ReplayGainParser.gainFromYouTubeLoudnessDb(loudnessDb);
        }
      }
    } else {
      var data = _replayGainCache[song.filePath];
      if (data == null) {
        data = await ReplayGainParser.parseFile(song.filePath);
        if (_isDisposed || _stateController.value.currentSong?.id != songId) {
          return;
        }
        _putBoundedReplayGainCache(song.filePath, data);
      }
      gainDb = data.selectGainDb(mode);
      peak = data.selectPeak(mode);
    }

    if (_isDisposed || _stateController.value.currentSong?.id != songId) {
      return;
    }

    if (gainDb == null) {
      _currentReplayGainDb = 0.0;
      _currentReplayGainMultiplier = 1.0;
    } else {
      final clampedDb = ReplayGainParser.clampGainDb(gainDb);
      _currentReplayGainDb = clampedDb;
      _currentReplayGainMultiplier = ReplayGainParser.dbToLinearMultiplier(
        clampedDb,
        peak: peak,
      );
    }
    await _applyEffectiveVolumeAndLoudness();
  }

  void _onPlaybackPositionUpdate(Duration pos) {
    if (_isDisposed) return;
    final s = _stateController.value;
    final dur = s.duration;

    // A-B section loop takes precedence over SponsorBlock and crossfade.
    final ab = _abLoopController.value;
    if (ab.isActive && pos >= ab.end!) {
      final now = DateTime.now();
      if (_lastAbLoopSeekAt == null ||
          now.difference(_lastAbLoopSeekAt!) >
              const Duration(milliseconds: 350)) {
        _lastAbLoopSeekAt = now;
        unawaited(seek(ab.start!));
      }
      return;
    }

    // SponsorBlock privacy-preserving auto-skip for non-music segments.
    if (_sponsorBlockEnabled &&
        !ab.isActive &&
        s.isPlaying &&
        _sponsorSegmentsController.value.isNotEmpty) {
      for (final seg in _sponsorSegmentsController.value) {
        if (_skippedSponsorUuids.contains(seg.uuid)) continue;
        if (pos >= seg.start &&
            pos < seg.end - const Duration(milliseconds: 300)) {
          _skippedSponsorUuids.add(seg.uuid);
          final target = (dur > Duration.zero && seg.end > dur) ? dur : seg.end;
          unawaited(seek(target));
          return;
        }
      }
    }

    if (dur <= const Duration(seconds: 2)) return;

    // Proactive Smart Queue lookahead near end of non-repeating queue.
    if (_smartQueueEnabled &&
        smartQueueResolver != null &&
        !_proactiveSmartQueueAttemptedForLoad &&
        s.isPlaying &&
        s.repeatMode == RepeatMode.off &&
        s.currentSong != null &&
        _resolveNeighborIndices(s.currentIndex).nextIndex == null) {
      final remaining = dur - pos;
      if (remaining > Duration.zero &&
          remaining <= const Duration(seconds: 15)) {
        _proactiveSmartQueueAttemptedForLoad = true;
        unawaited(_fetchAndAppendSmartQueue(forSong: s.currentSong!));
      }
    }

    _maybeTriggerEndOfTrackCrossfade(pos, dur);
  }

  /// True end-of-track crossfade (single-player architecture):
  ///
  /// `just_audio` + `just_audio_background` binds a single `AudioPlayer` and
  /// `AudioPipeline` (`AndroidEqualizer` + `AndroidLoudnessEnhancer`) to the
  /// Android MediaSession. Using a second concurrent player causes MediaSession
  /// ownership conflicts and duplicate AudioSessionId DSP bindings. Instead, we
  /// monitor remaining duration and run a smooth cosine volume ramp down before
  /// switching tracks, followed by a smooth ramp up on the incoming track.
  void _maybeTriggerEndOfTrackCrossfade(Duration pos, Duration dur) {
    if (_isDisposed ||
        !_crossfadeConfig.enabled ||
        _endOfTrackCrossfadeActive ||
        _hasCrossfadeTriggeredForCurrentLoad ||
        _isLoadingSource ||
        _isUpdatingSource ||
        _isSleepFading) {
      return;
    }

    final s = _stateController.value;
    if (!s.isPlaying ||
        s.processingState != ProcessingState.ready ||
        s.repeatMode == RepeatMode.one) {
      return;
    }

    final nextIdx = _resolveNeighborIndices(s.currentIndex).nextIndex;
    if (nextIdx == null || nextIdx < 0 || nextIdx >= _queue.length) {
      return;
    }

    final maxAllowedFadeMs = (dur.inMilliseconds * 0.45).round();
    final effectiveFadeOutMs = math.min(
      _crossfadeConfig.clampedFadeOut.inMilliseconds,
      maxAllowedFadeMs,
    );
    if (effectiveFadeOutMs <= 0) return;

    final remaining = dur - pos;
    if (remaining > Duration.zero &&
        remaining.inMilliseconds <= effectiveFadeOutMs) {
      final upcomingSong = _queue[nextIdx];
      if (upcomingSong.filePath.startsWith('ytm://')) {
        unawaited(
          YouTubeBackend.instance.prefetchStream(
            upcomingSong,
            quality: _streamQuality,
          ),
        );
      }
      unawaited(
        _performEndOfTrackCrossfade(
          nextIndex: nextIdx,
          fadeOutDuration: Duration(milliseconds: effectiveFadeOutMs),
          expectedLoadGen: _loadGeneration,
        ),
      );
    }
  }

  void _completeCrossfadeRampEarly() {
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final completer = _crossfadeTimerCompleter;
    _crossfadeTimerCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  void _maybeStartPendingFadeIn() {
    if (_isDisposed ||
        !_crossfadeConfig.enabled ||
        _pendingFadeInGeneration != _loadGeneration ||
        _isLoadingSource ||
        _isUpdatingSource) {
      return;
    }
    final gen = _pendingFadeInGeneration!;
    _pendingFadeInGeneration = null;
    unawaited(fadeInForTrackSwitch(generation: gen));
  }

  Future<void> _performEndOfTrackCrossfade({
    required int nextIndex,
    required Duration fadeOutDuration,
    required int expectedLoadGen,
  }) async {
    if (_isDisposed ||
        _endOfTrackCrossfadeActive ||
        expectedLoadGen != _loadGeneration) {
      return;
    }
    _hasCrossfadeTriggeredForCurrentLoad = true;
    _endOfTrackCrossfadeActive = true;
    _crossfadeEarlyCompleted = false;
    final crossfadeGen = ++_crossfadeGeneration;
    final interruptGen = _playbackInterruptGeneration;

    try {
      final completed = await _runCrossfadeEnvelopeRamp(
        from: _crossfadeEnvelope,
        to: 0.0,
        duration: fadeOutDuration,
        steps: _crossfadeConfig.clampedSteps,
        crossfadeGen: crossfadeGen,
        loadGen: expectedLoadGen,
      );

      final earlyCompleted = _crossfadeEarlyCompleted;
      _crossfadeEarlyCompleted = false;
      if (!completed ||
          _isDisposed ||
          interruptGen != _playbackInterruptGeneration ||
          crossfadeGen != _crossfadeGeneration ||
          expectedLoadGen != _loadGeneration ||
          (!earlyCompleted && !_stateController.value.isPlaying) ||
          nextIndex < 0 ||
          nextIndex >= _queue.length) {
        if (earlyCompleted) {
          _clearTrackTransition();
        }
        if (crossfadeGen == _crossfadeGeneration) {
          _endOfTrackCrossfadeActive = false;
          _crossfadeEnvelope = 1.0;
          if (!_isDisposed) {
            unawaited(_applyEffectiveVolumeAndLoudness());
          }
        }
        return;
      }

      final transitionToken = _beginTrackTransition();
      var handoffSucceeded = false;
      try {
        await _loadIndex(nextIndex, skipFadeOut: true);
        if (_isDisposed ||
            interruptGen != _playbackInterruptGeneration ||
            nextIndex >= _queue.length ||
            _stateController.value.lastError != null) {
          return;
        }
        await play();
        handoffSucceeded =
            !_isDisposed &&
            interruptGen == _playbackInterruptGeneration &&
            _stateController.value.lastError == null;
      } finally {
        if (expectedLoadGen == _loadGeneration &&
            crossfadeGen == _crossfadeGeneration &&
            !handoffSucceeded &&
            !_isDisposed &&
            !_isSleepFading &&
            _pendingFadeInGeneration == null &&
            _crossfadeTimer == null &&
            _crossfadeEnvelope < 1.0) {
          _crossfadeEnvelope = 1.0;
          unawaited(_applyEffectiveVolumeAndLoudness());
        }
        _endTrackTransition(transitionToken);
      }
    } finally {
      if (crossfadeGen == _crossfadeGeneration) {
        _endOfTrackCrossfadeActive = false;
      }
    }
  }

  void _cancelCrossfade({bool resetEnvelope = true}) {
    ++_crossfadeGeneration;
    _pendingFadeInGeneration = null;
    _endOfTrackCrossfadeActive = false;
    _crossfadeEarlyCompleted = false;
    _crossfadeTimer?.cancel();
    _crossfadeTimer = null;
    final completer = _crossfadeTimerCompleter;
    _crossfadeTimerCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    if (resetEnvelope) {
      _crossfadeEnvelope = 1.0;
      if (!_isDisposed) {
        unawaited(_applyEffectiveVolumeAndLoudness());
      }
    }
  }

  Future<bool> _runCrossfadeEnvelopeRamp({
    required double from,
    required double to,
    required Duration duration,
    required int steps,
    required int crossfadeGen,
    required int loadGen,
  }) async {
    if (_isDisposed ||
        crossfadeGen != _crossfadeGeneration ||
        loadGen != _loadGeneration) {
      return false;
    }
    final safeFrom = from.isFinite ? from.clamp(0.0, 1.0) : 1.0;
    final safeTo = to.isFinite ? to.clamp(0.0, 1.0) : 1.0;

    if (duration <= Duration.zero) {
      _crossfadeEnvelope = safeTo;
      await _applyEffectiveVolumeAndLoudness();
      return true;
    }

    _crossfadeTimer?.cancel();
    final prevCompleter = _crossfadeTimerCompleter;
    if (prevCompleter != null && !prevCompleter.isCompleted) {
      prevCompleter.complete();
    }

    final safeSteps = steps.clamp(1, 30);
    final stepMs = (duration.inMilliseconds / safeSteps).round().clamp(1, 250);
    final completer = Completer<void>();
    _crossfadeTimerCompleter = completer;

    var step = 0;
    _crossfadeTimer = Timer.periodic(Duration(milliseconds: stepMs), (timer) {
      if (_isDisposed ||
          _isSleepFading ||
          crossfadeGen != _crossfadeGeneration ||
          loadGen != _loadGeneration) {
        timer.cancel();
        if (identical(_crossfadeTimer, timer)) {
          _crossfadeTimer = null;
        }
        if (!completer.isCompleted) {
          completer.complete();
        }
        return;
      }

      step++;
      final t = (step / safeSteps).clamp(0.0, 1.0);
      final eased = 0.5 - 0.5 * math.cos(math.pi * t);
      _crossfadeEnvelope = (safeFrom + (safeTo - safeFrom) * eased).clamp(
        0.0,
        1.0,
      );

      if (step >= safeSteps) {
        _crossfadeEnvelope = safeTo;
        timer.cancel();
        if (identical(_crossfadeTimer, timer)) {
          _crossfadeTimer = null;
        }
        if (identical(_crossfadeTimerCompleter, completer)) {
          _crossfadeTimerCompleter = null;
        }
        unawaited(() async {
          if (!_isDisposed &&
              !_isSleepFading &&
              crossfadeGen == _crossfadeGeneration &&
              loadGen == _loadGeneration) {
            await _applyEffectiveVolumeAndLoudness();
          }
          if (!completer.isCompleted) {
            completer.complete();
          }
        }());
        return;
      }

      unawaited(_applyEffectiveVolumeAndLoudness());
    });

    await completer.future;
    return !_isDisposed &&
        !_isSleepFading &&
        crossfadeGen == _crossfadeGeneration &&
        loadGen == _loadGeneration;
  }

  Future<void> fadeOutForTrackSwitch({int? generation}) async {
    if (!_crossfadeConfig.enabled ||
        _isDisposed ||
        !_stateController.value.isPlaying) {
      return;
    }
    final dur = _crossfadeConfig.clampedFadeOut;
    if (dur <= Duration.zero) return;
    final loadGen = generation ?? _loadGeneration;
    final crossfadeGen = ++_crossfadeGeneration;
    await _runCrossfadeEnvelopeRamp(
      from: _crossfadeEnvelope,
      to: 0.0,
      duration: dur,
      steps: _crossfadeConfig.clampedSteps,
      crossfadeGen: crossfadeGen,
      loadGen: loadGen,
    );
  }

  Future<void> fadeInForTrackSwitch({int? generation}) async {
    if (!_crossfadeConfig.enabled || _isDisposed) {
      return;
    }
    final loadGen = generation ?? _loadGeneration;
    final dur = _crossfadeConfig.clampedFadeIn;
    if (dur <= Duration.zero) {
      _crossfadeEnvelope = 1.0;
      await _applyEffectiveVolumeAndLoudness();
      return;
    }
    final crossfadeGen = ++_crossfadeGeneration;
    _crossfadeEnvelope = 0.0;
    await _applyEffectiveVolumeAndLoudness();
    final completed = await _runCrossfadeEnvelopeRamp(
      from: 0.0,
      to: 1.0,
      duration: dur,
      steps: _crossfadeConfig.clampedSteps,
      crossfadeGen: crossfadeGen,
      loadGen: loadGen,
    );
    if (!completed && crossfadeGen == _crossfadeGeneration && !_isDisposed) {
      _crossfadeEnvelope = 1.0;
      await _applyEffectiveVolumeAndLoudness();
    }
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
    if (_isDisposed || (generation != null && generation != _loadGeneration)) {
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
      _sleepFadeEnvelope = 1.0;
      await _applyEffectiveVolumeAndLoudness();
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
        _sleepFadeEnvelope = 1.0;
        await _applyEffectiveVolumeAndLoudness();
        return;
      }
      _sleepFadeEnvelope = (1.0 - (i / steps)).clamp(0.0, 1.0);
      await _applyEffectiveVolumeAndLoudness();
      await Future<void>.delayed(Duration(milliseconds: stepMs));
    }
    if (!_isDisposed && !_fadeCancelled && fadeGen == _sleepFadeGeneration) {
      await pause();
    }
    if (fadeGen == _sleepFadeGeneration) {
      _isSleepFading = false;
    }
    _sleepFadeEnvelope = 1.0;
    await _applyEffectiveVolumeAndLoudness();
  }

  void cancelSleepFade() {
    _fadeCancelled = true;
    _sleepFadeGeneration++;
    _isSleepFading = false;
    _sleepFadeEnvelope = 1.0;
    if (!_isDisposed) {
      unawaited(_applyEffectiveVolumeAndLoudness());
    }
  }

  String _songDedupKey(Song song) {
    final videoId = YouTubeMusicService.extractVideoId(song.filePath);
    if (videoId != null) return 'ytm:$videoId';
    final path = song.filePath.trim().toLowerCase();
    if (path.isNotEmpty) return 'path:$path';
    return 'meta:${song.title.trim().toLowerCase()}|${song.artist.trim().toLowerCase()}';
  }

  void _recordRecentSmartQueueSong(Song song) {
    final keys = ['id:${song.id}', _songDedupKey(song)];
    for (final k in keys) {
      _recentSmartQueueKeys.remove(k);
      _recentSmartQueueKeys.add(k);
    }
    while (_recentSmartQueueKeys.length > 200) {
      _recentSmartQueueKeys.removeAt(0);
    }
  }

  Future<int> _fetchAndAppendSmartQueue({required Song forSong}) async {
    if (_isDisposed || !_smartQueueEnabled) return 0;
    final resolver = smartQueueResolver;
    if (resolver == null) return 0;

    final inflight = _inflightSmartQueueFuture;
    if (inflight != null) {
      return inflight;
    }

    final gen = _smartQueueGeneration;
    final future = _runSmartQueueFetch(
      resolver: resolver,
      forSong: forSong,
      generation: gen,
    );
    _inflightSmartQueueFuture = future;
    try {
      return await future;
    } finally {
      if (identical(_inflightSmartQueueFuture, future)) {
        _inflightSmartQueueFuture = null;
      }
    }
  }

  Future<int> _runSmartQueueFetch({
    required Future<List<Song>> Function(
      Song currentSong,
      List<Song> currentQueue,
    )
    resolver,
    required Song forSong,
    required int generation,
  }) async {
    try {
      final candidates = await resolver(
        forSong,
        List<Song>.unmodifiable(_queue),
      );
      if (_isDisposed ||
          !_smartQueueEnabled ||
          generation != _smartQueueGeneration) {
        return 0;
      }

      final existingIds = _queue.map((s) => s.id).toSet();
      final existingKeys = _queue.map(_songDedupKey).toSet();
      final recentSet = _recentSmartQueueKeys.toSet();
      final toAppend = <Song>[];

      for (final candidate in candidates) {
        final dedupKey = _songDedupKey(candidate);
        if (existingIds.contains(candidate.id) ||
            existingKeys.contains(dedupKey) ||
            recentSet.contains('id:${candidate.id}') ||
            recentSet.contains(dedupKey)) {
          continue;
        }
        existingIds.add(candidate.id);
        existingKeys.add(dedupKey);
        toAppend.add(candidate);
        if (toAppend.length >= 20) break;
      }

      if (toAppend.isEmpty) return 0;

      for (final song in toAppend) {
        _queue.add(song);
        _recordRecentSmartQueueSong(song);
        final newIdx = _queue.length - 1;
        if (_stateController.value.shuffleMode == ShuffleMode.on &&
            _shuffledIndices.isNotEmpty) {
          _shuffledIndices.add(newIdx);
        } else {
          _shuffledIndices.add(newIdx);
        }
      }
      _syncShuffledSongsList();
      _updateState();
      return toAppend.length;
    } catch (e) {
      unawaited(
        AppLogger.w(
          'Smart Queue fetch failed: ${_sanitizeError(e)}',
          tag: 'AudioPlayerService',
        ),
      );
      return 0;
    }
  }

  Future<void> _persistSavedWasPlaying(bool wasPlaying) async {
    if (!_rememberQueue || _isDisposed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_queue.isEmpty) {
        await prefs.remove(_keySavedWasPlaying);
      } else {
        await prefs.setBool(_keySavedWasPlaying, wasPlaying);
      }
    } catch (_) {}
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

  Future<void> _saveQueueState({bool immediate = false}) async {
    if (_isDisposed) return;
    if (!_rememberQueue) {
      _saveQueueDebounceTimer?.cancel();
      _saveQueueDebounceTimer = null;
      return;
    }
    if (!immediate) {
      _saveQueueDebounceTimer?.cancel();
      _saveQueueDebounceTimer = Timer(queueSaveDebounceDuration, () {
        _saveQueueDebounceTimer = null;
        if (!_isDisposed) {
          unawaited(_persistQueueStateNow());
        }
      });
      return;
    }
    _saveQueueDebounceTimer?.cancel();
    _saveQueueDebounceTimer = null;
    await _persistQueueStateNow();
  }

  @visibleForTesting
  Future<void> flushPendingQueueSaveForTest() async {
    await _saveQueueState(immediate: true);
  }

  bool _requiresInlineQueueEntry(Song song) {
    return queueSongHydrator == null ||
        song.filePath.startsWith('ytm://') ||
        song.id.startsWith('ytm_');
  }

  Future<void> _persistQueueStateNow() async {
    if (!_rememberQueue || _isDisposed) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_queue.isEmpty) {
        await prefs.remove(_keySavedQueue);
        await prefs.remove(_keySavedIndex);
        await prefs.remove(_keySavedPositionMs);
        await prefs.remove(_keySavedWasPlaying);
      } else {
        final songIds = _queue.map((s) => s.id).toList(growable: false);
        final inlineSongs = <String, Map<String, dynamic>>{};
        for (final song in _queue) {
          if (_requiresInlineQueueEntry(song)) {
            inlineSongs[song.id] = song.toJson();
          }
        }
        final encoded = jsonEncode(<String, dynamic>{
          'version': 2,
          'songIds': songIds,
          if (inlineSongs.isNotEmpty) 'inlineSongs': inlineSongs,
        });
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
      final decoded = jsonDecode(raw);
      final rawSavedIdx = prefs.getInt(_keySavedIndex) ?? 0;
      var resolvedSavedIdx = rawSavedIdx;
      final List<Song> list;
      if (decoded is List<dynamic>) {
        list = decoded
            .map((e) => Song.fromJson(e as Map<String, dynamic>))
            .toList();
      } else if (decoded is Map<String, dynamic>) {
        final songIds = (decoded['songIds'] as List<dynamic>? ?? const [])
            .whereType<String>()
            .toList(growable: false);
        if (songIds.isEmpty) return;
        final inlineMap = <String, Song>{};
        final rawInline = decoded['inlineSongs'];
        if (rawInline is Map<String, dynamic>) {
          for (final entry in rawInline.entries) {
            final value = entry.value;
            if (value is Map<String, dynamic>) {
              try {
                inlineMap[entry.key] = Song.fromJson(value);
              } catch (_) {}
            }
          }
        }
        final missingIds = songIds
            .where((id) => !inlineMap.containsKey(id))
            .toSet()
            .toList(growable: false);
        if (missingIds.isNotEmpty && queueSongHydrator == null) {
          // Defer compact v2 hydration until App._runStartupTasks wires
          // queueSongHydrator so cold launches never silently drop the queue.
          return;
        }
        var hydratedMap = const <String, Song>{};
        if (missingIds.isNotEmpty && queueSongHydrator != null) {
          try {
            hydratedMap = await queueSongHydrator!(missingIds);
          } catch (_) {}
        }
        list = <Song>[];
        var mappedIdx = 0;
        for (var i = 0; i < songIds.length; i++) {
          final id = songIds[i];
          final song = inlineMap[id] ?? hydratedMap[id];
          if (song != null) {
            if (i <= rawSavedIdx) {
              mappedIdx = list.length;
            }
            list.add(song);
          }
        }
        resolvedSavedIdx = mappedIdx;
      } else {
        return;
      }
      if (list.isEmpty ||
          _hasUserInteraction ||
          _isDisposed ||
          _queue.isNotEmpty) {
        return;
      }
      final savedIdx = resolvedSavedIdx.clamp(0, list.length - 1);
      final savedPosMs = prefs.getInt(_keySavedPositionMs) ?? 0;
      final savedWasPlaying = prefs.getBool(_keySavedWasPlaying) ?? false;

      _queue
        ..clear()
        ..addAll(list);
      _rebuildShuffledOrder(anchorIndex: savedIdx);
      _didRestoreQueueOnStartup = true;
      _restoredWasPlaying = savedWasPlaying;

      final restoredSong = list[savedIdx];
      if (restoredSong.filePath.startsWith('ytm://')) {
        // Offline-first: do NOT eagerly resolve online YTM stream on cold start.
        _pendingRestorePositionMs = (_resumePlayback && savedPosMs > 0)
            ? savedPosMs
            : null;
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
        if (_hasUserInteraction || _isDisposed) return;
        if (_stateController.value.position.inMilliseconds != savedPosMs) {
          _emitState(
            _stateController.value.copyWith(
              position: Duration(milliseconds: savedPosMs),
            ),
          );
        }
      }
      _updateState();
    } catch (_) {}
  }

  void _updateState() {
    final s = _stateController.value;
    _emitState(
      s.copyWith(
        queue: List.unmodifiable(_queue),
        currentIndex: _queue.isEmpty
            ? 0
            : s.currentIndex.clamp(0, _queue.length - 1),
      ),
    );
    unawaited(_saveQueueState());
  }

  Future<void> _handlePlaybackComplete() async {
    final s = _stateController.value;
    if (!_willAutoAdvanceOnComplete(s)) {
      _playbackIntentActive = false;
      SleepTimerService.instance.clearStopAfterCurrentSong();
      _clearTrackTransition();
      _cancelCrossfade(resetEnvelope: true);
      try {
        await _player.pause();
      } catch (_) {}
      await _persistSavedWasPlaying(false);
      if (!_isDisposed) {
        _emitState(
          _stateController.value.copyWith(
            isPlaying: false,
            processingState: ProcessingState.completed,
            isTransitioningTrack: false,
          ),
        );
      }
      return;
    }

    final interruptGen = _playbackInterruptGeneration;
    final transitionToken = _beginTrackTransition();
    try {
      if (s.repeatMode == RepeatMode.one) {
        await seek(Duration.zero);
        if (_isDisposed || interruptGen != _playbackInterruptGeneration) {
          return;
        }
        await play();
        return;
      }
      await next();
    } finally {
      _endTrackTransition(transitionToken);
    }
  }

  /// Updates metadata/artwork in the active queue & current playback state so
  /// edits to the currently playing track propagate live to the UI and
  /// Android Media Notification / Lock Screen without reloading audio.
  void updateSongMetadata(Song updatedSong) {
    if (_isDisposed) return;
    NotificationArtworkResolver.instance.invalidate(updatedSong.artworkPath);

    var changed = false;
    for (var i = 0; i < _queue.length; i++) {
      if (_queue[i].id == updatedSong.id) {
        NotificationArtworkResolver.instance.invalidate(_queue[i].artworkPath);
        _queue[i] = updatedSong;
        changed = true;
      }
    }

    final current = _stateController.value;
    final currentMatches = current.currentSong?.id == updatedSong.id;
    if (!changed && !currentMatches) return;

    _syncShuffledSongsList();
    _emitState(
      current.copyWith(
        currentSong: currentMatches ? updatedSong : current.currentSong,
        queue: List.unmodifiable(_queue),
      ),
    );
    unawaited(_saveQueueState());
  }

  /// Stops active YouTube Music playback on sign-out and removes `ytm://`
  /// tracks from the in-memory & persisted queue while keeping local audio
  /// playback undisturbed when a local track is playing.
  Future<void> stopAndStripYouTubeTracksOnSignOut() async {
    _activeYtmResolveToken?.cancel();
    _activeYtmResolveToken = null;
    if (_queue.isEmpty) return;

    final current = _stateController.value;
    final currentIdx = current.currentIndex.clamp(0, _queue.length - 1);
    final currentSong = current.currentSong ?? _queue[currentIdx];
    final currentWasYtm =
        currentSong.filePath.startsWith('ytm://') ||
        currentSong.id.startsWith('ytm_');

    final remaining = <Song>[];
    int? preservedLocalIndex;
    for (var i = 0; i < _queue.length; i++) {
      final item = _queue[i];
      final isYtm =
          item.filePath.startsWith('ytm://') || item.id.startsWith('ytm_');
      if (!isYtm) {
        if (!currentWasYtm && i == currentIdx) {
          preservedLocalIndex = remaining.length;
        }
        remaining.add(item);
      }
    }

    if (remaining.length == _queue.length && !currentWasYtm) {
      return;
    }

    if (remaining.isEmpty) {
      await clearQueue();
      return;
    }

    _queue
      ..clear()
      ..addAll(remaining);

    if (currentWasYtm) {
      ++_playbackInterruptGeneration;
      ++_loadGeneration;
      _clearTrackTransition();
      _cancelCrossfade(resetEnvelope: true);
      _pendingFadeInGeneration = null;
      _isLoadingSource = false;
      _isUpdatingSource = false;
      _playRequestedWhileLoading = false;
      try {
        await _player.stop();
      } catch (_) {}
      _rebuildShuffledOrder(anchorIndex: 0);
      _emitState(
        _stateController.value.copyWith(
          currentSong: _queue[0],
          currentIndex: 0,
          queue: List.unmodifiable(_queue),
          position: Duration.zero,
          duration: _queue[0].duration > 0
              ? Duration(milliseconds: _queue[0].duration)
              : Duration.zero,
          isPlaying: false,
          processingState: ProcessingState.idle,
          isTransitioningTrack: false,
          clearError: true,
        ),
      );
      await _saveQueueState(immediate: true);
      unawaited(_persistSavedWasPlaying(false));
      unawaited(_persistSavedPositionMs(0));
      return;
    }

    final nextIdx = (preservedLocalIndex ?? 0).clamp(0, _queue.length - 1);
    _rebuildShuffledOrder(anchorIndex: nextIdx);
    _emitState(
      _stateController.value.copyWith(
        currentSong: _queue[nextIdx],
        currentIndex: nextIdx,
        queue: List.unmodifiable(_queue),
      ),
    );
    await _saveQueueState(immediate: true);
    await _syncGaplessWindowAfterQueueMutation();
  }

  void dispose() {
    _isDisposed = true;
    ++_playbackInterruptGeneration;
    ++_transitionGeneration;
    _isTransitioningTrack = false;
    _activeYtmResolveToken?.cancel();
    _activeYtmResolveToken = null;
    final prevProxyKey = _activeProxyStreamKey;
    if (prevProxyKey != null) {
      _activeProxyStreamKey = null;
      YouTubeStreamProxy.instance.unregisterStream(prevProxyKey);
    }
    _saveQueueDebounceTimer?.cancel();
    _saveQueueDebounceTimer = null;
    _fadeCancelled = true;
    _sleepFadeGeneration++;
    _isSleepFading = false;
    ++_smartQueueGeneration;
    _cancelCrossfade(resetEnvelope: false);
    _cancelDuckRamp(resetEnvelope: false);
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    unawaited(NativeAudioEffectsService.instance.release());
    _player.dispose();
    _stateController.close();
    _effectsStatusController.close();
    _equalizerDeviceParamsController.close();
    _enableNotificationController.close();
    _abLoopController.close();
    _sponsorSegmentsController.close();
    _ownedSponsorBlockService?.close();
    _ownedSponsorBlockService = null;
    SleepTimerService.instance.dispose();
  }
}
