import 'dart:async';

import 'package:drift/drift.dart';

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

    // Always track latest position
    _lastKnownPositionMs = state.position.inMilliseconds;

    if (song == null) {
      _stopPositionTimer();
      _currentTrackingSongId = null;
      return;
    }

    // New song started playing — record history and increment play count
    if (song.id != _lastRecordedSongId && state.isPlaying) {
      _lastRecordedSongId = song.id;
      _currentTrackingSongId = song.id;
      _recordSongPlayed(song.id);
    }

    // Started playing (resume) — start periodic position saving
    if (state.isPlaying && _positionSaveTimer == null) {
      _currentTrackingSongId = song.id;
      _startPositionTimer();
    }

    // Paused — save position immediately, stop timer
    if (!state.isPlaying && _positionSaveTimer != null) {
      _saveCurrentPosition();
      _stopPositionTimer();
    }
  }

  Future<void> _recordSongPlayed(String songId) async {
    if (_disposed) return;
    try {
      // Record in history
      await historyRepository.recordPlayedSong(songId);
      if (_disposed) return;

      // Increment play count
      final song = await (database.select(database.musicSongs)
            ..where((s) => s.id.equals(songId)))
          .getSingleOrNull();
      if (_disposed) return;
      if (song != null) {
        await (database.update(database.musicSongs)
              ..where((s) => s.id.equals(songId)))
            .write(MusicSongsCompanion(
          playCount: Value(song.playCount + 1),
        ));
      }
    } catch (_) {
      // Don't crash the player if tracking fails
    }
  }

  void _startPositionTimer() {
    _stopPositionTimer();
    if (_disposed) return;
    _positionSaveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveCurrentPosition(),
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
      await playbackPositionRepository.savePosition(songId, _lastKnownPositionMs);
    } catch (_) {
      // Don't crash the player if saving position fails
    }
  }

  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    _subscription = null;
    _stopPositionTimer();
  }
}
