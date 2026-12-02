import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;

import '../../../repositories/history_repository.dart';
import '../../../repositories/playback_position_repository.dart';
import '../../services/database/app_database.dart';
import 'audio_player_service.dart';

/// Listens to the audio player and automatically records:
/// - Play history (recently played)
/// - Play count increments
/// - Playback position (for continue listening)
class PlaybackTracker {
  PlaybackTracker({
    required this.playerService,
    required this.historyRepository,
    required this.playbackPositionRepository,
    required this.database,
  });

  final AudioPlayerService playerService;
  final HistoryRepository historyRepository;
  final PlaybackPositionRepository playbackPositionRepository;
  final AppDatabase database;

  StreamSubscription<PlayerStateModel>? _subscription;
  String? _lastRecordedSongId;
  Timer? _positionSaveTimer;
  int _lastKnownPositionMs = 0;
  String? _currentTrackingSongId;
  bool _disposed = false;

  void start() {
    _disposed = false;
    _subscription?.cancel();
    _subscription = playerService.stateStream.listen(_onStateChanged);
  }

  void _onStateChanged(PlayerStateModel state) {
    final song = state.currentSong;

    if (song == null) {
      _lastKnownPositionMs = 0;
      _stopPositionTimer();
      _currentTrackingSongId = null;
      return;
    }

    if (song.id != _currentTrackingSongId) {
      _currentTrackingSongId = song.id;
      _lastKnownPositionMs = state.position.inMilliseconds;
    } else {
      // Always track latest position
      _lastKnownPositionMs = state.position.inMilliseconds;
    }

    // Clear saved resume position when track completes naturally
    if (state.processingState == ProcessingState.completed) {
      _stopPositionTimer();
      _lastKnownPositionMs = 0;
      unawaited(_clearPositionSafely(song.id));
      return;
    }

    // New song started playing — record history and increment play count
    if (song.id != _lastRecordedSongId && state.isPlaying) {
      _lastRecordedSongId = song.id;
      _currentTrackingSongId = song.id;
      unawaited(_recordSongPlayed(song.id));
    }

    // Started playing (resume) — start periodic position saving
    if (state.isPlaying && _positionSaveTimer == null) {
      _currentTrackingSongId = song.id;
      _startPositionTimer();
    }

    // Paused — save position immediately, stop timer
    if (!state.isPlaying && _positionSaveTimer != null) {
      unawaited(_saveCurrentPosition());
      _stopPositionTimer();
    }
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
    } catch (e) {
      debugPrint('[PlaybackTracker] Failed to record song played: $e');
    }
  }

  void _startPositionTimer() {
    _stopPositionTimer();
    if (_disposed) return;
    _positionSaveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_saveCurrentPosition()),
    );
  }

  void _stopPositionTimer() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
  }

  Future<void> _saveCurrentPosition() async {
    if (_disposed) return;
    final songId = _currentTrackingSongId;
    if (songId == null || _lastKnownPositionMs <= 0) return;

    try {
      if (!await _songExistsInDatabase(songId) || _disposed) return;
      await playbackPositionRepository.savePosition(
        songId,
        _lastKnownPositionMs,
      );
    } catch (e) {
      debugPrint('[PlaybackTracker] Failed to save playback position: $e');
    }
  }

  Future<void> _clearPositionSafely(String songId) async {
    if (_disposed) return;
    try {
      await playbackPositionRepository.clearPosition(songId);
    } catch (_) {}
  }

  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
    _stopPositionTimer();
  }
}
