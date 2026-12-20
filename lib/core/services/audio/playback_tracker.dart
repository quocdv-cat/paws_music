import 'dart:async';
import 'dart:math' as math;

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:just_audio/just_audio.dart' show ProcessingState;

import '../../../models/song.dart';
import '../../../repositories/history_repository.dart';
import '../../../repositories/playback_position_repository.dart';
import '../../services/database/app_database.dart';
import '../diagnostics/app_logger.dart';
import '../scrobble/scrobble_service.dart';
import '../youtube/youtube_watchtime_reporter.dart';
import 'audio_player_service.dart';

/// Listens to the audio player and automatically records:
/// - Play history (recently played) and play count increments once actual
///   continuous listening crosses the play threshold
/// - Playback position (for continue listening), throttled/debounced during
///   rapid seeks or pauses so SQLite is not hammered while scrubbing.
class PlaybackTracker {
  PlaybackTracker({
    required this.playerService,
    required this.historyRepository,
    required this.playbackPositionRepository,
    required this.database,
    this.watchtimeReporter,
    this.scrobbleService,
    this.minPlayThresholdMs,
    this.stateStreamOverride,
    DateTime Function()? clock,
    this.positionSaveInterval = const Duration(seconds: 5),
    this.seekQuietWindow = const Duration(milliseconds: 1500),
    Timer Function(Duration duration, void Function() callback)?
        oneShotTimerFactory,
    Timer Function(Duration duration, void Function(Timer timer) callback)?
        periodicTimerFactory,
  })  : _clock = clock ?? DateTime.now,
        _oneShotTimerFactory = oneShotTimerFactory ?? Timer.new,
        _periodicTimerFactory = periodicTimerFactory ?? Timer.periodic;

  static const int defaultUnknownDurationThresholdMs = 30000;
  static const int maxPlayThresholdMs = 30000;
  static const int minShortTrackFloorMs = 5000;

  final AudioPlayerService playerService;
  final HistoryRepository historyRepository;
  final PlaybackPositionRepository playbackPositionRepository;
  final AppDatabase database;
  final YouTubeWatchtimeReporter? watchtimeReporter;
  final ScrobbleService? scrobbleService;

  /// Optional explicit threshold override (primarily for tests).
  /// When null, [computePlayThresholdMs] is used.
  final int? minPlayThresholdMs;

  final Stream<PlayerStateModel>? stateStreamOverride;
  final DateTime Function() _clock;
  final Duration positionSaveInterval;
  final Duration seekQuietWindow;
  final Timer Function(Duration duration, void Function() callback)
      _oneShotTimerFactory;
  final Timer Function(Duration duration, void Function(Timer timer) callback)
      _periodicTimerFactory;
  final Set<Future<void>> _pendingOps = <Future<void>>{};

  StreamSubscription<PlayerStateModel>? _subscription;
  Timer? _positionSaveTimer;
  Timer? _seekSettleTimer;

  String? _currentTrackingSongId;
  int _lastKnownPositionMs = 0;
  int _listenedMs = 0;
  bool _recordedForCurrentSession = false;
  bool _nowPlayingSentForCurrentSession = false;
  bool _scrobbledForCurrentSession = false;
  bool _lastWasPlaying = false;
  DateTime? _lastSampleTime;

  bool _isSeekingOrScrubbing = false;
  DateTime? _lastSeekAt;
  String? _lastSavedSongId;
  int? _lastSavedPositionMs;
  bool _disposed = false;

  @visibleForTesting
  int get currentListenedMs => _listenedMs;

  @visibleForTesting
  bool get isSeekingSuppressed => _isSeekingOrScrubbing;

  /// Computes the minimum continuous listening duration (in ms) required before
  /// a track counts as a play.
  ///
  /// Production default: `min(30000, durationMs ~/ 2)`, with a 5000ms floor for
  /// tracks >= 10s and `durationMs ~/ 2` (floored at 1000ms) for very short
  /// tracks so short tracks can still record plays without 0ms glitches.
  int computePlayThresholdMs(int durationMs) {
    final override = minPlayThresholdMs;
    if (override != null) {
      return override < 0 ? 0 : override;
    }
    if (durationMs <= 0) {
      return defaultUnknownDurationThresholdMs;
    }
    if (durationMs < minShortTrackFloorMs * 2) {
      return (durationMs ~/ 2).clamp(math.min(1000, durationMs), durationMs);
    }
    return math.min(
      maxPlayThresholdMs,
      math.max(minShortTrackFloorMs, durationMs ~/ 2),
    );
  }

  void start() {
    _disposed = false;
    _subscription?.cancel();
    final stream = stateStreamOverride ?? playerService.stateStream;
    _subscription = stream.listen(_onStateChanged);
  }

  void _onStateChanged(PlayerStateModel state) {
    if (_disposed) return;
    _forwardToWatchtimeReporter(state);
    final song = state.currentSong;
    final now = _clock();

    if (song == null) {
      _resetTrackingState();
      _stopPositionTimer();
      _cancelSeekSettleTimer();
      return;
    }

    final posMs = math.max(0, state.position.inMilliseconds);
    final durationMs = state.duration.inMilliseconds > 0
        ? state.duration.inMilliseconds
        : song.duration;

    final songChanged = song.id != _currentTrackingSongId;
    if (songChanged) {
      _currentTrackingSongId = song.id;
      _lastKnownPositionMs = posMs;
      _listenedMs = 0;
      _recordedForCurrentSession = false;
      _nowPlayingSentForCurrentSession = false;
      _scrobbledForCurrentSession = false;
      _lastWasPlaying = false;
      _lastSampleTime = now;
      _isSeekingOrScrubbing = false;
      _lastSeekAt = null;
      _lastSavedSongId = null;
      _lastSavedPositionMs = null;
      _cancelSeekSettleTimer();
    } else {
      final posDelta = posMs - _lastKnownPositionMs;
      final wallDelta = _lastSampleTime != null
          ? math.max(0, now.difference(_lastSampleTime!).inMilliseconds)
          : 0;
      final speed = state.speed.isFinite ? state.speed.clamp(0.25, 3.0) : 1.0;

      final isSeekJump = state.isPlaying
          ? (posDelta < -500 || posDelta > (wallDelta * speed).round() + 2500)
          : (posDelta.abs() > 500);

      if (isSeekJump) {
        _markRapidSeek(now);
      } else if (state.isPlaying && _lastWasPlaying && posDelta > 0) {
        _listenedMs += posDelta;
      }

      _lastKnownPositionMs = posMs;
      _lastSampleTime = now;
    }

    if (state.isPlaying && !_nowPlayingSentForCurrentSession) {
      _nowPlayingSentForCurrentSession = true;
      _notifyNowPlaying(song);
    }

    // Check play threshold while actively playing (or right as it completes)
    final shouldEvaluatePlay = state.isPlaying ||
        (state.processingState == ProcessingState.completed && _lastWasPlaying);
    if (shouldEvaluatePlay && !_recordedForCurrentSession) {
      final thresholdMs = computePlayThresholdMs(durationMs);
      if (_listenedMs >= thresholdMs) {
        _recordedForCurrentSession = true;
        _trackOp(_recordSongPlayed(song.id));
      }
    }

    if (shouldEvaluatePlay && !_scrobbledForCurrentSession) {
      if (ScrobbleService.isEligibleForScrobble(
        durationMs: durationMs,
        listenedMs: _listenedMs,
      )) {
        _scrobbledForCurrentSession = true;
        _notifyScrobble(song, now);
      }
    }

    // Clear saved resume position when track completes naturally
    if (state.processingState == ProcessingState.completed) {
      _stopPositionTimer();
      _cancelSeekSettleTimer();
      _isSeekingOrScrubbing = false;
      _lastKnownPositionMs = 0;
      _listenedMs = 0;
      _recordedForCurrentSession = false;
      _nowPlayingSentForCurrentSession = false;
      _scrobbledForCurrentSession = false;
      _lastWasPlaying = false;
      _lastSavedSongId = null;
      _lastSavedPositionMs = null;
      _trackOp(_clearPositionSafely(song.id));
      return;
    }

    _lastWasPlaying = state.isPlaying;

    // Started playing (resume) — start periodic position saving
    if (state.isPlaying && _positionSaveTimer == null) {
      _startPositionTimer();
    }

    // Paused — stop periodic timer; save position only if not scrubbing/seeking
    // and only when the position actually changed since last save.
    if (!state.isPlaying) {
      _stopPositionTimer();
      if (!_isSeekingOrScrubbing) {
        _trackOp(_saveCurrentPositionIfChanged());
      }
    }
  }

  void _resetTrackingState() {
    _currentTrackingSongId = null;
    _lastKnownPositionMs = 0;
    _listenedMs = 0;
    _recordedForCurrentSession = false;
    _nowPlayingSentForCurrentSession = false;
    _scrobbledForCurrentSession = false;
    _lastWasPlaying = false;
    _lastSampleTime = null;
    _isSeekingOrScrubbing = false;
    _lastSeekAt = null;
    _lastSavedSongId = null;
    _lastSavedPositionMs = null;
  }

  void _notifyNowPlaying(Song song) {
    final service = scrobbleService;
    if (service == null || _disposed) return;
    try {
      unawaited(service.onTrackStarted(song).catchError((Object _) {}));
    } catch (_) {}
  }

  void _notifyScrobble(Song song, DateTime listenedAt) {
    final service = scrobbleService;
    if (service == null || _disposed) return;
    try {
      unawaited(
        service
            .onTrackScrobbleEligible(song, listenedAt: listenedAt)
            .catchError((Object _) {}),
      );
    } catch (_) {}
  }

  void _markRapidSeek(DateTime now) {
    _isSeekingOrScrubbing = true;
    _lastSeekAt = now;
    _seekSettleTimer?.cancel();
    _seekSettleTimer = _oneShotTimerFactory(seekQuietWindow, () {
      _seekSettleTimer = null;
      if (_disposed) return;
      _isSeekingOrScrubbing = false;
      _trackOp(_saveCurrentPositionIfChanged());
    });
  }

  void _cancelSeekSettleTimer() {
    _seekSettleTimer?.cancel();
    _seekSettleTimer = null;
  }

  bool _isSeekWindowActive() {
    if (_isSeekingOrScrubbing) return true;
    final lastSeek = _lastSeekAt;
    if (lastSeek == null) return false;
    return _clock().difference(lastSeek) < seekQuietWindow;
  }

  Future<bool> _songExistsInDatabase(String songId) async {
    final song = await (database.select(database.musicSongs)
          ..where((s) => s.id.equals(songId)))
        .getSingleOrNull();
    return song != null;
  }

  Future<void> _recordSongPlayed(String songId) async {
    if (_disposed) return;
    try {
      await database.transaction(() async {
        final song = await (database.select(database.musicSongs)
              ..where((s) => s.id.equals(songId)))
            .getSingleOrNull();
        // Online ytm_* tracks not stored in music_songs must not insert FK rows.
        if (_disposed || song == null) return;

        await historyRepository.recordPlayedSong(songId);
        if (_disposed) return;

        await (database.update(database.musicSongs)
              ..where((s) => s.id.equals(songId)))
            .write(
          MusicSongsCompanion(
            playCount: Value(song.playCount + 1),
          ),
        );
      });
    } catch (e, st) {
      unawaited(
        AppLogger.w(
          'Failed to record song played',
          tag: 'PlaybackTracker',
          error: e,
          stackTrace: st,
        ),
      );
    }
  }

  void _startPositionTimer() {
    _stopPositionTimer();
    if (_disposed) return;
    _positionSaveTimer = _periodicTimerFactory(
      positionSaveInterval,
      (_) {
        if (_disposed || !_lastWasPlaying || _isSeekWindowActive()) {
          return;
        }
        _trackOp(_saveCurrentPositionIfChanged());
      },
    );
  }

  void _trackOp(Future<void> future) {
    late final Future<void> tracked;
    tracked = future.whenComplete(() {
      _pendingOps.remove(tracked);
    });
    _pendingOps.add(tracked);
  }

  @visibleForTesting
  Future<void> flushPendingWork() async {
    while (_pendingOps.isNotEmpty) {
      await Future.wait(_pendingOps.toList(), eagerError: false);
    }
  }

  void _stopPositionTimer() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
  }

  Future<void> _saveCurrentPositionIfChanged() async {
    if (_disposed || _isSeekWindowActive()) return;
    final songId = _currentTrackingSongId;
    final posMs = _lastKnownPositionMs;
    if (songId == null || posMs <= 0) return;
    if (_lastSavedSongId == songId && _lastSavedPositionMs == posMs) return;

    try {
      if (!await _songExistsInDatabase(songId) || _disposed) return;
      await playbackPositionRepository.savePosition(songId, posMs);
      _lastSavedSongId = songId;
      _lastSavedPositionMs = posMs;
    } catch (e, st) {
      unawaited(
        AppLogger.w(
          'Failed to save playback position',
          tag: 'PlaybackTracker',
          error: e,
          stackTrace: st,
        ),
      );
    }
  }

  Future<void> _clearPositionSafely(String songId) async {
    if (_disposed) return;
    try {
      await playbackPositionRepository.clearPosition(songId);
    } catch (_) {}
  }

  void _forwardToWatchtimeReporter(PlayerStateModel state) {
    final reporter = watchtimeReporter;
    if (reporter == null || _disposed) return;
    try {
      reporter.onPlaybackState(
        song: state.currentSong,
        position: state.position,
        isPlaying: state.isPlaying,
        isCompleted: state.processingState == ProcessingState.completed,
      );
    } catch (e, st) {
      unawaited(
        AppLogger.w(
          'Watchtime reporter forwarding failed',
          tag: 'PlaybackTracker',
          error: e,
          stackTrace: st,
        ),
      );
    }
  }

  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
    _stopPositionTimer();
    _cancelSeekSettleTimer();
    try {
      watchtimeReporter?.dispose();
    } catch (_) {}
  }
}
