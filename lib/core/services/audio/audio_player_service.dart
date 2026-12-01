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

  final _stateController = BehaviorSubject<PlayerStateModel>.seeded(const PlayerStateModel());
  Stream<PlayerStateModel> get stateStream => _stateController.stream;
  PlayerStateModel get currentState => _stateController.value;

  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _isDisposed = false;

  void _emitState(PlayerStateModel nextState) {
    if (_isDisposed || _stateController.isClosed) return;
    _stateController.add(nextState);
  }

  // Keep internal queue and shuffle list
  final List<Song> _queue = [];
  final List<Song> _shuffledOrder = [];

  bool _rememberQueue = true;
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
  bool _playRequestedWhileLoading = false;
  int _loadGeneration = 0;

  static const _keySavedQueue = 'player_saved_queue';
  static const _keySavedIndex = 'player_saved_index';
  static const _keyStreamQuality = 'player_stream_quality';

  StreamQuality get streamQuality => _streamQuality;
  AudioCrossfadeConfig get crossfadeConfig => _crossfadeConfig;
  bool get isSleepFading => _isSleepFading;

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
    final s = _stateController.value;
    _stateController.add(s.copyWith());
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
    // Attach player stream listeners immediately before any async init so
    // playback state/position/duration updates are never blocked by Equalizer setup.
    _subscriptions.add(
      _player.positionStream.listen((pos) {
        final s = _stateController.value;
        if (pos == s.position) return;
        _emitState(s.copyWith(position: pos));
      }),
    );

    _subscriptions.add(
      _player.durationStream.listen((dur) {
        final normalized = dur ?? Duration.zero;
        final s = _stateController.value;
        if (normalized == s.duration) return;
        _emitState(s.copyWith(duration: normalized));
      }),
    );

    _subscriptions.add(
      _player.playerStateStream.listen((ps) {
        final s = _stateController.value;
        if (ps.playing != s.isPlaying || ps.processingState != s.processingState) {
          _emitState(s.copyWith(
            isPlaying: ps.playing,
            processingState: ps.processingState,
          ));
        }

        if (ps.processingState == ProcessingState.completed) {
          _handlePlaybackComplete();
        }
      }),
    );

    try {
      _subscriptions.add(
        _player.androidAudioSessionIdStream.listen((sessionId) {
          final pendingEq = _pendingEqualizerState;
          if (sessionId != null && pendingEq != null) {
            unawaited(applyEqualizerState(pendingEq));
          }
        }),
      );
    } catch (_) {}

    try {
      final session = await AudioSession.instance;
      if (_isDisposed) return;
      await session.configure(const AudioSessionConfiguration.music());
      if (_isDisposed) return;

      // Auto pause on headphone/bluetooth disconnection
      _subscriptions.add(
        session.becomingNoisyEventStream.listen((_) {
          pause();
        }),
      );

      // Auto pause on incoming calls or audio interruptions
      _subscriptions.add(
        session.interruptionEventStream.listen((event) {
          if (event.begin) {
            pause();
          }
        }),
      );
    } catch (_) {
      // Ignore in test environments where AudioSession platform channel is unavailable
    }

    // Load persistent state & settings
    try {
      final prefs = await SharedPreferences.getInstance();
      final volume = prefs.getDouble('player_volume') ?? 1.0;
      _baseVolume = volume;
      try {
        await _player.setVolume(volume);
      } catch (_) {}

      _rememberQueue = prefs.getBool('settings_remember_queue') ?? true;
      final qualityStr = prefs.getString(_keyStreamQuality) ?? 'high';
      _streamQuality = StreamQuality.values.firstWhere(
        (q) => q.name == qualityStr,
        orElse: () => StreamQuality.high,
      );
      final defaultShuffle = prefs.getBool('settings_default_shuffle') ?? false;
      final defaultRepeatStr = prefs.getString('settings_default_repeat') ?? 'off';
      final defaultRepeat = switch (defaultRepeatStr) {
        'all' => RepeatMode.all,
        'one' => RepeatMode.one,
        _ => RepeatMode.off,
      };

      final initialState = _stateController.value.copyWith(
        volume: volume,
        shuffleMode: defaultShuffle ? ShuffleMode.on : ShuffleMode.off,
        repeatMode: defaultRepeat,
      );
      _stateController.add(initialState);

      // Apply saved equalizer state asynchronously without blocking startup
      final eqState = await EqualizerService.instance.loadState();
      _pendingEqualizerState = eqState;
      unawaited(applyEqualizerState(eqState));

      // Restore remembered queue if enabled
      if (_rememberQueue) {
        await _restoreQueueState(prefs);
      }
    } catch (_) {}
  }

  // Public API
  Future<void> playQueue(List<Song> songs, {int startIndex = 0}) async {
    await setQueue(songs, startIndex: startIndex);
    await play();
  }

  Future<void> setQueue(List<Song> songs, {int startIndex = 0}) async {
    if (songs.isEmpty) {
      await clearQueue();
      return;
    }
    _queue.clear();
    _queue.addAll(songs);
    _shuffledOrder.clear();
    _shuffledOrder.addAll(_queue);

    final clampedStart = startIndex.clamp(0, _queue.length - 1);
    _updateState();
    await _loadIndex(clampedStart);
  }

  Future<void> addToQueue(Song song) async {
    _queue.add(song);
    _shuffledOrder.add(song);
    _updateState();
  }

  Future<void> playIndex(int index) async {
    if (index < 0 || index >= _queue.length) return;
    await _loadIndex(index);
    await play();
  }

  Future<void> play() async {
    if (_isLoadingSource) {
      _playRequestedWhileLoading = true;
      return;
    }
    try {
      await _player.play();
    } catch (e) {
      debugPrint('[AudioPlayerService] play() failed: $e');
    }
  }

  Future<void> pause() async {
    try {
      await _player.pause();
    } catch (_) {}
  }

  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> seek(Duration position) async {
    try {
      await _player.seek(position);
    } catch (_) {}
  }

  Future<void> setVolume(double volume) async {
    _baseVolume = volume.clamp(0.0, 1.0);
    try {
      await _player.setVolume(_baseVolume);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble('player_volume', _baseVolume);
    } catch (_) {}
    final s = _stateController.value;
    _stateController.add(s.copyWith(volume: _baseVolume));
  }

  Future<void> applyEqualizerState(EqualizerState eqState) async {
    _pendingEqualizerState = eqState;
    final eq = _androidEqualizer;
    if (eq != null) {
      try {
        await eq.setEnabled(eqState.enabled);
        final params = await eq.parameters.timeout(const Duration(seconds: 2));
        final minDb = params.minDecibels;
        final maxDb = params.maxDecibels;
        for (var i = 0; i < params.bands.length && i < eqState.bands.length; i++) {
          final targetGain = eqState.bands[i].clamp(minDb, maxDb);
          await params.bands[i].setGain(targetGain);
        }
      } catch (_) {}
    }

    final enhancer = _androidLoudnessEnhancer;
    if (enhancer != null) {
      try {
        final shouldEnable = (eqState.enabled && eqState.bassBoost > 0) || _volumeNormalization;
        await enhancer.setEnabled(shouldEnable);
        final boostGain = eqState.enabled ? eqState.bassBoost * 10.0 : 0.0;
        final normGain = _volumeNormalization ? 3.0 : 0.0;
        await enhancer.setTargetGain((boostGain + normGain).clamp(0.0, 15.0));
      } catch (_) {}
    }
  }

  Future<void> applyAdvancedSettings({
    int? crossfadeSeconds,
    bool? volumeNormalization,
    double? playbackSpeed,
  }) async {
    if (crossfadeSeconds != null) {
      _crossfadeSeconds = crossfadeSeconds.clamp(0, 12);
      _crossfadeConfig = AudioCrossfadeConfig.fromSeconds(_crossfadeSeconds);
    }
    if (volumeNormalization != null) {
      _volumeNormalization = volumeNormalization;
      final eqState = await EqualizerService.instance.loadState();
      await applyEqualizerState(eqState);
    }
    if (playbackSpeed != null) {
      await setSpeed(playbackSpeed);
    }
  }

  Future<void> applyPlaybackSettings({
    bool? rememberQueue,
    bool? defaultShuffle,
    String? defaultRepeat,
  }) async {
    if (rememberQueue != null) {
      _rememberQueue = rememberQueue;
      if (!rememberQueue) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.remove(_keySavedQueue);
          await prefs.remove(_keySavedIndex);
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

  Future<void> next() async {
    if (_queue.isEmpty) return;

    final s = _stateController.value;
    if (s.shuffleMode == ShuffleMode.on && _shuffledOrder.isNotEmpty) {
      final currentSong = s.currentSong;
      final currentShuffledIndex = _shuffledOrder.indexWhere((song) => song.id == currentSong?.id);
      var nextShuffledIndex = currentShuffledIndex + 1;
      if (nextShuffledIndex >= _shuffledOrder.length) {
        if (s.repeatMode == RepeatMode.all) {
          nextShuffledIndex = 0;
        } else {
          await stop();
          return;
        }
      }
      final targetSong = _shuffledOrder[nextShuffledIndex];
      final targetIndex = _queue.indexWhere((song) => song.id == targetSong.id);
      await playIndex(targetIndex != -1 ? targetIndex : 0);
      return;
    }

    final currentIndex = s.currentIndex;
    var nextIndex = currentIndex + 1;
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
    if (s.shuffleMode == ShuffleMode.on && _shuffledOrder.isNotEmpty) {
      final currentSong = s.currentSong;
      final currentShuffledIndex = _shuffledOrder.indexWhere((song) => song.id == currentSong?.id);
      var prevShuffledIndex = currentShuffledIndex - 1;
      if (prevShuffledIndex < 0) {
        if (s.repeatMode == RepeatMode.all) {
          prevShuffledIndex = _shuffledOrder.length - 1;
        } else {
          await seek(Duration.zero);
          return;
        }
      }
      final targetSong = _shuffledOrder[prevShuffledIndex];
      final targetIndex = _queue.indexWhere((song) => song.id == targetSong.id);
      await playIndex(targetIndex != -1 ? targetIndex : 0);
      return;
    }

    final currentIndex = s.currentIndex;
    var prevIndex = currentIndex - 1;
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
    final s = _stateController.value;
    if (s.shuffleMode == ShuffleMode.off) {
      _shuffledOrder.clear();
      _shuffledOrder.addAll(_queue);
      _shuffledOrder.shuffle();
      if (s.currentSong != null) {
        _shuffledOrder.removeWhere((item) => item.id == s.currentSong!.id);
        _shuffledOrder.insert(0, s.currentSong!);
      }
      _stateController.add(s.copyWith(shuffleMode: ShuffleMode.on));
    } else {
      _stateController.add(s.copyWith(shuffleMode: ShuffleMode.off));
    }
  }

  Future<void> setRepeatMode(RepeatMode mode) async {
    final s = _stateController.value;
    _stateController.add(s.copyWith(repeatMode: mode));
  }

  Future<void> setSpeed(double speed) async {
    final safeSpeed = speed.isFinite ? speed.clamp(0.25, 3.0) : 1.0;
    try {
      await _player.setSpeed(safeSpeed);
    } catch (_) {}
    final s = _stateController.value;
    _emitState(s.copyWith(speed: safeSpeed));
  }

  Future<void> setPitch(double pitch) async {
    final safePitch = pitch.isFinite ? pitch.clamp(0.5, 2.0) : 1.0;
    try {
      await _player.setPitch(safePitch);
    } catch (_) {}
    final s = _stateController.value;
    _emitState(s.copyWith(pitch: safePitch));
  }

  Future<void> addNext(Song song) async {
    if (_queue.isEmpty) {
      await setQueue([song]);
      return;
    }
    final insertIdx = (_stateController.value.currentIndex + 1).clamp(0, _queue.length);
    _queue.insert(insertIdx, song);

    final currentSongId = _stateController.value.currentSong?.id;
    final shuffledCurIdx = currentSongId == null
        ? -1
        : _shuffledOrder.indexWhere((s) => s.id == currentSongId);
    final shuffledInsertIdx = (shuffledCurIdx + 1).clamp(0, _shuffledOrder.length);
    _shuffledOrder.insert(shuffledInsertIdx, song);

    _updateState();
  }

  Future<void> removeFromQueueAt(int index) async {
    if (index < 0 || index >= _queue.length) return;
    final removed = _queue.removeAt(index);
    final shuffledIdx = _shuffledOrder.indexWhere((s) => s.id == removed.id);
    if (shuffledIdx != -1) {
      _shuffledOrder.removeAt(shuffledIdx);
    }

    if (_queue.isEmpty) {
      await clearQueue();
      return;
    }

    final currentIdx = _stateController.value.currentIndex;
    if (index < currentIdx) {
      _stateController.add(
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
      if (wasPlaying) {
        await play();
      }
      _updateState();
    } else {
      _updateState();
    }
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    final targetIndex = newIndex.clamp(0, _queue.length - 1);
    if (oldIndex == targetIndex) return;

    final currentSongId = _stateController.value.currentSong?.id;
    final item = _queue.removeAt(oldIndex);
    _queue.insert(targetIndex, item);

    var updatedCurrentIdx = _stateController.value.currentIndex;
    if (currentSongId != null) {
      final foundIdx = _queue.indexWhere((s) => s.id == currentSongId);
      if (foundIdx != -1) {
        updatedCurrentIdx = foundIdx;
      }
    }

    _stateController.add(
      _stateController.value.copyWith(
        queue: List.unmodifiable(_queue),
        currentIndex: updatedCurrentIdx,
      ),
    );
    unawaited(_saveQueueState());
  }

  Future<void> clearQueue() async {
    _queue.clear();
    _shuffledOrder.clear();
    await stop();
    _stateController.add(
      _stateController.value.copyWith(
        clearCurrentSong: true,
        queue: const [],
        currentIndex: 0,
        position: Duration.zero,
        duration: Duration.zero,
        isPlaying: false,
      ),
    );
    unawaited(_saveQueueState());
  }

  // Internal helpers
  Future<void> _loadIndex(int index, {bool silentError = false}) async {
    if (index < 0 || index >= _queue.length) return;
    var song = _queue[index];
    final gen = ++_loadGeneration;
    _isLoadingSource = true;
    _playRequestedWhileLoading = false;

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
        if (gen != _loadGeneration) return;
        if (!resolved.requiresProxy ||
            Platform.environment.containsKey('FLUTTER_TEST')) {
          audioUri = Uri.parse(resolved.url);
          streamHeaders = resolved.headers;
        } else {
          audioUri = await YouTubeStreamProxy.instance.registerStream(
            key: ytmVideoId,
            stream: resolved,
          );
          if (gen != _loadGeneration) return;
          streamHeaders = const {};
        }
        song = song.copyWith(
          format: resolved.format,
          bitrate: resolved.bitrateKbps,
        );
        _queue[index] = song;
      } else if (song.filePath.startsWith('content://') ||
          song.filePath.startsWith('http://') ||
          song.filePath.startsWith('https://')) {
        audioUri = Uri.parse(song.filePath);
      } else {
        audioUri = Uri.file(song.filePath);
      }

      Uri? artUri;
      if (song.artworkPath != null && song.artworkPath!.trim().isNotEmpty) {
        final art = song.artworkPath!.trim();
        artUri = (art.startsWith('content://') ||
                art.startsWith('http://') ||
                art.startsWith('https://'))
            ? Uri.parse(art)
            : Uri.file(art);
      }

      final mediaItem = MediaItem(
        id: song.id,
        album: song.album,
        title: song.title,
        artist: song.artist,
        artUri: artUri,
      );

      try {
        await _player.setAudioSource(
          AudioSource.uri(
            audioUri,
            headers: streamHeaders.isNotEmpty ? streamHeaders : null,
            tag: mediaItem,
          ),
        );
      } catch (e) {
        // Retry once with force-refreshed stream URL for expired YouTube streams
        if (ytmVideoId != null && gen == _loadGeneration) {
          final refreshed = await YouTubeBackend.instance.resolveStream(
            ytmVideoId,
            quality: _streamQuality,
            forceRefresh: true,
          );
          if (gen != _loadGeneration) return;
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
            if (gen != _loadGeneration) return;
            retryHeaders = const {};
          }
          song = song.copyWith(
            format: refreshed.format,
            bitrate: refreshed.bitrateKbps,
          );
          _queue[index] = song;
          await _player.setAudioSource(
            AudioSource.uri(
              retryUri,
              headers: retryHeaders.isNotEmpty ? retryHeaders : null,
              tag: mediaItem,
            ),
          );
        } else {
          rethrow;
        }
      }

      if (gen != _loadGeneration) return;
      final s = _stateController.value;
      _stateController.add(
        s.copyWith(
          currentSong: song,
          currentIndex: index,
          duration: _player.duration ?? Duration.zero,
          clearError: true,
        ),
      );

      if (_crossfadeConfig.enabled) {
        unawaited(fadeInForTrackSwitch(generation: gen));
      }

      if (index + 1 < _queue.length) {
        unawaited(
          YouTubeBackend.instance.prefetchStream(
            _queue[index + 1],
            quality: _streamQuality,
          ),
        );
      }

      if (_playRequestedWhileLoading) {
        _playRequestedWhileLoading = false;
        try {
          await _player.play();
        } catch (e) {
          debugPrint('[AudioPlayerService] Deferred play() failed: $e');
        }
      }
    } catch (e) {
      debugPrint('[AudioPlayerService] Failed to load "${song.title}" (${song.filePath}): $e');
      if (gen == _loadGeneration) {
        _playRequestedWhileLoading = false;
        final s = _stateController.value;
        _stateController.add(
          s.copyWith(
            currentSong: song,
            currentIndex: index,
            processingState: ProcessingState.idle,
            lastError: silentError ? null : e.toString(),
            clearError: silentError,
          ),
        );
      }
      try {
        await _player.setVolume(_baseVolume);
      } catch (_) {}
    } finally {
      if (gen == _loadGeneration) {
        _isLoadingSource = false;
      }
    }

    unawaited(_saveQueueState());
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

  Future<void> fadeOutAndPause({Duration duration = const Duration(seconds: 10)}) async {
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

  Future<void> _saveQueueState() async {
    if (!_rememberQueue) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_queue.isEmpty) {
        await prefs.remove(_keySavedQueue);
        await prefs.remove(_keySavedIndex);
      } else {
        final encoded = jsonEncode(_queue.map((s) => s.toJson()).toList());
        await prefs.setString(_keySavedQueue, encoded);
        await prefs.setInt(_keySavedIndex, _stateController.value.currentIndex);
      }
    } catch (_) {}
  }

  Future<void> _restoreQueueState(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString(_keySavedQueue);
      if (raw == null || raw.isEmpty) return;
      final list = (jsonDecode(raw) as List<dynamic>)
          .map((e) => Song.fromJson(e as Map<String, dynamic>))
          .toList();
      if (list.isEmpty) return;
      final savedIdx = (prefs.getInt(_keySavedIndex) ?? 0).clamp(0, list.length - 1);
      _queue
        ..clear()
        ..addAll(list);
      _shuffledOrder
        ..clear()
        ..addAll(list);
      if (_stateController.value.shuffleMode == ShuffleMode.on) {
        _shuffledOrder.shuffle();
      }
      await _loadIndex(savedIdx, silentError: true);
      _updateState();
    } catch (_) {}
  }

  void _updateState() {
    final s = _stateController.value;
    _stateController.add(s.copyWith(queue: List.unmodifiable(_queue), currentIndex: s.currentIndex));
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
    _player.dispose();
    _stateController.close();
  }
}
